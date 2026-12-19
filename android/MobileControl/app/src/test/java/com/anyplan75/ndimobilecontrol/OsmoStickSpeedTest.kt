package com.anyplan75.ndimobilecontrol

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

/** 속도 3단 — scaleVersion 35. */
class OsmoStickSpeedTest {
    private val eps = 0.02f

    private fun packet(kind: OsmoMobileKind, tier: Int, raw: Float): Float {
        val scaled = OsmoStickSpeed.scale(tier, raw, kind)
        return if (kind == OsmoMobileKind.OM6 || kind == OsmoMobileKind.OM7 ||
            kind == OsmoMobileKind.OM5 || kind == OsmoMobileKind.OM4
        ) {
            if (abs(scaled) < eps) 0f else scaled
        } else {
            scaled
        }
    }

    @Test
    fun om4SpeedTiersWideHigh() {
        val k = OsmoMobileKind.OM4
        assertEquals(0.65f, OsmoStickSpeed.scale(0, 1f, k), 1e-6f)
        assertEquals(0.85f, OsmoStickSpeed.scale(1, 1f, k), 1e-6f)
        assertEquals(1f, OsmoStickSpeed.scale(2, 1f, k), 1e-6f)
        val raw = 0.5f
        val s = OsmoStickSpeed.scale(0, raw, k)
        val n = OsmoStickSpeed.scale(1, raw, k)
        val f = OsmoStickSpeed.scale(2, raw, k)
        assertTrue(s < n && n < f)
        assertEquals(0.325f, s, 1e-4f)
        assertEquals(0.425f, n, 1e-4f)
        assertEquals(0.5f, f, 1e-4f)
    }

    @Test
    fun om5SpeedTiersWideLow() {
        val k = OsmoMobileKind.OM5
        assertEquals(OsmoStickSpeed.OM5_TIERS, OsmoStickSpeed.tiers(k))
        assertEquals(0.10f, OsmoStickSpeed.scale(0, 1f, k), 1e-6f)
        assertEquals(0.20f, OsmoStickSpeed.scale(1, 1f, k), 1e-6f)
        assertEquals(0.35f, OsmoStickSpeed.scale(2, 1f, k), 1e-6f)
        val raw = 0.5f
        val s = packet(k, 0, raw)
        val n = packet(k, 1, raw)
        val f = packet(k, 2, raw)
        assertTrue(s < n && n < f)
        assertTrue(s > eps)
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
        assertEquals(OsmoMobileKind.OM4, OsmoStickSpeed.kindForRelay(null, "OM4 · Galaxy"))
        assertEquals(OsmoStickSpeed.OM4_TIERS, OsmoStickSpeed.tiers(OsmoStickSpeed.kindForRelay(OsmoMobileKind.OM4, "")))
        assertEquals(OsmoStickSpeed.WIDE_TIERS, OsmoStickSpeed.tiers(OsmoStickSpeed.kindForRelay(OsmoMobileKind.OM7, "")))
        assertEquals(OsmoStickSpeed.BASE_TIERS, OsmoStickSpeed.tiers(OsmoMobileKind.UNKNOWN))
    }

    @Test
    fun om6AndOm7AndroidTierBaselineSurvivesEps() {
        assertEquals(OsmoStickSpeed.WIDE_TIERS, OsmoStickSpeed.OM7_TIERS)
        for (k in listOf(OsmoMobileKind.OM6, OsmoMobileKind.OM7)) {
            assertEquals("$k slow full", 0.40f, OsmoStickSpeed.scale(0, 1f, k), 1e-6f)
            assertEquals("$k normal full", 0.70f, OsmoStickSpeed.scale(1, 1f, k), 1e-6f)
            assertEquals("$k fast full", 1f, OsmoStickSpeed.scale(2, 1f, k), 1e-6f)
            val raw = 0.25f
            val s = packet(k, 0, raw)
            val n = packet(k, 1, raw)
            val f = packet(k, 2, raw)
            assertEquals("$k slow packet", 0.10f, s, 1e-6f)
            assertEquals("$k normal packet", 0.175f, n, 1e-6f)
            assertEquals("$k fast packet", 0.25f, f, 1e-6f)
            assertTrue("$k 느림 패킷이 eps 통과", s > eps)
            assertTrue("$k 같은 패드에서 느림<보통<빠름", s < n && n < f)
            assertEquals(120, (s * 1200f).toInt())
            assertEquals(210, (n * 1200f).toInt())
            assertEquals(300, (f * 1200f).toInt())
        }
    }
}
