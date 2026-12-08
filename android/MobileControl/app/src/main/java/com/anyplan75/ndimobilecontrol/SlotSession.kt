package com.anyplan75.ndimobilecontrol

import android.content.Context
import android.graphics.Bitmap
import android.os.Handler
import android.os.Looper
import java.util.concurrent.Executors
import java.util.concurrent.Future
import java.util.concurrent.atomic.AtomicBoolean

/**
 * 한 칸의 TCP + NDI 미리보기 세션.
 * 미리보기는 저대역·저프레임(구도용). LOCALHOST 문구는 표시하지 않음.
 */
class SlotSession(
    private val context: Context,
    val index: Int,
    private val onUi: () -> Unit,
) {
    private val main = Handler(Looper.getMainLooper())
    private val recvExec = Executors.newSingleThreadExecutor { r ->
        Thread(r, "ndi.ctrl.recv.$index").apply { isDaemon = true }
    }

    val client = ControlClient { msg ->
        val scrubbed = scrubText(msg)
        linkNote = scrubbed
        main.post { onUi() }
    }

    @Volatile var ndiName: String = ""
    @Volatile var ipDraft: String = ""
    @Volatile var linkNote: String = ""
    @Volatile var preview: Bitmap? = null
        private set
    @Volatile var selectedLabel: String = ""
        private set

    private var recvHandle: Long = 0
    private val recvRunning = AtomicBoolean(false)
    private var recvLoop: Future<*>? = null
    private var frameSkip = 0
    private var lastUiMs = 0L

    private val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    init {
        val savedIp = prefs.getString(ipKey(), "") ?: ""
        ipDraft = if (NdiSourceBrowser.isLoopback(savedIp)) "" else savedIp
        val savedName = prefs.getString(nameKey(), "") ?: ""
        ndiName = if (NdiSourceBrowser.isLoopback(savedName)) "" else savedName
        refreshLabel()
    }

    fun selectNdi(name: String) {
        if (NdiSourceBrowser.isLoopback(name)) return
        ndiName = name
        prefs.edit().putString(nameKey(), name).apply()
        refreshLabel()
        startReceiving(name)
        onUi()
    }

    fun clearSelection() {
        stopReceiving()
        ndiName = ""
        prefs.edit().remove(nameKey()).apply()
        selectedLabel = ""
        preview = null
        client.disconnect()
        linkNote = ""
        onUi()
    }

    fun connectFromDraft() {
        val host = scrubHost(ipDraft)
        if (host.isEmpty()) {
            linkNote = "IP 없음"
            onUi()
            return
        }
        ipDraft = host
        prefs.edit().putString(ipKey(), host).apply()
        client.connect(host)
    }

    fun startReceiving(nameHint: String) {
        stopReceiving()
        if (!NdiNative.loaded) {
            linkNote = "NDI 미로드"
            onUi()
            return
        }
        recvRunning.set(true)
        recvLoop = recvExec.submit {
            val handle = NdiNative.nativeRecvCreate("RoninControl-preview-$index", true)
            if (handle == 0L) {
                linkNote = "NDI recv 실패"
                main.post { onUi() }
                return@submit
            }
            recvHandle = handle
            val ok = NdiNative.nativeRecvConnect(handle, nameHint, 2500)
            if (!ok) {
                linkNote = scrubText("소스 대기 · $nameHint")
                main.post { onUi() }
            }
            while (recvRunning.get()) {
                val bmp = try {
                    NdiNative.nativeRecvCaptureBitmap(handle, 80)
                } catch (_: Exception) {
                    null
                }
                if (bmp == null) {
                    try {
                        Thread.sleep(40)
                    } catch (_: InterruptedException) {
                        break
                    }
                    continue
                }
                // 격프레임 + UI ~120ms (구도용 저프레임)
                frameSkip++
                if (frameSkip % 2 != 0) {
                    bmp.recycle()
                    continue
                }
                val now = System.currentTimeMillis()
                if (now - lastUiMs < 120) {
                    bmp.recycle()
                    continue
                }
                lastUiMs = now
                main.post {
                    preview?.recycle()
                    preview = bmp
                    onUi()
                }
            }
            if (handle != 0L) {
                NdiNative.nativeRecvDestroy(handle)
            }
            if (recvHandle == handle) recvHandle = 0
        }
    }

    fun stopReceiving() {
        recvRunning.set(false)
        recvLoop?.cancel(true)
        recvLoop = null
        val h = recvHandle
        recvHandle = 0
        if (h != 0L) {
            recvExec.execute {
                try {
                    NdiNative.nativeRecvDestroy(h)
                } catch (_: Exception) {
                }
            }
        }
        main.post {
            preview?.recycle()
            preview = null
        }
    }

    fun dispose() {
        stopReceiving()
        client.disconnect()
        recvExec.shutdownNow()
    }

    private fun refreshLabel() {
        selectedLabel = NdiSourceBrowser.shortName(ndiName)
    }

    private fun ipKey() = "[로닌컨트롤]_ndi_ctrl_slot${index}_host"
    private fun nameKey() = "[로닌컨트롤]_ndi_ctrl_slot${index}_ndi"

    companion object {
        const val PREFS = "ndi_mobile_control"

        fun scrubHost(raw: String): String {
            val t = raw.trim()
            if (t.isEmpty() || NdiSourceBrowser.isLoopback(t)) return ""
            return t
        }

        fun scrubText(raw: String): String {
            val lower = raw.lowercase()
            if (lower.contains("127.0.0.1") || lower.contains("localhost")) return ""
            return raw
        }
    }
}
