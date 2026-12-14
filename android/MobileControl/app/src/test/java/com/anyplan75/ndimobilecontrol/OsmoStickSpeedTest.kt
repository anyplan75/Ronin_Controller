package com.anyplan75.ndimobilecontrol

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** 속도 3단 — scaleVersion 21. */
class OsmoStickSpeedTest {
    private fun full(kind: OsmoMobileKind) = (0..2).map { OsmoStickSpeed.scale(it, 1f, kind) }

    @Test
    fun om4V21NormalAndFastSnappier() {
        val k = OsmoMobileKind.OM4
        val (s, n, f) = full(k)
        assertEquals(0.78f, s, 1e-6f)
        assertEquals(1f, n, 1e-6f)
        assertEquals(1f, f, 1e-6f)
        assertEquals(OsmoStickSpeed.OM4_TIERS, OsmoStickSpeed.tiers(k))
        assertTrue("보통이 느림보다 먼저 천장", OsmoStickSpeed.scale(1, 0.15f, k) > OsmoStickSpeed.scale(0, 0.15f, k))
        assertEquals("빠름 ~8%에서 천장", 1f, OsmoStickSpeed.scale(2, 1f / 12f, k), 1e-4f)
        assertTrue("보통 1/8에서 천장", OsmoStickSpeed.scale(1, 0.125f, k) >= 0.99f)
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
    fun om6V21SlowWayDown() {
        val k = OsmoMobileKind.OM6
        val (s, n, f) = full(k)
        assertEquals(0.03f, s, 1e-6f)
        assertEquals(0.22f, n, 1e-6f)
        assertEquals(1f, f, 1e-6f)
        assertTrue("느림 > 데드존", s > 0.02f)
        assertTrue("느림 << 구 v20 느림 0.25", s < 0.10f)
        assertTrue("보통>느림", n > s)
    }

    @Test
    fun om7V21SlowWayDown() {
        val k = OsmoMobileKind.OM7
        val (s, n, f) = full(k)
        assertEquals(0.02f, s, 1e-6f)
        assertEquals(0.15f, n, 1e-6f)
        assertEquals(1f, f, 1e-6f)
        assertTrue("느림 << 구 v20 느림 0.15", s < 0.05f)
        assertTrue("보통>느림", n > s)
    }
}
