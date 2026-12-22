package com.anyplan75.ndimobilecontrol

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

/** 속도 3단 — scaleVersion 44(OM4 크게 올림 · OM5/6/7 느림 ×1/3 유지). */
class OsmoStickSpeedTest {
    private val eps = 0.02f

    private fun packet(kind: OsmoMobileKind, tier: Int, raw: Float): Float {
        val scaled = OsmoStickSpeed.scale(tier, raw, kind)
        return if (kind == OsmoMobileKind.OM6 || kind == OsmoMobileKind.OM7 || kind == OsmoMobileKind.OM5) {
            if (abs(scaled) < eps) 0f else scaled
        } else {
            scaled
        }
    }

    @Test
    fun om4AndroidClearThreeTiers() {
        val k = OsmoMobileKind.OM4
        // v44: 세 단 모두 올림. 풀스틱도 느림<보통<빠름.
        assertEquals(0.78f, OsmoStickSpeed.scale(0, 1f, k), 1e-6f)
        assertEquals(0.94f, OsmoStickSpeed.scale(1, 1f, k), 1e-6f)
        assertEquals(1.0f, OsmoStickSpeed.scale(2, 1f, k), 1e-6f)
        val raw = 0.25f
        val s = OsmoStickSpeed.scale(0, raw, k)
        val n = OsmoStickSpeed.scale(1, raw, k)
        val f = OsmoStickSpeed.scale(2, raw, k)
        assertEquals(0.468f, s, 1e-4f)
        assertEquals(0.705f, n, 1e-4f)
        assertEquals(1.0f, f, 1e-4f)
        assertTrue(s < n && n < f)
        assertTrue(OsmoStickSpeed.scale(2, 0.25f, k) > 0.25f)
        assertEquals(44, OsmoStickSpeed.SCALE_VERSION)
    }

    @Test
    fun om5SlowIsOneThirdNormalFastUnchanged() {
        val k = OsmoMobileKind.OM5
        assertEquals(0.033333f, OsmoStickSpeed.scale(0, 1f, k), 1e-6f)
        assertEquals(0.20f, OsmoStickSpeed.scale(1, 1f, k), 1e-6f)
        assertEquals(0.35f, OsmoStickSpeed.scale(2, 1f, k), 1e-6f)
        assertTrue("OM5 느림 풀스틱이 SPEED_EPS 통과", packet(k, 0, 1f) > eps)
    }

    @Test
    fun unrecognizedOsmoUsesBaseTable() {
        for (k in listOf(OsmoMobileKind.OSMO_OTHER, OsmoMobileKind.UNKNOWN)) {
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
        assertEquals(OsmoStickSpeed.OM4_TIERS, OsmoStickSpeed.tiers(OsmoStickSpeed.kindForRelay(OsmoMobileKind.OM4, "")))
        assertEquals(OsmoStickSpeed.WIDE_TIERS, OsmoStickSpeed.tiers(OsmoStickSpeed.kindForRelay(OsmoMobileKind.OM7, "")))
        assertEquals(OsmoStickSpeed.BASE_TIERS, OsmoStickSpeed.tiers(OsmoMobileKind.UNKNOWN))
    }

    @Test
    fun om6AndOm7AndroidTierBaselineSurvivesEps() {
        assertEquals(OsmoStickSpeed.WIDE_TIERS, OsmoStickSpeed.OM7_TIERS)
        for (k in listOf(OsmoMobileKind.OM6, OsmoMobileKind.OM7)) {
            assertEquals("$k slow full", 0.133333f, OsmoStickSpeed.scale(0, 1f, k), 1e-6f)
            assertEquals("$k normal full", 0.70f, OsmoStickSpeed.scale(1, 1f, k), 1e-6f)
            assertEquals("$k fast full", 1f, OsmoStickSpeed.scale(2, 1f, k), 1e-6f)
            val raw = 0.25f
            val s = packet(k, 0, raw)
            val n = packet(k, 1, raw)
            val f = packet(k, 2, raw)
            assertTrue("$k 느림 패킷이 eps 통과", s > eps)
            assertTrue("$k 같은 패드에서 느림<보통<빠름", s < n && n < f)
        }
    }
}
