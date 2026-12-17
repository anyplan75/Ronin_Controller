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

    fun fromDetection(left: Float, top: Float, right: Float, bottom: Float, region: SubjectTrackRegion): Rect {
        val l = min(left, right).coerceIn(0f, 1f)
        val t = min(top, bottom).coerceIn(0f, 1f)
        val r = max(left, right).coerceIn(0f, 1f)
        val b = max(top, bottom).coerceIn(0f, 1f)
        val fw = max(0.01f, r - l)
        val fh = max(0.01f, b - t)
        return when (region) {
            SubjectTrackRegion.HEAD -> expand(l, t, fw, fh, 1.08f, 1.12f, 0.08f)
            SubjectTrackRegion.UPPER_BODY -> expand(l, t, fw, fh, 1.85f, 3.2f, 0.12f)
            SubjectTrackRegion.FULL_BODY -> expand(l, t, fw, fh, 2.1f, 6.2f, 0.18f)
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
            SubjectTrackRegion.HEAD -> (0.07f * boost) to (0.10f * boost)
            SubjectTrackRegion.UPPER_BODY -> (0.11f * boost) to (0.22f * boost)
            SubjectTrackRegion.FULL_BODY -> (0.13f * boost) to (0.36f * boost)
        }
        // 시드 숫자는 가로 16:9에서 맞춘 값. 세로 화면은 가로·세로 픽셀이 바뀌므로
        // 같은 정규화 값을 쓰면 박스가 세로로 길어진다(준 2026-12-17).
        val (hw, hh) = orientHalf(hw0, hh0, frameAspect)
        return clamp(nx - hw, ny - hh * 0.35f, nx + hw, ny - hh * 0.35f + hh)
    }

    /** 가로에서 맞춘 반폭·반높이를 지금 화면 비율의 정규화 값으로. */
    fun orientHalf(hw: Float, hh: Float, frameAspect: Float): Pair<Float, Float> {
        val aspect = frameAspect.coerceAtLeast(0.01f)
        if (aspect >= 1f) return hw to hh
        val land = 1f / aspect
        return (hw * land) to (hh / land)
    }

    const val LANDSCAPE_ASPECT = 16f / 9f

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
    var pGain: Float = 1.2f,
    var dGain: Float = 0.25f,
    var emaAlpha: Float = 0.30f,
    /** 데드존 반폭 5–7%(기본 6%). 안이면 dX/dY·속도 0. */
    var deadzone: Float = 0.06f,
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
        /** v6: 데드존 6% · 기종 배율. */
        const val KEY = "phonecam.subjectTrack.settings.v6"
        private val LEGACY_KEYS = listOf(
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
                    SubjectTrackingSettings(
                        invertX = o.optBoolean("invertX", false),
                        invertY = o.optBoolean("invertY", false),
                        region = SubjectTrackRegion.fromKey(o.optString("region", SubjectTrackRegion.UPPER_BODY.key)),
                    )
                } else {
                    SubjectTrackingSettings(
                        pGain = o.optDouble("pGain", 1.2).toFloat(),
                        dGain = o.optDouble("dGain", 0.25).toFloat(),
                        emaAlpha = o.optDouble("emaAlpha", 0.30).toFloat(),
                        deadzone = o.optDouble("deadzone", 0.06).toFloat(),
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
            var errX = centerX - 0.5f
            var errY = centerY - 0.5f
            // 데드존 안 → OFF(0). 이중 클램프 없이 여기서만.
            val dz = max(0f, settings.deadzone)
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
            val dErrX = if (hasPrevErr) (errX - prevErrX) / dt else 0f
            val dErrY = if (hasPrevErr) (errY - prevErrY) / dt else 0f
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
            val maxSp = settings.maxSpeed / zoom
            yawCmd = clamp(yawCmd, -maxSp, maxSp)
            pitchCmd = clamp(pitchCmd, -maxSp, maxSp)

            val a = clamp(settings.emaAlpha, 0f, 0.95f)
            emaYaw = a * emaYaw + (1 - a) * yawCmd
            emaPitch = a * emaPitch + (1 - a) * pitchCmd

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
