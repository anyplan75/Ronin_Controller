package com.anyplan75.ndimobilecontrol

/**
 * Osmo(TCP·BLE) 패드 절대 속도단. iOS·Android 동일 수치.
 * peakΔ≤660 · 축 364…1684 고정 — 단은 Assist 편차(Δ) 절대값으로만 정함.
 */
object OsmoStickSpeed {
    /** Assist 풀편차(센터±). 축 상한과 동일 — 회귀 금지. */
    const val PEAK_DELTA = 660f
    /** 느림 Δ480 · 보통 Δ600 · 빠름 Δ660 (0.25/0.55는 무반응·과소). */
    const val SLOW_DELTA = 480f
    const val NORMAL_DELTA = 600f
    const val FAST_DELTA = 660f
    val SLOW: Float get() = SLOW_DELTA / PEAK_DELTA
    val NORMAL: Float get() = NORMAL_DELTA / PEAK_DELTA
    val FAST: Float get() = FAST_DELTA / PEAK_DELTA
    /** 시작단=보통. 기기별 저장 잔여로 iPhone≠Wide 나던 차이 제거용. */
    const val START_TIER = 1
    /** 배율 스케일 판. 바뀌면 저장 속도를 보통으로 리셋. */
    const val SCALE_VERSION = 5
    const val SCALE_VERSION_KEY = "[로닌컨트롤]_osmo_stick_speed_v"

    fun amount(tier: Int): Float = when (tier) {
        0 -> SLOW
        2 -> FAST
        else -> NORMAL
    }
}
