package com.anyplan75.ndimobilecontrol

import kotlin.math.abs
import kotlin.math.pow
import kotlin.math.sign

/**
 * Osmo(TCP·BLE) 패드 속도 3단. iOS·Android 동일 수치.
 *
 * 곡선: raw(-1…1) → gain 진입 → expo(중앙 미세) → 단 천장. 축 부호 유지.
 * 기종별 표:
 * - 기본(v8) = OM4 기준(golden) · OM5·미확인. 천장 Δ480/520/660 · gain 1.0/1.8/4.0.
 * - 넓힘 = OM6(·미확정). OM7은 느림만 별도 상향.
 *   그 상태에서 v8은 세 단 모두 천장 근처라 전부 빠름처럼 보였음(준 2026-12-12 실기).
 */
object OsmoStickSpeed {
    data class Tier(val ceiling: Float, val gain: Float, val expo: Float)

    const val PEAK_DELTA = 660f

    /**
     * OM4·OM5 Control 패드 3단. BLE 바이트(OM4 golden)와 별개 — 여기만 바꿈.
     * TF68: 0.20/0.50 느림·보통 무반응 → 0.40/0.70/1.0(≈Δ264/462/660). 준 2026-12-13.
     */
    val BASE_TIERS = listOf(
        Tier(0.40f, 1.0f, 1.2f),
        Tier(0.70f, 1.2f, 1.05f),
        Tier(1.0f, 2.0f, 1.0f),
    )

    /**
     * 짐벌 조이스틱 「빠름」 전제. **OM6**(·미확정). 풀스틱 ≈ 3.6 · 18 · 120°/s.
     * 기기 상한 120°/s — 빠름은 이미 천장.
     */
    val WIDE_TIERS = listOf(
        Tier(0.03f, 1.0f, 1.5f),
        Tier(0.15f, 1.0f, 1.2f),
        Tier(1.0f, 1.5f, 1.0f),
    )

    /** OM7: 느림만 상향(0.03→0.07 ≈ 8.4°/s). 보통·빠름은 wide와 동일. 준 2026-12-13. */
    val OM7_TIERS = listOf(
        Tier(0.07f, 1.0f, 1.4f),
        Tier(0.15f, 1.0f, 1.2f),
        Tier(1.0f, 1.5f, 1.0f),
    )

    fun tiers(kind: OsmoMobileKind): List<Tier> = when (kind) {
        OsmoMobileKind.OM7 -> OM7_TIERS
        OsmoMobileKind.OM6, OsmoMobileKind.OSMO_OTHER, OsmoMobileKind.UNKNOWN -> WIDE_TIERS
        else -> BASE_TIERS
    }

    const val START_TIER = 1
    const val SCALE_VERSION = 14
    const val SCALE_VERSION_KEY = "[로닌컨트롤]_osmo_stick_speed_v"

    fun scale(tier: Int, raw: Float, kind: OsmoMobileKind = OsmoMobileKind.UNKNOWN): Float {
        val a = abs(raw)
        if (a < 0.0001f) return 0f
        val t = tiers(kind)[tier.coerceIn(0, 2)]
        val entered = (a * t.gain).coerceAtMost(1f)
        val curved = entered.toDouble().pow(t.expo.toDouble()).toFloat()
        return sign(raw) * curved * t.ceiling
    }
}
