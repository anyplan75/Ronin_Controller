package com.anyplan75.ndimobilecontrol

import kotlin.math.abs
import kotlin.math.pow
import kotlin.math.sign

/**
 * Osmo(TCP·BLE) 패드 절대 속도단. iOS·Android 동일 수치.
 *
 * 곡선: 패드 **중앙에 가까울수록 느림, 멀어질수록 빠름**(스틱 편향량).
 * 3단(느림/보통/빠름)=그 곡선의 **배율·천장**. peakΔ≤660(Assist) 유지.
 * 느림 단 Δ는 기존 값 유지. 보통·빠름 체감은 천장·전송주기로 키움.
 */
object OsmoStickSpeed {
    /** Assist 풀편차(센터±). 넘기면 무시·무반응 — 회귀 금지. */
    const val PEAK_DELTA = 660f
    /** 느림: 지금 값 그대로(미세조종). */
    const val SLOW_DELTA = 480f
    /** 보통: 느림과 간격 유지 · 풀스틱 천장. */
    const val NORMAL_DELTA = 600f
    /** 빠름: Assist 풀 Δ660. */
    const val FAST_DELTA = 660f

    val SLOW: Float get() = SLOW_DELTA / PEAK_DELTA
    val NORMAL: Float get() = NORMAL_DELTA / PEAK_DELTA
    val FAST: Float get() = FAST_DELTA / PEAK_DELTA

    /** 편향 곡선 지수. 항상 중앙≈0·가장자리≈1(단조성 유지).
     * >1=중앙 더 미세 · <1=중간 구간 체감↑(가장자리 천장은 amount). */
    const val SLOW_EXPO = 1.2f
    const val NORMAL_EXPO = 0.85f
    const val FAST_EXPO = 0.7f

    /** Control→Camera stick 플러시(ms). 빠름만 더 촘촘(체감 반응). */
    const val SLOW_FLUSH_MS = 16L
    const val NORMAL_FLUSH_MS = 12L
    const val FAST_FLUSH_MS = 8L

    const val START_TIER = 1
    const val SCALE_VERSION = 6
    const val SCALE_VERSION_KEY = "[로닌컨트롤]_osmo_stick_speed_v"

    fun amount(tier: Int): Float = when (tier) {
        0 -> SLOW
        2 -> FAST
        else -> NORMAL
    }

    fun expo(tier: Int): Float = when (tier) {
        0 -> SLOW_EXPO
        2 -> FAST_EXPO
        else -> NORMAL_EXPO
    }

    fun flushMs(tier: Int): Long = when (tier) {
        0 -> SLOW_FLUSH_MS
        2 -> FAST_FLUSH_MS
        else -> NORMAL_FLUSH_MS
    }

    /** raw(-1…1) → 편향 곡선 × 단 천장. 축 부호는 호출 쪽 매핑 유지. */
    fun scale(tier: Int, raw: Float): Float {
        val a = abs(raw)
        if (a < 0.0001f) return 0f
        val curved = a.toDouble().pow(expo(tier).toDouble()).toFloat()
        return sign(raw) * curved * amount(tier)
    }
}
