package com.anyplan75.ndimobilecontrol

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import android.os.Handler
import android.os.Looper
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Control용 NDI 소스 목록. SDK Find + Bonjour `_ndi._tcp` 병행.
 * 전역 리스트만으로 칸에 넣지 않음 — 각 칸이 직접 고름.
 */
class NdiSourceBrowser(
    private val context: Context,
    private val onChange: () -> Unit,
) {
    data class Item(val name: String, val via: String)

    @Volatile var items: List<Item> = emptyList()
        private set
    @Volatile var scanning: Boolean = false
        private set
    @Volatile var note: String = "NDI 목록 대기"
        private set

    private val main = Handler(Looper.getMainLooper())
    private val exec = Executors.newSingleThreadScheduledExecutor { r ->
        Thread(r, "ndi.ctrl.find").apply { isDaemon = true }
    }
    private var poll: ScheduledFuture<*>? = null
    private val running = AtomicBoolean(false)

    private var multicastLock: WifiManager.MulticastLock? = null
    private val nsdManager = context.getSystemService(Context.NSD_SERVICE) as NsdManager
    private var nsdDiscovery: NsdManager.DiscoveryListener? = null
    private val bonjourNames = linkedSetOf<String>()

    fun start() {
        stop()
        running.set(true)
        scanning = true
        note = "NDI 소스 찾는 중…"
        notifyUi()
        acquireMulticast()
        startBonjour()
        poll = exec.scheduleWithFixedDelay({
            if (!running.get()) return@scheduleWithFixedDelay
            val sdk = if (NdiNative.loaded && NdiNative.nativeAvailable()) {
                try {
                    // 지속 Find + 1.8s 대기 — iPhone NDI가 짧게 잡히다 놓치는 것 완화.
                    NdiNative.nativeFindSources(1800).toList()
                } catch (_: Exception) {
                    emptyList()
                }
            } else {
                emptyList()
            }
            merge(sdk)
        }, 0, 2500, TimeUnit.MILLISECONDS)
    }

    fun stop() {
        running.set(false)
        poll?.cancel(false)
        poll = null
        stopBonjour()
        releaseMulticast()
        scanning = false
        note = "NDI 목록 중지"
        notifyUi()
    }

    private fun merge(sdkNames: List<String>) {
        val map = linkedMapOf<String, Item>()
        for (n in sdkNames) {
            val t = n.trim()
            if (t.isEmpty() || isLoopback(t)) continue
            map[t] = Item(t, "NDI Find")
        }
        synchronized(bonjourNames) {
            for (n in bonjourNames) {
                val t = n.trim()
                if (t.isEmpty() || isLoopback(t)) continue
                map.putIfAbsent(t, Item(t, "Bonjour"))
            }
        }
        items = map.values.toList()
        note = if (items.isEmpty()) {
            if (!NdiNative.loaded) "NDI 미로드 · ${NdiNative.loadError ?: ""}" else "소스 없음 · 같은 LAN"
        } else {
            "${items.size}소스"
        }
        notifyUi()
    }

    private fun acquireMulticast() {
        try {
            val wifi = context.applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
            multicastLock = wifi.createMulticastLock("ronin-ndi-ctrl").also {
                it.setReferenceCounted(false)
                it.acquire()
            }
        } catch (_: Exception) {
        }
    }

    private fun releaseMulticast() {
        try {
            multicastLock?.takeIf { it.isHeld }?.release()
        } catch (_: Exception) {
        }
        multicastLock = null
    }

    private fun startBonjour() {
        if (nsdDiscovery != null) return
        val listener = object : NsdManager.DiscoveryListener {
            override fun onStartDiscoveryFailed(serviceType: String?, errorCode: Int) {}
            override fun onStopDiscoveryFailed(serviceType: String?, errorCode: Int) {}
            override fun onDiscoveryStarted(serviceType: String?) {}
            override fun onDiscoveryStopped(serviceType: String?) {}
            override fun onServiceFound(serviceInfo: NsdServiceInfo?) {
                val n = serviceInfo?.serviceName?.trim().orEmpty()
                if (n.isEmpty() || isLoopback(n)) return
                synchronized(bonjourNames) { bonjourNames.add(n) }
            }
            override fun onServiceLost(serviceInfo: NsdServiceInfo?) {
                val n = serviceInfo?.serviceName?.trim().orEmpty()
                if (n.isEmpty()) return
                synchronized(bonjourNames) { bonjourNames.remove(n) }
            }
        }
        try {
            nsdManager.discoverServices("_ndi._tcp.", NsdManager.PROTOCOL_DNS_SD, listener)
            nsdDiscovery = listener
        } catch (_: Exception) {
        }
    }

    private fun stopBonjour() {
        nsdDiscovery?.let {
            try {
                nsdManager.stopServiceDiscovery(it)
            } catch (_: Exception) {
            }
        }
        nsdDiscovery = null
        synchronized(bonjourNames) { bonjourNames.clear() }
    }

    private fun notifyUi() {
        main.post { onChange() }
    }

    companion object {
        /**
         * NDI 전체 이름용. `LOCALHOST (RoninPhoneCam-…)` 는 아이폰 기본 호스트명이라
         * 목록에서 빼면 안 됨. 순수 loopback / 빈 이름만 제외.
         */
        fun isLoopback(name: String): Boolean {
            val h = name.trim().lowercase()
            if (h.isEmpty()) return true
            if (h == "localhost" || h == "127.0.0.1" || h == "::1") return true
            if (h.startsWith("localhost:") || h.startsWith("127.0.0.1:")) return true
            // "localhost (스트림)" · "LOCALHOST (RoninPhoneCam-…)" → 유지
            return false
        }

        fun shortName(raw: String): String {
            val t = raw.trim()
            if (t.isEmpty()) return "카메라"
            return SlotSession.displayCamName(t)
        }
    }
}
