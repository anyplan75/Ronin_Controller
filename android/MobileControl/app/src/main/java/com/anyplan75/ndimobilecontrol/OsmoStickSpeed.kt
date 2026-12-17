package com.anyplan75.ndimobilecontrol

import kotlin.math.abs
import kotlin.math.pow
import kotlin.math.sign

/**
 * Osmo(TCP·BLE) 패드 속도 3단. OM4·BASE는 공통, OM6/7은 Android 표.
 *
 * 준 2026-12-17: 패드를 조금만 밀면 느린 것은 정상. 3단은 그 아날로그의 **기준 배율**.
 * gain·expo는 1 — 출력 = raw × 단 천장. 일찍 천장에 붙이지 않음.
 */
object OsmoStickSpeed {
    data class Tier(val ceiling: Float, val gain: Float, val expo: Float)

    const val PEAK_DELTA = 660f

    /** OM5·미확인. 아날로그 유지, 단은 기준 배율만. */
    val BASE_TIERS = listOf(
        Tier(0.60f, 1.0f, 1.0f),
        Tier(0.80f, 1.0f, 1.0f),
        Tier(1.0f, 1.0f, 1.0f),
    )

    /**
     * **OM4** v30. 예전 gain 32/56/168은 raw 0.04부터 세 단이 모두 천장 1.0
     * → 04/01 패킷이 같아짐. 풀스틱 느림 0.60은 OM4 실기 하한(Δ396) 유지.
     */
    val OM4_TIERS = listOf(
        Tier(0.60f, 1.0f, 1.0f),
        Tier(0.80f, 1.0f, 1.0f),
        Tier(1.0f, 1.0f, 1.0f),
    )

    /**
     * **OM6=OM7 Android** v30.
     * v29 느림 0.05는 반 스틱 전 값이 SPEED_EPS 0.02에 잘림. 빠름 gain 4는
     * raw 0.25부터 천장 1.0이라 아날로그가 사라짐.
     * 안드가 느리다던 실기에 맞춰 iPhone보다 느림·보통을 한 단 높임.
     * 풀스틱 0.40/0.70/1.0. raw 0.20에서 느림 0.08이 eps를 넘음.
     */
    val WIDE_TIERS = listOf(
        Tier(0.40f, 1.0f, 1.0f),
        Tier(0.70f, 1.0f, 1.0f),
        Tier(1.0f, 1.0f, 1.0f),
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
    /** v30: 3단 = 아날로그 기준 배율. prefs 리셋. */
    const val SCALE_VERSION = 30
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
