package com.anyplan75.ndimobilecontrol

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** 속도 3단 — scaleVersion 29 (OM4↑ · OM6/7 Android 느림 패킷 복구). */
class OsmoStickSpeedTest {
    private fun full(kind: OsmoMobileKind) = (0..2).map { OsmoStickSpeed.scale(it, 1f, kind) }

    @Test
    fun om4V28KeepsAggressiveGains() {
        val k = OsmoMobileKind.OM4
        val (s, n, f) = full(k)
        assertEquals(1f, s, 1e-6f)
        assertEquals(1f, n, 1e-6f)
        assertEquals(1f, f, 1e-6f)
        assertEquals(OsmoStickSpeed.OM4_TIERS, OsmoStickSpeed.tiers(k))
        assertEquals(32f, OsmoStickSpeed.OM4_TIERS[0].gain, 1e-6f)
        assertEquals(56f, OsmoStickSpeed.OM4_TIERS[1].gain, 1e-6f)
        assertEquals(168f, OsmoStickSpeed.OM4_TIERS[2].gain, 1e-6f)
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
    fun relayKindUsesCameraNotDisconnectedLocalBle() {
        assertEquals(OsmoMobileKind.OM4, OsmoStickSpeed.kindForRelay(OsmoMobileKind.OM4, "Osmo"))
        assertEquals(OsmoMobileKind.OM7, OsmoStickSpeed.kindForRelay(null, "OM7 · Pocket"))
        assertEquals(OsmoMobileKind.OM4, OsmoStickSpeed.kindForRelay(null, "OM4 · Galaxy"))
        // 로컬 BLE가 끊긴 unknown을 쓰면 BASE. 릴레이는 Camera 기종.
        assertEquals(OsmoStickSpeed.OM4_TIERS, OsmoStickSpeed.tiers(OsmoStickSpeed.kindForRelay(OsmoMobileKind.OM4, "")))
        assertEquals(OsmoStickSpeed.WIDE_TIERS, OsmoStickSpeed.tiers(OsmoStickSpeed.kindForRelay(OsmoMobileKind.OM7, "")))
        assertEquals(OsmoStickSpeed.BASE_TIERS, OsmoStickSpeed.tiers(OsmoMobileKind.UNKNOWN))
    }

    @Test
    fun om6AndOm7AndroidV29SlowAboveEps() {
        assertEquals(OsmoStickSpeed.WIDE_TIERS, OsmoStickSpeed.OM7_TIERS)
        for (k in listOf(OsmoMobileKind.OM6, OsmoMobileKind.OM7)) {
            val (s, n, f) = full(k)
            assertEquals("$k slow", 0.05f, s, 1e-6f)
            assertEquals("$k normal", 0.25f, n, 1e-6f)
            assertEquals("$k fast", 1f, f, 1e-6f)
            assertTrue("$k 느림 > v28×5", s > 0.0015f * 5f)
            assertTrue("$k 느림이 SPEED_EPS 0.02 통과", s > 0.02f)
            assertTrue("$k 보통>느림", n > s)
            assertTrue("$k 빠름>보통", f > n)
        }
    }
}
