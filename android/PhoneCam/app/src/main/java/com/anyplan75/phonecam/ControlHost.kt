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
    /** Control → Vision 피사체 추적. */
    @Volatile var onSubjectTrack: ((Boolean) -> Unit)? = null
    /** Control → Vision 탭(정규화 0…1). */
    @Volatile var onSubjectTrackTap: ((Float, Float) -> Unit)? = null
    /** Control → 추적 속도 단(0 느림 · 1 보통 · 2 빠름). */
    @Volatile var onSubjectTrackSpeed: ((Int) -> Unit)? = null
    /** Control → Vision 구역(head/upperBody/fullBody). */
    @Volatile var onSubjectTrackRegion: ((String) -> Unit)? = null
    /** 수동 stick → 추적 양보. */
    @Volatile var onManualStick: ((Float, Float, Float) -> Unit)? = null
    /** 추적 stickArmed이면 TCP stick=0이 aim을 덮지 않음. */
    @Volatile var trackingStickArmed: (() -> Boolean)? = null
    /** TCP 클라 수 변경(마지막 0이면 Control 끊김 → 추적 정지). */
    @Volatile var onClientCount: ((Int) -> Unit)? = null
    @Volatile private var lastTrackStateMs = 0L
    @Volatile private var lastTrackStateSig = ""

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
    /** 직전 stick. 부분 키면 빠진 축을 0으로 덮지 않음 → 대각 유지. */
    @Volatile private var lastStickPan = 0f
    @Volatile private var lastStickTilt = 0f
    @Volatile private var lastStickRoll = 0f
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
        onClientCount?.invoke(0)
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
        onClientCount?.invoke(clientCount)
        log("컨트롤러 접속 #$id")
        hostExec.execute { client.loop() }
    }

    private fun drop(id: Int) {
        clients.remove(id)?.close()
        clientCount = clients.size
        onClientCount?.invoke(clientCount)
    }

    private fun startApplyTimer() {
        applyFuture?.cancel(false)
        applyFuture = applyExec.scheduleAtFixedRate({
            val snap = ctrlQueue.take() ?: return@scheduleAtFixedRate
            val hasStick = snap.keys.containsKey("pan") || snap.keys.containsKey("tilt") || snap.keys.containsKey("roll")
            if (hasStick) {
                val pan = snap.keys["pan"] ?: lastStickPan
                val tilt = snap.keys["tilt"] ?: lastStickTilt
                val roll = snap.keys["roll"] ?: lastStickRoll
                lastStickPan = pan
                lastStickTilt = tilt
                lastStickRoll = roll
                // 추적 중: TCP는 명확한 패드(|v|>0.08)만 양보. deadman·노이즈는 BLE aim 유지.
                val live = kotlin.math.abs(pan) > 0.02f ||
                    kotlin.math.abs(tilt) > 0.02f ||
                    kotlin.math.abs(roll) > 0.02f
                val armed = trackingStickArmed?.invoke() == true
                val padOverride = live && (
                    kotlin.math.abs(pan) > 0.08f ||
                        kotlin.math.abs(tilt) > 0.08f ||
                        kotlin.math.abs(roll) > 0.08f
                    )
                if (!armed || padOverride) {
                    onManualStick?.invoke(pan, tilt, roll)
                    ble?.noteTcpStick(pan, tilt, roll)
                    ble?.setStick(pan, tilt, roll)
                }
            }
            val zoom = snap.keys["zoom"]
            if (zoom != null) {
                ndi?.setDigitalZoom(zoom)
            }
        }, PhoneCamProto.STICK_FLUSH_INTERVAL_MS, PhoneCamProto.STICK_FLUSH_INTERVAL_MS, TimeUnit.MILLISECONDS)
    }

    private fun handle(msg: JSONObject, client: Client) {
        when (msg.optString("op")) {
            "hello" -> {
                // 앱이 GATT 점유한 뒤에만 기종·online. 시스템 BLE만 붙은 상태는 idle.
                val (gimbal, bleSt, gimbalKind) = bleSnapshot()
                val ndiName = ndi?.sourceName ?: "RoninPhoneCam-$deviceId"
                client.send(helloOkJson(gimbal, bleSt, ndiName, gimbalKind))
                // 자동 smartConnect 금지 — Camera 목록에서 선택·점유해야 Control에 뜸.
            }
            "ping" -> {
                val echo = msg.optLong("ts", 0L)
                val (gimbal, bleSt, gimbalKind) = bleSnapshot()
                val ndiName = ndi?.sourceName ?: "RoninPhoneCam-$deviceId"
                client.send(pongJson(echo, batteryPercent(), gimbal, bleSt, ndiName, gimbalKind))
            }
            "ctrl" -> {
                val keys = msg.optJSONObject("keys") ?: return
                val map = HashMap<String, Any?>()
                for (k in keys.keys()) map[k] = keys.get(k)
                ctrlQueue.merge(map, msg.optInt("seq", 0))
                // 줌은 stick 타이머와 분리 — 즉시 적용(축 수정에 묶이지 않음).
                if (keys.has("zoom")) {
                    val z = keys.optDouble("zoom", 1.0).toFloat()
                    android.os.Handler(android.os.Looper.getMainLooper()).post {
                        ndi?.setDigitalZoom(z)
                        log("줌 ×%.2f · TCP즉시".format(z))
                    }
                }
                if (keys.has("track")) {
                    val on = keys.optInt("track", 0) != 0
                    // Follow(1) 금지 — SubjectTrackingService가 FPV 유지·OFF 시 restoreDriveMode.
                    onSubjectTrack?.invoke(on)
                    log(if (on) "피사체추적 ON · Vision" else "피사체추적 끔")
                }
                if (keys.has("still")) {
                    // shutterSound 생략=구버전 Control → ON. 0이면 무음.
                    val playSound = !keys.has("shutterSound") || keys.optInt("shutterSound", 1) != 0
                    android.os.Handler(android.os.Looper.getMainLooper()).post {
                        ndi?.captureStillToGallery(playSound)
                        log(if (playSound) "스틸(폰 카메라 프레임) · BLE 촬영 아님" else "스틸 무음 · BLE 촬영 아님")
                    }
                }
                if (keys.has("ndiSend")) {
                    val on = keys.optInt("ndiSend", 0) != 0
                    android.os.Handler(android.os.Looper.getMainLooper()).post {
                        // 송출 항상 ON — OFF 무시.
                        ndi?.setNdiSending(true)
                        log(if (on) "Control → NDI 송출 ON" else "Control → 송출 OFF 무시 · 항상 ON")
                    }
                }
                if (keys.has("rec")) {
                    val on = keys.optInt("rec", 0) != 0
                    android.os.Handler(android.os.Looper.getMainLooper()).post {
                        val n = ndi
                        if (n == null) return@post
                        if (on && !n.recording) n.startLocalRecording()
                        if (!on && n.recording) n.stopLocalRecording()
                        log(if (on) "Control → REC(저장) ON" else "Control → REC STOP · 송출 유지")
                    }
                }
            }
            "recenter" -> ble?.recenter()
            "calibrate" -> {
                ble?.autoCalibrate()
                log("Control → Osmo 자동 캘리브레이션")
            }
            "rollAdjust" -> {
                val step = msg.optInt("step", 0)
                if (step != 0) ble?.adjustRoll(step)
            }
            "panic" -> {
                lastStickPan = 0f
                lastStickTilt = 0f
                lastStickRoll = 0f
                ble?.panicStop()
                log("패닉스톱 · 0×3 + recenter")
            }
            // 키가 빠지면 Follow(1)로 떨어지지 않게 FPV(2). Follow면 요(roll)가 잠김.
            "mode" -> ble?.setMode(msg.optInt("mode", 2))
            "subjectTrack" -> {
                val on = msg.optBoolean("on", msg.optInt("on", 0) != 0)
                // Follow(1) 금지 — SubjectTrackingService가 FPV 유지·OFF 시 restoreDriveMode.
                onSubjectTrack?.invoke(on)
                log(if (on) "Control → 피사체추적 ON" else "Control → 피사체추적 끔")
            }
            "subjectTrackTap" -> {
                val nx = msg.optDouble("nx", 0.5).toFloat()
                val ny = msg.optDouble("ny", 0.5).toFloat()
                onSubjectTrackTap?.invoke(nx, ny)
                log("Control → 추적탭 %.2f,%.2f".format(nx, ny))
            }
            "subjectTrackSpeed" ->
                onSubjectTrackSpeed?.invoke(msg.optInt("tier", SubjectTrackSpeed.NORMAL))
            "subjectTrackRegion" -> {
                val region = msg.optString("region", "upperBody")
                onSubjectTrackRegion?.invoke(region)
                log("Control → 추적구역 $region")
            }
            "bleEnsure" -> {
                val g = ble
                when {
                    g == null -> log("bleEnsure · BLE 없음")
                    g.isDriveReady ->
                        log("bleEnsure · 앱 점유 · ${g.linkedName.ifBlank { "Osmo" }}")
                    else -> {
                        // 목록에 connected 심기만. 자동 점유 없음(Camera에서 탭).
                        g.seedConnectedOsmoIntoSeen()
                        log("bleEnsure · Camera에서 Osmo 선택 필요")
                    }
                }
            }
            "blackout" -> {
                val on = msg.optBoolean("on", false)
                wake?.setBlackout(on)
                android.os.Handler(android.os.Looper.getMainLooper()).post {
                    log(if (on) "Control → 화면 절전" else "Control → 화면 절전 해제")
                }
            }
            "sendPortrait" -> {
                val on = msg.optBoolean("on", false)
                android.os.Handler(android.os.Looper.getMainLooper()).post {
                    ndi?.setSendPortrait(on)
                    ble?.setPhonePortrait(on)
                    log(if (on) "Control → 세로 송출" else "Control → 가로 송출")
                }
            }
            "wake" -> wake?.setWake(msg.optBoolean("on", true))
        }
    }

    /** 앱 GATT 점유 직후 Control이 다음 ping을 기다리지 않게 즉시 status push. */
    fun broadcastBleStatus() {
        val (gimbal, bleSt, gimbalKind) = bleSnapshot()
        val ndiName = ndi?.sourceName ?: "RoninPhoneCam-$deviceId"
        val line = statusJson(gimbal, bleSt, ndiName, gimbalKind)
        // 메인 스레드 소켓 쓰기는 NetworkOnMainThread로 조용히 실패 → 작업 스레드에서.
        if (!running) return
        try {
            hostExec.execute { clients.values.forEach { it.send(line) } }
        } catch (_: Exception) {
        }
    }

    /**
     * Vision 박스·단계 → Control 오버레이.
     * force=탭/ON/구역 · 아니면 ~12Hz 스로틀.
     */
    fun broadcastSubjectTrackState(
        on: Boolean,
        phase: String,
        locked: Boolean,
        left: Float?,
        top: Float?,
        right: Float?,
        bottom: Float?,
        region: String,
        force: Boolean = false,
    ) {
        if (!running) return
        val sig = "$on|$phase|$locked|${left ?: -1}|${top ?: -1}|${right ?: -1}|${bottom ?: -1}|$region"
        val now = System.currentTimeMillis()
        if (!force) {
            if (sig == lastTrackStateSig && now - lastTrackStateMs < 80L) return
            if (now - lastTrackStateMs < 80L) return
        }
        lastTrackStateMs = now
        lastTrackStateSig = sig
        val o = JSONObject()
            .put("v", PhoneCamProto.VERSION)
            .put("op", "subjectTrackState")
            .put("on", on)
            .put("phase", phase)
            .put("locked", locked)
            .put("region", region)
            .put("ts", now)
        if (left != null && top != null && right != null && bottom != null) {
            o.put("l", left.toDouble())
            o.put("t", top.toDouble())
            o.put("r", right.toDouble())
            o.put("b", bottom.toDouble())
        }
        val line = o.toString()
        try {
            hostExec.execute { clients.values.forEach { it.send(line) } }
        } catch (_: Exception) {
        }
    }

    /** Control 표시용 — 점유 시 기종명 우선(이름만 비어도 기종은 보임). */
    private fun bleSnapshot(): Triple<String, String, String> {
        val g = ble
        val ready = g?.isDriveReady == true
        if (!ready) return Triple("", "idle", "")
        val kindTitle = g?.linkedKind?.title?.takeIf { it.isNotBlank() && it != "?" }
        val name = g?.linkedName?.ifBlank { null }
        val gimbal = when {
            kindTitle != null && name != null && !name.equals(kindTitle, ignoreCase = true) ->
                "$kindTitle · $name"
            name != null -> name
            kindTitle != null -> kindTitle
            else -> "Osmo"
        }
        // Control 속도표용 고정 기종 코드(이름만으로는 OM6/OM7을 놓칠 수 있음).
        val kindCode = when (g?.linkedKind) {
            OsmoMobileKind.OM4, OsmoMobileKind.OM5, OsmoMobileKind.OM6, OsmoMobileKind.OM7 ->
                g.linkedKind.title
            else -> ""
        }
        return Triple(gimbal, g?.bleStatusText ?: "online", kindCode)
    }

    fun helloOkJson(gimbal: String, ble: String, ndiName: String, gimbalKind: String = ""): String {
        val ts = System.currentTimeMillis()
        val gk = if (gimbalKind.isNotBlank()) ""","gimbalKind":${JSONObject.quote(gimbalKind)}""" else ""
        return """{"v":${PhoneCamProto.VERSION},"op":"helloOk","deviceId":"$deviceId","name":"$displayName","ndiName":"$ndiName","gimbal":"$gimbal","ble":"$ble"$gk,"ts":$ts}"""
    }

    fun pongJson(
        echoTs: Long,
        batt: Int?,
        gimbal: String = "",
        ble: String = "",
        ndiName: String = "",
        gimbalKind: String = "",
    ): String {
        val ts = System.currentTimeMillis()
        val b = if (batt != null) ""","batt":$batt""" else ""
        // gimbal/ble는 점유 여부와 무관하게 항상 실어 Control이 idle↔online을 갱신.
        val g = ""","gimbal":${JSONObject.quote(gimbal)}"""
        val bl = ""","ble":${JSONObject.quote(ble)}"""
        val gk = if (gimbalKind.isNotBlank()) ""","gimbalKind":${JSONObject.quote(gimbalKind)}""" else ""
        val n = if (ndiName.isNotBlank()) ""","ndiName":${JSONObject.quote(ndiName)}""" else ""
        // Control 칸 상단 「절전」「가로/세로」 버튼 상태.
        val st = ""","blackout":${wake?.blackout == true},"sendPortrait":${ndi?.sendPortrait == true}"""
        // Osmo 자동 캘리브레이션 진행(04/30) — Control Osmo 시트에 「진행 중 n% / 완료」.
        val g2 = this.ble
        val cal = if (g2 != null && g2.calibState >= 0) ""","calibPct":${g2.calibPercent},"calibState":${g2.calibState}""" else ""
        return """{"v":${PhoneCamProto.VERSION},"op":"pong","ts":$echoTs,"serverTs":$ts$b$g$bl$gk$n$st$cal}"""
    }

    fun statusJson(gimbal: String, ble: String, ndiName: String, gimbalKind: String = ""): String {
        val ts = System.currentTimeMillis()
        val gk = if (gimbalKind.isNotBlank()) ""","gimbalKind":${JSONObject.quote(gimbalKind)}""" else ""
        return """{"v":${PhoneCamProto.VERSION},"op":"status","deviceId":"$deviceId","ndiName":${JSONObject.quote(ndiName)},"gimbal":${JSONObject.quote(gimbal)},"ble":${JSONObject.quote(ble)}$gk,"ts":$ts}"""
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

    /**
     * mDNS 이름은 NDI sourceName과 맞춤.
     * Control이 NDI 목록 힌트(`RoninPhoneCam-…`)로 TCP를 찾을 때
     * `NDI Mobile Camera-$id`만 광고하면 커스텀 이름에서 영원히 미스매치됨.
     */
    private fun registerNsd() {
        try {
            val nsd = context.getSystemService(Context.NSD_SERVICE) as NsdManager
            nsdManager = nsd
            val advertised = (ndi?.sourceName?.takeIf { it.isNotBlank() } ?: displayName).take(63)
            val info = NsdServiceInfo().apply {
                serviceName = advertised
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

    /** NDI 이름 바뀐 뒤 Control이 다시 찾을 수 있게 mDNS 재등록. */
    fun refreshNsd() {
        unregisterNsd()
        if (running) registerNsd()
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
