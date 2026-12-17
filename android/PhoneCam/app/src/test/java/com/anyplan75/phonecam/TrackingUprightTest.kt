package com.anyplan75.phonecam

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** 추적 세우기 각도 = 송출 uprightDeg. 미리보기 Matrix와 별개. */
class TrackingUprightTest {
    @Test
    fun portraitDisplayZeroMatchesSensor() {
        assertEquals(90, NdiBridge.uprightDeg(90, 0))
        assertTrue(NdiBridge.trackingPortrait(1920, 1080, 90))
    }

    @Test
    fun landscapeSubtractsDisplay() {
        assertEquals(0, NdiBridge.uprightDeg(90, 90))
        assertEquals(180, NdiBridge.uprightDeg(90, 270))
        assertFalse(NdiBridge.trackingPortrait(1920, 1080, 0))
        assertFalse(NdiBridge.trackingPortrait(1920, 1080, 180))
    }

    @Test
    fun upsideDownAndLyingUseDisplay() {
        assertEquals(270, NdiBridge.uprightDeg(90, 180))
        assertTrue(NdiBridge.trackingPortrait(1920, 1080, 270))
        // 누워서 화면 회전이 가로로 바뀌면 추적도 0. 센서 90만 쓰면 어긋남.
        assertEquals(0, NdiBridge.uprightDeg(90, 90))
    }
}
