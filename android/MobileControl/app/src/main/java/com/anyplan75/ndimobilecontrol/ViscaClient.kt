package com.anyplan75.ndimobilecontrol

import java.io.InputStream
import java.io.OutputStream
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Socket
import java.util.concurrent.Executors
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/** Visca. 연속 이동은 기존 UDP, 홈은 TCP CAM_Home(이 PTZ 1259). */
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
                        sendUdp(sock, addr, port, byteArrayOf(0x81.toByte(), 0x01, 0x06, 0x01, 0x03, 0x03, 0x03, 0x03, 0xFF.toByte()))
                    } else {
                        val ps = speedByte(pan)
                        val ts = speedByte(tilt)
                        val pd = if (pan >= 0) 0x02.toByte() else 0x01.toByte()
                        val td = if (tilt >= 0) 0x01.toByte() else 0x02.toByte()
                        sendUdp(sock, addr, port, byteArrayOf(0x81.toByte(), 0x01, 0x06, 0x01, ps, ts, pd, td, 0xFF.toByte()))
                    }
                    if (abs(zoom) >= 0.02f) {
                        val z = if (zoom > 0) 0x02.toByte() else 0x03.toByte()
                        sendUdp(sock, addr, port, byteArrayOf(0x81.toByte(), 0x01, 0x04, 0x07, z, 0xFF.toByte()))
                    } else {
                        sendUdp(sock, addr, port, byteArrayOf(0x81.toByte(), 0x01, 0x04, 0x07, 0x00, 0xFF.toByte()))
                    }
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

    private fun speedByte(v: Float): Byte {
        val a = min(1f, abs(v))
        return max(1, min(0x18, (a * 0x18).toInt())).toByte()
    }

    private fun sendUdp(sock: DatagramSocket, addr: InetAddress, port: Int, data: ByteArray) {
        sock.send(DatagramPacket(data, data.size, addr, port))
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
