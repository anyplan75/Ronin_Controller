package com.anyplan75.ndimobilecontrol.onvif

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Handler
import android.os.Looper
import java.util.concurrent.Executors
import java.util.concurrent.Future
import java.util.concurrent.atomic.AtomicBoolean

/**
 * ONVIF JPEG 폴링 미리보기. iOS와 같이 스냅샷으로 보고 추적 Bitmap을 넘긴다.
 * RTSP URL은 해석만 보관(고급 표시·추후 재생기).
 */
class OnvifPreviewRunner(
    private val context: Context,
    private val onFrame: (Bitmap) -> Unit,
    private val onStatus: (String) -> Unit,
) {
    private val io = Executors.newSingleThreadExecutor { r ->
        Thread(r, "ptz.onvif.preview").apply { isDaemon = true }
    }
    private val main = Handler(Looper.getMainLooper())
    private val running = AtomicBoolean(false)
    private var job: Future<*>? = null

    @Volatile var activeHost: String = ""
        private set
    @Volatile var rtspUrl: String? = null
        private set
    @Volatile var snapshotUrl: String? = null
        private set

    fun isRunning(): Boolean = running.get()

    fun stop() {
        running.set(false)
        job?.cancel(true)
        job = null
        activeHost = ""
        rtspUrl = null
        snapshotUrl = null
    }

    fun start(host: String, user: String = "", password: String = "") {
        val clean = host.trim()
        if (clean.isEmpty()) return
        stop()
        activeHost = clean
        var u = user
        var pw = password
        if (u.isEmpty() && pw.isEmpty()) {
            val saved = OnvifStream.loadCredentials(context, clean)
            u = saved.first
            pw = saved.second
        } else {
            OnvifStream.saveCredentials(context, clean, u, pw)
        }
        running.set(true)
        onStatus("ONVIF 연결 중 · $clean")
        val userF = u
        val passF = pw
        job = io.submit {
            val media = OnvifStream.resolveMedia(context, clean, user = userF, password = passF)
            if (!running.get()) return@submit
            rtspUrl = media?.rtsp
            snapshotUrl = media?.snapshot
            val rtspNote = rtspUrl
            if (snapshotUrl.isNullOrBlank()) {
                main.post {
                    onStatus(
                        if (rtspNote != null) "스냅샷 없음 · RTSP 해석됨(로그인·ONVIF 확인)"
                        else "ONVIF 미디어 없음 · 로그인(고급) 확인",
                    )
                }
            } else {
                main.post { onStatus("ONVIF 미리보기 · $clean") }
            }
            while (running.get() && activeHost == clean) {
                val snap = snapshotUrl
                if (!snap.isNullOrBlank()) {
                    val bytes = OnvifStream.fetchSnapshot(snap, userF, passF)
                    if (bytes != null) {
                        val bmp = BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
                        if (bmp != null) {
                            main.post { onFrame(bmp) }
                        }
                    } else {
                        main.post { onStatus("스냅샷 실패 · 로그인(고급) 확인") }
                    }
                }
                try {
                    Thread.sleep(180L)
                } catch (_: InterruptedException) {
                    break
                }
            }
        }
    }
}
