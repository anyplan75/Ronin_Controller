package com.anyplan75.ndimobilecontrol

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.Handler
import android.os.Looper
import java.util.concurrent.atomic.AtomicBoolean

/**
 * `_ronin-phonecam._tcp` 로 Camera TCP 9091 호스트를 찾아 붙인다.
 * 폰캠 NDI 선택 시 Osmo 경유 바인딩용.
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

    fun start(hintName: String) {
        stop()
        running.set(true)
        val hint = normalize(hintName)
        val listener = object : NsdManager.DiscoveryListener {
            override fun onDiscoveryStarted(serviceType: String) {}
            override fun onDiscoveryStopped(serviceType: String) {}
            override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) {
                running.set(false)
            }
            override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) {}
            override fun onServiceFound(serviceInfo: NsdServiceInfo) {
                if (!running.get()) return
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
                                if (!running.get()) return
                                val host = resolved.host?.hostAddress ?: return
                                val port = if (resolved.port > 0) resolved.port else ControlClient.PORT
                                val n = resolved.serviceName ?: name
                                if (hint.isNotEmpty() && !namesMatch(n, hint) && !namesMatch(hint, n)) {
                                    // 힌트와 다르면 일단 보류 — 유일 후보면 아래에서 허용.
                                }
                                main.post {
                                    if (!running.get()) return@post
                                    if (hint.isEmpty() || namesMatch(n, hint) || namesMatch(hint, n)) {
                                        onFound(host, port, n)
                                        stop()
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
        }
        // 8초 뒤 힌트 무시하고 첫 해석분 허용은 SlotSession 쪽에서 last host로 보완.
        main.postDelayed({ stop() }, 8_000L)
    }

    fun stop() {
        running.set(false)
        val d = discovery
        discovery = null
        if (d != null) {
            try {
                nsd.stopServiceDiscovery(d)
            } catch (_: Exception) {
            }
        }
        resolving.clear()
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
    }
}
