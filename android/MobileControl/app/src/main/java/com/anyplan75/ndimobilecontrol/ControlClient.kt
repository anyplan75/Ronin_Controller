package com.anyplan75.ndimobilecontrol

import org.json.JSONObject
import java.io.BufferedReader
import java.io.BufferedWriter
import java.io.InputStreamReader
import java.io.OutputStreamWriter
import java.net.InetSocketAddress
import java.net.Socket
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

/**
 * NDI Mobile Camera TCP 9091 클라이언트.
 * 프로토콜: op=ctrl + keys{pan,tilt,roll} · op=recenter. NDI·BLE와 소켓 공유 금지.
 */
class ControlClient(
    private val onStatus: (String) -> Unit,
) {
    companion object {
        const val PORT = 9091
        const val VERSION = 1
    }

    private val exec = Executors.newSingleThreadExecutor { r ->
        Thread(r, "ndi.mobile.control").apply { isDaemon = true }
    }
    private val running = AtomicBoolean(false)
    private val seq = AtomicInteger(0)
    @Volatile private var socket: Socket? = null
    @Volatile private var writer: BufferedWriter? = null
    @Volatile private var latestPan = 0f
    @Volatile private var latestTilt = 0f
    @Volatile private var latestRoll = 0f
    @Volatile private var stickDirty = false
    @Volatile private var stickPump: ScheduledExecutorService? = null

    fun connect(host: String) {
        disconnect()
        running.set(true)
        onStatus("연결 중 $host:$PORT")
        exec.execute {
            try {
                val sock = Socket()
                sock.connect(InetSocketAddress(host, PORT), 4000)
                sock.tcpNoDelay = true
                socket = sock
                writer = BufferedWriter(OutputStreamWriter(sock.getOutputStream(), Charsets.UTF_8))
                val reader = BufferedReader(InputStreamReader(sock.getInputStream(), Charsets.UTF_8))
                sendRaw(
                    JSONObject()
                        .put("op", "hello")
                        .put("v", VERSION)
                        .put("role", "controller")
                        .put("ts", System.currentTimeMillis()),
                )
                onStatus("온라인 $host:$PORT")
                val pump = Executors.newSingleThreadScheduledExecutor { r ->
                    Thread(r, "ndi.mobile.stick").apply { isDaemon = true }
                }
                stickPump = pump
                pump.scheduleAtFixedRate({
                    if (!running.get()) return@scheduleAtFixedRate
                    if (stickDirty) {
                        stickDirty = false
                        sendStick(latestPan, latestTilt, latestRoll)
                    }
                }, 0, 40, TimeUnit.MILLISECONDS)
                while (running.get()) {
                    reader.readLine() ?: break
                }
                pump.shutdownNow()
            } catch (e: Exception) {
                onStatus("실패 ${e.message}")
            } finally {
                closeQuiet()
                if (running.get()) onStatus("오프라인")
            }
        }
    }

    fun disconnect() {
        running.set(false)
        stickPump?.shutdownNow()
        stickPump = null
        closeQuiet()
        onStatus("오프라인")
    }

    fun setStick(pan: Float, tilt: Float, roll: Float = 0f) {
        latestPan = pan
        latestTilt = tilt
        latestRoll = roll
        stickDirty = true
    }

    fun deadman() {
        latestPan = 0f
        latestTilt = 0f
        latestRoll = 0f
        stickDirty = true
        sendStick(0f, 0f, 0f)
    }

    fun recenter() {
        exec.execute {
            sendRaw(
                JSONObject()
                    .put("op", "recenter")
                    .put("v", VERSION)
                    .put("ts", System.currentTimeMillis()),
            )
        }
    }

    /** 모드 0=Lock · 1=Follow · 2=FPV. Camera 호스트가 Osmo에 중계. */
    fun sendMode(mode: Int) {
        exec.execute {
            sendRaw(
                JSONObject()
                    .put("op", "mode")
                    .put("v", VERSION)
                    .put("mode", mode.coerceIn(0, 2))
                    .put("ts", System.currentTimeMillis()),
            )
        }
    }

    /** 추가 키(track·still 등). */
    fun setControl(extra: JSONObject) {
        exec.execute {
            sendRaw(
                JSONObject()
                    .put("op", "ctrl")
                    .put("v", VERSION)
                    .put("keys", extra)
                    .put("seq", seq.incrementAndGet())
                    .put("ts", System.currentTimeMillis()),
            )
        }
    }

    val isOnline: Boolean
        get() = socket?.isConnected == true && running.get()

    private fun sendStick(pan: Float, tilt: Float, roll: Float) {
        val keys = JSONObject()
            .put("pan", pan.toDouble())
            .put("tilt", tilt.toDouble())
            .put("roll", roll.toDouble())
        sendRaw(
            JSONObject()
                .put("op", "ctrl")
                .put("v", VERSION)
                .put("keys", keys)
                .put("seq", seq.incrementAndGet())
                .put("ts", System.currentTimeMillis()),
        )
    }

    @Synchronized
    private fun sendRaw(obj: JSONObject) {
        try {
            val w = writer ?: return
            w.write(obj.toString())
            w.write("\n")
            w.flush()
        } catch (_: Exception) {
        }
    }

    private fun closeQuiet() {
        try {
            writer?.close()
        } catch (_: Exception) {
        }
        writer = null
        try {
            socket?.close()
        } catch (_: Exception) {
        }
        socket = null
    }
}
