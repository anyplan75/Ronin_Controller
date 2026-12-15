package com.anyplan75.ndimobilecontrol

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** 속도 3단 — scaleVersion 23. */
class OsmoStickSpeedTest {
    private fun full(kind: OsmoMobileKind) = (0..2).map { OsmoStickSpeed.scale(it, 1f, kind) }

    @Test
    fun om4V23ShiftedTiersFastGainTimes5() {
        val k = OsmoMobileKind.OM4
        val (s, n, f) = full(k)
        assertEquals(1f, s, 1e-6f)
        assertEquals(1f, n, 1e-6f)
        assertEquals(1f, f, 1e-6f)
        assertEquals(OsmoStickSpeed.OM4_TIERS, OsmoStickSpeed.tiers(k))
        // 구 보통(g16)=새 느림 · 구 빠름(g28)=새 보통 · 새 빠름 g140=g28×5.
        assertEquals(16f, OsmoStickSpeed.OM4_TIERS[0].gain, 1e-6f)
        assertEquals(28f, OsmoStickSpeed.OM4_TIERS[1].gain, 1e-6f)
        assertEquals(140f, OsmoStickSpeed.OM4_TIERS[2].gain, 1e-6f)
        assertTrue("보통이 느림보다 먼저 천장", OsmoStickSpeed.scale(1, 0.05f, k) > OsmoStickSpeed.scale(0, 0.05f, k))
        assertEquals("빠름 ~0.7%에서 천장", 1f, OsmoStickSpeed.scale(2, 1f / 140f, k), 1e-4f)
        assertTrue("보통 1/28에서 천장", OsmoStickSpeed.scale(1, 1f / 28f, k) >= 0.99f)
        assertTrue("빠름 부분스틱 >> 보통", OsmoStickSpeed.scale(2, 0.02f, k) > OsmoStickSpeed.scale(1, 0.02f, k))
    }

    @Test
    fun unrecognizedOsmoUsesBaseTable() {
        for (k in listOf(OsmoMobileKind.OM5, OsmoMobileKind.OSMO_OTHER, OsmoMobileKind.UNKNOWN)) {
            assertEquals("$k", OsmoStickSpeed.BASE_TIERS, OsmoStickSpeed.tiers(k))
        }
    }

    @Test
    fun zoomSpeedUnchanged() {
        assertEquals(0.03f, OsmoStickSpeed.scaleZoom(0, 1f), 1e-6f)
        assertEquals(0.15f, OsmoStickSpeed.scaleZoom(1, 1f), 1e-6f)
    }

    @Test
    fun om6AndOm7SameV23SlowQuarterOfV22() {
        assertEquals(OsmoStickSpeed.WIDE_TIERS, OsmoStickSpeed.OM7_TIERS)
        for (k in listOf(OsmoMobileKind.OM6, OsmoMobileKind.OM7)) {
            val (s, n, f) = full(k)
            assertEquals("$k slow", 0.003f, s, 1e-6f)
            assertEquals("$k normal", 0.15f, n, 1e-6f)
            assertEquals("$k fast", 1f, f, 1e-6f)
            assertTrue("$k 느림 << v22 0.012", s < 0.012f)
            assertTrue("$k 보통>느림", n > s)
        }
    }
}
