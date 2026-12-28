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
        // 느림·빠름은 v44 그대로. 보통만 느림 바로 위까지 낮춤.
        assertEquals(0.78f, OsmoStickSpeed.scale(0, 1f, k), 1e-6f)
        assertEquals(0.82f, OsmoStickSpeed.scale(1, 1f, k), 1e-6f)
        assertEquals(1.0f, OsmoStickSpeed.scale(2, 1f, k), 1e-6f)
        val raw = 0.25f
        val s = OsmoStickSpeed.scale(0, raw, k)
        val n = OsmoStickSpeed.scale(1, raw, k)
        val f = OsmoStickSpeed.scale(2, raw, k)
        assertEquals(0.468f, s, 1e-4f)
        assertEquals(0.492f, n, 1e-4f)
        assertEquals(1.0f, f, 1e-4f)
        for (i in 1..100) {
            val r = i / 100f
            val (a, b, c) = (0..2).map { OsmoStickSpeed.scale(it, r, k) }
            assertTrue("$r", a < b && b < c)
        }
        assertTrue(OsmoStickSpeed.scale(2, 0.25f, k) > 0.25f)
        assertEquals(44, OsmoStickSpeed.SCALE_VERSION)
    }

    /** 요는 보통 팬·틸트를 낮춘 뒤에도 이전 값 그대로. */
    @Test
    fun om4YawKeepsPreviousSpeed() {
        val before = listOf(0.78f to 2.4f, 0.94f to 3.0f, 1.0f to 4.0f)
        for ((tier, v) in before.withIndex()) for (raw in listOf(-1f, -0.2f, 0.1f, 0.3f, 1f)) {
            val want = (raw * v.second).coerceIn(-1f, 1f) * v.first
            assertEquals("$tier $raw", want, OsmoStickSpeed.scaleYaw(tier, raw, OsmoMobileKind.OM4), 1e-5f)
        }
        for (k in OsmoMobileKind.values().filter { it != OsmoMobileKind.OM4 }) {
            assertEquals("$k", OsmoStickSpeed.scale(1, 0.5f, k), OsmoStickSpeed.scaleYaw(1, 0.5f, k), 0f)
        }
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
