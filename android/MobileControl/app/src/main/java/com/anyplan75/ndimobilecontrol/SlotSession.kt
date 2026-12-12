package com.anyplan75.ndimobilecontrol

import android.content.Context
import android.graphics.Bitmap
import android.os.Handler
import android.os.Looper
import android.widget.Toast
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.Executors
import java.util.concurrent.Future
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.abs

/**
 * 한 칸: NDI 미리보기 + 조종 백엔드(Osmo·TCP·Visca) + 앱 로컬 프리셋.
 * LOCALHOST 표시 금지. TCP는 고급 경로만.
 */
class SlotSession(
    private val context: Context,
    val index: Int,
    private val onUi: () -> Unit,
) {
    enum class DriveKind(val raw: String, val shortTitle: String) {
        PREVIEW("미리보기만", "미리보기"),
        OSMO("Osmo BLE", "Osmo"),
        TCP("Camera TCP", "TCP"),
        PTZ("Visca PTZ", "PTZ"),
        ;

        companion object {
            fun fromRaw(raw: String?): DriveKind =
                entries.firstOrNull { it.raw == raw } ?: PREVIEW
        }
    }

    /**
     * path = 홈(제자리)부터 보낸 스틱 기록. 호출 = 홈 → 같은 기록 재생(짐벌이 각도를 알려 주지 않아 기록 재생 방식).
     * zoom = 폰 카메라 줌(Osmo·Camera 경유만). fromHome=false면 홈 없이 움직인 기록이라 어긋날 수 있음.
     */
    data class PosePreset(
        val id: String,
        var title: String,
        var note: String,
        var path: List<PoseSeg> = emptyList(),
        var zoom: Float? = null,
        var fromHome: Boolean = false,
    )

    /** 스틱 한 구간: 값(속도단 반영)을 d초 동안 보냄. */
    data class PoseSeg(val p: Float, val t: Float, val r: Float, val z: Float, val d: Double)

    private val main = Handler(Looper.getMainLooper())
    private val recvExec = Executors.newSingleThreadExecutor { r ->
        Thread(r, "ndi.ctrl.recv.$index").apply { isDaemon = true }
    }
    private val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private var clientHolder: ControlClient? = null
    val client = ControlClient(
        onStatus = { msg ->
            linkNote = scrubText(msg)
            main.post { onUi() }
        },
        onHello = { gimbal, bleSt, ndi ->
            val slotHint = ndiName.trim()
            // 칸 NDI와 hello NDI가 다르면 즉시 끊음(아이폰 칸↔갤럭시 Osmo 교차 금지).
            if (slotHint.isNotEmpty() && !ndi.isNullOrBlank() &&
                !PhoneCamBinder.namesMatch(ndi, slotHint)
            ) {
                linkNote = "TCP 거절 · hello=$ndi ≠ $slotHint"
                remoteNdiName = ""
                gimbalName = ""
                remoteBleStatus = ""
                main.post {
                    clientHolder?.disconnect()
                    onUi()
                }
                return@ControlClient
            }
            // 빈 gimbal도 반영(idle 시 칸 캐시 잔여 제거).
            gimbalName = gimbal
            remoteBleStatus = bleSt
            if (!ndi.isNullOrBlank()) remoteNdiName = ndi
            main.post { onUi() }
        },
    ).also { clientHolder = it }
    val ble = BleGimbal(context, slotIndex = index).also { b ->
        // Control은 Osmo에 직접 BLE 하지 않음 — 로컬 연결이 붙어도 경로로 쓰지 않음.
        b.onChange = { main.post { onUi() } }
    }
    /** hello로 받은 원격 Camera NDI — 칸 TCP 검증용. */
    @Volatile private var remoteNdiName: String = ""
    private var phoneCamBinder: PhoneCamBinder? = null
    @Volatile var remoteBleStatus: String = ""

    @Volatile var ndiName: String = ""
    @Volatile var ipDraft: String = ""
    @Volatile var linkNote: String = ""
    @Volatile var preview: Bitmap? = null
        private set
    @Volatile var driveKind: DriveKind = DriveKind.PREVIEW
    @Volatile var ptzHostDraft: String = "192.168.10.203"
    @Volatile var ptzViscaPort: Int = 1259
    @Volatile var speedTier: Int = 1
    @Volatile var selectedMode: Int = 1
    /** 피사체 추적(가운데 기준 → Follow). */
    @Volatile var subjectTracking: Boolean = false
    @Volatile var selectedPresetId: String? = null
    @Volatile var gimbalName: String = ""

    var presets: MutableList<PosePreset> = defaultPresets(9)
        private set
    /** Control25 세로 줌 페이더 배율. */
    @Volatile var zoomFactor: Float = 1f

    private var recvHandle: Long = 0
    private val recvRunning = AtomicBoolean(false)
    private var recvLoop: Future<*>? = null
    private var frameSkip = 0
    private var lastUiMs = 0L
    private var lastPtzSent = 0L

    var onSettingsChanged: (() -> Unit)? = null

    /** 마지막 NDI 프레임 수신 시각(ms). 0이면 아직 없음. */
    @Volatile private var lastFrameAtMs = 0L
    private var ndiDownSince = 0L
    private var tcpDownSince = 0L
    private var osmoDownSince = 0L
    private var lastRecoveryAt = 0L
    private var lastOsmoRecoveryAt = 0L
    private var wasOnline = false
    private var recoveryStopped = false
    private val recoveryTick = object : Runnable {
        override fun run() {
            if (recoveryStopped) return
            recoveryStep()
            main.postDelayed(this, 1000L)
        }
    }

    init {
        load()
        scrubJunk()
        ensurePresetCount(9)
        syncDriveToConnectedCam()
        main.postDelayed(recoveryTick, 3000L)
    }

    /** 손으로 카메라 다시 고른 것과 같은 복구(미리보기 + Osmo 경유). */
    fun reselectCamera(reason: String) {
        val name = ndiName.trim()
        if (name.isEmpty()) return
        lastRecoveryAt = System.currentTimeMillis()
        if (!recvRunning.get() || System.currentTimeMillis() - lastFrameAtMs > 4000L) {
            startReceiving(name)
        }
        syncDriveToConnectedCam()
        if (isPhoneCamNdi(name)) bindPhoneCamControl(name, force = !client.online)
        linkNote = "자동 복구 · $reason"
        bump()
        onUi()
    }

    private fun recoveryStep() {
        val name = ndiName.trim()
        if (name.isEmpty()) {
            ndiDownSince = 0L; tcpDownSince = 0L; osmoDownSince = 0L
            wasOnline = false
            restoreIfReturned()
            return
        }
        val now = System.currentTimeMillis()
        val phone = isPhoneCamNdi(name)
        val online = client.online
        if (phone && online && !wasOnline && now - lastRecoveryAt > 1500L) {
            wasOnline = true
            reselectCamera("Camera 재연결")
            return
        }
        if (phone && wasOnline && !online) {
            wasOnline = false
            lostNdiName = name
            lostGone = false
            clearPreview("카메라 끊김 · 칸 비움")
            clearNdi()
            linkNote = "카메라 끊김 · 비움($name)"
            return
        }
        wasOnline = online
        val ndiDown = lastFrameAtMs == 0L || now - lastFrameAtMs > 3000L
        ndiDownSince = if (ndiDown) (if (ndiDownSince == 0L) now else ndiDownSince) else 0L
        tcpDownSince = if (phone && !online) (if (tcpDownSince == 0L) now else tcpDownSince) else 0L
        val osmoDown = phone && online && !client.remoteBleOnline
        osmoDownSince = if (osmoDown) (if (osmoDownSince == 0L) now else osmoDownSince) else 0L
        if (now - lastRecoveryAt < 5000L) return
        when {
            ndiDownSince != 0L && now - ndiDownSince >= 4000L -> reselectCamera("미리보기 끊김")
            tcpDownSince != 0L && now - tcpDownSince >= 4000L -> reselectCamera("경유 끊김")
            osmoDownSince != 0L && now - osmoDownSince >= 3000L &&
                now - lastOsmoRecoveryAt >= 10000L -> {
                lastOsmoRecoveryAt = now
                reselectCamera("Osmo 끊김")
            }
        }
    }

    /** Camera 화면절전 상태(모르면 false). */
    val remoteBlackout: Boolean get() = client.remoteBlackout == true

    /** Camera 세로 송출 상태. 모르면 미리보기 비율로 추정. */
    val remoteSendPortrait: Boolean
        get() = client.remoteSendPortrait ?: preview?.let { it.height > it.width } ?: false

    fun toggleRemoteBlackout() {
        client.sendBlackout(!remoteBlackout)
        bump()
        onUi()
    }

    fun toggleRemoteSendPortrait() {
        client.sendSendPortrait(!remoteSendPortrait)
        bump()
        onUi()
    }

    fun tabTitle(): String {
        val raw = ndiName.trim()
        if (raw.isEmpty()) return "카메라"
        return displayCamName(raw)
    }

    /** NDI 목록에 이 이름이 있는지(MainActivity가 브라우저로 채움). */
    @Volatile var sourceListed: ((String) -> Boolean)? = null
    /** 끊겨 비운 칸의 카메라 이름. 목록에서 사라졌다가 다시 뜨면 자동으로 다시 붙임. */
    @Volatile private var lostNdiName = ""
    @Volatile private var lostGone = false

    private fun restoreIfReturned() {
        val lost = lostNdiName
        val listed = sourceListed ?: return
        if (lost.isEmpty()) return
        if (!listed(lost)) {
            lostGone = true
        } else if (lostGone) {
            selectNdi(lost)
        }
    }

    fun selectNdi(name: String) {
        if (isLoopback(name)) return
        lostNdiName = ""
        lostGone = false
        ndiName = name
        prefs.edit().putString(nameKey(), name).apply()
        startReceiving(name)
        // 저장 driveKind보다 연결된 카메라 종류가 우선(폰↔PTZ 엇갈림 방지).
        syncDriveToConnectedCam()
        bump()
        onUi()
    }

    fun clearNdi() {
        cancelReplay()
        stopReceiving()
        ndiName = ""
        prefs.edit().remove(nameKey()).apply()
        phoneCamBinder?.stop()
        client.disconnect()
        linkNote = ""
        remoteBleStatus = ""
        gimbalName = ""
        remoteNdiName = ""
        syncDriveToConnectedCam()
        bump()
        onUi()
    }

    private fun tcpMatchesHint(hint: String): Boolean {
        val h = hint.trim()
        if (h.isEmpty()) return true
        if (remoteNdiName.isNotBlank() && PhoneCamBinder.namesMatch(remoteNdiName, h)) return true
        if (client.remoteNdi.isNotBlank() && PhoneCamBinder.namesMatch(client.remoteNdi, h)) return true
        return false
    }

    /**
     * 폰캠 NDI → TCP 9091 자동 바인딩(Camera Osmo 경유).
     * 칸마다 client·host 키 분리. 힌트 불일치 Camera에 붙지 않음.
     */
    fun bindPhoneCamControl(hint: String = ndiName, force: Boolean = false) {
        val h = hint.trim()
        if (!force && client.online && tcpMatchesHint(h)) {
            linkNote = "온라인 · 경유 유지 · 칸${index + 1}"
            client.requestBleEnsure()
            bump()
            onUi()
            return
        }
        if (client.online && !tcpMatchesHint(h)) {
            client.disconnect()
            remoteNdiName = ""
        }
        val saved = scrubHost(ipDraft)
        if (saved.isNotEmpty() && h.isEmpty()) {
            connectFromDraft()
        } else {
            linkNote = "경유 · TCP 찾는 중… · 칸${index + 1}"
            onUi()
        }
        phoneCamBinder?.stop()
        val binder = PhoneCamBinder(context) { host, port, name ->
            if (PhoneCamBinder.isLoopback(host)) return@PhoneCamBinder
            // 힌트 있는데 이름 안 맞으면 거절(다른 칸 Camera 방지).
            if (h.isNotEmpty() && !PhoneCamBinder.namesMatch(name, h) &&
                !PhoneCamBinder.namesMatch(h, name)
            ) {
                return@PhoneCamBinder
            }
            ipDraft = if (port == ControlClient.PORT) host else "$host:$port"
            prefs.edit().putString(ipKey(), ipDraft).apply()
            client.connect(host, port)
            bump()
            onUi()
        }
        phoneCamBinder = binder
        binder.start(h)
    }

    fun applyDriveKind(kind: DriveKind) {
        driveKind = kind
        saveDrive()
        bump()
        onUi()
    }

    /**
     * NDI 이름 → 폰캠(Osmo) / 확실 PTZ만 Visca / 그 외 미리보기.
     * 「폰캠 아니면 PTZ」 금지.
     */
    fun syncDriveToConnectedCam() {
        val name = ndiName.trim()
        if (name.isEmpty()) {
            if (driveKind != DriveKind.PREVIEW) {
                driveKind = DriveKind.PREVIEW
                saveDrive()
            }
            return
        }
        if (isPhoneCamNdi(name)) {
            if (driveKind != DriveKind.OSMO && driveKind != DriveKind.TCP) {
                driveKind = DriveKind.OSMO
                saveDrive()
            }
            // Camera에 붙은 Osmo를 Control이 쓰려면 TCP 경유 필수.
            bindPhoneCamControl(name)
            return
        }
        if (isCertainPtzNdi(name)) {
            if (driveKind != DriveKind.PTZ) {
                driveKind = DriveKind.PTZ
                saveDrive()
            }
            return
        }
        if (driveKind != DriveKind.PREVIEW) {
            driveKind = DriveKind.PREVIEW
            saveDrive()
        }
    }

    fun applySpeedTier(tier: Int) {
        speedTier = tier.coerceIn(0, 2)
        saveDrive()
        bump()
        onUi()
    }

    /** 점유(ready)면 기종명. TCP 온라인+remoteBle일 때만 — 끊긴 캐시/이름 폴백 금지. */
    val osmoPairLine: String
        get() {
            if (!isPhoneCamNdi()) {
                return if (driveKind == DriveKind.PREVIEW) "미리보기" else "폰캠 필요"
            }
            if (client.online) {
                if (client.remoteBleOnline) {
                    // hello/pong ndi가 아직 비면 기종은 보여 줌(표시만). 조작 게이트는 setAxes에서 검사.
                    if (ndiName.isNotBlank() &&
                        (remoteNdiName.isNotBlank() || client.remoteNdi.isNotBlank()) &&
                        !tcpMatchesHint(ndiName)
                    ) {
                        return "다른 Camera"
                    }
                    val name = client.remoteGimbal.ifBlank { gimbalName }.trim()
                    return name.ifBlank { "Osmo" }
                }
                val ble = client.remoteBle.lowercase()
                if (ble == "linking") return "Camera 검색 중"
                return "미연결"
            }
            if (linkNote.contains("찾는 중") || linkNote.startsWith("연결 중")) return "TCP 연결 중…"
            return "미연결"
        }

    /** 폰캠 경유: TCP 온라인이고 Camera Osmo가 쓰기 가능. */
    val isRelayDriveReady: Boolean
        get() = isPhoneCamNdi() && client.online && client.remoteBleOnline

    val driveStatusTitle: String
        get() = when (driveKind) {
            DriveKind.PREVIEW -> if (ndiName.isEmpty()) "미리보기만" else "NDI·조종없음"
            DriveKind.OSMO -> osmoPairLine
            DriveKind.TCP -> if (client.online || linkNote.contains("온라인")) "Camera TCP" else "TCP 미연결"
            DriveKind.PTZ -> {
                val h = ptzHostDraft.trim()
                if (h.isEmpty() || isLoopback(h)) "PTZ IP" else "PTZ $h"
            }
        }

    val driveStatusReady: Boolean
        get() = when (driveKind) {
            DriveKind.PREVIEW -> false
            DriveKind.OSMO, DriveKind.TCP -> isRelayDriveReady
            DriveKind.PTZ -> {
                val h = ptzHostDraft.trim()
                h.isNotEmpty() && !isLoopback(h)
            }
        }

    fun connectFromDraft() {
        val raw = scrubHost(ipDraft)
        if (raw.isEmpty()) {
            linkNote = "IP 없음"
            onUi()
            return
        }
        val (host, port) = parseHostPort(raw)
        ipDraft = if (port == ControlClient.PORT) host else "$host:$port"
        prefs.edit().putString(ipKey(), ipDraft).apply()
        client.connect(host, port)
        bump()
    }

    private fun parseHostPort(raw: String): Pair<String, Int> {
        val idx = raw.lastIndexOf(':')
        if (idx > 0) {
            val h = raw.substring(0, idx).trim()
            val p = raw.substring(idx + 1).toIntOrNull()
            if (h.isNotEmpty() && p != null && p in 1..65535) return h to p
        }
        return raw to ControlClient.PORT
    }

    fun setAxes(pan: Float, tilt: Float, yaw: Float, zoom: Float) {
        if (driveKind == DriveKind.PREVIEW) return
        cancelReplay()
        logAxes(pan, tilt, yaw, zoom)
        sendAxes(pan, tilt, yaw, zoom)
    }

    private fun sendAxes(pan: Float, tilt: Float, yaw: Float, zoom: Float) {
        when (driveKind) {
            DriveKind.PREVIEW -> Unit
            // Control→WiFi→폰→BLE→Osmo. 로컬 GATT 금지.
            DriveKind.OSMO, DriveKind.TCP -> {
                if (!client.online || !isPhoneCamNdi()) return
                if (ndiName.isNotBlank() && !tcpMatchesHint(ndiName)) {
                    linkNote = "스틱 차단 · 다른 Camera → 재바인딩"
                    bindPhoneCamControl(ndiName, force = true)
                    onUi()
                    return
                }
                client.setStick(pan, tilt, yaw)
            }
            DriveKind.PTZ -> {
                val host = ptzHostDraft.trim()
                if (host.isEmpty() || isLoopback(host)) return
                val now = System.currentTimeMillis()
                if (now - lastPtzSent < 60) return
                lastPtzSent = now
                ViscaClient.drive(host, ptzViscaPort, pan, tilt, zoom)
            }
        }
    }

    fun deadman() {
        if (driveKind == DriveKind.PREVIEW) return
        cancelReplay()
        logAxes(0f, 0f, 0f, 0f)
        sendDeadman()
    }

    private fun sendDeadman() {
        when (driveKind) {
            DriveKind.PREVIEW -> Unit
            DriveKind.OSMO, DriveKind.TCP -> {
                if (client.online && isPhoneCamNdi()) client.deadman()
            }
            DriveKind.PTZ -> ViscaClient.stop(ptzHostDraft.trim(), ptzViscaPort)
        }
    }

    fun panicStop() {
        cancelReplay()
        closeLiveSeg(System.currentTimeMillis())
        if (driveKind == DriveKind.OSMO || driveKind == DriveKind.TCP) {
            resetPoseLog(fromHome = true)
            lastRecenterAtMs = System.currentTimeMillis()
        }
        when (driveKind) {
            DriveKind.PREVIEW -> Unit
            DriveKind.OSMO, DriveKind.TCP -> {
                if (client.online && isPhoneCamNdi()) client.panic()
            }
            DriveKind.PTZ -> ViscaClient.stop(ptzHostDraft.trim(), ptzViscaPort)
        }
    }

    @Volatile var remoteNdiSending: Boolean = true
    @Volatile var remoteRecording: Boolean = false

    fun captureStill() {
        val sound = shutterSoundEnabled()
        if (client.online) {
            client.sendCtrlKeys(
                JSONObject()
                    .put("still", 1)
                    .put("shutterSound", if (sound) 1 else 0),
            )
        }
        linkNote = if (sound) "스틸 요청 · 폰 카메라" else "스틸 요청 · 무음"
        onUi()
    }

    /** Control 설정: 스틸 셔터음. 기본 ON. */
    fun shutterSoundEnabled(): Boolean {
        return if (!prefs.contains(SHUTTER_SOUND_KEY)) true
        else prefs.getBoolean(SHUTTER_SOUND_KEY, true)
    }

    fun setShutterSoundEnabled(on: Boolean) {
        prefs.edit().putBoolean(SHUTTER_SOUND_KEY, on).apply()
    }

    /** Camera 앨범 REC. 송출은 끄지 않음. */
    fun toggleRemoteRecord() {
        val next = !remoteRecording
        if (client.online) {
            client.sendCtrlKeys(JSONObject().put("rec", if (next) 1 else 0).put("ndiSend", 1))
        }
        remoteRecording = next
        remoteNdiSending = true
        linkNote = if (next) "Camera REC(저장) ON" else "Camera REC STOP · 송출 유지"
        onUi()
    }

    fun toggleNdiSend() {
        toggleRemoteRecord()
    }

    fun recenter() {
        cancelReplay()
        if (driveKind != DriveKind.PREVIEW) {
            resetPoseLog(fromHome = true)
            lastRecenterAtMs = System.currentTimeMillis()
        }
        when (driveKind) {
            DriveKind.PREVIEW -> Unit
            DriveKind.OSMO, DriveKind.TCP -> {
                if (client.online && isPhoneCamNdi()) client.recenter()
            }
            DriveKind.PTZ -> ViscaClient.home(ptzHostDraft.trim(), ptzViscaPort)
        }
    }

    /** Osmo 캘리브레이션은 Camera 경유(TCP)로만 보냄. */
    val canCalibrateOsmo: Boolean
        get() = (driveKind == DriveKind.OSMO || driveKind == DriveKind.TCP) && client.online && isPhoneCamNdi()

    val calibState: Int get() = client.remoteCalibState
    val calibrationText: String?
        get() = client.remoteCalibState.takeIf { it >= 0 }?.let { DumlFrame.calibrationText(client.remoteCalibPct, it) }

    fun autoCalibrate(): Boolean {
        if (!canCalibrateOsmo) return false
        client.calibrate()
        return true
    }

    /** step: -1 왼쪽 · +1 오른쪽. */
    fun adjustRoll(step: Int): Boolean {
        if (!canCalibrateOsmo) return false
        client.rollAdjust(step)
        return true
    }

    fun setMode(mode: Int) {
        selectedMode = mode.coerceIn(0, 2)
        when (driveKind) {
            DriveKind.OSMO, DriveKind.TCP -> {
                if (client.online && isPhoneCamNdi()) client.setMode(selectedMode)
            }
            else -> Unit
        }
        bump()
        onUi()
    }

    fun isPresetSaved(id: String): Boolean {
        val p = presets.firstOrNull { it.id == id } ?: return false
        val n = p.note.trim()
        return n.isNotEmpty() && n != "빈 자리"
    }

    fun capturePreset(id: String, titleOverride: String?) {
        val i = presets.indexOfFirst { it.id == id }
        if (i < 0) return
        if (!titleOverride.isNullOrBlank()) {
            presets[i].title = titleOverride.trim().take(16)
        }
        val host = when (driveKind) {
            DriveKind.PTZ -> ptzHostDraft
            DriveKind.TCP -> ipDraft.ifEmpty { "TCP" }
            DriveKind.OSMO -> ble.linkedName.ifEmpty { "Osmo" }
            DriveKind.PREVIEW -> if (ndiName.isEmpty()) "미리보기" else ndiName
        }
        presets[i].note = "앱저장 $host · ${if (ndiName.isEmpty()) "NDI—" else ndiName}"
        snapPoseLog()
        presets[i].path = poseLog.toList()
        presets[i].zoom = if (driveKind == DriveKind.OSMO || driveKind == DriveKind.TCP) zoomFactor else null
        presets[i].fromHome = poseFromHome
        selectedPresetId = id
        savePresets()
        linkNote = if (poseLog.isEmpty()) {
            "앱 프리셋 ${presets[i].title} 저장 · 이동 기록 없음(호출=홈만) · 홈 → 패드로 움직인 뒤 저장"
        } else if (poseFromHome) {
            "앱 프리셋 ${presets[i].title} 저장 · 홈에서 ${pathSummary(poseLog)}"
        } else {
            "앱 프리셋 ${presets[i].title} 저장 · 홈 기준 아님(가운데 홈 누른 뒤 움직이고 저장하면 정확)"
        }
        presetToast(linkNote)
        bump()
        onUi()
    }

    fun clearPreset(id: String) {
        val i = presets.indexOfFirst { it.id == id }
        if (i < 0) return
        presets[i].note = "빈 자리"
        presets[i].title = "P${i + 1}"
        presets[i].path = emptyList()
        presets[i].zoom = null
        presets[i].fromHome = false
        if (selectedPresetId == id) selectedPresetId = null
        savePresets()
        bump()
        onUi()
    }

    /** 홈 → 저장된 스틱 기록 재생. 기기 memory recall 금지. 재생 중 패드를 만지면 재생 멈춤. */
    fun recallPreset(id: String) {
        val p = presets.firstOrNull { it.id == id } ?: return
        selectedPresetId = id
        cancelReplay()
        // 홈 직후 그대로면 recenter를 또 보내지 않음(연속 recenter가 짐벌 버튼 연타처럼 처리될 여지 제거).
        val sinceHomeMs = System.currentTimeMillis() - lastRecenterAtMs
        val held = liveSeg?.let { maxOf(abs(it.p), abs(it.t), abs(it.r), abs(it.z)) > 0.01f } ?: false
        val atHome = poseFromHome && poseLog.isEmpty() && poseCam == ndiName && !held
        if (!atHome) recenter()
        val z = p.zoom
        if (z != null && (driveKind == DriveKind.OSMO || driveKind == DriveKind.TCP)) applyZoom(z)
        val path = if (isPresetSaved(id)) p.path else emptyList()
        if (path.isEmpty() || driveKind == DriveKind.PREVIEW) {
            linkNote = if (isPresetSaved(id)) {
                "${p.title} 위치 기록 없음 → 홈만 · 홈 누르고 패드로 움직인 뒤 길게 눌러 다시 저장"
            } else {
                "앱 프리셋 ${p.title} · 홈"
            }
            presetToast(linkNote)
            onUi()
            return
        }
        poseFromHome = p.fromHome
        linkNote = "앱 프리셋 ${p.title} · ${if (atHome) "홈에서 바로" else "홈 →"} ${pathSummary(path)} 재생 중…"
        presetToast(linkNote)
        replayPath = path
        replayIdx = -1
        val token = ++replayToken
        val fullSettleMs = if (driveKind == DriveKind.PTZ) 3000L else 2500L
        val settleMs = if (atHome) (fullSettleMs - sinceHomeMs).coerceAtLeast(200L) else fullSettleMs
        main.postDelayed({ replayStep(token, p.title) }, settleMs)
        onUi()
    }

    // ---- 프리셋 기록(홈부터 보낸 스틱) ----

    /** 프리셋 저장·호출 결과는 화면 상태줄에 안 나와서 토스트로 보여 줌. */
    private fun presetToast(msg: String) {
        main.post { Toast.makeText(context, "칸${index + 1} · $msg", Toast.LENGTH_LONG).show() }
    }

    private val poseLog = mutableListOf<PoseSeg>()
    private var poseFromHome = false
    private var poseCam = ""
    private var liveSeg: PoseSeg? = null
    private var liveSinceMs = 0L
    private var replayPath: List<PoseSeg> = emptyList()
    private var replayIdx = -1
    private var replaySegStartMs = 0L
    private var replayToken = 0

    private fun replayStep(token: Int, title: String) {
        if (token != replayToken) return
        if (replayIdx in replayPath.indices) poseLog.add(replayPath[replayIdx])
        replayIdx++
        if (replayIdx >= replayPath.size) {
            sendDeadman()
            replayPath = emptyList()
            replayIdx = -1
            linkNote = "앱 프리셋 $title 도착"
            presetToast(linkNote)
            onUi()
            return
        }
        val s = replayPath[replayIdx]
        replaySegStartMs = System.currentTimeMillis()
        sendAxes(s.p, s.t, s.r, s.z)
        main.postDelayed({ replayStep(token, title) }, (s.d * 1000).toLong().coerceAtLeast(0L))
    }

    /** 재생을 멈추고, 실제로 간 만큼만 기록에 남김. */
    private fun cancelReplay() {
        if (replayPath.isEmpty()) return
        replayToken++
        if (replayIdx in replayPath.indices) {
            val s = replayPath[replayIdx]
            appendPose(s.copy(d = (System.currentTimeMillis() - replaySegStartMs) / 1000.0))
        }
        replayPath = emptyList()
        replayIdx = -1
    }

    private var lastRecenterAtMs = 0L

    /** 「3.2초 · 팬 +1.4 틸트 −0.6」 — 값×초 합. + = 오른쪽/위. 실기에서 방향이 맞는지 보는 용도. */
    private fun pathSummary(path: List<PoseSeg>): String {
        val secs = path.sumOf { it.d }
        val pan = path.sumOf { it.p * it.d }
        val tilt = path.sumOf { it.t * it.d }
        return "%.1f초 · 팬 %+.1f 틸트 %+.1f".format(secs, pan, tilt)
    }

    private fun resetPoseLog(fromHome: Boolean) {
        liveSeg = null
        poseLog.clear()
        poseFromHome = fromHome
        poseCam = ndiName
    }

    private fun logAxes(pan: Float, tilt: Float, yaw: Float, zoom: Float) {
        if (ndiName != poseCam) resetPoseLog(fromHome = false)
        val now = System.currentTimeMillis()
        closeLiveSeg(now)
        liveSeg = PoseSeg(pan, tilt, yaw, zoom, 0.0)
        liveSinceMs = now
    }

    private fun closeLiveSeg(now: Long) {
        val s = liveSeg ?: return
        liveSeg = null
        appendPose(s.copy(d = (now - liveSinceMs) / 1000.0))
    }

    /** 저장 직전: 누르고 있는 구간도 지금까지만큼 넣고 이어서 기록. */
    private fun snapPoseLog() {
        val held = liveSeg ?: return
        val now = System.currentTimeMillis()
        closeLiveSeg(now)
        liveSeg = held
        liveSinceMs = now
    }

    private fun appendPose(s: PoseSeg) {
        val mag = maxOf(abs(s.p), abs(s.t), abs(s.r), abs(s.z))
        if (s.d <= 0.005 || mag <= 0.01f) return
        val last = poseLog.lastOrNull()
        if (last != null && abs(last.p - s.p) < 0.02f && abs(last.t - s.t) < 0.02f &&
            abs(last.r - s.r) < 0.02f && abs(last.z - s.z) < 0.02f
        ) {
            poseLog[poseLog.lastIndex] = mergeSeg(last, s)
        } else {
            poseLog.add(s)
        }
        // UserDefaults·장소 JSON 크기 상한. 넘치면 이웃 구간을 가중평균으로 합침(이동량 합은 유지).
        if (poseLog.size > MAX_POSE_SEGS) {
            val merged = (poseLog.indices step 2).map { i ->
                if (i + 1 < poseLog.size) mergeSeg(poseLog[i], poseLog[i + 1]) else poseLog[i]
            }
            poseLog.clear()
            poseLog.addAll(merged)
        }
    }

    private fun mergeSeg(a: PoseSeg, b: PoseSeg): PoseSeg {
        val d = a.d + b.d
        val wa = (a.d / d).toFloat()
        val wb = (b.d / d).toFloat()
        return PoseSeg(a.p * wa + b.p * wb, a.t * wa + b.t * wb, a.r * wa + b.r * wb, a.z * wa + b.z * wb, d)
    }

    private fun presetJson(p: PosePreset): JSONObject {
        val o = JSONObject().put("id", p.id).put("title", p.title).put("note", p.note).put("fromHome", p.fromHome)
        p.zoom?.let { o.put("zoom", it.toDouble()) }
        if (p.path.isNotEmpty()) {
            val arr = JSONArray()
            for (s in p.path) {
                arr.put(JSONArray().put(s.p.toDouble()).put(s.t.toDouble()).put(s.r.toDouble()).put(s.z.toDouble()).put(s.d))
            }
            o.put("path", arr)
        }
        return o
    }

    private fun presetFromJson(o: JSONObject, i: Int): PosePreset {
        val path = mutableListOf<PoseSeg>()
        o.optJSONArray("path")?.let { arr ->
            for (k in 0 until arr.length()) {
                val s = arr.optJSONArray(k) ?: continue
                path.add(
                    PoseSeg(
                        s.optDouble(0).toFloat(), s.optDouble(1).toFloat(),
                        s.optDouble(2).toFloat(), s.optDouble(3).toFloat(), s.optDouble(4),
                    ),
                )
            }
        }
        return PosePreset(
            o.optString("id", "p${i + 1}"),
            o.optString("title", "P${i + 1}"),
            o.optString("note", "빈 자리"),
            path,
            if (o.has("zoom")) o.optDouble("zoom").toFloat() else null,
            o.optBoolean("fromHome", false),
        )
    }

    fun ensurePresetCount(count: Int) {
        if (presets.size < count) {
            val start = presets.size + 1
            for (i in start..count) {
                presets.add(PosePreset("p$i", "P$i", "빈 자리"))
            }
        } else if (presets.size > count) {
            while (presets.size > count) {
                val last = presets.last()
                if (isPresetSaved(last.id)) break
                presets.removeAt(presets.lastIndex)
            }
            if (presets.size > count) {
                presets = presets.take(count).toMutableList()
            }
        } else {
            return
        }
        savePresets()
    }

    /**
     * 피사체추적 토글. 녹색=`subjectTracking` ON(UI).
     * ActiveTrack 미구현 → 항상 Follow(1). Lock(0)은 모터·본체 잠금 — 금지.
     */
    fun toggleSubjectTracking() {
        when (driveKind) {
            DriveKind.OSMO, DriveKind.TCP -> {
                if (subjectTracking) {
                    subjectTracking = false
                    selectedMode = 1
                    if (client.online && isPhoneCamNdi()) client.setMode(1)
                    linkNote = "피사체추적 끔 · Follow"
                } else {
                    subjectTracking = true
                    selectedMode = 1
                    if (client.online && isPhoneCamNdi()) client.setMode(1)
                    linkNote = "피사체추적 ON · Follow(잠금 해제)"
                }
            }
            else -> linkNote = "추적은 Osmo·폰경유만"
        }
        onUi()
    }

    fun nudgeZoom(delta: Float) {
        when (driveKind) {
            DriveKind.PREVIEW -> return
            DriveKind.OSMO, DriveKind.TCP -> {
                applyZoom((zoomFactor + delta).coerceIn(1f, 6f))
            }
            DriveKind.PTZ -> {
                val z = if (delta >= 0) {
                    when (speedTier) { 0 -> 0.25f; 2 -> 0.9f; else -> 0.5f }
                } else {
                    -when (speedTier) { 0 -> 0.25f; 2 -> 0.9f; else -> 0.5f }
                }
                setAxes(0f, 0f, 0f, z)
            }
        }
        onUi()
    }

    /** 세로 슬라이더 = 이 칸 Camera 디지털 줌(Osmo BLE 줌 아님). */
    fun applyZoom(factor: Float) {
        zoomFactor = factor.coerceIn(1f, 6f)
        when (driveKind) {
            DriveKind.OSMO, DriveKind.TCP -> {
                if (ndiName.isNotBlank() && client.online && !tcpMatchesHint(ndiName)) {
                    linkNote = "줌 차단 · 다른 Camera → 재바인딩"
                    bindPhoneCamControl(ndiName, force = true)
                    onUi()
                    return
                }
                if (client.online) client.setZoom(zoomFactor)
            }
            else -> Unit
        }
        onUi()
    }

    fun snapshotJson(): JSONObject {
        val arr = JSONArray()
        for (p in presets) {
            arr.put(presetJson(p))
        }
        return JSONObject()
            .put("ndiName", ndiName)
            .put("driveKind", driveKind.raw)
            .put("ptzHost", ptzHostDraft)
            .put("ptzViscaPort", ptzViscaPort)
            .put("ipDraft", scrubHost(ipDraft))
            .put("speedTier", speedTier)
            .put("selectedMode", selectedMode)
            .put("gimbalNameHint", gimbalName)
            .put("presets", arr)
            .put("selectedPresetId", selectedPresetId)
    }

    fun applySnapshot(o: JSONObject) {
        ndiName = o.optString("ndiName")
        if (isLoopback(ndiName)) ndiName = ""
        driveKind = DriveKind.fromRaw(o.optString("driveKind"))
        ptzHostDraft = o.optString("ptzHost", "192.168.10.203")
        ptzViscaPort = o.optInt("ptzViscaPort", 1259).takeIf { it > 0 } ?: 1259
        ipDraft = scrubHost(o.optString("ipDraft"))
        // 장소 스냅 속도단(스케일 마이그레이션은 PlaceStore에서 보통으로 맞춤).
        speedTier = o.optInt("speedTier", OsmoStickSpeed.START_TIER).coerceIn(0, 2)
        selectedMode = o.optInt("selectedMode", 1).coerceIn(0, 2)
        // 장소 기종 힌트는 페어 표시에 쓰지 않음(잔여 Osmo 교차 방지).
        gimbalName = ""
        remoteBleStatus = ""
        selectedPresetId = o.optString("selectedPresetId").ifEmpty { null }
        val arr = o.optJSONArray("presets")
        if (arr != null && arr.length() > 0) {
            presets = mutableListOf()
            for (i in 0 until arr.length()) {
                val p = arr.getJSONObject(i)
                presets.add(presetFromJson(p, i))
            }
        }
        ensurePresetCount(9)
        // 장소 저장 driveKind보다 연결된 카메라 종류가 우선.
        syncDriveToConnectedCam()
        // 폰캠이면 장소의 BLE/TCP 선택을 다시 살림.
        if (isPhoneCamNdi(ndiName)) {
            val saved = DriveKind.fromRaw(o.optString("driveKind"))
            if (saved == DriveKind.OSMO || saved == DriveKind.TCP) {
                driveKind = saved
            }
        }
        saveDrive()
        savePresets()
        prefs.edit().putString(nameKey(), ndiName).putString(ipKey(), ipDraft).apply()
        if (ndiName.isEmpty()) stopReceiving() else startReceiving(ndiName)
        // 옛 IP 즉시 접속 금지 — 힌트=칸 NDI로만 바인딩(교차 방지).
        if (isPhoneCamNdi(ndiName) &&
            (driveKind == DriveKind.TCP || driveKind == DriveKind.OSMO)
        ) {
            bindPhoneCamControl(ndiName, force = true)
        }
        onUi()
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
            NdiNative.nativeRecvConnect(handle, nameHint, 2500)
            var lastFrameMs = System.currentTimeMillis()
            var lastReconnectMs = 0L
            while (recvRunning.get()) {
                val bmp = try {
                    NdiNative.nativeRecvCaptureBitmap(handle, 80)
                } catch (_: Exception) {
                    null
                }
                if (bmp == null) {
                    val now = System.currentTimeMillis()
                    // 1초 무프레임 → 마지막 프레임을 남기지 않음(카메라 해제·끊김 잔상 방지).
                    if (now - lastFrameMs >= 1000L && preview != null) {
                        main.post { clearPreview("NDI 신호 없음") }
                    }
                    // 2초 무프레임 → 같은 이름으로 재연결(미리보기 끊김 방지).
                    if (now - lastFrameMs >= 2000L && now - lastReconnectMs >= 2000L) {
                        lastReconnectMs = now
                        linkNote = "NDI 재연결…"
                        main.post { onUi() }
                        try {
                            NdiNative.nativeRecvConnect(handle, nameHint, 2000)
                        } catch (_: Exception) {
                        }
                    }
                    try {
                        Thread.sleep(40)
                    } catch (_: InterruptedException) {
                        break
                    }
                    continue
                }
                lastFrameMs = System.currentTimeMillis()
                lastFrameAtMs = lastFrameMs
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
                    linkNote = ""
                    onUi()
                }
            }
            if (handle != 0L) NdiNative.nativeRecvDestroy(handle)
            if (recvHandle == handle) recvHandle = 0
        }
    }

    /** 메인 스레드. 프레임이 다시 오면 수신 루프가 다시 채움. */
    private fun clearPreview(note: String) {
        val old = preview ?: return
        preview = null
        old.recycle()
        linkNote = note
        onUi()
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
        recoveryStopped = true
        main.removeCallbacks(recoveryTick)
        stopReceiving()
        client.disconnect()
        ble.disconnect()
        recvExec.shutdownNow()
    }

    fun saveDrive() {
        prefs.edit()
            .putString(driveKey(), driveKind.raw)
            .putString(driveKey() + "_host", ptzHostDraft)
            .putInt(driveKey() + "_port", ptzViscaPort)
            .putInt(driveKey() + "_speed", speedTier)
            .apply()
    }

    private fun savePresets() {
        val arr = JSONArray()
        for (p in presets) {
            arr.put(presetJson(p))
        }
        prefs.edit().putString(presetsKey(), arr.toString()).apply()
    }

    private fun load() {
        ndiName = scrubHost(prefs.getString(nameKey(), "").orEmpty()).let {
            // ndi names aren't hosts — only strip loopback labels
            if (isLoopback(it)) "" else prefs.getString(nameKey(), "").orEmpty().trim()
        }
        if (isLoopback(ndiName)) ndiName = ""
        ipDraft = scrubHost(prefs.getString(ipKey(), "").orEmpty())
        driveKind = DriveKind.fromRaw(prefs.getString(driveKey(), null))
        ptzHostDraft = prefs.getString(driveKey() + "_host", "192.168.10.203") ?: "192.168.10.203"
        val port = prefs.getInt(driveKey() + "_port", 1259)
        if (port > 0) ptzViscaPort = port
        // 스케일 판 바뀌면 보통으로 리셋(iPhone≠Wide 시작점 통일).
        val ver = prefs.getInt(OsmoStickSpeed.SCALE_VERSION_KEY, 0)
        if (ver != OsmoStickSpeed.SCALE_VERSION) {
            speedTier = OsmoStickSpeed.START_TIER
            prefs.edit()
                .putInt(OsmoStickSpeed.SCALE_VERSION_KEY, OsmoStickSpeed.SCALE_VERSION)
                .putInt(driveKey() + "_speed", speedTier)
                .apply()
        } else {
            speedTier = prefs.getInt(driveKey() + "_speed", OsmoStickSpeed.START_TIER).coerceIn(0, 2)
        }
        val raw = prefs.getString(presetsKey(), null)
        if (!raw.isNullOrBlank()) {
            try {
                val arr = JSONArray(raw)
                if (arr.length() > 0) {
                    presets = mutableListOf()
                    for (i in 0 until arr.length()) {
                        val o = arr.getJSONObject(i)
                        presets.add(presetFromJson(o, i))
                    }
                }
            } catch (_: Exception) {
            }
        }
    }

    private fun scrubJunk() {
        if (isLoopback(ipDraft)) ipDraft = ""
        if (isLoopback(ndiName)) ndiName = ""
        if (linkNote.lowercase().let { it.contains("127.0.0.1") || it.contains("localhost") }) {
            linkNote = ""
        }
    }

    private fun bump() {
        onSettingsChanged?.invoke()
    }

    private fun nameKey() = "[로닌컨트롤]_ndi_ctrl_slot${index}_ndi"
    private fun ipKey() = "[로닌컨트롤]_ndi_ctrl_slot${index}_host"
    private fun driveKey() = "[로닌컨트롤]_ndi_ctrl_drive_$index"
    private fun presetsKey() = "[로닌컨트롤]_ndi_ctrl_presets_$index"

    companion object {
        const val PREFS = "ndi_mobile_control"
        private const val MAX_POSE_SEGS = 300
        /** 스틸 셔터음. 기본 ON. Control 설정에서 OFF. */
        const val SHUTTER_SOUND_KEY = "[로닌컨트롤]_shutter_sound"

        fun defaultPresets(count: Int): MutableList<PosePreset> =
            (1..count).map { PosePreset("p$it", "P$it", "빈 자리") }.toMutableList()

        fun isLoopback(host: String): Boolean {
            val h = host.trim().lowercase()
            if (h.isEmpty()) return true
            if (h == "localhost" || h.startsWith("localhost:")) return true
            if (h.contains("127.0.0.1")) return true
            return false
        }

        fun scrubHost(raw: String): String {
            val t = raw.trim()
            if (t.isEmpty() || isLoopback(t)) return ""
            // bare IPv4 alone as NDI label junk — keep as TCP host OK
            return t
        }

        fun scrubText(raw: String): String {
            val lower = raw.lowercase()
            if (lower.contains("127.0.0.1") || lower.contains("localhost")) return ""
            return raw
        }

        /**
         * UI·탭·목록 표시용. 내부 식별 `RoninPhoneCam-` 접두는 숨기고
         * 사용자가 저장한 이름(또는 접두 뒤 본문)만 보여 준다.
         */
        fun displayCamName(raw: String): String {
            val t = raw.trim()
            if (t.isEmpty() || isLoopback(t)) return "카메라"
            val parts = mutableListOf<String>()
            val open = t.indexOf('(')
            val close = t.lastIndexOf(')')
            if (open >= 0 && close > open) {
                val before = t.substring(0, open).trim()
                val inner = t.substring(open + 1, close).trim()
                if (before.isNotEmpty()) parts.add(before)
                if (inner.isNotEmpty()) parts.add(inner)
            }
            parts.add(t)
            fun usable(c: String): String? {
                var s = stripPhoneCamPrefix(c).trim()
                val o = s.indexOf('(')
                val cl = s.lastIndexOf(')')
                if (o >= 0 && cl > o) {
                    val head = s.substring(0, o).trim()
                    if (head.isNotEmpty()) s = head
                }
                if (s.isEmpty() || isJunkHostLabel(s)) return null
                val lower = s.lowercase()
                if (lower.contains("roninphonecam") || lower.contains("localhost")) return null
                if (lower.startsWith("ronin")) return null
                return s.take(20)
            }
            var name = ""
            for (c in parts) {
                val lower = c.lowercase()
                if (lower.contains("roninphonecam") || lower.startsWith("phonecam")) {
                    val u = usable(c)
                    if (u != null) {
                        name = u
                        break
                    }
                }
            }
            if (name.isEmpty()) {
                for (c in parts.sortedBy { it.length }) {
                    val u = usable(c)
                    if (u != null) {
                        name = u
                        break
                    }
                }
            }
            if (name.isEmpty()) return "카메라"
            // 저장 이름만. 짧게 `이름 (Local)`.
            if (name.endsWith("(Local)")) return name
            return "$name (Local)"
        }

        /** LOCALHOST · IP 등은 UI 이름 금지. */
        fun isJunkHostLabel(raw: String): Boolean {
            val h = raw.trim().lowercase()
            if (h.isEmpty()) return true
            if (h.contains("localhost")) return true
            if (h.contains("127.0.0.1") || h == "::1") return true
            if (h.matches(Regex("""^\d{1,3}(\.\d{1,3}){3}(:\d+)?$"""))) return true
            return false
        }

        fun stripPhoneCamPrefix(raw: String): String {
            var t = raw.trim()
            val p = "roninphonecam"
            while (t.lowercase().startsWith(p)) {
                t = t.drop(p.length).trimStart('-', ' ', '_')
            }
            return t.trim()
        }

        /** RoninPhoneCam / PhoneCam / NDI Mobile Camera 표식. */
        fun isPhoneCamNdi(name: String): Boolean {
            val n = name.trim().lowercase()
            if (n.isEmpty()) return false
            if (n.contains("roninphonecam")) return true
            if (n.contains("phonecam")) return true
            if (n.contains("ndimobilecamera")) return true
            if (n.contains("ndi mobile camera")) return true
            return false
        }

        /** Visca / ONVIF / 단어 경계 ptz 만 확실 PTZ. */
        fun isCertainPtzNdi(name: String): Boolean {
            val n = name.trim().lowercase()
            if (n.isEmpty()) return false
            if (n.contains("visca") || n.contains("onvif")) return true
            return Regex("""(^|[^a-z0-9])ptz([^a-z0-9]|$)""").containsMatchIn(n)
        }
    }

    fun isPhoneCamNdi(name: String = ndiName): Boolean = Companion.isPhoneCamNdi(name)

    fun isCertainPtzNdi(name: String = ndiName): Boolean = Companion.isCertainPtzNdi(name)
}
