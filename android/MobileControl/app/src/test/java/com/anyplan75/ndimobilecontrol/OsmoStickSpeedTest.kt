package com.anyplan75.ndimobilecontrol

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * 속도 3단 기종별 표.
 * OM4·OM5 = Control 패드 표 · OM6 = 넓힘 · OM7 = 느림만 상향.
 */
class OsmoStickSpeedTest {
    private fun full(kind: OsmoMobileKind) = (0..2).map { OsmoStickSpeed.scale(it, 1f, kind) }

    @Test
    fun om4BaseTiersAreFarApart() {
        val k = OsmoMobileKind.OM4
        val (s, n, f) = full(k)
        assertEquals(0.40f, s, 1e-6f)
        assertEquals(0.70f, n, 1e-6f)
        assertEquals(1f, f, 1e-6f)
        assertTrue("OM4 보통>느림", n > s)
        assertTrue("OM4 빠름>보통", f > n)
        assertEquals(OsmoStickSpeed.BASE_TIERS, OsmoStickSpeed.tiers(OsmoMobileKind.OM5))
        val half = (0..2).map { OsmoStickSpeed.scale(it, 0.5f, k) }
        assertTrue("OM4 반 스틱도 단마다 커짐", half[0] < half[1] && half[1] < half[2])
    }

    @Test
    fun om6WideTiersAreFarApart() {
        for (k in listOf(OsmoMobileKind.OM6, OsmoMobileKind.UNKNOWN)) {
            val (s, n, f) = full(k)
            assertEquals(0.03f, s, 1e-6f)
            assertEquals(0.15f, n, 1e-6f)
            assertEquals(1f, f, 1e-6f)
            assertTrue("$k 보통≥느림×4", n >= s * 4f)
            assertTrue("$k 빠름≥보통×5", f >= n * 5f)
            val half = (0..2).map { OsmoStickSpeed.scale(it, 0.5f, k) }
            assertTrue("$k 반 스틱도 단마다 커짐", half[0] < half[1] && half[1] < half[2])
            assertEquals(-s, OsmoStickSpeed.scale(0, -1f, k), 1e-6f)
        }
    }

    @Test
    fun om7SlowRaisedKeepsGaps() {
        val k = OsmoMobileKind.OM7
        val (s, n, f) = full(k)
        assertEquals(0.07f, s, 1e-6f)
        assertEquals(0.15f, n, 1e-6f)
        assertEquals(1f, f, 1e-6f)
        assertTrue("OM7 보통>느림", n > s)
        assertTrue("OM7 빠름≥보통×5", f >= n * 5f)
        assertTrue("OM7 느림>OM6 느림", s > OsmoStickSpeed.scale(0, 1f, OsmoMobileKind.OM6))
        val half = (0..2).map { OsmoStickSpeed.scale(it, 0.5f, k) }
        assertTrue("OM7 반 스틱도 단마다 커짐", half[0] < half[1] && half[1] < half[2])
        assertEquals(OsmoStickSpeed.OM7_TIERS, OsmoStickSpeed.tiers(k))
    }
}
