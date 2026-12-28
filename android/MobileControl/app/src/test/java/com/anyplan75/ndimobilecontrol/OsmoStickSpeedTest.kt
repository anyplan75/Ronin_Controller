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
        // 12-28: v44 × 1.2. 풀스틱은 출력 상한 1.0에 걸려 보통=빠름.
        assertEquals(0.936f, OsmoStickSpeed.scale(0, 1f, k), 1e-6f)
        assertEquals(1.0f, OsmoStickSpeed.scale(1, 1f, k), 1e-6f)
        assertEquals(1.0f, OsmoStickSpeed.scale(2, 1f, k), 1e-6f)
        val raw = 0.2f
        val s = OsmoStickSpeed.scale(0, raw, k)
        val n = OsmoStickSpeed.scale(1, raw, k)
        val f = OsmoStickSpeed.scale(2, raw, k)
        assertEquals(0.44928f, s, 1e-4f)
        assertEquals(0.6768f, n, 1e-4f)
        assertEquals(0.96f, f, 1e-4f)
        assertTrue(s < n && n < f)
        assertTrue(OsmoStickSpeed.scale(2, 0.25f, k) > 0.25f)
        assertEquals(44, OsmoStickSpeed.SCALE_VERSION)
    }

    /** 모든 입력에서 v44 출력 × 1.2, 상한 1.0. */
    @Test
    fun om4AndroidIsTwentyPercentFasterUntilClamp() {
        val v44 = listOf(0.78f to 2.4f, 0.94f to 3.0f, 1.0f to 4.0f)
        for ((tier, old) in v44.withIndex()) {
            for (step in 1..20) {
                val raw = step / 20f
                val before = (raw * old.second).coerceAtMost(1f) * old.first
                val expected = (before * 1.2f).coerceAtMost(1f)
                val now = OsmoStickSpeed.scale(tier, raw, OsmoMobileKind.OM4)
                // 보통은 꺾이는 지점이 달라 상한 근처에서만 조금 더 빠를 수 있음.
                assertTrue("단 $tier 입력 $raw", now >= expected - 1e-3f && now <= 1f)
                assertEquals("단 $tier 반대 방향", -now, OsmoStickSpeed.scale(tier, -raw, OsmoMobileKind.OM4), 1e-6f)
            }
        }
        assertEquals(1.2f, OsmoStickSpeed.scale(0, 0.1f, OsmoMobileKind.OM4) / (0.1f * 2.4f * 0.78f), 1e-3f)
        assertEquals(1.2f, OsmoStickSpeed.scale(1, 0.1f, OsmoMobileKind.OM4) / (0.1f * 3.0f * 0.94f), 1e-3f)
        assertEquals(1.2f, OsmoStickSpeed.scale(2, 0.1f, OsmoMobileKind.OM4) / (0.1f * 4.0f), 1e-3f)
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
