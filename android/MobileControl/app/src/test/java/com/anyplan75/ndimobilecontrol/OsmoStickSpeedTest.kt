package com.anyplan75.ndimobilecontrol

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * 속도 3단 기종별 표.
 * OM4 = v20 한 단↑ · OM5·미확인 = 구 golden · OM6 = v19 · OM7 = v20.
 */
class OsmoStickSpeedTest {
    private fun full(kind: OsmoMobileKind) = (0..2).map { OsmoStickSpeed.scale(it, 1f, kind) }

    @Test
    fun om4V20TiersOneStepUp() {
        val k = OsmoMobileKind.OM4
        val (s, n, f) = full(k)
        assertEquals(0.72f, s, 1e-6f)
        assertEquals(1f, n, 1e-6f)
        assertEquals(1f, f, 1e-6f)
        assertEquals(OsmoStickSpeed.OM4_TIERS, OsmoStickSpeed.tiers(k))
        assertTrue("OM4 느림 풀스틱 Δ≥470", s * OsmoStickSpeed.PEAK_DELTA >= 470f)
        assertTrue("OM4 보통>느림", n > s)
        val half = (0..2).map { OsmoStickSpeed.scale(it, 0.5f, k) }
        assertTrue("OM4 반 스틱도 단마다 커짐", half[0] < half[1] && half[1] <= half[2])
        assertEquals("보통 반 스틱=천장(gain 4)", 1f, half[1], 1e-6f)
        assertEquals("빠름 ⅙ 근처 천장(gain 6)", 1f, OsmoStickSpeed.scale(2, 1f / 6f, k), 1e-5f)
        assertTrue("빠름이 보통보다 먼저 천장", OsmoStickSpeed.scale(2, 0.2f, k) > OsmoStickSpeed.scale(1, 0.2f, k))
    }

    /** v12~14 회귀: 미확인은 구 OM4 표(넓힘 금지). */
    @Test
    fun unrecognizedOsmoUsesBaseTable() {
        for (k in listOf(OsmoMobileKind.OM5, OsmoMobileKind.OSMO_OTHER, OsmoMobileKind.UNKNOWN)) {
            assertEquals("$k", OsmoStickSpeed.BASE_TIERS, OsmoStickSpeed.tiers(k))
        }
        assertEquals(OsmoMobileKind.OSMO_OTHER, OsmoMobileKind.detect("Osmo · DJI-1A2B"))
    }

    @Test
    fun zoomSpeedUnchanged() {
        assertEquals(0.03f, OsmoStickSpeed.scaleZoom(0, 1f), 1e-6f)
        assertEquals(0.15f, OsmoStickSpeed.scaleZoom(1, 1f), 1e-6f)
        assertEquals(-1f, OsmoStickSpeed.scaleZoom(2, -1f), 1e-6f)
    }

    /** OM6 v20: 느림=구 보통 · 보통 0.50 · 빠름 gain 5(OM7과 같은 방향). */
    @Test
    fun om6V20SlowIsOldNormalFastSnappier() {
        val k = OsmoMobileKind.OM6
        val (s, n, f) = full(k)
        assertEquals(0.25f, s, 1e-6f)
        assertEquals(0.50f, n, 1e-6f)
        assertEquals(1f, f, 1e-6f)
        assertTrue("OM6 느림 > 데드존 0.02", s > 0.02f)
        assertTrue("OM6 보통>느림", n > s)
        assertEquals("빠름 ⅕=천장(gain 5)", 1f, OsmoStickSpeed.scale(2, 0.2f, k), 1e-5f)
        assertEquals(-s, OsmoStickSpeed.scale(0, -1f, k), 1e-6f)
    }

    /** OM7 v20: 느림=구 보통 · 보통 0.40 · 빠름 gain 5. */
    @Test
    fun om7V20SlowIsOldNormalFastSnappier() {
        val k = OsmoMobileKind.OM7
        val (s, n, f) = full(k)
        assertEquals(0.15f, s, 1e-6f)
        assertEquals(0.40f, n, 1e-6f)
        assertEquals(1f, f, 1e-6f)
        assertTrue("OM7 보통>느림", n > s)
        assertTrue("OM7 빠름>보통", f > n)
        val fifth = OsmoStickSpeed.scale(2, 0.2f, k)
        assertEquals("빠름 ⅕ 스틱=천장(gain 5)", 1f, fifth, 1e-5f)
        assertEquals(OsmoStickSpeed.OM7_TIERS, OsmoStickSpeed.tiers(k))
    }
}
