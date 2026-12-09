package com.anyplan75.phonecam

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import org.json.JSONObject
import java.io.BufferedReader
import java.io.BufferedWriter
import java.io.InputStreamReader
import java.io.OutputStreamWriter
import java.net.ServerSocket
import java.net.Socket
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

/**
 * TCP 9091 제어 서버 + mDNS `_ronin-phonecam._tcp`.
 * NDI·BLE Write와 소켓/스레드 공유 금지.
 */
class ControlHost(
    private val context: Context,
    private val deviceId: String,
    private val displayName: String,
) {
    var clientCount: Int = 0
        private set
    @Volatile var lastLog: String = "대기"
        private set
    @Volatile var onLog: ((String) -> Unit)? = null

    private var ble: BleGimbal? = null
    private var wake: WakeLockHelper? = null
    private var ndi: NdiBridge? = null

    private val hostExec = Executors.newCachedThreadPool { r ->
        Thread(r, PhoneCamProto.HOST_QUEUE).apply { isDaemon = true }
    }
    private val applyExec = Executors.newSingleThreadScheduledExecutor { r ->
        Thread(r, "${PhoneCamProto.HOST_QUEUE}.apply").apply { isDaemon = true }
    }
    private var applyFuture: ScheduledFuture<*>? = null
    private var serverSocket: ServerSocket? = null
    @Volatile private var running = false
    private val clients = ConcurrentHashMap<Int, Client>()
    private val clientSeq = AtomicInteger(0)
    private val ctrlQueue = LatestQueue()
    private var nsdManager: NsdManager? = null
    private var nsdRegistration: NsdManager.RegistrationListener? = null

    fun attach(ble: BleGimbal, wake: WakeLockHelper, ndi: NdiBridge) {
        this.ble = ble
        this.wake = wake
        this.ndi = ndi
    }

    fun start() {
        stop()
        running = true
        hostExec.execute {
            try {
                val ss = ServerSocket(PhoneCamProto.CONTROL_PORT)
                serverSocket = ss
                log("호스트 ${PhoneCamProto.CONTROL_PORT} 준비")
                registerNsd()
                startApplyTimer()
                while (running) {
                    try {
                        val sock = ss.accept()
                        accept(sock)
                    } catch (_: Exception) {
                        if (!running) break
                    }
                }
            } catch (e: Exception) {
                log("호스트 시작 실패 ${e.message}")
            }
        }
    }

    fun stop() {
        running = false
        applyFuture?.cancel(false)
        applyFuture = null
        unregisterNsd()
        clients.values.forEach { it.close() }
        clients.clear()
        clientCount = 0
        try {
            serverSocket?.close()
        } catch (_: Exception) {
        }
        serverSocket = null
        lastLog = "호스트 중지"
    }

    private fun accept(sock: Socket) {
        val id = clientSeq.incrementAndGet()
        val client = Client(id, sock)
        clients[id] = client
        clientCount = clients.size
        log("컨트롤러 접속 #$id")
        hostExec.execute { client.loop() }
    }

    private fun drop(id: Int) {
        clients.remove(id)?.close()
        clientCount = clients.size
    }

    private fun startApplyTimer() {
        applyFuture?.cancel(false)
        applyFuture = applyExec.scheduleAtFixedRate({
            val snap = ctrlQueue.take() ?: return@scheduleAtFixedRate
            val pan = snap.keys["pan"] ?: 0f
            val tilt = snap.keys["tilt"] ?: 0f
            val roll = snap.keys["roll"] ?: 0f
            ble?.setStick(pan, tilt, roll)
            val zoom = snap.keys["zoom"]
            if (zoom != null) {
                ndi?.setDigitalZoom(zoom)
            }
        }, 40, 40, TimeUnit.MILLISECONDS)
    }

    private fun handle(msg: JSONObject, client: Client) {
        when (msg.optString("op")) {
            "hello" -> {
                val gimbal = ble?.linkedKind?.title ?: "?"
                val bleSt = ble?.bleStatusText ?: "idle"
                val ndiName = ndi?.sourceName ?: "RoninPhoneCam-$deviceId"
                client.send(helloOkJson(gimbal, bleSt, ndiName))
                // 이미 준비·연결 중이면 재스캔 금지(홈/패드 끊김 방지).
                val g = ble
                if (g != null && !g.isDriveReady &&
                    g.phase != BleGimbal.Phase.CONNECTING &&
                    g.phase != BleGimbal.Phase.SCANNING
                ) {
                    g.startSmartConnect()
                    log("hello · Osmo smartConnect")
                }
            }
            "ping" -> {
                val echo = msg.optLong("ts", 0L)
                val gimbal = ble?.linkedName?.ifBlank { null }
                    ?: ble?.linkedKind?.title
                    ?: ""
                val bleSt = ble?.bleStatusText ?: "idle"
                client.send(pongJson(echo, batteryPercent(), gimbal, bleSt))
            }
            "ctrl" -> {
                val keys = msg.optJSONObject("keys") ?: return
                val map = HashMap<String, Any?>()
                for (k in keys.keys()) map[k] = keys.get(k)
                ctrlQueue.merge(map, msg.optInt("seq", 0))
                if (keys.optInt("track", 0) != 0) {
                    ble?.setMode(1)
                    log("피사체추적 · Follow")
                }
            }
            "recenter" -> ble?.recenter()
            "panic" -> {
                ble?.panicStop()
                log("패닉스톱 · 0×3 + recenter")
            }
            "mode" -> ble?.setMode(msg.optInt("mode", 1))
            "bleEnsure" -> {
                val g = ble
                when {
                    g == null -> log("bleEnsure · BLE 없음")
                    g.isDriveReady ->
                        log("bleEnsure · 이미 연결 · ${g.linkedName.ifBlank { "Osmo" }}")
                    g.phase == BleGimbal.Phase.CONNECTING ||
                        g.phase == BleGimbal.Phase.SCANNING ->
                        log("bleEnsure · 진행 중 · 유지")
                    else -> {
                        log("bleEnsure · smartConnect")
                        g.startSmartConnect()
                    }
                }
            }
            "blackout" -> wake?.setBlackout(msg.optBoolean("on", false))
            "wake" -> wake?.setWake(msg.optBoolean("on", true))
        }
    }

    fun helloOkJson(gimbal: String, ble: String, ndiName: String): String {
        val ts = System.currentTimeMillis()
        return """{"v":${PhoneCamProto.VERSION},"op":"helloOk","deviceId":"$deviceId","name":"$displayName","ndiName":"$ndiName","gimbal":"$gimbal","ble":"$ble","ts":$ts}"""
    }

    fun pongJson(echoTs: Long, batt: Int?, gimbal: String = "", ble: String = ""): String {
        val ts = System.currentTimeMillis()
        val b = if (batt != null) ""","batt":$batt""" else ""
        val g = if (gimbal.isNotEmpty()) ""","gimbal":${JSONObject.quote(gimbal)}""" else ""
        val bl = if (ble.isNotEmpty()) ""","ble":${JSONObject.quote(ble)}""" else ""
        return """{"v":${PhoneCamProto.VERSION},"op":"pong","ts":$echoTs,"serverTs":$ts$b$g$bl}"""
    }

    private fun batteryPercent(): Int? {
        return try {
            val bm = context.getSystemService(Context.BATTERY_SERVICE) as android.os.BatteryManager
            val pct = bm.getIntProperty(android.os.BatteryManager.BATTERY_PROPERTY_CAPACITY)
            if (pct in 0..100) pct else null
        } catch (_: Exception) {
            null
        }
    }

    private fun registerNsd() {
        try {
            val nsd = context.getSystemService(Context.NSD_SERVICE) as NsdManager
            nsdManager = nsd
            val info = NsdServiceInfo().apply {
                serviceName = displayName
                serviceType = PhoneCamProto.BONJOUR_TYPE
                port = PhoneCamProto.CONTROL_PORT
            }
            val listener = object : NsdManager.RegistrationListener {
                override fun onServiceRegistered(serviceInfo: NsdServiceInfo) {
                    log("mDNS 등록 ${serviceInfo.serviceName}")
                }
                override fun onRegistrationFailed(serviceInfo: NsdServiceInfo, errorCode: Int) {
                    log("mDNS 등록 실패 $errorCode")
                }
                override fun onServiceUnregistered(serviceInfo: NsdServiceInfo) {}
                override fun onUnregistrationFailed(serviceInfo: NsdServiceInfo, errorCode: Int) {}
            }
            nsdRegistration = listener
            nsd.registerService(info, NsdManager.PROTOCOL_DNS_SD, listener)
        } catch (e: Exception) {
            log("mDNS 예외 ${e.message}")
        }
    }

    private fun unregisterNsd() {
        try {
            val listener = nsdRegistration
            if (listener != null) nsdManager?.unregisterService(listener)
        } catch (_: Exception) {
        }
        nsdRegistration = null
    }

    private fun log(msg: String) {
        lastLog = msg
        onLog?.invoke(msg)
    }

    private inner class Client(val id: Int, private val sock: Socket) {
        private var writer: BufferedWriter? = null

        fun loop() {
            try {
                sock.soTimeout = 0
                writer = BufferedWriter(OutputStreamWriter(sock.getOutputStream(), Charsets.UTF_8))
                val reader = BufferedReader(InputStreamReader(sock.getInputStream(), Charsets.UTF_8))
                while (running && !sock.isClosed) {
                    val line = reader.readLine() ?: break
                    val trimmed = line.trim()
                    if (trimmed.isEmpty()) continue
                    try {
                        handle(JSONObject(trimmed), this)
                    } catch (_: Exception) {
                    }
                }
            } catch (_: Exception) {
            } finally {
                drop(id)
            }
        }

        @Synchronized
        fun send(line: String) {
            try {
                val w = writer ?: return
                w.write(if (line.endsWith("\n")) line else "$line\n")
                w.flush()
            } catch (_: Exception) {
            }
        }

        fun close() {
            try {
                sock.close()
            } catch (_: Exception) {
            }
        }
    }
}
