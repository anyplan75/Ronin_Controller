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

/** 잠금 유지. 잠근 뒤에는 가까운 대상만 받고, 다른 인물로 자동 전환하지 않는다. */
object SubjectTrackLock {
    const val MAX_CENTER_JUMP = 0.28f

    fun centerDistance(ax: Float, ay: Float, bx: Float, by: Float): Float {
        val dx = ax - bx
        val dy = ay - by
        return sqrt(dx * dx + dy * dy)
    }

    fun nearLock(
        detCx: Float,
        detCy: Float,
        lockCx: Float,
        lockCy: Float,
        lockW: Float,
        lockH: Float,
    ): Boolean {
        val halfW = lockW * 0.5f + 0.05f
        val halfH = lockH * 0.5f + 0.05f
        if (kotlin.math.abs(detCx - lockCx) <= halfW && kotlin.math.abs(detCy - lockCy) <= halfH) {
            return true
        }
        return centerDistance(detCx, detCy, lockCx, lockCy) <= MAX_CENTER_JUMP
    }
}

/** 네모 중심은 가볍게, 크기는 더 천천히. */
class SubjectTrackBoxSmooth(
    private val centerKeep: Float = 0.10f,
    private val sizeKeep: Float = 0.62f,
    private val maxSizeStep: Float = 0.10f,
) {
    var cx = 0.5f
        private set
    var cy = 0.5f
        private set
    var w = 0f
        private set
    var h = 0f
        private set
    var ready = false
        private set

    fun reset() {
        ready = false
        w = 0f
        h = 0f
    }

    fun apply(ncx: Float, ncy: Float, nw: Float, nh: Float) {
        if (!ready) {
            cx = ncx
            cy = ncy
            w = nw
            h = nh
            ready = true
            return
        }
        cx = centerKeep * cx + (1f - centerKeep) * ncx
        cy = centerKeep * cy + (1f - centerKeep) * ncy
        var nextW = sizeKeep * w + (1f - sizeKeep) * nw
        var nextH = sizeKeep * h + (1f - sizeKeep) * nh
        nextW = nextW.coerceIn(w * (1f - maxSizeStep), w * (1f + maxSizeStep))
        nextH = nextH.coerceIn(h * (1f - maxSizeStep), h * (1f + maxSizeStep))
        w = nextW.coerceAtLeast(0.02f)
        h = nextH.coerceAtLeast(0.02f)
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

/** 추적이 따라가는 속도 3단. 손 조작 표(`OsmoStickSpeed`)와 따로다. 아이폰 `SubjectTrackSpeed`와 같은 값. */
object SubjectTrackSpeed {
    data class Profile(
        /** 최대 출력(0~1). */
        val ceiling: Float,
        /** 화면 오차 1.0당 출력. 크면 빨리 붙지만 지나치기 쉽다. */
        val gain: Float,
        /** 초당 출력 증가·감소 한도. */
        val accel: Float,
        val brake: Float,
    )

    const val NORMAL = 1
    val OM4 = listOf(
        // 2026-12-29: 흔들림을 줄이려다 최대 출력·반응이 너무 낮아 따라가기가 거의 멈춤.
        // 느림도 짐벌이 움직이는 출력 위에 두고, 가감속만으로 부드럽게 한다.
        Profile(0.70f, 4.4f, 2.2f, 3.6f),
        Profile(0.86f, 6.0f, 3.2f, 5.2f),
        Profile(0.96f, 6.4f, 4.0f, 6.2f),
    )
    /** OM5/6/7은 보통이 이전 속도 그대로. */
    val OTHER_FACTOR = listOf(0.6f, 1.0f, 1.25f)

    /** 모르는 값·빠진 값은 보통. */
    fun tier(raw: Int?): Int = raw?.takeIf { it in OM4.indices } ?: NORMAL
}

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

        /**
         * OM4 추적 EMA. 0이면 감지 흔들림이 그대로 짐벌로 간다.
         * OM5 settings 경로 미변경.
         */
        const val OM4_EMA_ALPHA = 0.20f
        /** OM4 P 기준. 설정에서 이보다 올린 만큼만 단별 반응에 곱한다. */
        const val OM4_P_GAIN_FLOOR = 2.2f
        /** 인식 간격이 이보다 길면 그 비율만큼 반응을 낮춘다(늦은 위치로 세게 밀면 지나친다). */
        const val OM4_GAIN_REF_SECONDS = 0.06f
        /** 한 번에 이 시간분보다 크게 속도를 바꾸지 않는다. */
        const val OM4_MAX_STEP_SECONDS = 0.12f
        /** 이 시간보다 오래 못 찾으면 옛 자리로 계속 밀지 않고 감속해서 멈춘다. */
        const val OM4_STALE_GRACE_SECONDS = 0.05f
        /** 데드존 하한(~5%). */
        const val DEADZONE_FLOOR = 0.05f
        /** FACE↔POSE 전환 직후 D항 절대 상한(정규화/초). */
        const val SOURCE_SWITCH_D_MAX = 1.2f

        fun softDeadzone(err: Float, dz: Float): Float {
            val a = abs(err)
            if (a < dz) return 0f
            return if (err > 0f) a - dz else -(a - dz)
        }

        fun approach(current: Float, target: Float, maxStep: Float): Float {
            val d = target - current
            if (abs(d) <= maxStep) return target
            return current + if (d > 0f) maxStep else -maxStep
        }
    }

    /** 0 느림 · 1 보통 · 2 빠름. 추적 중에 바꿔도 가감속 한도 안에서 이어진다. */
    @Volatile var speedTier: Int = SubjectTrackSpeed.NORMAL
    private var goalYaw = 0f
    private var goalPitch = 0f
    private var averageDt = 0f
    private var staleSeconds = 0f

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
        clearOm4Motion()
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
        clearOm4Motion()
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
        /** false = 이번 프레임에서 못 찾아 마지막 자리를 쓰는 중. */
        fresh: Boolean = true,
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
            if (modelKind == OsmoMobileKind.OM4) {
                errX = softDeadzone(errX, dz)
                errY = softDeadzone(errY, dz)
            } else {
                if (abs(errX) < dz) errX = 0f
                if (abs(errY) < dz) errY = 0f
            }
            if (rect != null) lastTarget = rect.copy(locked = locked)

            // 잠금 전: 박스만 표시, stick=0. 자동 인물(몸 중심↓) 따라가면 홈이 위로 밀림(준 TF74).
            if (!locked) {
                emaYaw = 0f
                emaPitch = 0f
                hasPrevErr = false
                clearOm4Motion()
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
            val zoom = max(1f, settings.zoomFactor)
            val tier = SubjectTrackSpeed.tier(speedTier)
            val pGain: Float
            val dGain: Float
            val maxSp: Float
            if (modelKind == OsmoMobileKind.OM4) {
                averageDt = if (averageDt == 0f) dt else 0.7f * averageDt + 0.3f * dt
                val profile = SubjectTrackSpeed.OM4[tier]
                val userScale = max(settings.pGain, OM4_P_GAIN_FLOOR) / OM4_P_GAIN_FLOOR
                // 줌이면 같은 회전도 화면에서 더 크게 움직이므로 반응도 같이 나눈다.
                pGain = profile.gain * userScale * min(1f, OM4_GAIN_REF_SECONDS / averageDt) / zoom
                dGain = pGain * settings.dGain
                maxSp = profile.ceiling / zoom
            } else {
                val factor = SubjectTrackSpeed.OTHER_FACTOR[tier]
                pGain = settings.pGain * mul * factor
                dGain = settings.dGain * mul * factor
                maxSp = settings.maxSpeed * factor / zoom
            }
            var yawCmd = pGain * (-errX) + dGain * (-dErrX)
            var pitchCmd = pGain * (-errY) + dGain * (-dErrY)
            if (settings.portraitSwapAxes) {
                val t = yawCmd
                yawCmd = pitchCmd
                pitchCmd = t
            }
            if (settings.frontCamera) yawCmd = -yawCmd
            if (settings.invertX) yawCmd = -yawCmd
            if (settings.invertY) pitchCmd = -pitchCmd

            yawCmd = clamp(yawCmd, -maxSp, maxSp)
            pitchCmd = clamp(pitchCmd, -maxSp, maxSp)

            if (modelKind == OsmoMobileKind.OM4) {
                stepOm4(yawCmd, pitchCmd, dt, fresh)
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

    /** 목표 속도까지 단별 가감속 한도 안에서만 움직인다. 출발·정지·반전·단 변경·놓침이 모두 여기를 지난다. */
    private fun stepOm4(yawCmd: Float, pitchCmd: Float, dt: Float, fresh: Boolean) {
        if (fresh) {
            staleSeconds = 0f
            goalYaw = OM4_EMA_ALPHA * goalYaw + (1 - OM4_EMA_ALPHA) * yawCmd
            goalPitch = OM4_EMA_ALPHA * goalPitch + (1 - OM4_EMA_ALPHA) * pitchCmd
        } else {
            staleSeconds += dt
            hasPrevErr = false
            if (staleSeconds > OM4_STALE_GRACE_SECONDS) {
                goalYaw = 0f
                goalPitch = 0f
            }
        }
        val profile = SubjectTrackSpeed.OM4[SubjectTrackSpeed.tier(speedTier)]
        val seconds = min(dt, OM4_MAX_STEP_SECONDS)
        emaYaw = ramp(emaYaw, goalYaw, profile, seconds)
        emaPitch = ramp(emaPitch, goalPitch, profile, seconds)
    }

    private fun ramp(current: Float, goal: Float, profile: SubjectTrackSpeed.Profile, seconds: Float): Float {
        val braking = abs(goal) < abs(current) || goal * current < 0f
        return approach(current, goal, (if (braking) profile.brake else profile.accel) * seconds)
    }

    private fun clearOm4Motion() {
        goalYaw = 0f
        goalPitch = 0f
        averageDt = 0f
        staleSeconds = 0f
    }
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
