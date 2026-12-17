package com.anyplan75.ndimobilecontrol

import kotlin.math.abs
import kotlin.math.pow
import kotlin.math.sign

/**
 * Osmo(TCP·BLE) 패드 속도 3단. OM4·BASE는 공통, OM6/7은 Android 표.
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
     * **OM4** v28: v27(g32/56/168) 유지 · OM4↑ 기준표.
     */
    val OM4_TIERS = listOf(
        Tier(1.0f, 32.0f, 1.0f),
        Tier(1.0f, 56.0f, 1.0f),
        Tier(1.0f, 168.0f, 1.0f),
    )

    /**
     * **OM6=OM7 Android** v29.
     * v28 느림 0.0015는 폰 SPEED_EPS 0.02에 잘려 BLE 패킷이 0 → 너무 느림.
     * 느림 0.05(v28 대비 30배 이상, eps 통과) · 보통 0.25 · 빠름 1.0 유지.
     * iPhone Control 표와 숫자를 따로 둠(준 2026-12-17: 경로가 다르면 각각).
     */
    val WIDE_TIERS = listOf(
        Tier(0.05f, 1.0f, 1.0f),
        Tier(0.25f, 1.0f, 1.0f),
        Tier(1.0f, 4.0f, 1.0f),
    )

    /** OM7 = OM6와 동일 표. */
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
    /** v29: OM6/7 3단 재조정 prefs 리셋. */
    const val SCALE_VERSION = 29
    const val SCALE_VERSION_KEY = "[로닌컨트롤]_osmo_stick_speed_v"

    /** 폰캠 경유 Control. Camera gimbalKind 우선, 없으면 「OM4 · 이름」 라벨. */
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
