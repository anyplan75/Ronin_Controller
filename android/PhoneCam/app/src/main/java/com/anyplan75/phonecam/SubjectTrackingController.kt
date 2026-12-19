package com.anyplan75.phonecam

import android.content.Context
import android.content.SharedPreferences
import org.json.JSONObject
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

/** 추적 구역 3단 — 탭·오버레이·조준 중심이 이 영역 기준. */
enum class SubjectTrackRegion(val key: String, val titleKo: String) {
    HEAD("head", "머리"),
    UPPER_BODY("upperBody", "상반신"),
    FULL_BODY("fullBody", "몸전체");

    companion object {
        fun fromKey(raw: String?): SubjectTrackRegion =
            entries.firstOrNull { it.key == raw } ?: UPPER_BODY
    }
}

/** 얼굴(또는 시드) 박스 → 머리/상반신/몸전체 정규화 사각형. */
object SubjectTrackRegionBox {
    data class Rect(val left: Float, val top: Float, val right: Float, val bottom: Float) {
        val midX: Float get() = (left + right) * 0.5f
        val midY: Float get() = (top + bottom) * 0.5f
        val width: Float get() = max(0f, right - left)
        val height: Float get() = max(0f, bottom - top)
    }

    fun fromDetection(
        left: Float,
        top: Float,
        right: Float,
        bottom: Float,
        region: SubjectTrackRegion,
        frameAspect: Float = LANDSCAPE_ASPECT,
    ): Rect {
        val l = min(left, right).coerceIn(0f, 1f)
        val t = min(top, bottom).coerceIn(0f, 1f)
        val r = max(left, right).coerceIn(0f, 1f)
        val b = max(top, bottom).coerceIn(0f, 1f)
        val fw = max(0.01f, r - l)
        val fh = max(0.01f, b - t)
        return when (region) {
            SubjectTrackRegion.HEAD -> {
                // 머리만. 얼굴보다 큰 박스는 위쪽 머리로 자른 뒤 조금만 감싼다.
                val head = headSource(l, t, fw, fh, frameAspect)
                expand(head.left, head.top, head.width, head.height, 1.02f, 1.04f, 0.04f)
            }
            SubjectTrackRegion.UPPER_BODY -> expand(l, t, fw, fh, 1.85f, 3.2f, 0.12f)
            // 준: 전신이 잡혀도 화면을 꽉 채우지 말고 주변에 여백.
            SubjectTrackRegion.FULL_BODY -> withFrameMargin(expand(l, t, fw, fh, 2.1f, 6.2f, 0.18f))
        }
    }

    fun seed(
        nx: Float,
        ny: Float,
        region: SubjectTrackRegion,
        androidBoost: Boolean = false,
        frameAspect: Float = LANDSCAPE_ASPECT,
    ): Rect {
        // androidBoost: iOS 대비 시드 한 단계↑(준: Android 인식·탭 히트 낮음).
        val boost = if (androidBoost) 1.25f else 1f
        val (hw0, hh0) = when (region) {
            SubjectTrackRegion.HEAD -> (0.06f * boost) to (0.085f * boost)
            SubjectTrackRegion.UPPER_BODY -> (0.11f * boost) to (0.22f * boost)
            SubjectTrackRegion.FULL_BODY -> (0.13f * boost) to (0.36f * boost)
        }
        // 시드 숫자는 가로 16:9에서 맞춘 값. 세로 화면은 가로·세로 픽셀이 바뀌므로
        // 같은 정규화 값을 쓰면 박스가 세로로 길어진다(준 2026-12-17).
        val (hw, hh) = orientHalf(hw0, hh0, frameAspect)
        val box = clamp(nx - hw, ny - hh * 0.35f, nx + hw, ny - hh * 0.35f + hh)
        return if (region == SubjectTrackRegion.FULL_BODY) withFrameMargin(box) else box
    }

    /** 전신 박스 가장자리 여백(한쪽 약 8%). */
    const val FULL_BODY_EDGE_MARGIN = 0.08f

    fun withFrameMargin(r: Rect, margin: Float = FULL_BODY_EDGE_MARGIN): Rect {
        val m = margin.coerceIn(0f, 0.2f)
        val maxW = max(0.2f, 1f - 2f * m)
        val maxH = max(0.2f, 1f - 2f * m)
        val w = min(r.width, maxW)
        val h = min(r.height, maxH)
        var left = r.midX - w * 0.5f
        var top = r.midY - h * 0.5f
        left = left.coerceIn(m, 1f - m - w)
        top = top.coerceIn(m, 1f - m - h)
        return Rect(left, top, left + w, top + h)
    }

    /** 가로에서 맞춘 반폭·반높이를 지금 화면 비율의 정규화 값으로. */
    fun orientHalf(hw: Float, hh: Float, frameAspect: Float): Pair<Float, Float> {
        val aspect = frameAspect.coerceAtLeast(0.01f)
        if (aspect >= 1f) return hw to hh
        val land = 1f / aspect
        return (hw * land) to (hh / land)
    }

    const val LANDSCAPE_ASPECT = 16f / 9f

    /** 픽셀 비율로 얼굴과 상반신을 가른다. 가로 얼굴은 정규화 높이가 커도 얼굴로 둔다. */
    fun headSource(left: Float, top: Float, faceW: Float, faceH: Float, frameAspect: Float = LANDSCAPE_ASPECT): Rect {
        val aspect = frameAspect.coerceAtLeast(0.01f)
        val pixelTall = (faceH / faceW.coerceAtLeast(0.001f)) / aspect
        if (pixelTall <= 1.85f) {
            return Rect(left, top, left + faceW, top + faceH)
        }
        return headCrop(left, top, faceW, faceH)
    }

    /** 인물 박스 위쪽을 머리 크기로. 얼굴 검출에는 보통 해당 없음. */
    fun headCrop(left: Float, top: Float, faceW: Float, faceH: Float): Rect {
        val h = min(faceH * 0.36f, max(faceW * 0.92f, 0.06f))
        val w = min(faceW * 0.62f, h * 1.05f)
        val cx = left + faceW * 0.5f
        return clamp(cx - w * 0.5f, top, cx + w * 0.5f, top + h)
    }

    private fun expand(
        left: Float,
        top: Float,
        faceW: Float,
        faceH: Float,
        widthMul: Float,
        heightMul: Float,
        upBias: Float,
    ): Rect {
        val cx = left + faceW * 0.5f
        val w = faceW * widthMul
        val h = faceH * heightMul
        val t = top - faceH * upBias
        return clamp(cx - w * 0.5f, t, cx + w * 0.5f, t + h)
    }

    private fun clamp(left: Float, top: Float, right: Float, bottom: Float): Rect {
        val l = left.coerceIn(0f, 1f)
        val t = top.coerceIn(0f, 1f)
        val r = max(l + 0.02f, right).coerceIn(0f, 1f)
        val b = max(t + 0.02f, bottom).coerceIn(0f, 1f)
        return Rect(l, t, r, b)
    }
}

/** BLE 실시간 피사체 추적 — 오차→속도(순수 로직). */
data class SubjectTrackingSettings(
    // v6: 데드존 6% · PD×기종배율(OsmoModelGain) · 이중 클램프 제거.
    /** 인식→움직임. 따라가기↑(피사체 놓침 방지). */
    var pGain: Float = 1.55f,
    var dGain: Float = 0.20f,
    var emaAlpha: Float = 0.18f,
    /** 데드존 반폭(기본 5%). 안이면 dX/dY·속도 0. */
    var deadzone: Float = 0.05f,
    var maxSpeed: Float = 0.55f,
    var invertX: Boolean = false,
    var invertY: Boolean = false,
    var portraitSwapAxes: Boolean = false,
    var frontCamera: Boolean = false,
    var zoomFactor: Float = 1f,
    var region: SubjectTrackRegion = SubjectTrackRegion.UPPER_BODY,
) {
    fun save(prefs: SharedPreferences) {
        prefs.edit().putString(
            KEY,
            JSONObject()
                .put("pGain", pGain.toDouble())
                .put("dGain", dGain.toDouble())
                .put("emaAlpha", emaAlpha.toDouble())
                .put("deadzone", deadzone.toDouble())
                .put("maxSpeed", maxSpeed.toDouble())
                .put("invertX", invertX)
                .put("invertY", invertY)
                .put("region", region.key)
                .toString(),
        ).apply()
    }

    companion object {
        /** v7: 머리 범위·반응. v6는 영역·반전·직접 바꾼 P만 유지. */
        const val KEY = "phonecam.subjectTrack.settings.v7"
        private val LEGACY_KEYS = listOf(
            "phonecam.subjectTrack.settings.v6",
            "phonecam.subjectTrack.settings.v5",
            "phonecam.subjectTrack.settings.v4",
            "phonecam.subjectTrack.settings.v3",
            "phonecam.subjectTrack.settings.v2",
            "phonecam.subjectTrack.settings.v1",
        )

        fun load(prefs: SharedPreferences): SubjectTrackingSettings {
            prefs.getString(KEY, null)?.let { return decode(it, migrateDefaults = false) }
            for (legacy in LEGACY_KEYS) {
                prefs.getString(legacy, null)?.let { raw ->
                    val s = decode(raw, migrateDefaults = true)
                    s.save(prefs)
                    prefs.edit().remove(legacy).apply()
                    return s
                }
            }
            return SubjectTrackingSettings()
        }

        private fun decode(raw: String, migrateDefaults: Boolean): SubjectTrackingSettings {
            return try {
                val o = JSONObject(raw)
                if (migrateDefaults) {
                    val savedP = o.optDouble("pGain", 1.2).toFloat()
                    SubjectTrackingSettings(
                        pGain = if (kotlin.math.abs(savedP - 1.2f) > 0.001f) savedP else 1.35f,
                        invertX = o.optBoolean("invertX", false),
                        invertY = o.optBoolean("invertY", false),
                        region = SubjectTrackRegion.fromKey(o.optString("region", SubjectTrackRegion.UPPER_BODY.key)),
                    )
                } else {
                    SubjectTrackingSettings(
                        pGain = o.optDouble("pGain", 1.35).toFloat(),
                        dGain = o.optDouble("dGain", 0.25).toFloat(),
                        emaAlpha = o.optDouble("emaAlpha", 0.18).toFloat(),
                        deadzone = o.optDouble("deadzone", 0.05).toFloat(),
                        maxSpeed = o.optDouble("maxSpeed", 0.55).toFloat(),
                        invertX = o.optBoolean("invertX", false),
                        invertY = o.optBoolean("invertY", false),
                        region = SubjectTrackRegion.fromKey(o.optString("region", SubjectTrackRegion.UPPER_BODY.key)),
                    )
                }
            } catch (_: Exception) {
                SubjectTrackingSettings()
            }
        }

        fun load(context: Context): SubjectTrackingSettings =
            load(context.getSharedPreferences("phonecam", Context.MODE_PRIVATE))
    }
}

enum class SubjectTrackPhase { IDLE, HUNTING, LOCKED, SEARCHING, STOPPING }

data class SubjectTrackTarget(
    val left: Float,
    val top: Float,
    val right: Float,
    val bottom: Float,
    val locked: Boolean,
) {
    val midX: Float get() = (left + right) * 0.5f
    val midY: Float get() = (top + bottom) * 0.5f
}

data class SubjectTrackOutput(
    val yaw: Float,
    val pitch: Float,
    val phase: SubjectTrackPhase,
    val target: SubjectTrackTarget?,
    val errX: Float,
    val errY: Float,
    val centerX: Float = 0.5f,
    val centerY: Float = 0.5f,
    val modelMul: Float = 1f,
)

/**
 * PD + EMA · 데드존(5–7%) · 기종 배율(한곳) · 줌 스케일.
 * BLE ~33ms(~30Hz) · 유실 1.5초 탐색 후 정지 · 정지 패킷 3회.
 */
class SubjectTrackingController(
    var settings: SubjectTrackingSettings = SubjectTrackingSettings(),
) {
    companion object {
        const val LOST_SEARCH_SECONDS = 1.5
        const val BLE_THROTTLE_SECONDS = 0.033
        const val STOP_PACKET_COUNT = 3
        /** 팬(좌우) 조준 X — 화면 가로 중앙(준). */
        const val AIM_PAN_X = 0.5f
        /** 머리 구역 틸트 조준 Y — 위쪽 1/3. */
        const val AIM_HEAD_TILT_Y = 1f / 3f

        /** 시작·멈춤 EMA(부드러움). 중간 구간은 [om4CruiseEma]로 바로 반응. */
        const val OM4_EDGE_EMA = 0.38f
        /** 중간(순항) EMA — 과다 스무딩 금지. */
        const val OM4_CRUISE_EMA = 0.10f
        /** 시작·멈춤 슬루. */
        const val OM4_EDGE_SLEW = 0.16f
        /** 중간 슬루 — 따라잡기↑. */
        const val OM4_CRUISE_SLEW = 0.42f
        /** |cmd|/|current| 이하면 시작·멈춤 구간. */
        const val OM4_EDGE_BAND = 0.15f
        /** OM4 Assist 하한. */
        const val OM4_MOVE_FLOOR = 0.08f
        /** 데드존 하한(~5% — 잠금 빨리, 떨림은 시작/멈춤 EMA로). */
        const val DEADZONE_FLOOR = 0.05f
        /** FACE↔POSE 전환 직후 D항 절대 상한(정규화/초). */
        const val SOURCE_SWITCH_D_MAX = 1.2f

        /** OM4 추적 stick — 아날로그. 0.02 미만=0. 비율 유지+하한. */
        fun om4TrackStick(v: Float): Float {
            val a = abs(v)
            if (a < 0.02f) return 0f
            val mag = min(1f, max(a, OM4_MOVE_FLOOR))
            return if (v < 0f) -mag else mag
        }

        /** 시작·멈춤만 부드럽게, 중간은 바로. */
        fun om4Edge(current: Float, cmd: Float): Boolean =
            abs(current) < OM4_EDGE_BAND || abs(cmd) < OM4_EDGE_BAND

        fun om4EmaAlpha(current: Float, cmd: Float): Float =
            if (om4Edge(current, cmd)) OM4_EDGE_EMA else OM4_CRUISE_EMA

        fun om4Slew(current: Float, cmd: Float): Float =
            if (om4Edge(current, cmd)) OM4_EDGE_SLEW else OM4_CRUISE_SLEW

        fun approach(current: Float, toward: Float, maxStep: Float): Float {
            val step = max(0f, maxStep)
            val d = toward - current
            if (abs(d) <= step) return toward
            return current + if (d > 0f) step else -step
        }
    }

    var phase: SubjectTrackPhase = SubjectTrackPhase.IDLE
        private set
    private var emaYaw = 0f
    private var emaPitch = 0f
    private var prevErrX = 0f
    private var prevErrY = 0f
    private var hasPrevErr = false
    private var lastSeenAtMs = 0L
    private var lastEmitAtMs = 0L
    private var pendingStopLeft = 0
    private var lastTarget: SubjectTrackTarget? = null
    /** FACE↔POSE 등 소스 전환 직후 한 프레임 D 클램프. */
    private var clampDerivativeOnce = false

    fun reset() {
        phase = SubjectTrackPhase.IDLE
        emaYaw = 0f
        emaPitch = 0f
        prevErrX = 0f
        prevErrY = 0f
        hasPrevErr = false
        lastSeenAtMs = 0L
        pendingStopLeft = 0
        lastTarget = null
        clampDerivativeOnce = false
    }

    /** 인식 소스 전환 시 호출 — 다음 갱신에서 D항 클램프. */
    fun noteSourceSwitch() {
        clampDerivativeOnce = true
        hasPrevErr = false
    }

    fun start(hunting: Boolean = true) {
        reset()
        phase = if (hunting) SubjectTrackPhase.HUNTING else SubjectTrackPhase.LOCKED
    }

    fun requestStopBurst(count: Int = STOP_PACKET_COUNT): SubjectTrackOutput {
        pendingStopLeft = max(pendingStopLeft, count)
        phase = SubjectTrackPhase.STOPPING
        emaYaw = 0f
        emaPitch = 0f
        hasPrevErr = false
        lastTarget = null
        return SubjectTrackOutput(0f, 0f, SubjectTrackPhase.STOPPING, null, 0f, 0f, 0.5f, 0.5f, 1f)
    }

    fun update(
        centerX: Float?,
        centerY: Float?,
        rect: SubjectTrackTarget?,
        locked: Boolean,
        nowMs: Long = System.currentTimeMillis(),
        dtSeconds: Double = 1.0 / 18.0,
        modelKind: OsmoMobileKind = OsmoMobileKind.UNKNOWN,
    ): SubjectTrackOutput {
        val mul = OsmoModelGain.trackMultiplier(modelKind)
        if (pendingStopLeft > 0) {
            pendingStopLeft--
            val done = pendingStopLeft <= 0
            if (done) phase = SubjectTrackPhase.IDLE
            return SubjectTrackOutput(
                0f, 0f,
                if (done) SubjectTrackPhase.IDLE else SubjectTrackPhase.STOPPING,
                null, 0f, 0f, 0.5f, 0.5f, mul,
            )
        }
        if (phase == SubjectTrackPhase.IDLE) {
            return SubjectTrackOutput(0f, 0f, SubjectTrackPhase.IDLE, null, 0f, 0f, 0.5f, 0.5f, mul)
        }

        if (centerX != null && centerY != null) {
            lastSeenAtMs = nowMs
            phase = if (locked) SubjectTrackPhase.LOCKED else SubjectTrackPhase.HUNTING
            // 조준점(준): 좌우(팬)=항상 가로 중앙. 머리일 때만 세로=위쪽 1/3.
            val aimX = AIM_PAN_X
            val aimY = if (settings.region == SubjectTrackRegion.HEAD) AIM_HEAD_TILT_Y else 0.5f
            var errX = centerX - aimX
            var errY = centerY - aimY
            // 데드존. 유실·소스 전환 때 과도한 D로 틸트 하강 방지.
            val dz = max(DEADZONE_FLOOR, max(0f, settings.deadzone))
            if (abs(errX) < dz) errX = 0f
            if (abs(errY) < dz) errY = 0f
            if (rect != null) lastTarget = rect.copy(locked = locked)

            // 잠금 전: 박스만 표시, stick=0. 자동 인물(몸 중심↓) 따라가면 홈이 위로 밀림(준 TF74).
            if (!locked) {
                emaYaw = 0f
                emaPitch = 0f
                hasPrevErr = false
                return SubjectTrackOutput(0f, 0f, phase, lastTarget, errX, errY, centerX, centerY, mul)
            }

            val dt = max(1e-3, dtSeconds).toFloat()
            var dErrX = if (hasPrevErr) (errX - prevErrX) / dt else 0f
            var dErrY = if (hasPrevErr) (errY - prevErrY) / dt else 0f
            if (clampDerivativeOnce) {
                // FACE↔POSE 전환 직후 D항 클램프(스파이크·역회전 방지).
                dErrX = clamp(dErrX, -SOURCE_SWITCH_D_MAX, SOURCE_SWITCH_D_MAX)
                dErrY = clamp(dErrY, -SOURCE_SWITCH_D_MAX, SOURCE_SWITCH_D_MAX)
                clampDerivativeOnce = false
            }
            prevErrX = errX
            prevErrY = errY
            hasPrevErr = true

            // 화면 Y는 아래가 +. 대상이 위(errY<0) → 카메라 위(tilt+) → pitch에 -errY.
            // 요→roll 닫힌루프: +errX에 +roll이면 폭주(준 TF89). −errX로 중앙 복귀.
            // PD × 기종 배율(한곳). Adapter에서 다시 곱하지 않음.
            var yawCmd = (settings.pGain * (-errX) + settings.dGain * (-dErrX)) * mul
            var pitchCmd = (settings.pGain * (-errY) + settings.dGain * (-dErrY)) * mul
            if (settings.portraitSwapAxes) {
                val t = yawCmd
                yawCmd = pitchCmd
                pitchCmd = t
            }
            if (settings.frontCamera) yawCmd = -yawCmd
            if (settings.invertX) yawCmd = -yawCmd
            if (settings.invertY) pitchCmd = -pitchCmd

            val zoom = max(1f, settings.zoomFactor)
            // OM4 추적 천장 1. 아날로그 유지(예전 ±1 양자화=계단 끊김).
            val ceiling = if (modelKind == OsmoMobileKind.OM4) max(settings.maxSpeed, 1f) else settings.maxSpeed
            val maxSp = ceiling / zoom
            yawCmd = clamp(yawCmd, -maxSp, maxSp)
            pitchCmd = clamp(pitchCmd, -maxSp, maxSp)

            if (modelKind == OsmoMobileKind.OM4) {
                // 시작·멈춤만 EMA↑·슬루↓. 중간은 바로 따라감(준 TF108).
                val aY = clamp(om4EmaAlpha(emaYaw, yawCmd), 0f, 0.95f)
                val aP = clamp(om4EmaAlpha(emaPitch, pitchCmd), 0f, 0.95f)
                val filteredYaw = aY * emaYaw + (1 - aY) * yawCmd
                val filteredPitch = aP * emaPitch + (1 - aP) * pitchCmd
                emaYaw = approach(emaYaw, filteredYaw, om4Slew(emaYaw, yawCmd))
                emaPitch = approach(emaPitch, filteredPitch, om4Slew(emaPitch, pitchCmd))
                emaYaw = om4TrackStick(emaYaw)
                emaPitch = om4TrackStick(emaPitch)
            } else {
                val a = clamp(settings.emaAlpha, 0f, 0.95f)
                emaYaw = a * emaYaw + (1 - a) * yawCmd
                emaPitch = a * emaPitch + (1 - a) * pitchCmd
            }

            if (nowMs - lastEmitAtMs >= (BLE_THROTTLE_SECONDS * 1000).toLong()) {
                lastEmitAtMs = nowMs
            }
            return SubjectTrackOutput(emaYaw, emaPitch, phase, lastTarget, errX, errY, centerX, centerY, mul)
        }

        if (lastSeenAtMs == 0L) {
            phase = SubjectTrackPhase.HUNTING
            emaYaw = 0f
            emaPitch = 0f
            return SubjectTrackOutput(0f, 0f, SubjectTrackPhase.HUNTING, null, 0f, 0f, 0.5f, 0.5f, mul)
        }
        val lost = (nowMs - lastSeenAtMs) / 1000.0
        if (lost < LOST_SEARCH_SECONDS) {
            phase = SubjectTrackPhase.SEARCHING
            lastTarget = lastTarget?.copy(locked = false)
            return SubjectTrackOutput(0f, 0f, SubjectTrackPhase.SEARCHING, lastTarget, 0f, 0f, 0.5f, 0.5f, mul)
        }
        return requestStopBurst()
    }

    private fun clamp(v: Float, lo: Float, hi: Float) = min(hi, max(lo, v))
}

/** 자동 인물 선택: 면적 크거나 중앙에 가까운 박스. */
object SubjectTrackPicker {
    data class Box(val left: Float, val top: Float, val right: Float, val bottom: Float, val scoreHint: Float = 1f) {
        val area: Float get() = max(0f, right - left) * max(0f, bottom - top)
        val midX: Float get() = (left + right) * 0.5f
        val midY: Float get() = (top + bottom) * 0.5f
    }

    fun pickAuto(boxes: List<Box>): Box? {
        if (boxes.isEmpty()) return null
        return boxes.maxByOrNull { score(it) }
    }

    fun nearest(boxes: List<Box>, x: Float, y: Float, maxDist: Float = 0.45f): Box? {
        if (boxes.isEmpty()) return null
        val best = boxes.minByOrNull {
            val dx = it.midX - x
            val dy = it.midY - y
            sqrt(dx * dx + dy * dy)
        } ?: return null
        val dx = best.midX - x
        val dy = best.midY - y
        return if (sqrt(dx * dx + dy * dy) <= maxDist) best else null
    }

    private fun score(b: Box): Float {
        val dx = b.midX - 0.5f
        val dy = b.midY - 0.5f
        val dist = sqrt(dx * dx + dy * dy)
        return b.area * 2.5f - dist
    }
}
