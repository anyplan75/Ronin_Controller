package com.anyplan75.ndimobilecontrol

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** 속도 3단 기종별 표. OM4는 v8 그대로(golden) · OM6·OM7은 짐벌 조이스틱 「빠름」 전제의 넓힘 표. */
class OsmoStickSpeedTest {
    private fun full(kind: OsmoMobileKind) = (0..2).map { OsmoStickSpeed.scale(it, 1f, kind) }

    @Test
    fun om4KeepsV8() {
        val k = OsmoMobileKind.OM4
        assertEquals(480f / 660f, OsmoStickSpeed.scale(0, 1f, k), 1e-6f)
        assertEquals(520f / 660f, OsmoStickSpeed.scale(1, 1f, k), 1e-6f)
        assertEquals(1f, OsmoStickSpeed.scale(2, 1f, k), 1e-6f)
        // 보통 gain 1.8: 반 스틱(0.5)이면 진입 0.9.
        assertEquals(0.9f * 520f / 660f, OsmoStickSpeed.scale(1, 0.5f, k), 1e-5f)
        assertEquals(OsmoStickSpeed.BASE_TIERS, OsmoStickSpeed.tiers(OsmoMobileKind.UNKNOWN))
        assertEquals(OsmoStickSpeed.BASE_TIERS, OsmoStickSpeed.tiers(OsmoMobileKind.OM5))
    }

    @Test
    fun om6Om7TiersAreFarApart() {
        for (k in listOf(OsmoMobileKind.OM6, OsmoMobileKind.OM7)) {
            val (s, n, f) = full(k)
            assertTrue("$k 보통≥느림×2", n >= s * 2f)
            assertTrue("$k 빠름≥보통×2", f >= n * 2f)
            val half = (0..2).map { OsmoStickSpeed.scale(it, 0.5f, k) }
            assertTrue("$k 반 스틱도 단마다 커짐", half[0] < half[1] && half[1] < half[2])
            assertEquals(-s, OsmoStickSpeed.scale(0, -1f, k), 1e-6f)
        }
    }
}
