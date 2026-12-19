package com.anyplan75.ndimobilecontrol

import java.io.InputStream
import java.io.OutputStream
import java.net.InetSocketAddress
import java.net.Socket
import java.util.concurrent.Executors
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/** Visca TCP 1259(이 PTZ). 팬·틸트·줌·홈 모두 TCP — iOS Visca와 동일. */
object ViscaClient {
    private val exec = Executors.newSingleThreadExecutor { r ->
        Thread(r, "ndi.ctrl.visca").apply { isDaemon = true }
    }

    fun drive(host: String, port: Int, pan: Float, tilt: Float, zoom: Float) {
        val h = host.trim()
        if (h.isEmpty() || NdiSourceBrowser.isLoopback(h)) return
        exec.execute {
            try {
                if (abs(pan) >= 0.02f || abs(tilt) >= 0.02f) {
                    val ps = speedByte(pan)
                    val ts = speedByte(tilt)
                    val pd = if (pan >= 0) 0x02.toByte() else 0x01.toByte()
                    val td = if (tilt >= 0) 0x01.toByte() else 0x02.toByte()
                    sendTcp(
                        h, port,
                        byteArrayOf(0x81.toByte(), 0x01, 0x06, 0x01, ps, ts, pd, td, 0xFF.toByte()),
                    )
                } else if (abs(zoom) < 0.02f) {
                    // 정지: 팬·틸트 정지 + 줌 정지
                    sendTcp(
                        h, port,
                        byteArrayOf(
                            0x81.toByte(), 0x01, 0x06, 0x01, 0x01, 0x01, 0x03, 0x03, 0xFF.toByte(),
                        ),
                    )
                }
                if (abs(zoom) >= 0.02f) {
                    val z = if (zoom > 0) 0x02.toByte() else 0x03.toByte()
                    sendTcp(
                        h, port,
                        byteArrayOf(0x81.toByte(), 0x01, 0x04, 0x07, z, 0xFF.toByte()),
                    )
                } else {
                    sendTcp(
                        h, port,
                        byteArrayOf(0x81.toByte(), 0x01, 0x04, 0x07, 0x00, 0xFF.toByte()),
                    )
                }
            } catch (_: Exception) {
            }
        }
    }

    fun stop(host: String, port: Int) {
        drive(host, port, 0f, 0f, 0f)
    }

    /** 기기 본체 Home(CAM_Home 81 01 06 04 FF). 절대각 0·memory 프리셋 아님. TCP 1259. */
    fun home(host: String, port: Int) {
        val h = host.trim()
        if (h.isEmpty() || NdiSourceBrowser.isLoopback(h)) return
        exec.execute {
            try {
                sendTcp(h, port, byteArrayOf(0x81.toByte(), 0x01, 0x06, 0x04, 0xFF.toByte()))
            } catch (_: Exception) {
            }
        }
    }

    /**
     * Visca Direct Zoom 절대값. zoomNorm 0…1 → 0…0x4000.
     * 연속 Tele/Wide(04 07)가 아님 — 슬라이더 위치에 고정.
     */
    fun zoomAbsolute(host: String, port: Int, zoomNorm: Float) {
        val h = host.trim()
        if (h.isEmpty() || NdiSourceBrowser.isLoopback(h)) return
        val steps = (zoomNorm.coerceIn(0f, 1f) * 0x4000).toInt()
        val bits = steps and 0xFFFF
        val data = byteArrayOf(
            0x81.toByte(), 0x01, 0x04, 0x47,
            ((bits shr 12) and 0x0F).toByte(),
            ((bits shr 8) and 0x0F).toByte(),
            ((bits shr 4) and 0x0F).toByte(),
            (bits and 0x0F).toByte(),
            0xFF.toByte(),
        )
        exec.execute {
            try {
                sendTcp(h, port, data)
            } catch (_: Exception) {
            }
        }
    }

    private fun speedByte(v: Float): Byte {
        val a = min(1f, abs(v))
        return max(1, min(0x18, (a * 0x18).toInt())).toByte()
    }

    private fun sendTcp(host: String, port: Int, data: ByteArray): Boolean {
        Socket().use { sock ->
            sock.soTimeout = 1000
            sock.connect(InetSocketAddress(host, port), 1000)
            val out: OutputStream = sock.getOutputStream()
            out.write(data)
            out.flush()
            val input: InputStream = sock.getInputStream()
            val buf = ByteArray(64)
            val n = input.read(buf)
            if (n < 3) return false
            return (buf[0].toInt() and 0xFF) == 0x90 &&
                ((buf[1].toInt() and 0xFF) == 0x41 ||
                    (buf[1].toInt() and 0xFF) == 0x50 ||
                    (buf[1].toInt() and 0xFF) == 0x51)
        }
    }
}
