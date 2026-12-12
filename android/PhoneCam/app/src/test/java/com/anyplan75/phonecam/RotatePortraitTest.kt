package com.anyplan75.phonecam

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** 가로/세로 회전 04/3A · 상태 04/27 — Mimo HCI(2026-12-11, mimo-om6-pad-physical) 실제 바이트 기준. */
class RotatePortraitTest {
    private fun hex(s: String) = ByteArray(s.length / 2) { s.substring(it * 2, it * 2 + 2).toInt(16).toByte() }

    @Test
    fun portraitFrameMatchesMimo() {
        // Mimo TX: seq 0x992f · 04/3A · 84 03
        assertEquals("550f04a202042f9940043a8403260e", DumlFrame.toHex(DumlFrame.rotateCameraX(0x992f, 900), 64))
    }

    @Test
    fun landscapeIsAbsoluteZero() {
        val f = DumlFrame.rotateCameraX(1, DumlFrame.LANDSCAPE_DECI_DEG)
        assertEquals(0, f[11].toInt())
        assertEquals(0, f[12].toInt())
        assertEquals(true, DumlFrame.isValid(f))
    }

    @Test
    fun negativeAngleIsLittleEndianInt16() {
        val f = DumlFrame.rotateCameraX(1, -900)
        assertEquals(0x7C, f[11].toInt() and 0xFF)
        assertEquals(0xFC, f[12].toInt() and 0xFF)
        assertEquals(true, DumlFrame.isValid(f))
    }

    @Test
    fun statusPortraitBit() {
        // 회전 전(가로) · 회전 0.9초 뒤(세로)
        assertEquals(false, DumlFrame.portraitFromStatus(hex("551204c70402600100042708000002000daa")))
        assertEquals(true, DumlFrame.portraitFromStatus(hex("551204c70402610100042708003002008400")))
        assertNull(DumlFrame.portraitFromStatus(hex("551104920402a4038004100012010162b4")))
    }

    @Test
    fun rotateAck() {
        assertEquals(0, DumlFrame.rotateAckResult(hex("550e046604022f9980043a00a4a2")))
        assertNull(DumlFrame.rotateAckResult(hex("550f04a202042f9940043a8403260e")))
    }

    @Test
    fun framesSplitsConcatenatedNotify() {
        val a = hex("551204c70402610100042708003002008400")
        val b = hex("550e046604022f9980043a00a4a2")
        val got = DumlFrame.frames(a + b + byteArrayOf(0x55, 0x20))
        assertEquals(2, got.size)
        assertEquals(true, DumlFrame.portraitFromStatus(got[0]))
        assertEquals(0, DumlFrame.rotateAckResult(got[1]))
    }
}
