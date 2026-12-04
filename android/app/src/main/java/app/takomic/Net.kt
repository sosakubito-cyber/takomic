package app.takomic

import okhttp3.ConnectionSpec
import okhttp3.OkHttpClient
import okhttp3.TlsVersion
import java.security.MessageDigest
import java.security.cert.CertificateException
import java.security.cert.X509Certificate
import java.util.concurrent.TimeUnit
import javax.net.ssl.SSLContext
import javax.net.ssl.X509TrustManager

/**
 * Certificate pinning (docs/protocol.md §2): the PC's certificate is self-signed, so no CA is
 * consulted. A server is accepted only if the SHA-256 of its leaf certificate (DER) equals the
 * fingerprint from the QR code. Finding the PC on the network (mDNS) never makes it trusted.
 */
class PinningTrustManager(
    private val expected: String,
    private val onMismatch: () -> Unit,
) : X509TrustManager {
    override fun checkServerTrusted(chain: Array<out X509Certificate>?, authType: String?) {
        val leaf = chain?.firstOrNull() ?: throw CertificateException("no server certificate")
        val fp = fingerprint(leaf.encoded)
        if (fp != expected) {
            onMismatch()
            throw CertificateException("certificate fingerprint does not match the paired PC")
        }
    }

    override fun checkClientTrusted(chain: Array<out X509Certificate>?, authType: String?) =
        throw CertificateException("not a server")

    override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()

    companion object {
        fun fingerprint(der: ByteArray): String =
            MessageDigest.getInstance("SHA-256").digest(der).joinToString("") { "%02X".format(it) }
    }
}

object Net {
    private val base: OkHttpClient by lazy {
        OkHttpClient.Builder()
            .connectTimeout(6, TimeUnit.SECONDS)
            .readTimeout(0, TimeUnit.MILLISECONDS)     // liveness comes from our own ping/pong
            .writeTimeout(10, TimeUnit.SECONDS)
            .pingInterval(0, TimeUnit.MILLISECONDS)
            .retryOnConnectionFailure(false)
            .build()
    }

    /** A client that talks only TLS 1.3 and only to the PC with this fingerprint. */
    fun pinnedClient(fingerprint: String, onMismatch: () -> Unit): OkHttpClient {
        val tm = PinningTrustManager(fingerprint.uppercase(), onMismatch)
        val ctx = SSLContext.getInstance("TLS")
        ctx.init(null, arrayOf(tm), null)
        val spec = ConnectionSpec.Builder(ConnectionSpec.RESTRICTED_TLS)
            .tlsVersions(TlsVersion.TLS_1_3)
            .build()
        return base.newBuilder()
            .sslSocketFactory(ctx.socketFactory, tm)
            // The PC is addressed by IP and its certificate names the PC, not the IP, so the
            // usual name check cannot apply. Instead the session must present the pinned leaf.
            .hostnameVerifier { _, session ->
                val leaf = runCatching { session.peerCertificates.firstOrNull() }.getOrNull()
                leaf != null && PinningTrustManager.fingerprint(leaf.encoded) == fingerprint.uppercase()
            }
            .connectionSpecs(listOf(spec))
            .build()
    }
}
