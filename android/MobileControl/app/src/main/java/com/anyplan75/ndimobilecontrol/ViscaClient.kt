package com.anyplan75.ndimobilecontrol

import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import java.util.concurrent.Executors
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/** Visca over IP 간단 연속 팬/틸트/줌. soft/hard 추측 없음. */
object ViscaClient {
    private val exec = Executors.newSingleThreadExecutor { r ->
        Thread(r, "ndi.ctrl.visca").apply { isDaemon = true }
    }

    fun drive(host: String, port: Int, pan: Float, tilt: Float, zoom: Float) {
        val h = host.trim()
        if (h.isEmpty() || NdiSourceBrowser.isLoopback(h)) return
        exec.execute {
            try {
                DatagramSocket().use { sock ->
                    sock.soTimeout = 200
                    val addr = InetAddress.getByName(h)
                    if (abs(pan) < 0.02f && abs(tilt) < 0.02f) {
                        send(sock, addr, port, byteArrayOf(0x81.toByte(), 0x01, 0x06, 0x01, 0x03, 0x03, 0x03, 0x03, 0xFF.toByte()))
                    } else {
                        val ps = speedByte(pan)
                        val ts = speedByte(tilt)
                        val pd = if (pan >= 0) 0x02.toByte() else 0x01.toByte()
                        val td = if (tilt >= 0) 0x01.toByte() else 0x02.toByte()
                        send(sock, addr, port, byteArrayOf(0x81.toByte(), 0x01, 0x06, 0x01, ps, ts, pd, td, 0xFF.toByte()))
                    }
                    if (abs(zoom) >= 0.02f) {
                        val z = if (zoom > 0) 0x02.toByte() else 0x03.toByte()
                        send(sock, addr, port, byteArrayOf(0x81.toByte(), 0x01, 0x04, 0x07, z, 0xFF.toByte()))
                    } else {
                        send(sock, addr, port, byteArrayOf(0x81.toByte(), 0x01, 0x04, 0x07, 0x00, 0xFF.toByte()))
                    }
                }
            } catch (_: Exception) {
            }
        }
    }

    fun stop(host: String, port: Int) {
        drive(host, port, 0f, 0f, 0f)
    }

    fun home(host: String, port: Int) {
        val h = host.trim()
        if (h.isEmpty() || NdiSourceBrowser.isLoopback(h)) return
        exec.execute {
            try {
                DatagramSocket().use { sock ->
                    val addr = InetAddress.getByName(h)
                    // Absolute position home-ish (pan/tilt 0) — 자리 명령
                    send(
                        sock, addr, port,
                        byteArrayOf(
                            0x81.toByte(), 0x01, 0x06, 0x02,
                            0x10, 0x10,
                            0x00, 0x00, 0x00, 0x00,
                            0x00, 0x00, 0x00, 0x00,
                            0xFF.toByte(),
                        ),
                    )
                }
            } catch (_: Exception) {
            }
        }
    }

    private fun speedByte(v: Float): Byte {
        val a = min(1f, abs(v))
        return max(1, min(0x18, (a * 0x18).toInt())).toByte()
    }

    private fun send(sock: DatagramSocket, addr: InetAddress, port: Int, data: ByteArray) {
        sock.send(DatagramPacket(data, data.size, addr, port))
    }
}
