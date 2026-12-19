package com.anyplan75.ndimobilecontrol

import kotlin.math.abs
import kotlin.math.pow
import kotlin.math.sign

/**
 * Osmo(TCP·BLE) 패드 속도 3단. 기종별 표 분리.
 *
 * v41: Android OM4 gain1·천장 0.30/0.65/1.0(체감 3단). v40 gain2는 중간 스틱에서
 * 느림·보통이 비슷해 「속도변화 없다」(준 TF110 실기). OM5 표 유지. iPhone은 별도 표.
 */
object OsmoStickSpeed {
    data class Tier(val ceiling: Float, val gain: Float, val expo: Float)

    const val PEAK_DELTA = 660f

    /** 미확인. */
    val BASE_TIERS = listOf(
        Tier(0.60f, 1.0f, 1.0f),
        Tier(0.80f, 1.0f, 1.0f),
        Tier(1.0f, 1.0f, 1.0f),
    )

    /** **OM5** · 04/0C. 준 TF103 정상 — 미변경. */
    val OM5_TIERS = listOf(
        Tier(0.10f, 1.0f, 1.0f),
        Tier(0.20f, 1.0f, 1.0f),
        Tier(0.35f, 1.0f, 1.0f),
    )

    /**
     * **OM4 Android** v41 · Camera 04/01.
     * gain=1 → 풀스틱=천장 그대로. 느림0.30 · 보통0.65 · 빠름1.0 (간격≥0.30).
     */
    val OM4_TIERS = listOf(
        Tier(0.30f, 1.0f, 1.0f),
        Tier(0.65f, 1.0f, 1.0f),
        Tier(1.0f, 1.0f, 1.0f),
    )

    /** **OM6=OM7 Android** v30. */
    val WIDE_TIERS = listOf(
        Tier(0.40f, 1.0f, 1.0f),
        Tier(0.70f, 1.0f, 1.0f),
        Tier(1.0f, 1.0f, 1.0f),
    )

    val OM7_TIERS = WIDE_TIERS

    fun tiers(kind: OsmoMobileKind): List<Tier> = when (kind) {
        OsmoMobileKind.OM7 -> OM7_TIERS
        OsmoMobileKind.OM6 -> WIDE_TIERS
        OsmoMobileKind.OM5 -> OM5_TIERS
        OsmoMobileKind.OM4 -> OM4_TIERS
        else -> BASE_TIERS
    }

    val ZOOM_TIERS = listOf(
        Tier(0.03f, 1.0f, 1.5f),
        Tier(0.15f, 1.0f, 1.2f),
        Tier(1.0f, 1.5f, 1.0f),
    )

    const val START_TIER = 1
    /** v41: Android OM4 체감 3단. OM5 유지. prefs 리셋. */
    const val SCALE_VERSION = 41
    const val SCALE_VERSION_KEY = "[로닌컨트롤]_osmo_stick_speed_v"

    fun kindForRelay(remoteKind: OsmoMobileKind?, remoteLabel: String): OsmoMobileKind {
        if (remoteKind != null && remoteKind != OsmoMobileKind.UNKNOWN) return remoteKind
        return OsmoMobileKind.detect(remoteLabel) ?: OsmoMobileKind.UNKNOWN
    }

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
