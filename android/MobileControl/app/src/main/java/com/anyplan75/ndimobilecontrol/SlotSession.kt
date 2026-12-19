package com.anyplan75.ndimobilecontrol

import android.content.Context
import android.graphics.Bitmap
import android.os.Handler
import android.os.Looper
import com.anyplan75.ndimobilecontrol.onvif.OnvifPreviewRunner
import com.anyplan75.ndimobilecontrol.onvif.OnvifStream
import org.json.JSONObject
import java.util.concurrent.Executors
import java.util.concurrent.Future
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.abs

/**
 * 한 칸: NDI 또는 ONVIF 미리보기 + 조종 백엔드(Osmo·TCP·Visca) + 앱 로컬 프리셋.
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

    private val main = Handler(Looper.getMainLooper())
    private val recvExec = Executors.newSingleThreadExecutor { r ->
        Thread(r, "ndi.ctrl.recv.$index").apply { isDaemon = true }
    }
    private val prefs = context.getSharedPreferences(
        if (AppDeviceMode.IS_PTZ_APP) "ptz_mobile_control" else PREFS,
        Context.MODE_PRIVATE,
    )
    /** PTZ 앱만: NDI/ONVIF 미리보기 → Visca 로컬 추적. Osmo 빌드는 null. */
    private val ptzTrack: PtzTrackFacade? = AppDeviceMode.createPtzTrack(context) { pan, tilt ->
        sendTrackVisca(pan, tilt)
    }
    /** PTZ ONVIF JPEG 미리보기. Osmo 앱에서는 시작하지 않음. */
    private val onvifPreview: OnvifPreviewRunner? =
        if (AppDeviceMode.IS_PTZ_APP) {
            OnvifPreviewRunner(
                context,
                onFrame = { bmp ->
                    preview = bmp
                    // 생성 직후 콜백이므로 runner의 rtsp는 아래에서 갱신.
                    ptzTrack?.ingestPreview(bmp, bmp.height > bmp.width)
                    bump()
                    onUi()
                },
                onStatus = { note ->
                    onvifNote = note
                    onUi()
                },
            )
        } else {
            null
        }
    @Volatile var ptzUserDraft: String = ""
    @Volatile var ptzPasswordDraft: String = ""
    @Volatile var lastRtspUrl: String? = null
        private set
    @Volatile var onvifHosts: List<OnvifStream.Found> = emptyList()
    @Volatile var onvifSearching: Boolean = false
    /** ONVIF 미리보기 상태 한 줄(driveStatusTitle에 합침). */
    @Volatile var onvifNote: String = ""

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
    init {
        client.onSubjectTrackState = { obj ->
            if (!AppDeviceMode.IS_PTZ_APP) {
                applyRemoteTrackState(obj)
                main.post { onUi() }
            }
        }
    }

    private fun sendTrackVisca(pan: Float, tilt: Float) {
        val host = ptzHostDraft.trim()
        if (host.isEmpty() || isLoopback(host)) return
        if (abs(pan) < 0.02f && abs(tilt) < 0.02f) {
            ViscaClient.stop(host, ptzViscaPort)
            return
        }
        val now = System.currentTimeMillis()
        if (now - lastPtzSent < 60) return
        lastPtzSent = now
        val scale = when (speedTier) {
            0 -> 0.35f
            2 -> 1f
            else -> 0.65f
        }
        ViscaClient.drive(host, ptzViscaPort, pan * scale, tilt * scale, 0f)
    }

    private fun mirrorPtzTrackUi() {
        val t = ptzTrack ?: return
        subjectTracking = t.enabled
        trackPhase = t.phaseName.lowercase()
        trackLocked = t.stickArmed
        val box = t.targetBox
        if (box != null && box.size >= 5) {
            trackHasBox = true
            trackL = box[0]; trackT = box[1]; trackR = box[2]; trackB = box[3]
            trackLocked = box[4] > 0.5f
        } else if (!t.enabled) {
            trackHasBox = false
        }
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
    /** Camera subjectTrackState 미러. */
    @Volatile var trackPhase: String = "idle"
    @Volatile var trackLocked: Boolean = false
    @Volatile var trackHasBox: Boolean = false
    @Volatile var trackL: Float = 0f
    @Volatile var trackT: Float = 0f
    @Volatile var trackR: Float = 0f
    @Volatile var trackB: Float = 0f
    /** head / upperBody / fullBody */
    @Volatile var trackRegion: String = "upperBody"
    /** 뮤뱅 프리셋: 첫 탭으로 강조만 된 칸(3초 안에 같은 칸 다시 탭 = 실행). 저장 안 함. */
    @Volatile var armedComboId: String? = null
        private set
    /** 지금 재생 중인 뮤뱅 콤보. */
    @Volatile var runningComboId: String? = null
        private set
    @Volatile var gimbalName: String = ""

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
    /** 이 연결에서 프레임을 한 번이라도 받았는지 — 받기 전에는 타임아웃으로 칸을 비우지 않음. */
    @Volatile private var sawFrame = false
    private var ndiDownSince = 0L
    private var tcpDownSince = 0L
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
        syncDriveToConnectedCam()
        ptzTrack?.onUi = {
            mirrorPtzTrackUi()
            onUi()
        }
        main.postDelayed(recoveryTick, 3000L)
    }

    /** TCP 살아 있는 동안 NDI만 잠깐 끊김 때 같은 이름 재수신 횟수. */
    private var softNdiRecoveries = 0

    /** 앱 시작·프레임 타임아웃·TCP 끊김: NDI·TCP·Osmo를 즉시 비움(자동 재부착 없음). */
    fun clearStaleConnection(reason: String) {
        val name = ndiName.trim()
        lostNdiName = ""
        lostGone = false
        clearNdi()
        ble.disconnect()
        clearPreview(reason)
        linkNote = if (name.isEmpty()) reason else "$reason · 비움($name)"
        wasOnline = false
        sawFrame = false
        softNdiRecoveries = 0
        ndiDownSince = 0L
        tcpDownSince = 0L
        lastFrameAtMs = 0L
        bump()
        onUi()
    }

    private fun recoveryStep() {
        val name = ndiName.trim()
        if (name.isEmpty()) {
            ndiDownSince = 0L; tcpDownSince = 0L
            wasOnline = false
            return
        }
        val now = System.currentTimeMillis()
        val phone = isPhoneCamNdi(name)
        val online = client.online
        // Camera TCP 온라인→끊김이면 칸을 바로 비움.
        if (phone && wasOnline && !online) {
            wasOnline = false
            clearStaleConnection("카메라 끊김")
            return
        }
        wasOnline = online
        // 프레임을 받은 뒤 끊김. TCP 살아 있으면(짐벌 전환) 같은 이름으로 NDI만 재수신.
        if (sawFrame) {
            val graceMs = if (phone && online) 4000L else 2000L
            val ndiDown = now - lastFrameAtMs > graceMs
            ndiDownSince = if (ndiDown) (if (ndiDownSince == 0L) now else ndiDownSince) else 0L
            if (ndiDownSince != 0L && now - ndiDownSince >= graceMs) {
                if (phone && online && softNdiRecoveries < 2 && name.isNotEmpty()) {
                    softNdiRecoveries += 1
                    ndiDownSince = 0L
                    sawFrame = false
                    reconnectNdiSameName(name)
                    linkNote = "NDI 재수신($softNdiRecoveries) · $name"
                    bump()
                    onUi()
                    return
                }
                clearStaleConnection("신호 없음")
                return
            }
        } else {
            ndiDownSince = 0L
            if (lastFrameAtMs > 0L) softNdiRecoveries = 0
        }
        tcpDownSince = if (phone && !online) (if (tcpDownSince == 0L) now else tcpDownSince) else 0L
        if (tcpDownSince != 0L && now - tcpDownSince >= 3000L) {
            clearStaleConnection("조종 끊김")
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

    fun setRemoteBlackout(on: Boolean) {
        client.sendBlackout(on)
        bump()
        onUi()
    }

    fun toggleRemoteSendPortrait() {
        client.sendSendPortrait(!remoteSendPortrait)
        bump()
        onUi()
    }

    fun tabTitle(): String {
        // 메인·탭에 IP 안 보임. ONVIF면 「PTZ」, NDI면 카메라 이름.
        if (onvifPreview?.activeHost.orEmpty().isNotBlank()) return "PTZ"
        val raw = ndiName.trim()
        if (raw.isEmpty()) return "카메라"
        return displayCamName(raw)
    }

    fun onvifPreviewHost(): String = onvifPreview?.activeHost.orEmpty()

    /** NDI 목록에 이 이름이 있는지(MainActivity가 브라우저로 채움). */
    @Volatile var sourceListed: ((String) -> Boolean)? = null
    /** 예전에 쓰던 자동 재부착용. 지금은 잔존 연결 방지로 비움만 함. */
    @Volatile private var lostNdiName = ""
    @Volatile private var lostGone = false

    fun selectNdi(name: String) {
        if (isLoopback(name)) return
        // 새 기기만: 이전 수신·TCP·ONVIF를 끊고 붙임.
        onvifPreview?.stop()
        lastRtspUrl = null
        stopReceiving()
        phoneCamBinder?.stop()
        client.disconnect()
        remoteBleStatus = ""
        gimbalName = ""
        remoteNdiName = ""
        lostNdiName = ""
        lostGone = false
        sawFrame = false
        lastFrameAtMs = 0L
        ndiDownSince = 0L
        ndiName = name
        prefs.edit().putString(nameKey(), name).apply()
        startReceiving(name)
        // 저장 driveKind보다 연결된 카메라 종류가 우선(폰↔PTZ 엇갈림 방지).
        syncDriveToConnectedCam()
        if (AppDeviceMode.IS_PTZ_APP) enablePtzTrackOnConnect()
        bump()
        onUi()
    }

    /** 카메라 시트에서 PTZ(ONVIF) 고름. */
    fun selectOnvifHost(host: String) {
        val clean = host.trim()
        if (clean.isEmpty() || isLoopback(clean)) return
        stopReceiving()
        phoneCamBinder?.stop()
        client.disconnect()
        ndiName = ""
        prefs.edit().remove(nameKey()).apply()
        remoteBleStatus = ""
        gimbalName = ""
        remoteNdiName = ""
        clearPreview("ONVIF")
        ptzHostDraft = clean
        prefs.edit().putString(driveKey() + "_host", clean).apply()
        driveKind = DriveKind.PTZ
        onvifPreview?.start(clean, ptzUserDraft, ptzPasswordDraft)
        // resolve 비동기 — 잠시 뒤 URL 반영
        main.postDelayed({
            lastRtspUrl = onvifPreview?.rtspUrl
            onUi()
        }, 800)
        onvifNote = "PTZ · ONVIF"
        enablePtzTrackOnConnect()
        bump()
        onUi()
    }

    /** 연결되면 앱 Vision 추적 자동 ON(카메라 본체 추적 아님). */
    private fun enablePtzTrackOnConnect() {
        if (!AppDeviceMode.IS_PTZ_APP || driveKind != DriveKind.PTZ) return
        val host = ptzHostDraft.trim()
        if (host.isEmpty() || isLoopback(host)) return
        val track = ptzTrack ?: return
        if (!track.enabled) {
            track.setEnabled(true)
            mirrorPtzTrackUi()
            linkNote = "PTZ 추적 ON · 연결"
        }
    }

    fun refreshOnvifHosts(done: (() -> Unit)? = null) {
        if (!AppDeviceMode.IS_PTZ_APP || onvifSearching) {
            done?.invoke()
            return
        }
        onvifSearching = true
        OnvifStream.discoverAsync("192.168.10.203") { list ->
            onvifHosts = list
            onvifSearching = false
            main.post {
                onUi()
                done?.invoke()
            }
        }
    }

    fun savePtzCredentials() {
        val host = ptzHostDraft.trim()
        if (host.isEmpty()) return
        OnvifStream.saveCredentials(context, host, ptzUserDraft, ptzPasswordDraft)
        if (onvifPreview?.isRunning() == true || onvifPreview?.activeHost == host) {
            selectOnvifHost(host)
        }
    }

    fun clearNdi() {
        cancelCombo()
        onvifPreview?.stop()
        lastRtspUrl = null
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

    /** TCP·칸 이름은 유지하고 NDI 수신만 다시 붙임(짐벌 전환·캡처 인터럽트). */
    private fun reconnectNdiSameName(name: String) {
        stopReceiving()
        clearPreview("NDI 재수신")
        startReceiving(name)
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
        // PTZ 앱: Visca 고정(미리보기만 토글 없음). Osmo Control은 기존대로.
        driveKind = if (AppDeviceMode.IS_PTZ_APP) DriveKind.PTZ else kind
        saveDrive()
        bump()
        onUi()
    }

    /**
     * NDI 이름 → 폰캠(Osmo) / 확실 PTZ만 Visca / 그 외 미리보기.
     * 「폰캠 아니면 PTZ」 금지.
     */
    fun syncDriveToConnectedCam() {
        if (AppDeviceMode.IS_PTZ_APP) {
            if (driveKind != DriveKind.PTZ) {
                driveKind = DriveKind.PTZ
                saveDrive()
            }
            return
        }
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

    /** 속도 3단 표를 고를 기종. 직접 BLE면 연결 기종 · 폰캠 경유면 gimbalKind 우선·이름 감지. */
    fun osmoKind(): OsmoMobileKind {
        // Control은 로컬 GATT를 끊고 폰캠 TCP로 보냄. OSMO 칸도 Camera gimbalKind를 써야 함.
        // 예전엔 OSMO 칸이 끊긴 로컬 BLE(unknown)를 읽어 BASE 표만 나감 → OM4가 느리고 OM7 3단이 안 갈림.
        if (isPhoneCamNdi() || client.online) {
            return OsmoStickSpeed.kindForRelay(client.remoteGimbalKind, client.remoteGimbal.ifBlank { gimbalName })
        }
        if (driveKind == DriveKind.OSMO) {
            if (ble.linkedKind != OsmoMobileKind.UNKNOWN) return ble.linkedKind
            return OsmoMobileKind.detect(ble.linkedName) ?: OsmoMobileKind.UNKNOWN
        }
        return OsmoStickSpeed.kindForRelay(client.remoteGimbalKind, client.remoteGimbal.ifBlank { gimbalName })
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
            DriveKind.PTZ -> when {
                onvifNote.isNotBlank() -> onvifNote
                else -> {
                    val h = ptzHostDraft.trim()
                    if (h.isEmpty() || isLoopback(h)) "PTZ · IP 미입력" else "PTZ · Visca"
                }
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
        cancelCombo()
        ptzTrack?.noteManualStick(pan, tilt, yaw)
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
        cancelCombo()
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
        cancelCombo()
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
        cancelCombo()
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

    // ---- 뮤직뱅크 프리셋(지금 화각 → 콤보 → 같은 화각) ----

    /** 같은 칸을 ARM_WINDOW_MS 안에 두 번 눌러야 실행. 첫 탭은 칸 강조만(안내 문구 없음). */
    fun tapCombo(id: String) {
        val now = System.currentTimeMillis()
        if (armedComboId == id && now - armedAtMs <= ARM_WINDOW_MS) {
            armedComboId = null
            runCombo(id)
            onUi()
            return
        }
        armedComboId = id
        armedAtMs = now
        main.postDelayed({
            if (armedComboId == id && armedAtMs == now) {
                armedComboId = null
                onUi()
            }
        }, ARM_WINDOW_MS)
        onUi()
    }

    private fun runCombo(id: String) {
        val combo = MusicBankCombo.byId(id) ?: return
        if (driveKind == DriveKind.PREVIEW) return
        cancelCombo()
        // recenter 점프 금지 — 콤보 궤적(합 0)이 시작점으로 자연 마무리(준 2026-12-15).
        // 패드를 막 놓은 직후면 정지 프레임이 다 나갈 때까지 잠깐 기다림.
        val settleMs = 350L
        comboZoomStart = zoomFactor
        runningComboId = id
        val token = ++comboToken
        main.postDelayed({ comboStep(token, combo, 0, 1f) }, settleMs)
        onUi()
    }

    private fun comboStep(token: Int, combo: MusicBankCombo.Combo, idx: Int, zFrom: Float) {
        if (token != comboToken) return
        if (idx >= combo.steps.size) {
            finishCombo()
            return
        }
        val s = combo.steps[idx]
        val zooming = abs(s.z - zFrom) > 0.001f
        val ptzZoom = if (driveKind == DriveKind.PTZ && zooming) (if (s.z > zFrom) 0.7f else -0.7f) else 0f
        sendAxes(s.p, s.t, s.r, ptzZoom)
        val durMs = (s.d * 1000).toLong().coerceAtLeast(1L)
        if (zooming && (driveKind == DriveKind.OSMO || driveKind == DriveKind.TCP)) {
            val startMs = System.currentTimeMillis()
            val tick = object : Runnable {
                override fun run() {
                    if (token != comboToken) return
                    val f = ((System.currentTimeMillis() - startMs).toFloat() / durMs).coerceIn(0f, 1f)
                    sendComboZoom(zFrom + (s.z - zFrom) * f)
                    if (f < 1f) main.postDelayed(this, COMBO_ZOOM_TICK_MS)
                }
            }
            tick.run()
        }
        main.postDelayed({ comboStep(token, combo, idx + 1, s.z) }, durMs)
    }

    /** 콤보 끝: 속도 0으로 자연 정지 → 줌만 시작 배율. recenter(홈 점프) 금지. */
    private fun finishCombo() {
        sendDeadman()
        main.postDelayed({
            sendDeadman()
            runningComboId = null
            sendComboZoom(1f)
            onUi()
        }, 200L)
    }

    /** 줌 배율 = 콤보 시작 배율 × mul. 매 틱 화면 갱신은 안 함(무거움). */
    private fun sendComboZoom(mul: Float) {
        if (driveKind != DriveKind.OSMO && driveKind != DriveKind.TCP) return
        zoomFactor = (comboZoomStart * mul).coerceIn(1f, 6f)
        if (client.online && isPhoneCamNdi()) client.setZoom(zoomFactor)
    }

    /** 재생 중이면 멈추고 줌만 시작 배율로 되돌림(이동은 손으로 이어서 하므로 홈 안 보냄). */
    private fun cancelCombo() {
        comboToken++
        if (runningComboId == null) return
        runningComboId = null
        sendComboZoom(1f)
    }

    private var armedAtMs = 0L
    private var comboToken = 0
    private var comboZoomStart = 1f

    /**
     * 피사체추적 토글. 녹색=`subjectTracking` ON(UI).
     * Camera Vision→stick. Follow(1) 금지(홈 위 밀림 · 준 TF75).
     */
    fun toggleSubjectTracking() {
        if (AppDeviceMode.IS_PTZ_APP && driveKind == DriveKind.PTZ) {
            val host = ptzHostDraft.trim()
            if (host.isEmpty() || isLoopback(host)) {
                linkNote = "PTZ IP를 먼저 입력"
                onUi()
                return
            }
            val track = ptzTrack
            if (track == null) {
                linkNote = "PTZ 추적 엔진 없음"
                onUi()
                return
            }
            track.armOrDisable()
            mirrorPtzTrackUi()
            val hasFrame = preview != null
            linkNote = when {
                !track.enabled -> "PTZ 추적 끔 · Visca 정지"
                track.stickArmed -> "PTZ 추적 LOCKED · Visca"
                !hasFrame -> "PTZ 추적 ON · 미리보기 오면 인식"
                else -> "PTZ 추적 ON · 탭/잠금"
            }
            onUi()
            return
        }
        when (driveKind) {
            DriveKind.OSMO, DriveKind.TCP -> {
                // OFF→ON(주황)→LOCKED(중앙 시드 탭)→OFF (준 TF85: 초록 전환 실패).
                if (subjectTracking) {
                    if (!trackLocked) {
                        subjectTrackTap(0.5f, 0.42f)
                        return
                    }
                    subjectTracking = false
                    if (client.online && isPhoneCamNdi()) {
                        client.setSubjectTrack(false)
                    }
                    clearTrackBox()
                    linkNote = "피사체추적 끔 · Camera에 요청"
                } else {
                    subjectTracking = true
                    if (client.online && isPhoneCamNdi()) {
                        client.setSubjectTrack(true)
                    }
                    trackPhase = "hunting"
                    trackLocked = false
                    seedGuideBox()
                    linkNote = "피사체추적 ON · 인식·탭으로 잠금"
                }
            }
            else -> linkNote = "추적은 Osmo·폰경유만"
        }
        onUi()
    }

    /** Control NDI 미리보기 탭 → Camera Vision(또는 PTZ 로컬 Vision). */
    fun subjectTrackTap(nx: Float, ny: Float) {
        if (!subjectTracking) return
        val x = nx.coerceIn(0f, 1f)
        val y = ny.coerceIn(0f, 1f)
        if (AppDeviceMode.IS_PTZ_APP && driveKind == DriveKind.PTZ) {
            ptzTrack?.tap(x, y)
            mirrorPtzTrackUi()
            linkNote = "PTZ 추적 탭 · LOCKED"
            onUi()
            return
        }
        if (!(driveKind == DriveKind.OSMO || driveKind == DriveKind.TCP)) return
        if (client.online && isPhoneCamNdi()) {
            client.sendSubjectTrackTap(x, y)
        }
        trackPhase = "locked"
        trackLocked = true
        seedBoxAround(x, y)
        linkNote = "추적 탭 · Camera에 보냄"
        onUi()
    }

    fun setSubjectTrackRegion(region: String) {
        trackRegion = when (region) {
            "head", "upperBody", "fullBody" -> region
            else -> "upperBody"
        }
        if (AppDeviceMode.IS_PTZ_APP) {
            ptzTrack?.applyRegionKey(trackRegion)
            mirrorPtzTrackUi()
            linkNote = "추적구역 $trackRegion"
            onUi()
            return
        }
        if (client.online && isPhoneCamNdi()) {
            client.sendSubjectTrackRegion(trackRegion)
        }
        if (subjectTracking) {
            seedGuideBox()
        }
        linkNote = "추적구역 $trackRegion"
        onUi()
    }

    private fun applyRemoteTrackState(obj: JSONObject) {
        val on = obj.optBoolean("on", obj.optInt("on", 0) != 0)
        subjectTracking = on
        trackPhase = obj.optString("phase", if (on) "hunting" else "idle")
        trackLocked = obj.optBoolean("locked", obj.optInt("locked", 0) != 0)
        val region = obj.optString("region", "")
        if (region == "head" || region == "upperBody" || region == "fullBody") {
            trackRegion = region
        }
        if (obj.has("l") && obj.has("t") && obj.has("r") && obj.has("b")) {
            val l = obj.optDouble("l").toFloat()
            val t = obj.optDouble("t").toFloat()
            val r = obj.optDouble("r").toFloat()
            val b = obj.optDouble("b").toFloat()
            if (r > l && b > t) {
                trackL = l
                trackT = t
                trackR = r
                trackB = b
                trackHasBox = true
            }
        } else if (!on) {
            clearTrackBox()
        }
    }

    private fun clearTrackBox() {
        trackPhase = "idle"
        trackLocked = false
        trackHasBox = false
    }

    private fun seedGuideBox() {
        seedBoxAround(0.5f, 0.42f)
    }

    private fun seedBoxAround(nx: Float, ny: Float) {
        val (hw, hh) = when (trackRegion) {
            "head" -> 0.07f to 0.10f
            "fullBody" -> 0.13f to 0.36f
            else -> 0.11f to 0.22f
        }
        trackL = (nx - hw).coerceIn(0f, 1f)
        trackT = (ny - hh * 0.35f).coerceIn(0f, 1f)
        trackR = (nx + hw).coerceIn(0f, 1f)
        trackB = (ny + hh * 0.65f).coerceIn(0f, 1f)
        trackHasBox = true
    }

    fun nudgeZoom(delta: Float) {
        when (driveKind) {
            DriveKind.PREVIEW -> return
            DriveKind.OSMO, DriveKind.TCP -> {
                applyZoom((zoomFactor + delta).coerceIn(1f, 6f))
            }
            DriveKind.PTZ -> {
                applyZoom(zoomFactor + if (delta >= 0) 0.25f else -0.25f)
            }
        }
        onUi()
    }

    /**
     * 세로 슬라이더.
     * Osmo/TCP = Camera 디지털 줌. PTZ = Visca 절대 줌 비율(1…6 → 0…1).
     */
    fun applyZoom(factor: Float) {
        val next = factor.coerceIn(1f, 6f)
        when (driveKind) {
            DriveKind.OSMO, DriveKind.TCP -> {
                zoomFactor = next
                if (ndiName.isNotBlank() && client.online && !tcpMatchesHint(ndiName)) {
                    linkNote = "줌 차단 · 다른 Camera → 재바인딩"
                    bindPhoneCamControl(ndiName, force = true)
                    onUi()
                    return
                }
                if (client.online) client.setZoom(zoomFactor)
            }
            DriveKind.PTZ -> {
                zoomFactor = next
                sendPtzAbsoluteZoom(next)
            }
            DriveKind.PREVIEW -> Unit
        }
        onUi()
    }

    /** 절대 줌은 손 떼도 비율 고정. 연속 줌 stop 안 함. */
    fun endZoomFader() {
        // no-op for absolute Visca Direct Zoom
    }

    @Volatile private var lastPtzAbsZoomAtMs = 0L
    @Volatile private var lastPtzAbsZoomNorm = -1f

    /** UI 1…6 → Visca Direct Zoom 0…1 (`81 01 04 47`). */
    private fun sendPtzAbsoluteZoom(factor: Float) {
        val host = ptzHostDraft.trim()
        if (host.isEmpty() || isLoopback(host)) return
        val norm = ((factor.coerceIn(1f, 6f) - 1f) / 5f)
        val now = System.currentTimeMillis()
        if (kotlin.math.abs(norm - lastPtzAbsZoomNorm) < 0.008f && now - lastPtzAbsZoomAtMs < 250L) {
            return
        }
        if (now - lastPtzAbsZoomAtMs < 80L && kotlin.math.abs(norm - lastPtzAbsZoomNorm) < 0.04f) {
            return
        }
        lastPtzAbsZoomAtMs = now
        lastPtzAbsZoomNorm = norm
        ViscaClient.zoomAbsolute(host, ptzViscaPort, norm)
    }

    fun snapshotJson(): JSONObject {
        return JSONObject()
            .put("ndiName", ndiName)
            .put("driveKind", driveKind.raw)
            .put("ptzHost", ptzHostDraft)
            .put("ptzViscaPort", ptzViscaPort)
            .put("ipDraft", scrubHost(ipDraft))
            .put("speedTier", speedTier)
            .put("selectedMode", selectedMode)
            .put("gimbalNameHint", gimbalName)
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
            while (recvRunning.get()) {
                val bmp = try {
                    NdiNative.nativeRecvCaptureBitmap(handle, 80)
                } catch (_: Exception) {
                    null
                }
                if (bmp == null) {
                    val now = System.currentTimeMillis()
                    // 1초 무프레임 → 마지막 프레임을 남기지 않음(잔상 금지).
                    if (now - lastFrameMs >= 1000L && preview != null) {
                        main.post { clearPreview("NDI 신호 없음") }
                    }
                    // 죽은 이름에 재연결하지 않음 — recoveryStep이 프레임 끊긴 뒤 칸을 비움.
                    try {
                        Thread.sleep(40)
                    } catch (_: InterruptedException) {
                        break
                    }
                    continue
                }
                lastFrameMs = System.currentTimeMillis()
                lastFrameAtMs = lastFrameMs
                sawFrame = true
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
                // ONVIF 미리보기가 돌면 NDI 프레임은 추적에 안 씀.
                if (AppDeviceMode.IS_PTZ_APP && onvifPreview?.isRunning() != true) {
                    ptzTrack?.ingestPreview(bmp, bmp.height > bmp.width)
                }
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
        onvifPreview?.stop()
        stopReceiving()
        client.disconnect()
        ble.disconnect()
        ptzTrack?.close()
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

    private fun load() {
        ndiName = scrubHost(prefs.getString(nameKey(), "").orEmpty()).let {
            // ndi names aren't hosts — only strip loopback labels
            if (isLoopback(it)) "" else prefs.getString(nameKey(), "").orEmpty().trim()
        }
        if (isLoopback(ndiName)) ndiName = ""
        ipDraft = scrubHost(prefs.getString(ipKey(), "").orEmpty())
        driveKind = if (AppDeviceMode.IS_PTZ_APP) {
            DriveKind.PTZ
        } else {
            DriveKind.fromRaw(prefs.getString(driveKey(), null))
        }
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
        // 예전 기록형 프리셋(뮤뱅 프리셋으로 교체됨) 저장분 정리.
        prefs.edit().remove("[로닌컨트롤]_ndi_ctrl_presets_$index").apply()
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

    private fun nameKey() =
        if (AppDeviceMode.IS_PTZ_APP) "[로닌컨트롤]_ptz_ctrl_slot${index}_ndi"
        else "[로닌컨트롤]_ndi_ctrl_slot${index}_ndi"
    private fun ipKey() =
        if (AppDeviceMode.IS_PTZ_APP) "[로닌컨트롤]_ptz_ctrl_slot${index}_host"
        else "[로닌컨트롤]_ndi_ctrl_slot${index}_host"
    private fun driveKey() =
        if (AppDeviceMode.IS_PTZ_APP) "[로닌컨트롤]_ptz_ctrl_drive_$index"
        else "[로닌컨트롤]_ndi_ctrl_drive_$index"

    companion object {
        const val PREFS = "ndi_mobile_control"
        private const val ARM_WINDOW_MS = 3000L
        private const val COMBO_ZOOM_TICK_MS = 40L
        /** 스틸 셔터음. 기본 ON. Control 설정에서 OFF. */
        const val SHUTTER_SOUND_KEY = "[로닌컨트롤]_shutter_sound"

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
