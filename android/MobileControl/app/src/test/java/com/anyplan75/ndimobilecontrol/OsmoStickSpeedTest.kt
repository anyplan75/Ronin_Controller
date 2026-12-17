package com.anyplan75.ndimobilecontrol

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

/** 속도 3단 — scaleVersion 30. 패드는 아날로그, 단은 기준 배율. */
class OsmoStickSpeedTest {
    private val eps = 0.02f

    private fun packet(kind: OsmoMobileKind, tier: Int, raw: Float): Float {
        val scaled = OsmoStickSpeed.scale(tier, raw, kind)
        // OM6/7 Camera clamp: |v| < SPEED_EPS 이면 0. OM4는 eps 없음.
        return if (kind == OsmoMobileKind.OM6 || kind == OsmoMobileKind.OM7) {
            if (abs(scaled) < eps) 0f else scaled
        } else {
            scaled
        }
    }

    @Test
    fun om4KeepsAnalogAndTierBaseline() {
        val k = OsmoMobileKind.OM4
        assertEquals(0.60f, OsmoStickSpeed.scale(0, 1f, k), 1e-6f)
        assertEquals(0.80f, OsmoStickSpeed.scale(1, 1f, k), 1e-6f)
        assertEquals(1f, OsmoStickSpeed.scale(2, 1f, k), 1e-6f)
        // 예전 gain 32는 raw 0.05에서 세 단이 모두 1.0. 지금은 아날로그×단.
        val raw = 0.25f
        val s = OsmoStickSpeed.scale(0, raw, k)
        val n = OsmoStickSpeed.scale(1, raw, k)
        val f = OsmoStickSpeed.scale(2, raw, k)
        assertEquals(0.15f, s, 1e-6f)
        assertEquals(0.20f, n, 1e-6f)
        assertEquals(0.25f, f, 1e-6f)
        assertTrue(s < n && n < f)
        assertTrue("작은 패드는 풀스틱보다 느림", s < OsmoStickSpeed.scale(0, 1f, k))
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
            // 04/0C 0.1°/s
            assertEquals(120, (s * 1200f).toInt())
            assertEquals(210, (n * 1200f).toInt())
            assertEquals(300, (f * 1200f).toInt())
        }
    }
}
