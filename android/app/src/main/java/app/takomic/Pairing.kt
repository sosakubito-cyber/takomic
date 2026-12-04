package app.takomic

import android.content.Context
import android.net.Uri
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import org.json.JSONArray
import org.json.JSONObject
import java.security.KeyStore
import java.util.UUID
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** A Windows host this phone has paired with (docs/protocol.md §3). */
data class PairedHost(
    val hostId: String,
    val hostName: String,
    val hosts: List<String>,      // IPv4 addresses, most recently working first
    val port: Int,
    val fingerprint: String,      // SHA-256 of the host certificate (DER), uppercase hex
) {
    fun toJson(): JSONObject = JSONObject()
        .put("hostId", hostId).put("hostName", hostName)
        .put("hosts", JSONArray(hosts)).put("port", port).put("fingerprint", fingerprint)

    companion object {
        fun fromJson(o: JSONObject): PairedHost {
            val arr = o.getJSONArray("hosts")
            return PairedHost(
                o.getString("hostId"), o.getString("hostName"),
                List(arr.length()) { arr.getString(it) }, o.getInt("port"), o.getString("fingerprint"),
            )
        }
    }
}

/** Contents of a `takomic://pair?...` QR code (docs/protocol.md §3.1). */
data class PairingOffer(
    val hostId: String,
    val hostName: String,
    val hosts: List<String>,
    val port: Int,
    val fingerprint: String,
    val token: String,
) {
    companion object {
        private val HEX64 = Regex("^[0-9A-Fa-f]{64}$")

        fun parse(text: String): PairingOffer? {
            val uri = runCatching { Uri.parse(text.trim()) }.getOrNull() ?: return null
            if (uri.scheme != "takomic" || uri.host != "pair") return null
            fun q(k: String) = runCatching { uri.getQueryParameter(k) }.getOrNull()
            if (q("v") != "1") return null
            val id = q("id") ?: return null
            val fp = q("fp") ?: return null
            val t = q("t") ?: return null
            val p = q("p")?.toIntOrNull() ?: return null
            val h = q("h") ?: return null
            if (!HEX64.matches(fp) || p !in 1..65535) return null
            val hosts = h.split(",").map { it.trim() }.filter { it.isNotEmpty() }
            if (hosts.isEmpty()) return null
            return PairingOffer(id, q("n") ?: "PC", hosts, p, fp.uppercase(), t)
        }
    }
}

/**
 * Persists the paired PCs (SharedPreferences) and one secret per PC, encrypted with an AES key
 * that lives in the Android Keystore and never leaves this device. Several PCs can be remembered;
 * one of them is active (the one the phone connects to).
 */
class PairingStore(context: Context) {
    private val prefs = context.getSharedPreferences("pairing", Context.MODE_PRIVATE)

    val deviceId: String
        get() = prefs.getString(DEVICE_KEY, null) ?: UUID.randomUUID().toString().uppercase().also {
            prefs.edit().putString(DEVICE_KEY, it).apply()
        }

    /** All remembered PCs, in the order they were added. Only PCs whose secret can be read count. */
    fun all(): List<PairedHost> {
        val raw = prefs.getString(HOSTS_KEY, null) ?: return emptyList()
        val arr = runCatching { JSONArray(raw) }.getOrNull() ?: return emptyList()
        return List(arr.length()) { runCatching { PairedHost.fromJson(arr.getJSONObject(it)) }.getOrNull() }
            .filterNotNull()
            .filter { secret(it.hostId) != null }
    }

    /** The active PC and its secret. */
    fun load(): Pair<PairedHost, String>? {
        val hosts = all()
        val activeId = prefs.getString(ACTIVE_KEY, null)
        val host = hosts.firstOrNull { it.hostId == activeId } ?: hosts.firstOrNull() ?: return null
        val s = secret(host.hostId) ?: return null
        return host to s
    }

    fun secret(hostId: String): String? {
        val blob = prefs.getString(SECRET_PREFIX + hostId, null) ?: return null
        return runCatching { decrypt(blob) }.getOrNull()
    }

    /** Adds or updates a PC (same hostId = same PC). A new secret also makes that PC active. */
    fun save(host: PairedHost, secret: String? = null) {
        val hosts = all().toMutableList()
        val i = hosts.indexOfFirst { it.hostId == host.hostId }
        val e = prefs.edit()
        if (secret != null) {
            e.putString(SECRET_PREFIX + host.hostId, encrypt(secret))
            e.putString(ACTIVE_KEY, host.hostId)
        }
        if (i >= 0) hosts[i] = host else hosts.add(host)
        e.putString(HOSTS_KEY, JSONArray(hosts.map { it.toJson() }).toString())
        e.apply()
    }

    fun setActive(hostId: String) = prefs.edit().putString(ACTIVE_KEY, hostId).apply()

    /** Forgets one PC. If it was the active one, the first remaining PC becomes active. */
    fun remove(hostId: String) {
        val hosts = all().filter { it.hostId != hostId }
        val e = prefs.edit()
            .remove(SECRET_PREFIX + hostId)
            .putString(HOSTS_KEY, JSONArray(hosts.map { it.toJson() }).toString())
        if (prefs.getString(ACTIVE_KEY, null) == hostId) {
            if (hosts.isNotEmpty()) e.putString(ACTIVE_KEY, hosts[0].hostId) else e.remove(ACTIVE_KEY)
        }
        e.apply()
    }

    // --- Keystore-backed encryption of the per-PC secrets ---

    private fun key(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getEntry(KEY_ALIAS, null) as? KeyStore.SecretKeyEntry)?.let { return it.secretKey }
        val gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        gen.init(
            KeyGenParameterSpec.Builder(KEY_ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build()
        )
        return gen.generateKey()
    }

    private fun encrypt(s: String): String {
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.ENCRYPT_MODE, key())
        val out = c.iv + c.doFinal(s.toByteArray(Charsets.UTF_8))
        return Base64.encodeToString(out, Base64.NO_WRAP)
    }

    private fun decrypt(blob: String): String {
        val all = Base64.decode(blob, Base64.NO_WRAP)
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, all, 0, 12))
        return String(c.doFinal(all, 12, all.size - 12), Charsets.UTF_8)
    }

    companion object {
        private const val HOSTS_KEY = "pairedHosts"
        private const val ACTIVE_KEY = "activeHostId"
        private const val DEVICE_KEY = "deviceId"
        private const val SECRET_PREFIX = "secret."
        private const val KEY_ALIAS = "takomic.secrets"
    }
}
