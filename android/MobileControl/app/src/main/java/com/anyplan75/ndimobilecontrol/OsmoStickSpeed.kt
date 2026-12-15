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
     * **OM4만** v24: 지금의 보통→새 느림 · 구 빠름→새 보통 · 새 빠름=지금 빠름 gain×3(준 확정).
     * 천장 1.0은 04/01 상한 — gain으로 부분 스틱 체감(느림 g28 · 보통 g140 · 빠름 g420).
     */
    val OM4_TIERS = listOf(
        Tier(1.0f, 28.0f, 1.0f),
        Tier(1.0f, 140.0f, 1.0f),
        Tier(1.0f, 420.0f, 1.0f),
    )

    /**
     * **OM6=OM7** v24: 느림=지금÷5(0.003→0.0006) · 빠름 gain×1.3(5→6.5) · 보통 유지.
     */
    val WIDE_TIERS = listOf(
        Tier(0.0006f, 1.0f, 1.0f),
        Tier(0.15f, 1.0f, 1.0f),
        Tier(1.0f, 6.5f, 1.0f),
    )

    /** OM7 = OM6와 동일 표(v24). */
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
    const val SCALE_VERSION = 24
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
