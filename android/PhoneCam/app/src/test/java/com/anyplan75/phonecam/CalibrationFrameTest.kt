package com.anyplan75.phonecam

import org.junit.Assert.assertEquals
import org.junit.Test

/** 자동 캘리브레이션 04/08 · 수평 조정 04/07 — Galaxy Mimo HCI(2026-12-12) 실제 TX 바이트 기준. */
class CalibrationFrameTest {
    @Test
    fun autoCalibrateMatchesMimo() {
        assertEquals("550d043302046bee4004083cf2", DumlFrame.toHex(DumlFrame.autoCalibrate(0xee6b), 64))
        assertEquals("550d0433020449f14004087df5", DumlFrame.toHex(DumlFrame.autoCalibrate(0xf149), 64))
    }

    @Test
    fun rollLeftMatchesMimo() {
        assertEquals("550f04a2020409f4400407ff0020d8", DumlFrame.toHex(DumlFrame.rollFinetune(0xf409, -1), 64))
    }

    @Test
    fun rollRightMatchesMimo() {
        assertEquals("550f04a202041af440040701009f23", DumlFrame.toHex(DumlFrame.rollFinetune(0xf41a, 1), 64))
    }

    private fun hex(s: String) = ByteArray(s.length / 2) { s.substring(it * 2, it * 2 + 2).toInt(16).toByte() }

    @Test
    fun progressPushFromMimo() {
        assertEquals(Pair(90, 1), DumlFrame.calibrationProgress(hex("550f04a204029d010004305a014fe2")))
        assertEquals(Pair(100, 0), DumlFrame.calibrationProgress(hex("550f04a20402a30100043064001f8f")))
        assertEquals(Pair(40, 3), DumlFrame.calibrationProgress(hex("550f04a20402ab0000043028038588")))
    }

    @Test
    fun progressIgnoresOtherFrames() {
        assertEquals(null, DumlFrame.calibrationProgress(DumlFrame.autoCalibrate(1)))
        assertEquals(null, DumlFrame.calibrationProgress(hex("550e046604026bee80040800e410")))
    }

    @Test
    fun rollStepIsClampedToOne() {
        assertEquals(DumlFrame.toHex(DumlFrame.rollFinetune(1, 1), 64), DumlFrame.toHex(DumlFrame.rollFinetune(1, 5), 64))
    }
}
