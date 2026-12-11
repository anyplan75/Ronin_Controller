package com.anyplan75.ndimobilecontrol

import kotlin.math.abs
import kotlin.math.pow
import kotlin.math.sign

/**
 * Osmo(TCP·BLE) 패드 절대 속도단. iOS·Android 동일 수치.
 *
 * 곡선: 중앙에 가까울수록 느림, 멀어질수록 빠름(편향량).
 * 3단 = 배율·천장 + 감도(gain). peakΔ≤660 · 하드웨어 Max Control 120°/s 안 배분.
 * 느림 Δ·감도 유지. 보통/빠름은 천장 간격 · 빠름=Assist 풀로 120에 빨리 도달.
 */
object OsmoStickSpeed {
    const val PEAK_DELTA = 660f
    /** 느림: 지금 값 그대로. */
    const val SLOW_DELTA = 480f
    /** 보통: 빠름(660)과 풀스틱 간격 확보. */
    const val NORMAL_DELTA = 520f
    /** 빠름: Assist 풀(=120°/s 목표 천장). */
    const val FAST_DELTA = 660f

    val SLOW: Float get() = SLOW_DELTA / PEAK_DELTA
    val NORMAL: Float get() = NORMAL_DELTA / PEAK_DELTA
    val FAST: Float get() = FAST_DELTA / PEAK_DELTA

    const val SLOW_GAIN = 1.0f
    const val NORMAL_GAIN = 1.8f
    const val FAST_GAIN = 4.0f

    const val SLOW_EXPO = 1.2f
    const val NORMAL_EXPO = 1.0f
    const val FAST_EXPO = 1.0f

    const val START_TIER = 1
    const val SCALE_VERSION = 8
    const val SCALE_VERSION_KEY = "[로닌컨트롤]_osmo_stick_speed_v"

    fun amount(tier: Int): Float = when (tier) {
        0 -> SLOW
        2 -> FAST
        else -> NORMAL
    }

    fun gain(tier: Int): Float = when (tier) {
        0 -> SLOW_GAIN
        2 -> FAST_GAIN
        else -> NORMAL_GAIN
    }

    fun expo(tier: Int): Float = when (tier) {
        0 -> SLOW_EXPO
        2 -> FAST_EXPO
        else -> NORMAL_EXPO
    }

    /** raw(-1…1) → gain 진입 → expo → 단 천장. 축 부호 유지. */
    fun scale(tier: Int, raw: Float): Float {
        val a = abs(raw)
        if (a < 0.0001f) return 0f
        val entered = (a * gain(tier)).coerceAtMost(1f)
        val curved = entered.toDouble().pow(expo(tier).toDouble()).toFloat()
        return sign(raw) * curved * amount(tier)
    }
}
