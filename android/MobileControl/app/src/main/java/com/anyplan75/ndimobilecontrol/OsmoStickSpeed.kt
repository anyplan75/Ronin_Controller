package com.anyplan75.ndimobilecontrol

/**
 * Osmo(TCP·BLE) 패드 절대 속도단. iOS·Android 동일 수치.
 * peakΔ·축·364…1684와 무관 — 정규화 stick에만 곱함.
 */
object OsmoStickSpeed {
    /** 느림 · 보통 · 빠름. 간격 크게(0.25→0.55→1.0). */
    const val SLOW = 0.25f
    const val NORMAL = 0.55f
    const val FAST = 1.0f
    /** 시작단=보통. 기기별 저장 잔여로 iPhone≠Wide 나던 차이 제거용. */
    const val START_TIER = 1
    /** 배율 스케일 판. 바뀌면 저장 속도를 보통으로 리셋. */
    const val SCALE_VERSION = 4
    const val SCALE_VERSION_KEY = "[로닌컨트롤]_osmo_stick_speed_v"

    fun amount(tier: Int): Float = when (tier) {
        0 -> SLOW
        2 -> FAST
        else -> NORMAL
    }
}
