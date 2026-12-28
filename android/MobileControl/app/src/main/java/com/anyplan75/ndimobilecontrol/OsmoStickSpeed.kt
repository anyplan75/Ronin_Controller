package com.anyplan75.ndimobilecontrol

import kotlin.math.abs
import kotlin.math.pow
import kotlin.math.sign

/**
 * Osmo(TCP·BLE) 패드 속도 3단. 기종별 표 분리.
 *
 * v44: OM4 느림·보통·빠름을 크게 올림(준 12-22). OM5/6/7 느림 ×1/3 유지. iPhone은 별도 표.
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

    /** **OM5** · 04/0C. 보통·빠름 TF103 유지. 느림만 ×1/3. */
    val OM5_TIERS = listOf(
        Tier(0.033333f, 1.0f, 1.0f),
        Tier(0.20f, 1.0f, 1.0f),
        Tier(0.35f, 1.0f, 1.0f),
    )

    /**
     * **OM4 Android** · Camera 04/01. 준 12-28: v44 값 × 1.2(출력 = 입력 × gain × ceiling).
     * v44는 0.78·2.4 / 0.94·3.0 / 1.0·4.0. 출력 1.0(축 Δ660)이 상한이라 보통은 1.128 → 1.0으로 자르고
     * 남은 배율을 gain에 넣음. 풀스틱에서는 느림 +20% · 보통 +6.4% · 빠름 0%.
     * SCALE_VERSION은 그대로 — 올리면 저장된 단이 보통으로 돌아감.
     */
    val OM4_TIERS = listOf(
        Tier(0.936f, 2.4f, 1.0f),
        Tier(1.0f, 3.384f, 1.0f),
        Tier(1.0f, 4.8f, 1.0f),
    )

    /** **OM6=OM7 Android**. 보통·빠름 유지. 느림만 구 0.40의 ×1/3. */
    val WIDE_TIERS = listOf(
        Tier(0.133333f, 1.0f, 1.0f),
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
    /** v44: OM4 크게 올림. prefs 리셋. OM5/6/7 느림 ×1/3 유지. */
    const val SCALE_VERSION = 44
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
