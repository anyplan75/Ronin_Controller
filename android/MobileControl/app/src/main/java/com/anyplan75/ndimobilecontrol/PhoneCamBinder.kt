package com.anyplan75.ndimobilecontrol

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.Handler
import android.os.Looper
import java.util.concurrent.atomic.AtomicBoolean

/**
 * `_ronin-phonecam._tcp` 로 Camera TCP 9091 호스트를 찾아 붙인다.
 * 힌트 이름 우선 · 안 맞으면 첫 해석분을 써서 「경유 · TCP…」에 멈추지 않게 한다.
 */
class PhoneCamBinder(
    context: Context,
    private val onFound: (host: String, port: Int, name: String) -> Unit,
) {
    private val nsd = context.getSystemService(Context.NSD_SERVICE) as NsdManager
    private val main = Handler(Looper.getMainLooper())
    private val running = AtomicBoolean(false)
    private var discovery: NsdManager.DiscoveryListener? = null
    private val resolving = HashSet<String>()
    private val pending = mutableListOf<Triple<String, Int, String>>()
    private var delivered = false
    private var softDeadline: Runnable? = null
    private var hardDeadline: Runnable? = null

    fun start(hintName: String) {
        stop()
        running.set(true)
        delivered = false
        pending.clear()
        val hint = normalize(hintName)
        val listener = object : NsdManager.DiscoveryListener {
            override fun onDiscoveryStarted(serviceType: String) {}
            override fun onDiscoveryStopped(serviceType: String) {}
            override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) {
                running.set(false)
            }
            override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) {}
            override fun onServiceFound(serviceInfo: NsdServiceInfo) {
                if (!running.get() || delivered) return
                val name = serviceInfo.serviceName ?: return
                if (resolving.contains(name)) return
                resolving.add(name)
                try {
                    nsd.resolveService(
                        serviceInfo,
                        object : NsdManager.ResolveListener {
                            override fun onResolveFailed(serviceInfo: NsdServiceInfo, errorCode: Int) {
                                resolving.remove(name)
                            }
                            override fun onServiceResolved(resolved: NsdServiceInfo) {
                                resolving.remove(name)
                                if (!running.get() || delivered) return
                                val host = resolved.host?.hostAddress ?: return
                                if (isLoopback(host)) return
                                val port = if (resolved.port > 0) resolved.port else ControlClient.PORT
                                val n = resolved.serviceName ?: name
                                main.post {
                                    if (!running.get() || delivered) return@post
                                    if (hint.isEmpty() || namesMatch(n, hint) || namesMatch(hint, n)) {
                                        deliver(host, port, n)
                                    } else {
                                        pending.add(Triple(host, port, n))
                                    }
                                }
                            }
                        },
                    )
                } catch (_: Exception) {
                    resolving.remove(name)
                }
            }
            override fun onServiceLost(serviceInfo: NsdServiceInfo) {}
        }
        discovery = listener
        try {
            nsd.discoverServices("_ronin-phonecam._tcp.", NsdManager.PROTOCOL_DNS_SD, listener)
        } catch (_: Exception) {
            running.set(false)
            return
        }
        // 힌트가 있을 때는 이름 맞는 폰캠만. 불일치 첫 후보 폴백 금지(칸 혼선 → 줌·Osmo 몰림).
        // 힌트 비었을 때만 2.5초 후 첫 후보.
        val soft = Runnable {
            if (!running.get() || delivered) return@Runnable
            if (hint.isNotEmpty()) return@Runnable
            val first = pending.firstOrNull() ?: return@Runnable
            deliver(first.first, first.second, first.third)
        }
        softDeadline = soft
        main.postDelayed(soft, 2_500L)
        val hard = Runnable { stop() }
        hardDeadline = hard
        main.postDelayed(hard, 10_000L)
    }

    private fun deliver(host: String, port: Int, name: String) {
        if (delivered) return
        delivered = true
        onFound(host, port, name)
        stop()
    }

    fun stop() {
        running.set(false)
        softDeadline?.let { main.removeCallbacks(it) }
        softDeadline = null
        hardDeadline?.let { main.removeCallbacks(it) }
        hardDeadline = null
        val d = discovery
        discovery = null
        if (d != null) {
            try {
                nsd.stopServiceDiscovery(d)
            } catch (_: Exception) {
            }
        }
        resolving.clear()
        pending.clear()
    }

    companion object {
        fun normalize(raw: String): String {
            var s = raw.trim().lowercase()
            for (p in listOf("roninphonecam-", "roninphonecam", "phonecam-", "ndi mobile camera")) {
                if (s.startsWith(p)) s = s.removePrefix(p)
            }
            val open = s.indexOf('(')
            if (open >= 0) s = s.substring(0, open)
            return s.trim()
        }

        fun namesMatch(a: String, b: String): Boolean {
            val x = normalize(a)
            val y = normalize(b)
            if (x.isEmpty() || y.isEmpty()) return false
            if (x == y) return true
            return x.contains(y) || y.contains(x)
        }

        fun isLoopback(host: String): Boolean {
            val h = host.trim().lowercase()
            return h == "127.0.0.1" || h == "::1" || h == "localhost" || h.startsWith("127.")
        }
    }
}
