package app.takomic

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import android.os.Handler
import android.os.Looper
import android.util.Log
import java.net.Inet4Address

/**
 * Finds the paired PC again via DNS-SD (`_takomic._tcp`) when its stored addresses stop working,
 * e.g. after DHCP gave the PC a new IP (docs/protocol.md §5). The result is only an address to
 * try: the TLS fingerprint is still checked before any audio is sent.
 */
class Discovery(context: Context) {
    private val nsd = context.getSystemService(Context.NSD_SERVICE) as NsdManager
    private val wifi = context.applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
    private val main = Handler(Looper.getMainLooper())
    private var listener: NsdManager.DiscoveryListener? = null
    private var multicastLock: WifiManager.MulticastLock? = null
    private val toResolve = ArrayDeque<NsdServiceInfo>()
    private var resolving = false
    private var generation = 0

    fun find(hostId: String, timeoutMs: Long = 6000, completion: (List<String>) -> Unit) {
        stop()
        val gen = ++generation
        val found = mutableListOf<String>()
        multicastLock = wifi.createMulticastLock("takomic-nsd").apply {
            setReferenceCounted(false)
            runCatching { acquire() }
        }

        fun resolveNext() {
            if (resolving || gen != generation) return
            val info = toResolve.removeFirstOrNull() ?: return
            resolving = true
            @Suppress("DEPRECATION")
            nsd.resolveService(info, object : NsdManager.ResolveListener {
                override fun onResolveFailed(si: NsdServiceInfo?, code: Int) {
                    main.post { resolving = false; resolveNext() }
                }

                override fun onServiceResolved(si: NsdServiceInfo) {
                    main.post {
                        resolving = false
                        if (gen != generation) return@post
                        val id = si.attributes["id"]?.let { String(it, Charsets.UTF_8) }
                        @Suppress("DEPRECATION")
                        val addr = si.host
                        if (id.equals(hostId, ignoreCase = true) && addr is Inet4Address) {
                            val ip = addr.hostAddress
                            if (ip != null && ip !in found) found.add(ip)
                        }
                        resolveNext()
                    }
                }
            })
        }

        val l = object : NsdManager.DiscoveryListener {
            override fun onDiscoveryStarted(serviceType: String) {}
            override fun onDiscoveryStopped(serviceType: String) {}
            override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) {
                Log.w(TakomicApp.TAG, "NSD start failed: $errorCode")
            }
            override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) {}
            override fun onServiceFound(info: NsdServiceInfo) {
                main.post {
                    if (gen != generation) return@post
                    toResolve.addLast(info)
                    resolveNext()
                }
            }
            override fun onServiceLost(info: NsdServiceInfo) {}
        }
        listener = l
        runCatching { nsd.discoverServices("_takomic._tcp", NsdManager.PROTOCOL_DNS_SD, l) }
            .onFailure { Log.w(TakomicApp.TAG, "NSD unavailable: $it") }
        main.postDelayed({
            if (gen != generation) return@postDelayed
            stop()
            Log.i(TakomicApp.TAG, "discovery found ${found.size} address(es)")
            completion(found)
        }, timeoutMs)
    }

    fun stop() {
        generation++
        listener?.let { runCatching { nsd.stopServiceDiscovery(it) } }
        listener = null
        toResolve.clear()
        resolving = false
        multicastLock?.let { runCatching { it.release() } }
        multicastLock = null
    }
}
