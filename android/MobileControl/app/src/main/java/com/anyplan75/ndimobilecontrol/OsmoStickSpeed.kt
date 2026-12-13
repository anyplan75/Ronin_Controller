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
     * OM4·OM5·미확인 Control 패드 3단. BLE 바이트(OM4 golden)와 별개 — 여기만 바꿈.
     * 느림 Δ396: TF36 풀스틱 Δ400으로 OM4가 움직인 실기 기준(그 아래는 실기 근거 없음).
     * 빠름은 Δ660(04/01 축값 상한)이 끝 — 앱으로 더 못 올림(gain 4로 ¼ 스틱부터 천장).
     * 보통만 살짝 낮춰(0.80→0.72) 빠름과 차이를 키움. 그 이상은 Mimo 짐벌 조이스틱 속도 설정. 준 2026-12-13.
     */
    val BASE_TIERS = listOf(
        Tier(0.60f, 1.3f, 1.0f),
        Tier(0.72f, 1.6f, 1.0f),
        Tier(1.0f, 4.0f, 1.0f),
    )

    /**
     * **OM6**(04/0C 속도, 1.0 = 120°/s). OM7과 같은 벌림: 0.035 · 0.25 · 1.0(빠름 gain 2), 셋 다 직선.
     * 느림은 Camera OM6 2% 데드존(0.02 미만 = 0) 위로 — 풀스틱 4.2°/s · 보통 30°/s · 빠름 반 스틱부터 120°/s.
     * v16(0.03 expo1.5 · 0.15 · gain1.5)은 단 차이가 작다는 실기(준 2026-12-13 TF78).
     */
    val WIDE_TIERS = listOf(
        Tier(0.035f, 1.0f, 1.0f),
        Tier(0.25f, 1.0f, 1.0f),
        Tier(1.0f, 2.0f, 1.0f),
    )

    /**
     * OM7(04/01 축값): 느림 0.06(TF78 체감의 ⅓) · 보통 0.45(정상, 유지) · 빠름 gain 2(반 스틱 이하 2배).
     * 빠름 풀스틱은 Δ660 = 04/01 상한이라 그 이상은 Mimo 짐벌 조이스틱 속도. 준 2026-12-13 TF78.
     */
    val OM7_TIERS = listOf(
        Tier(0.06f, 1.0f, 1.0f),
        Tier(0.45f, 1.0f, 1.0f),
        Tier(1.0f, 2.0f, 1.0f),
    )

    fun tiers(kind: OsmoMobileKind): List<Tier> = when (kind) {
        OsmoMobileKind.OM7 -> OM7_TIERS
        OsmoMobileKind.OM6 -> WIDE_TIERS
        else -> BASE_TIERS
    }

    /** Camera 디지털 줌 표. v12부터 실기에서 쓰던 값 그대로 — 기종 표 바꿔도 줌 속도는 안 바뀜. */
    val ZOOM_TIERS = listOf(
        Tier(0.03f, 1.0f, 1.5f),
        Tier(0.15f, 1.0f, 1.2f),
        Tier(1.0f, 1.5f, 1.0f),
    )

    const val START_TIER = 1
    const val SCALE_VERSION = 17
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
