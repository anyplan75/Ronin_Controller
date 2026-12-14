package com.anyplan75.ndimobilecontrol

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** 속도 3단 — scaleVersion 22. */
class OsmoStickSpeedTest {
    private fun full(kind: OsmoMobileKind) = (0..2).map { OsmoStickSpeed.scale(it, 1f, kind) }

    @Test
    fun om4V22NormalAndFastMuchSnappier() {
        val k = OsmoMobileKind.OM4
        val (s, n, f) = full(k)
        assertEquals(0.78f, s, 1e-6f)
        assertEquals(1f, n, 1e-6f)
        assertEquals(1f, f, 1e-6f)
        assertEquals(OsmoStickSpeed.OM4_TIERS, OsmoStickSpeed.tiers(k))
        assertTrue("보통이 느림보다 먼저 천장", OsmoStickSpeed.scale(1, 0.10f, k) > OsmoStickSpeed.scale(0, 0.10f, k))
        assertEquals("빠름 ~3.6%에서 천장", 1f, OsmoStickSpeed.scale(2, 1f / 28f, k), 1e-4f)
        assertTrue("보통 1/16에서 천장", OsmoStickSpeed.scale(1, 1f / 16f, k) >= 0.99f)
        assertTrue("보통 부분스틱 >> v21 g8", OsmoStickSpeed.scale(1, 0.08f, k) > 0.9f)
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
    fun om6AndOm7SameV22SlowWayDown() {
        assertEquals(OsmoStickSpeed.WIDE_TIERS, OsmoStickSpeed.OM7_TIERS)
        for (k in listOf(OsmoMobileKind.OM6, OsmoMobileKind.OM7)) {
            val (s, n, f) = full(k)
            assertEquals("$k slow", 0.012f, s, 1e-6f)
            assertEquals("$k normal", 0.15f, n, 1e-6f)
            assertEquals("$k fast", 1f, f, 1e-6f)
            assertTrue("$k 느림 << v21", s < 0.02f)
            assertTrue("$k 보통>느림", n > s)
        }
    }
}
