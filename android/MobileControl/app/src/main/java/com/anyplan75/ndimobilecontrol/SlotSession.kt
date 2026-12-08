package com.anyplan75.ndimobilecontrol

import android.content.Context
import android.graphics.Bitmap
import android.os.Handler
import android.os.Looper
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.Executors
import java.util.concurrent.Future
import java.util.concurrent.atomic.AtomicBoolean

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
        /** Control ↔ Osmo 직접 BLE(근거리). */
        OSMO("Osmo 직접 BLE", "BLE"),
        /** Control ↔ 폰 Camera TCP ↔ 폰의 Osmo(거리·WiFi). */
        TCP("Osmo 폰 경유", "WiFi"),
        PTZ("Visca PTZ", "PTZ"),
        ;

        companion object {
            fun fromRaw(raw: String?): DriveKind = when (raw) {
                "Osmo BLE", "Osmo 직접 BLE" -> OSMO
                "Camera TCP", "Osmo 폰 경유" -> TCP
                else -> entries.firstOrNull { it.raw == raw } ?: PREVIEW
            }
        }
    }

    data class PosePreset(val id: String, var title: String, var note: String)

    private val main = Handler(Looper.getMainLooper())
    private val recvExec = Executors.newSingleThreadExecutor { r ->
        Thread(r, "ndi.ctrl.recv.$index").apply { isDaemon = true }
    }
    private val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    val client = ControlClient { msg ->
        linkNote = scrubText(msg)
        main.post { onUi() }
    }
    val ble = BleGimbal(context).also { b ->
        b.onChange = {
            // writing 깜빡임 무시. BLE 준비 시 Osmo 경로만 살림(TCP 유지).
            if (b.phase != BleGimbal.Phase.WRITING) {
                if (b.isDriveReady && driveKind != DriveKind.OSMO && driveKind != DriveKind.TCP) {
                    driveKind = DriveKind.OSMO
                    saveDrive()
                }
                main.post { onUi() }
            }
        }
    }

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
    @Volatile var selectedPresetId: String? = null
    @Volatile var gimbalName: String = ""
    /** 피사체추적 UI 상태(Follow+가운데). ActiveTrack 전용 프레임 없음. */
    @Volatile var subjectTracking: Boolean = false
        private set
    /** 디지털 줌 배율 1…6 (TCP→Camera · BLE는 UI만). */
    @Volatile var zoomFactor: Float = 1f
    /** 가로(false)·세로(true) 송출 요청 표시. */
    @Volatile var portraitSend: Boolean = false

    var presets: MutableList<PosePreset> = defaultPresets(8)
        private set

    private var recvHandle: Long = 0
    private val recvRunning = AtomicBoolean(false)
    private var recvLoop: Future<*>? = null
    private var frameSkip = 0
    private var lastUiMs = 0L
    private var lastPtzSent = 0L

    var onSettingsChanged: (() -> Unit)? = null

    init {
        load()
        scrubJunk()
        ensurePresetCount(8)
        syncDriveToConnectedCam()
    }

    fun tabTitle(): String {
        val raw = ndiName.trim()
        if (raw.isEmpty()) return "카메라"
        return displayCamName(raw)
    }

    fun selectNdi(name: String) {
        if (isLoopback(name)) return
        ndiName = name
        prefs.edit().putString(nameKey(), name).apply()
        startReceiving(name)
        // 저장 driveKind보다 연결된 카메라 종류가 우선(폰↔PTZ 엇갈림 방지).
        syncDriveToConnectedCam()
        bump()
        onUi()
    }

    fun clearNdi() {
        stopReceiving()
        ndiName = ""
        prefs.edit().remove(nameKey()).apply()
        client.disconnect()
        linkNote = ""
        syncDriveToConnectedCam()
        bump()
        onUi()
    }

    fun applyDriveKind(kind: DriveKind) {
        driveKind = kind
        if (kind != DriveKind.OSMO && kind != DriveKind.TCP) {
            subjectTracking = false
        }
        saveDrive()
        bump()
        onUi()
    }

    /** BLE/WiFi 칩 — Osmo 연결 방식만(NDI와 무관). */
    fun setOsmoLink(kind: DriveKind) {
        if (kind != DriveKind.OSMO && kind != DriveKind.TCP) return
        applyDriveKind(kind)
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

    private fun speedZoom(): Float = when (speedTier) {
        0 -> 0.25f
        2 -> 0.9f
        else -> 0.5f
    }

    /** 세로 줌 +/−. Osmo/폰=디지털 줌, PTZ=Visca 연속 줌. */
    fun nudgeZoom(delta: Float) {
        when (driveKind) {
            DriveKind.PREVIEW -> return
            DriveKind.OSMO, DriveKind.TCP -> {
                zoomFactor = (zoomFactor + delta).coerceIn(1f, 6f)
                applyZoomToBackend()
            }
            DriveKind.PTZ -> {
                val z = if (delta >= 0) speedZoom() else -speedZoom()
                setAxes(0f, 0f, 0f, z)
            }
        }
        onUi()
    }

    /** 페이더로 고른 줌 배율 적용. */
    fun applyZoomFactor() {
        when (driveKind) {
            DriveKind.PREVIEW -> return
            DriveKind.OSMO, DriveKind.TCP -> applyZoomToBackend()
            DriveKind.PTZ -> Unit
        }
        onUi()
    }

    private fun applyZoomToBackend() {
        val z = zoomFactor.coerceIn(1f, 6f)
        zoomFactor = z
        when (driveKind) {
            DriveKind.TCP -> client.setControl(JSONObject().put("zoom", z.toDouble()))
            DriveKind.OSMO -> {
                // 직접 BLE에는 폰 디지털 줌 채널 없음 · 배율만 보관.
            }
            else -> Unit
        }
    }

    /** Camera 호스트에 가로↔세로 송출 전환 요청. */
    fun togglePortrait() {
        portraitSend = !portraitSend
        if (driveKind == DriveKind.TCP) {
            client.setControl(JSONObject().put("portrait", if (portraitSend) 1 else 0))
        }
        linkNote = scrubText(if (portraitSend) "세로 송출 요청" else "가로 송출 요청")
        bump()
        onUi()
    }

    val osmoPairLine: String
        get() {
            if (ble.isDriveReady) {
                val n = ble.linkedName.trim().ifEmpty { gimbalName.trim() }
                return "연결됨 · ${if (n.isEmpty()) "Osmo" else n}"
            }
            return when (ble.phase) {
                BleGimbal.Phase.SCANNING -> if (ble.seen.isNotEmpty()) "목록 탭" else "스캔 중"
                BleGimbal.Phase.CONNECTING -> "연결 중"
                BleGimbal.Phase.FAILED -> "실패 · 다시 스캔"
                else -> "끊김"
            }
        }

    /** 폰 경유(TCP) Osmo 한 줄. */
    val wifiOsmoLine: String
        get() {
            val note = linkNote
            return when {
                note.contains("온라인") || client.isOnline -> {
                    val g = gimbalName.trim()
                    "WiFi · 연결됨 · ${if (g.isEmpty()) "Osmo" else g}"
                }
                note.contains("연결 중") -> "WiFi · 연결 중"
                note.contains("찾는") || note.contains("발견") -> "WiFi · 폰 찾는 중"
                note.contains("실패") -> "WiFi · Osmo 실패"
                note.contains("오프라인") || note.isEmpty() -> "WiFi · 끊김"
                else -> "WiFi · $note"
            }
        }

    val pathStatusLine: String
        get() = when (driveKind) {
            DriveKind.OSMO -> osmoPairLine
            DriveKind.TCP -> wifiOsmoLine
            DriveKind.PTZ -> {
                val h = ptzHostDraft.trim()
                if (h.isEmpty() || isLoopback(h)) "PTZ · IP 없음" else "PTZ · $h"
            }
            DriveKind.PREVIEW -> "Osmo: BLE 또는 WiFi 선택"
        }

    val pathActionLabel: String
        get() = when (driveKind) {
            DriveKind.OSMO -> "페어"
            DriveKind.TCP -> "연결"
            DriveKind.PTZ -> "IP"
            DriveKind.PREVIEW -> "선택"
        }

    val driveStatusTitle: String
        get() = pathStatusLine

    val driveStatusReady: Boolean
        get() = when (driveKind) {
            DriveKind.PREVIEW -> false
            DriveKind.OSMO -> ble.isDriveReady
            DriveKind.TCP -> linkNote.contains("온라인") || client.isOnline
            DriveKind.PTZ -> {
                val h = ptzHostDraft.trim()
                h.isNotEmpty() && !isLoopback(h)
            }
        }

    val osmoActionsEnabled: Boolean
        get() = driveKind == DriveKind.OSMO || driveKind == DriveKind.TCP

    fun connectFromDraft() {
        val host = scrubHost(ipDraft)
        if (host.isEmpty()) {
            linkNote = "IP 없음"
            onUi()
            return
        }
        ipDraft = host
        prefs.edit().putString(ipKey(), host).apply()
        client.connect(host)
        bump()
    }

    fun setAxes(pan: Float, tilt: Float, yaw: Float, zoom: Float) {
        when (driveKind) {
            DriveKind.PREVIEW -> Unit
            DriveKind.OSMO -> ble.setStick(pan, tilt, yaw)
            DriveKind.TCP -> client.setStick(pan, tilt, yaw)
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
        when (driveKind) {
            DriveKind.PREVIEW -> Unit
            DriveKind.OSMO -> ble.deadman()
            DriveKind.TCP -> client.deadman()
            DriveKind.PTZ -> ViscaClient.stop(ptzHostDraft.trim(), ptzViscaPort)
        }
    }

    fun panicStop() {
        when (driveKind) {
            DriveKind.PREVIEW -> Unit
            DriveKind.OSMO -> ble.panicStop()
            DriveKind.TCP -> client.deadman()
            DriveKind.PTZ -> ViscaClient.stop(ptzHostDraft.trim(), ptzViscaPort)
        }
    }

    fun recenter() {
        when (driveKind) {
            DriveKind.PREVIEW -> Unit
            DriveKind.OSMO -> ble.recenter()
            DriveKind.TCP -> client.recenter()
            DriveKind.PTZ -> ViscaClient.home(ptzHostDraft.trim(), ptzViscaPort)
        }
    }

    fun setMode(mode: Int) {
        subjectTracking = false
        selectedMode = mode.coerceIn(0, 2)
        when (driveKind) {
            DriveKind.OSMO -> ble.setMode(selectedMode)
            DriveKind.TCP -> client.sendMode(selectedMode)
            else -> Unit
        }
        bump()
        onUi()
    }

    /** 피사체추적 토글 · Follow(1)+가운데 기준. */
    fun toggleSubjectTracking() {
        if (!osmoActionsEnabled) return
        if (subjectTracking) {
            subjectTracking = false
            setMode(0)
            return
        }
        subjectTracking = true
        selectedMode = 1
        when (driveKind) {
            DriveKind.OSMO -> ble.setMode(1)
            DriveKind.TCP -> {
                client.sendMode(1)
                client.setControl(
                    JSONObject().put("track", 1).put("trackCenter", 1),
                )
            }
            else -> Unit
        }
        bump()
        onUi()
    }

    /** 스틸 요청(폰 카메라). BLE 셔터 아님. */
    fun captureStill() {
        if (!osmoActionsEnabled) return
        if (driveKind == DriveKind.TCP) {
            client.setControl(JSONObject().put("still", 1))
        }
        linkNote = scrubText("스틸 요청 · 폰 카메라")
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
        selectedPresetId = id
        savePresets()
        bump()
        onUi()
    }

    fun clearPreset(id: String) {
        val i = presets.indexOfFirst { it.id == id }
        if (i < 0) return
        presets[i].note = "빈 자리"
        presets[i].title = "P${i + 1}"
        if (selectedPresetId == id) selectedPresetId = null
        savePresets()
        bump()
        onUi()
    }

    fun recallPreset(id: String) {
        selectedPresetId = id
        recenter()
        onUi()
    }

    fun ensurePresetCount(count: Int) {
        if (presets.size > count) {
            presets = presets.take(count).toMutableList()
            savePresets()
            return
        }
        if (presets.size >= count) return
        val start = presets.size + 1
        for (i in start..count) {
            presets.add(PosePreset("p$i", "P$i", "빈 자리"))
        }
        savePresets()
    }

    fun snapshotJson(): JSONObject {
        val arr = JSONArray()
        for (p in presets) {
            arr.put(JSONObject().put("id", p.id).put("title", p.title).put("note", p.note))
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
        speedTier = o.optInt("speedTier", 1).coerceIn(0, 2)
        selectedMode = o.optInt("selectedMode", 1).coerceIn(0, 2)
        gimbalName = o.optString("gimbalNameHint")
        selectedPresetId = o.optString("selectedPresetId").ifEmpty { null }
        val arr = o.optJSONArray("presets")
        if (arr != null && arr.length() > 0) {
            presets = mutableListOf()
            for (i in 0 until arr.length()) {
                val p = arr.getJSONObject(i)
                presets.add(
                    PosePreset(
                        p.optString("id", "p${i + 1}"),
                        p.optString("title", "P${i + 1}"),
                        p.optString("note", "빈 자리"),
                    ),
                )
            }
        }
        ensurePresetCount(8)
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
        if (driveKind == DriveKind.TCP && ipDraft.isNotEmpty()) connectFromDraft()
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
            while (recvRunning.get()) {
                val bmp = try {
                    NdiNative.nativeRecvCaptureBitmap(handle, 80)
                } catch (_: Exception) {
                    null
                }
                if (bmp == null) {
                    try {
                        Thread.sleep(40)
                    } catch (_: InterruptedException) {
                        break
                    }
                    continue
                }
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
                    onUi()
                }
            }
            if (handle != 0L) NdiNative.nativeRecvDestroy(handle)
            if (recvHandle == handle) recvHandle = 0
        }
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
            arr.put(JSONObject().put("id", p.id).put("title", p.title).put("note", p.note))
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
        speedTier = prefs.getInt(driveKey() + "_speed", 1).coerceIn(0, 2)
        val raw = prefs.getString(presetsKey(), null)
        if (!raw.isNullOrBlank()) {
            try {
                val arr = JSONArray(raw)
                if (arr.length() > 0) {
                    presets = mutableListOf()
                    for (i in 0 until arr.length()) {
                        val o = arr.getJSONObject(i)
                        presets.add(
                            PosePreset(
                                o.optString("id", "p${i + 1}"),
                                o.optString("title", "P${i + 1}"),
                                o.optString("note", "빈 자리"),
                            ),
                        )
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

        fun displayCamName(raw: String): String {
            val t = raw.trim()
            if (isLoopback(t)) return "카메라"
            val open = t.lastIndexOf('(')
            val close = t.lastIndexOf(')')
            if (open >= 0 && close > open) {
                val inner = t.substring(open + 1, close).trim()
                if (inner.isNotEmpty()) return inner.take(18)
            }
            return t.take(18)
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
