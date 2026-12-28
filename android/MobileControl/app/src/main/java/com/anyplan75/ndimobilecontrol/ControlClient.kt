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
    private val onHello: ((gimbal: String, ble: String, ndi: String) -> Unit)? = null,
) {
    /** Camera `subjectTrackState` 박스 미러. */
    @Volatile var onSubjectTrackState: ((JSONObject) -> Unit)? = null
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
    /** 추적이 따라가는 속도(0 느림 · 1 보통 · 2 빠름). 연결 직후와 바뀔 때 stick 스레드가 보낸다. */
    @Volatile var trackSpeedTier = OsmoStickSpeed.START_TIER
    @Volatile private var stickPump: ScheduledExecutorService? = null
    @Volatile var online: Boolean = false
        private set
    @Volatile var remoteBle: String = ""
        private set
    @Volatile var remoteGimbal: String = ""
    /** Camera가 보낸 고정 기종 코드(OM4/OM6/OM7). 속도 3단 표 선택용. */
    @Volatile var remoteGimbalKind: OsmoMobileKind? = null
        private set
    @Volatile var remoteNdi: String = ""
        private set
    /** Camera pong의 화면절전 상태. 모르면 null. */
    @Volatile var remoteBlackout: Boolean? = null
    /** Camera pong의 세로 송출 상태. 모르면 null. */
    @Volatile var remoteSendPortrait: Boolean? = null
    /** Camera pong의 Osmo 자동 캘리브레이션 진행(04/30). 상태 -1 = 없음. */
    @Volatile var remoteCalibPct: Int = -1
    @Volatile var remoteCalibState: Int = -1
    /** 마지막 pong 수신 시각(ms) — 재연결 자동복구 판단용. */
    @Volatile var lastPongMs: Long = 0L
        private set

    val remoteBleOnline: Boolean
        get() {
            val s = remoteBle.lowercase().trim()
            if (s == "online" || s == "loopback" || s == "writing" || s == "ready") return true
            if (s.contains("ready")) return true
            // Camera가 한국어 상태를 실어도 점유로 인정.
            if (s.contains("연결") && !s.contains("중") && !s.contains("끊")) return true
            // gimbal 이름만으로 online 추정 금지 — 다른 칸 잔여 기종이 페어로 보이던 원인.
            return false
        }

    fun connect(host: String, port: Int = PORT) {
        disconnect()
        running.set(true)
        online = false
        onStatus("연결 중 $host:$port")
        exec.execute {
            try {
                val sock = Socket()
                sock.connect(InetSocketAddress(host, port), 4000)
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
                online = true
                onStatus("온라인 $host:$port")
                // Camera Osmo가 이미 붙어 있으면 즉시 사용 · 없으면 smartConnect.
                sendRaw(
                    JSONObject()
                        .put("op", "bleEnsure")
                        .put("v", VERSION)
                        .put("ts", System.currentTimeMillis()),
                )
                val pump = Executors.newSingleThreadScheduledExecutor { r ->
                    Thread(r, "ndi.mobile.stick").apply { isDaemon = true }
                }
                stickPump = pump
                var sentTrackSpeed = -1
                pump.scheduleAtFixedRate({
                    if (!running.get()) return@scheduleAtFixedRate
                    val tier = trackSpeedTier
                    if (tier != sentTrackSpeed) {
                        sentTrackSpeed = tier
                        sendRaw(
                            JSONObject()
                                .put("op", "subjectTrackSpeed")
                                .put("v", VERSION)
                                .put("tier", tier)
                                .put("ts", System.currentTimeMillis()),
                        )
                    }
                    // 논제로면 매 틱 재송신(터치 MOVE 없어도 Camera BLE가 최신 유지).
                    // iOS flush+BLE 루프와 맞춤 — Wide에서 dirty-only면 갱신 공백이 김.
                    val active = kotlin.math.abs(latestPan) > 0.001f ||
                        kotlin.math.abs(latestTilt) > 0.001f ||
                        kotlin.math.abs(latestRoll) > 0.001f
                    if (stickDirty || active) {
                        stickDirty = false
                        sendStick(latestPan, latestTilt, latestRoll)
                    }
                }, 0, ControlProto.STICK_FLUSH_INTERVAL_MS, TimeUnit.MILLISECONDS)
                // Heartbeat 1s — Camera pong에 Osmo BLE 상태 실림.
                pump.scheduleAtFixedRate({
                    if (!running.get()) return@scheduleAtFixedRate
                    sendRaw(
                        JSONObject()
                            .put("op", "ping")
                            .put("v", VERSION)
                            .put("ts", System.currentTimeMillis()),
                    )
                }, 500, 1000, TimeUnit.MILLISECONDS)
                while (running.get()) {
                    val line = reader.readLine() ?: break
                    handleLine(line)
                }
                pump.shutdownNow()
            } catch (e: Exception) {
                onStatus("실패 ${e.message}")
            } finally {
                online = false
                closeQuiet()
                if (running.get()) onStatus("오프라인")
            }
        }
    }

    private fun handleLine(line: String) {
        try {
            val obj = JSONObject(line.trim())
            when (obj.optString("op")) {
                "helloOk", "pong", "status" -> {
                    val g = obj.optString("gimbal")
                    val b = obj.optString("ble")
                    val n = obj.optString("ndiName").ifBlank { obj.optString("ndi") }
                    // ble/gimbal은 빈 문자열도 반영(idle로 내릴 때 · 점유 직후 online).
                    if (obj.has("gimbal")) remoteGimbal = g
                    if (obj.has("ble")) remoteBle = b
                    if (obj.has("gimbalKind")) {
                        val code = obj.optString("gimbalKind").trim().uppercase()
                        remoteGimbalKind = when (code) {
                            "OM4" -> OsmoMobileKind.OM4
                            "OM5" -> OsmoMobileKind.OM5
                            "OM6" -> OsmoMobileKind.OM6
                            "OM7" -> OsmoMobileKind.OM7
                            else -> null
                        }
                    } else if (obj.has("gimbal") && g.isBlank()) {
                        remoteGimbalKind = null
                    }
                    if (n.isNotEmpty()) remoteNdi = n
                    if (obj.has("blackout")) remoteBlackout = obj.optBoolean("blackout")
                    if (obj.has("sendPortrait")) remoteSendPortrait = obj.optBoolean("sendPortrait")
                    if (obj.optString("op") == "pong") {
                        remoteCalibState = if (obj.has("calibState")) obj.optInt("calibState", -1) else -1
                        remoteCalibPct = obj.optInt("calibPct", -1)
                    }
                    lastPongMs = System.currentTimeMillis()
                    if (obj.has("gimbal") || obj.has("ble") || n.isNotEmpty()) {
                        onHello?.invoke(remoteGimbal, remoteBle, remoteNdi)
                    }
                }
                "subjectTrackState" -> {
                    onSubjectTrackState?.invoke(obj)
                }
            }
        } catch (_: Exception) {
        }
    }

    /**
     * TCP 끊기.
     * @param haltDrive true면 소켓 닫기 직전에 추적 OFF·스틱 0·패닉을 보냄(카메라 해제).
     */
    fun disconnect(haltDrive: Boolean = false) {
        running.set(false)
        online = false
        // 칸 Osmo 잔여 표시 제거(끊긴 뒤 remoteBle/gimbal 유지 금지).
        remoteBle = ""
        remoteGimbal = ""
        remoteGimbalKind = null
        remoteNdi = ""
        remoteBlackout = null
        remoteSendPortrait = null
        stickPump?.shutdownNow()
        stickPump = null
        latestPan = 0f
        latestTilt = 0f
        latestRoll = 0f
        stickDirty = false
        if (haltDrive) {
            // writer가 살아있는 동안 같은 exec에서 전송 후 닫음.
            exec.execute {
                try {
                    sendRaw(
                        JSONObject()
                            .put("op", "subjectTrack")
                            .put("v", VERSION)
                            .put("on", false)
                            .put("ts", System.currentTimeMillis()),
                    )
                    sendStick(0f, 0f, 0f)
                    sendRaw(
                        JSONObject()
                            .put("op", "panic")
                            .put("v", VERSION)
                            .put("ts", System.currentTimeMillis()),
                    )
                } catch (_: Exception) {
                }
                closeQuiet()
                onStatus("오프라인")
            }
        } else {
            closeQuiet()
            onStatus("오프라인")
        }
    }

    fun setStick(pan: Float, tilt: Float, roll: Float = 0f) {
        latestPan = pan
        latestTilt = tilt
        latestRoll = roll
        stickDirty = true
    }

    /** 폰 카메라 디지털 줌(1…6). Camera ctrl zoom 키. */
    fun setZoom(factor: Float) {
        val z = factor.coerceIn(1f, 6f)
        exec.execute {
            val keys = JSONObject().put("zoom", z.toDouble())
            sendRaw(
                JSONObject()
                    .put("op", "ctrl")
                    .put("v", VERSION)
                    .put("keys", keys)
                    .put("seq", seq.incrementAndGet())
                    .put("ts", System.currentTimeMillis()),
            )
        }
    }

    /** Camera 스틸·NDI 송출 등 ctrl keys. */
    fun sendCtrlKeys(keys: JSONObject) {
        exec.execute {
            sendRaw(
                JSONObject()
                    .put("op", "ctrl")
                    .put("v", VERSION)
                    .put("keys", keys)
                    .put("seq", seq.incrementAndGet())
                    .put("ts", System.currentTimeMillis()),
            )
        }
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

    fun calibrate() {
        exec.execute {
            sendRaw(
                JSONObject()
                    .put("op", "calibrate")
                    .put("v", VERSION)
                    .put("ts", System.currentTimeMillis()),
            )
        }
    }

    /** 수평(롤) 미세 조정 한 칸. step: -1 왼쪽 · +1 오른쪽. */
    fun rollAdjust(step: Int) {
        exec.execute {
            sendRaw(
                JSONObject()
                    .put("op", "rollAdjust")
                    .put("step", step.coerceIn(-1, 1))
                    .put("v", VERSION)
                    .put("ts", System.currentTimeMillis()),
            )
        }
    }

    fun panic() {
        deadman()
        exec.execute {
            sendRaw(
                JSONObject()
                    .put("op", "panic")
                    .put("v", VERSION)
                    .put("ts", System.currentTimeMillis()),
            )
        }
    }

    fun setSubjectTrack(on: Boolean) {
        exec.execute {
            sendRaw(
                JSONObject()
                    .put("op", "subjectTrack")
                    .put("v", VERSION)
                    .put("on", on)
                    .put("ts", System.currentTimeMillis()),
            )
        }
    }

    fun sendSubjectTrackTap(nx: Float, ny: Float) {
        exec.execute {
            sendRaw(
                JSONObject()
                    .put("op", "subjectTrackTap")
                    .put("v", VERSION)
                    .put("nx", nx.toDouble())
                    .put("ny", ny.toDouble())
                    .put("ts", System.currentTimeMillis()),
            )
        }
    }

    fun sendSubjectTrackRegion(region: String) {
        exec.execute {
            sendRaw(
                JSONObject()
                    .put("op", "subjectTrackRegion")
                    .put("v", VERSION)
                    .put("region", region)
                    .put("ts", System.currentTimeMillis()),
            )
        }
    }

    fun setMode(mode: Int) {
        exec.execute {
            sendRaw(
                JSONObject()
                    .put("op", "mode")
                    .put("v", VERSION)
                    .put("mode", mode)
                    .put("ts", System.currentTimeMillis()),
            )
        }
    }

    /** Camera 화면절전 켜기/끄기. */
    fun sendBlackout(on: Boolean) {
        remoteBlackout = on
        sendOnOff("blackout", on)
    }

    /** Camera 송출 세로(true)/가로(false). Camera가 Osmo 방향도 같이 바꿈. */
    fun sendSendPortrait(on: Boolean) {
        remoteSendPortrait = on
        sendOnOff("sendPortrait", on)
    }

    private fun sendOnOff(op: String, on: Boolean) {
        exec.execute {
            sendRaw(
                JSONObject()
                    .put("op", op)
                    .put("v", VERSION)
                    .put("on", on)
                    .put("ts", System.currentTimeMillis()),
            )
        }
    }

    /** Camera에 Osmo가 이미 있으면 그 세션 유지 · 없으면 smartConnect 유도. */
    fun requestBleEnsure() {
        exec.execute {
            sendRaw(
                JSONObject()
                    .put("op", "bleEnsure")
                    .put("v", VERSION)
                    .put("ts", System.currentTimeMillis()),
            )
        }
    }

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
