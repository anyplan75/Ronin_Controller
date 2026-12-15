package com.anyplan75.ndimobilecontrol

import kotlin.math.abs
import kotlin.math.pow
import kotlin.math.sign

/**
 * Osmo(TCP·BLE) 패드 속도 3단. iOS·Android 동일 수치.
 *
 * 곡선: raw(-1…1) → gain 진입 → expo(중앙 미세) → 단 천장. 축 부호 유지.
 */
object OsmoStickSpeed {
    data class Tier(val ceiling: Float, val gain: Float, val expo: Float)

    const val PEAK_DELTA = 660f

    /** OM5·미확인 — 구 OM4 golden 유지. */
    val BASE_TIERS = listOf(
        Tier(0.60f, 1.3f, 1.0f),
        Tier(0.72f, 1.6f, 1.0f),
        Tier(1.0f, 4.0f, 1.0f),
    )

    /**
     * **OM4** v25: DB v22(보통 g16 · 빠름 g28)에 준 공식 1회.
     * 느림=g16 · 보통=g28 · 빠름=g84(=g28×3). (v24 g420은 풀스틱 체감 0)
     */
    val OM4_TIERS = listOf(
        Tier(1.0f, 16.0f, 1.0f),
        Tier(1.0f, 28.0f, 1.0f),
        Tier(1.0f, 84.0f, 1.0f),
    )

    /**
     * **OM6=OM7** v25: DB v22 느림 0.012÷5 · 빠름 gain×1.3 · 보통 유지.
     */
    val WIDE_TIERS = listOf(
        Tier(0.0024f, 1.0f, 1.0f),
        Tier(0.15f, 1.0f, 1.0f),
        Tier(1.0f, 6.5f, 1.0f),
    )

    /** OM7 = OM6와 동일 표(v25). */
    val OM7_TIERS = WIDE_TIERS

    fun tiers(kind: OsmoMobileKind): List<Tier> = when (kind) {
        OsmoMobileKind.OM7 -> OM7_TIERS
        OsmoMobileKind.OM6 -> WIDE_TIERS
        OsmoMobileKind.OM4 -> OM4_TIERS
        else -> BASE_TIERS
    }

    val ZOOM_TIERS = listOf(
        Tier(0.03f, 1.0f, 1.5f),
        Tier(0.15f, 1.0f, 1.2f),
        Tier(1.0f, 1.5f, 1.0f),
    )

    const val START_TIER = 1
    /** v26: OM7 04/0C+기종 폴백과 함께 prefs 리셋(표 수치 v25 유지). */
    const val SCALE_VERSION = 26
    const val SCALE_VERSION_KEY = "[로닌컨트롤]_osmo_stick_speed_v"

    fun scale(tier: Int, raw: Float, kind: OsmoMobileKind = OsmoMobileKind.UNKNOWN): Float =
        apply(tiers(kind)[tier.coerceIn(0, 2)], raw)

    fun scaleZoom(tier: Int, raw: Float): Float = apply(ZOOM_TIERS[tier.coerceIn(0, 2)], raw)

    private fun apply(t: Tier, raw: Float): Float {
        val a = abs(raw)
        if (a < 0.0001f) return 0f
        val entered = (a * t.gain).coerceAtMost(1f)
        val curved = entered.toDouble().pow(t.expo.toDouble()).toFloat()
        return sign(raw) * curved * t.ceiling
    }
}
