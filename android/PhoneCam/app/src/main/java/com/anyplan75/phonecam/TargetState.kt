package com.anyplan75.phonecam

/** 인식 소스. 제어기는 이 값만 구독하고 모델 API를 직접 부르지 않는다. */
enum class TargetSource {
    FACE,
    POSE,
    HOLD,
    NONE,
}

/**
 * 인식→제어 계약. 프레임 정규화 중심·크기(0~1).
 * Osmo / 향후 PTZ·크롭 제어기가 동일하게 구독.
 */
data class TargetState(
    val cx: Float,
    val cy: Float,
    val width: Float,
    val height: Float,
    val source: TargetSource,
    val confidence: Float,
    val timestampMs: Long,
) {
    val left: Float get() = (cx - width * 0.5f).coerceIn(0f, 1f)
    val top: Float get() = (cy - height * 0.5f).coerceIn(0f, 1f)
    val right: Float get() = (cx + width * 0.5f).coerceIn(0f, 1f)
    val bottom: Float get() = (cy + height * 0.5f).coerceIn(0f, 1f)

    fun asTarget(locked: Boolean) = SubjectTrackTarget(left, top, right, bottom, locked)

    companion object {
        fun none(nowMs: Long = System.currentTimeMillis()) =
            TargetState(0.5f, 0.5f, 0f, 0f, TargetSource.NONE, 0f, nowMs)
    }
}

/** 디버그 배지용. */
data class TrackInferDebug(
    val source: TargetSource = TargetSource.NONE,
    val confidence: Float = 0f,
    val inputWidth: Int = 0,
    val inputHeight: Int = 0,
    val inferMs: Long = 0L,
)
