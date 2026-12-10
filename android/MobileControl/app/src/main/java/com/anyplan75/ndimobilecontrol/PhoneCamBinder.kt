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
        // 힌트 일치 우선. 2.5초 후에도 없으면 꼬리·단일·첫 후보 폴백
        // (커스텀 NDI ↔ 옛 mDNS 미스매치로 TCP가 영원히 안 붙던 실기 증상).
        val soft = Runnable {
            if (!running.get() || delivered) return@Runnable
            if (hint.isNotEmpty()) {
                val byId = pending.firstOrNull { namesMatch(it.third, hint) }
                if (byId != null) {
                    deliver(byId.first, byId.second, byId.third)
                    return@Runnable
                }
                if (pending.size == 1) {
                    val only = pending.first()
                    deliver(only.first, only.second, only.third)
                    return@Runnable
                }
                // 여러 후보·힌트 불일치여도 첫 후보로 붙임(실기에서 영원히 미연결 방지).
                val first = pending.firstOrNull() ?: return@Runnable
                deliver(first.first, first.second, first.third)
                return@Runnable
            }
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
            // NDI 전체 이름 `호스트 (스트림)` → 스트림 쪽 우선.
            val open = s.indexOf('(')
            val close = s.lastIndexOf(')')
            if (open >= 0 && close > open) {
                val inner = s.substring(open + 1, close).trim()
                if (inner.isNotEmpty()) s = inner
            }
            for (p in listOf(
                "roninphonecam-", "roninphonecam",
                "ndi mobile camera-", "ndi mobile camera",
                "phonecam-", "phonecam",
            )) {
                if (s.startsWith(p)) s = s.removePrefix(p)
            }
            return s.trim().trimStart('-', '_', ' ')
        }

        fun namesMatch(a: String, b: String): Boolean {
            val x = normalize(a)
            val y = normalize(b)
            if (x.isEmpty() || y.isEmpty()) return false
            if (x == y) return true
            if (x.contains(y) || y.contains(x)) return true
            // 꼬리 deviceId(4~8자) 공통이면 동일 폰으로 본다.
            val tailX = x.takeLast(6)
            val tailY = y.takeLast(6)
            if (tailX.length >= 4 && tailX == tailY) return true
            return false
        }

        fun isLoopback(host: String): Boolean {
            val h = host.trim().lowercase()
            return h == "127.0.0.1" || h == "::1" || h == "localhost" || h.startsWith("127.")
        }
    }
}
