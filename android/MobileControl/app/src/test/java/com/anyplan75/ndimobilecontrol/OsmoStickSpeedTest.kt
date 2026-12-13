package com.anyplan75.ndimobilecontrol

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * 속도 3단 기종별 표.
 * OM4·OM5 = Control 패드 표(BLE golden과 별개) · OM6·OM7 = 짐벌 조이스틱 「빠름」 전제 넓힘 표.
 */
class OsmoStickSpeedTest {
    private fun full(kind: OsmoMobileKind) = (0..2).map { OsmoStickSpeed.scale(it, 1f, kind) }

    @Test
    fun om4BaseTiersAreFarApart() {
        val k = OsmoMobileKind.OM4
        val (s, n, f) = full(k)
        assertEquals(0.20f, s, 1e-6f)
        assertEquals(0.50f, n, 1e-6f)
        assertEquals(1f, f, 1e-6f)
        assertTrue("OM4 보통≥느림×2", n >= s * 2f)
        assertTrue("OM4 빠름≥보통×2", f >= n * 2f)
        assertEquals(OsmoStickSpeed.BASE_TIERS, OsmoStickSpeed.tiers(OsmoMobileKind.OM5))
        val half = (0..2).map { OsmoStickSpeed.scale(it, 0.5f, k) }
        assertTrue("OM4 반 스틱도 단마다 커짐", half[0] < half[1] && half[1] < half[2])
    }

    @Test
    fun om6Om7TiersAreFarApart() {
        for (k in listOf(OsmoMobileKind.OM6, OsmoMobileKind.OM7, OsmoMobileKind.UNKNOWN)) {
            val (s, n, f) = full(k)
            assertTrue("$k 보통≥느림×4", n >= s * 4f)
            assertTrue("$k 빠름≥보통×5", f >= n * 5f)
            val half = (0..2).map { OsmoStickSpeed.scale(it, 0.5f, k) }
            assertTrue("$k 반 스틱도 단마다 커짐", half[0] < half[1] && half[1] < half[2])
            assertEquals(-s, OsmoStickSpeed.scale(0, -1f, k), 1e-6f)
        }
    }
}
