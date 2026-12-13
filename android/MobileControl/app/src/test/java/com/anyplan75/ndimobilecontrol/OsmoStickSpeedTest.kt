package com.anyplan75.ndimobilecontrol

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * 속도 3단 기종별 표.
 * OM4·OM5·미확인 = OM4 표 · OM6 = 넓힘 · OM7 = 느림만 상향.
 */
class OsmoStickSpeedTest {
    private fun full(kind: OsmoMobileKind) = (0..2).map { OsmoStickSpeed.scale(it, 1f, kind) }

    @Test
    fun om4BaseTiersMoveAtEveryTier() {
        val k = OsmoMobileKind.OM4
        val (s, n, f) = full(k)
        assertEquals(0.60f, s, 1e-6f)
        assertEquals(0.72f, n, 1e-6f)
        assertEquals(1f, f, 1e-6f)
        assertTrue("OM4 빠름≥보통×1.35", f >= n * 1.35f)
        // TF36: 풀스틱 Δ400에서 OM4가 움직임 → 느림 풀스틱도 그 근처 이상.
        assertTrue("OM4 느림 풀스틱 Δ≥390", s * OsmoStickSpeed.PEAK_DELTA >= 390f)
        assertTrue("OM4 보통>느림", n > s)
        assertTrue("OM4 빠름>보통", f > n)
        val half = (0..2).map { OsmoStickSpeed.scale(it, 0.5f, k) }
        assertTrue("OM4 반 스틱도 단마다 커짐", half[0] < half[1] && half[1] < half[2])
        assertEquals("빠름은 반 스틱에서 이미 천장", 1f, half[2], 1e-6f)
    }

    /** v12~14 회귀: Camera가 「Osmo」로 알린 OM4가 넓힘 표로 가서 빠름에서만 움직였음. */
    @Test
    fun unrecognizedOsmoUsesOm4Table() {
        for (k in listOf(OsmoMobileKind.OM5, OsmoMobileKind.OSMO_OTHER, OsmoMobileKind.UNKNOWN)) {
            assertEquals("$k", OsmoStickSpeed.BASE_TIERS, OsmoStickSpeed.tiers(k))
        }
        assertEquals(OsmoMobileKind.OSMO_OTHER, OsmoMobileKind.detect("Osmo · DJI-1A2B"))
    }

    /** 줌은 기종 표를 바꿔도 v12~14와 같은 값(Camera 디지털 줌 속도 그대로). */
    @Test
    fun zoomSpeedUnchanged() {
        assertEquals(0.03f, OsmoStickSpeed.scaleZoom(0, 1f), 1e-6f)
        assertEquals(0.15f, OsmoStickSpeed.scaleZoom(1, 1f), 1e-6f)
        assertEquals(-1f, OsmoStickSpeed.scaleZoom(2, -1f), 1e-6f)
    }

    /** TF78: OM6도 OM7처럼 크게 벌림. 느림은 Camera 2% 데드존 위. */
    @Test
    fun om6TiersClearlyApart() {
        val k = OsmoMobileKind.OM6
        val (s, n, f) = full(k)
        assertEquals(0.035f, s, 1e-6f)
        assertEquals(0.25f, n, 1e-6f)
        assertEquals(1f, f, 1e-6f)
        assertTrue("OM6 느림 풀스틱 > 데드존 0.02", s > 0.02f)
        assertTrue("OM6 보통≥느림×6", n >= s * 6f)
        val half = (0..2).map { OsmoStickSpeed.scale(it, 0.5f, k) }
        assertTrue("OM6 반 스틱 빠름≥보통×4", half[2] >= half[1] * 4f)
        assertEquals(-s, OsmoStickSpeed.scale(0, -1f, k), 1e-6f)
    }

    /** TF81: OM7 느림·보통만 ⅓(0.06→0.02 · 0.45→0.15) · 빠름 gain 2 유지. */
    @Test
    fun om7TiersClearlyApart() {
        val k = OsmoMobileKind.OM7
        val (s, n, f) = full(k)
        assertEquals(0.02f, s, 1e-6f)
        assertEquals(0.15f, n, 1e-6f)
        assertEquals(1f, f, 1e-6f)
        val half = (0..2).map { OsmoStickSpeed.scale(it, 0.5f, k) }
        assertEquals("빠름 반 스틱 = 천장(이전 0.5의 2배)", 1f, half[2], 1e-6f)
        assertEquals(0.01f, OsmoStickSpeed.scale(0, 0.5f, k), 1e-6f)
        assertTrue("OM7 보통≥느림×7", n >= s * 7f)
        assertTrue("OM7 빠름≥보통×6", f >= n * 6f)
        assertEquals(OsmoStickSpeed.OM7_TIERS, OsmoStickSpeed.tiers(k))
    }
}
