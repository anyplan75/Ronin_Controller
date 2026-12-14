package com.anyplan75.ndimobilecontrol

import kotlin.math.abs
import kotlin.math.pow
import kotlin.math.sign

/**
 * Osmo(TCP·BLE) 패드 속도 3단. iOS·Android 동일 수치.
 *
 * 곡선: raw(-1…1) → gain 진입 → expo(중앙 미세) → 단 천장. 축 부호 유지.
 * 기종별 표:
 * - 기본 = OM4 기준(golden) · OM5 · 이름 미확인(Osmo·DJI-xxxx). Camera도 미확인을 OM4와 같은 04/01 어댑터로 보냄.
 * - 넓힘 = OM6(04/0C 속도). OM7은 느림만 별도 상향.
 *   v12~14는 미확인을 넓힘(느림 0.03·보통 0.15)으로 보내 Camera가 「Osmo」로 알린 OM4가 빠름에서만 움직였음(준 2026-12-13).
 */
object OsmoStickSpeed {
    data class Tier(val ceiling: Float, val gain: Float, val expo: Float)

    const val PEAK_DELTA = 660f

    /**
     * OM5·미확인 Control 패드 3단(구 OM4 golden 유지).
     * 느림 Δ396 · 보통 0.72 · 빠름 Δ660. OM4만 v20에서 한 단 올림.
     */
    val BASE_TIERS = listOf(
        Tier(0.60f, 1.3f, 1.0f),
        Tier(0.72f, 1.6f, 1.0f),
        Tier(1.0f, 4.0f, 1.0f),
    )

    /**
     * **OM4만** v20: 전 단 한 단계↑(준: 보통=느림·빠름=보통 체감).
     * 느림=구 보통 · 보통=구 빠름 · 빠름=같은 천장+gain↑(¼→⅙ 스틱에서 천장).
     */
    val OM4_TIERS = listOf(
        Tier(0.72f, 1.6f, 1.0f),
        Tier(1.0f, 4.0f, 1.0f),
        Tier(1.0f, 6.0f, 1.0f),
    )

    /**
     * **OM6**(04/0C 속도, 1.0 = 120°/s). v20: OM7과 같게 느림=구 보통 · 빠름 gain↑.
     * 느림 0.25(구 보통=30°/s) · 보통 0.50 · 빠름 gain 5. 데드존 0.02 위 유지.
     */
    val WIDE_TIERS = listOf(
        Tier(0.25f, 1.0f, 1.0f),
        Tier(0.50f, 1.0f, 1.0f),
        Tier(1.0f, 5.0f, 1.0f),
    )

    /**
     * OM7(04/01): v20 — 느림=구 보통(0.15) · 보통 0.40 · 빠름 gain 5.
     * 준 2026-12-14: OM6·OM7 같이 느림=지금 보통, 빠름↑.
     */
    val OM7_TIERS = listOf(
        Tier(0.15f, 1.0f, 1.0f),
        Tier(0.40f, 1.0f, 1.0f),
        Tier(1.0f, 5.0f, 1.0f),
    )

    fun tiers(kind: OsmoMobileKind): List<Tier> = when (kind) {
        OsmoMobileKind.OM7 -> OM7_TIERS
        OsmoMobileKind.OM6 -> WIDE_TIERS
        OsmoMobileKind.OM4 -> OM4_TIERS
        else -> BASE_TIERS
    }

    /** Camera 디지털 줌 표. v12부터 실기에서 쓰던 값 그대로 — 기종 표 바꿔도 줌 속도는 안 바뀜. */
    val ZOOM_TIERS = listOf(
        Tier(0.03f, 1.0f, 1.5f),
        Tier(0.15f, 1.0f, 1.2f),
        Tier(1.0f, 1.5f, 1.0f),
    )

    const val START_TIER = 1
    const val SCALE_VERSION = 20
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
