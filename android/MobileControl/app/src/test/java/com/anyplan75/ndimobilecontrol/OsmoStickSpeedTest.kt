package com.anyplan75.ndimobilecontrol

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** 속도 3단 — scaleVersion 27 (OM4 v25×2). */
class OsmoStickSpeedTest {
    private fun full(kind: OsmoMobileKind) = (0..2).map { OsmoStickSpeed.scale(it, 1f, kind) }

    @Test
    fun om4V27DoublesV25Gains() {
        val k = OsmoMobileKind.OM4
        val (s, n, f) = full(k)
        assertEquals(1f, s, 1e-6f)
        assertEquals(1f, n, 1e-6f)
        assertEquals(1f, f, 1e-6f)
        assertEquals(OsmoStickSpeed.OM4_TIERS, OsmoStickSpeed.tiers(k))
        // v25 g16/28/84 → ×2.
        assertEquals(32f, OsmoStickSpeed.OM4_TIERS[0].gain, 1e-6f)
        assertEquals(56f, OsmoStickSpeed.OM4_TIERS[1].gain, 1e-6f)
        assertEquals(168f, OsmoStickSpeed.OM4_TIERS[2].gain, 1e-6f)
        // gain↑로 0.05는 이미 천장 — 더 작은 raw로 단 차이 확인.
        assertTrue("보통이 느림보다 먼저 천장", OsmoStickSpeed.scale(1, 0.02f, k) > OsmoStickSpeed.scale(0, 0.02f, k))
        assertTrue("빠름 부분스틱 >> 보통", OsmoStickSpeed.scale(2, 0.01f, k) > OsmoStickSpeed.scale(1, 0.01f, k))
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
    fun om6AndOm7SameV25FromV22SlowDiv5() {
        assertEquals(OsmoStickSpeed.WIDE_TIERS, OsmoStickSpeed.OM7_TIERS)
        for (k in listOf(OsmoMobileKind.OM6, OsmoMobileKind.OM7)) {
            val (s, n, f) = full(k)
            assertEquals("$k slow", 0.0024f, s, 1e-6f)
            assertEquals("$k normal", 0.15f, n, 1e-6f)
            assertEquals("$k fast", 1f, f, 1e-6f)
            assertEquals("빠름 gain×1.3", 6.5f, OsmoStickSpeed.WIDE_TIERS[2].gain, 1e-6f)
            assertTrue("$k 느림 = v22/5", s < 0.012f)
            assertTrue("$k 보통>느림", n > s)
        }
    }
}
