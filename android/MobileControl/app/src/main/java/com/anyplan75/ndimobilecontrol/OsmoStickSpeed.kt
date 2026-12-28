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
     * **OM4 Android 팬·틸트** · Camera 04/01. 느림·빠름은 v44 값. 더 빠르게는 이 표가 아니라 Camera의 전송 간격으로 올림
     * (`OM4Adapter.padStickIntervalMs`) — 표는 출력 1.0(축 Δ660)이 상한이라 끝까지 밀 때 못 올림.
     */
    val OM4_TIERS = listOf(
        Tier(0.78f, 2.4f, 1.0f),
        /** 준 12-28: 보통이 너무 빨라 절반으로. 절반(0.47)은 느림보다 느려져서 느림 바로 위까지만 낮춤. */
        Tier(0.82f, 2.4f, 1.0f),
        Tier(1.0f, 4.0f, 1.0f),
    )

    /** OM4 요. 보통 팬·틸트만 낮췄으므로 요는 이전 값을 따로 둔다. */
    val OM4_YAW_TIERS = listOf(OM4_TIERS[0], Tier(0.94f, 3.0f, 1.0f), OM4_TIERS[2])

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

    fun scaleYaw(tier: Int, raw: Float, kind: OsmoMobileKind = OsmoMobileKind.UNKNOWN): Float =
        if (kind == OsmoMobileKind.OM4) apply(OM4_YAW_TIERS[tier.coerceIn(0, 2)], raw) else scale(tier, raw, kind)

    fun scaleZoom(tier: Int, raw: Float): Float = apply(ZOOM_TIERS[tier.coerceIn(0, 2)], raw)

    private fun apply(t: Tier, raw: Float): Float {
        val a = abs(raw)
        if (a < 0.0001f) return 0f
        val entered = (a * t.gain).coerceAtMost(1f)
        val curved = entered.toDouble().pow(t.expo.toDouble()).toFloat()
        return sign(raw) * curved * t.ceiling
    }
}
