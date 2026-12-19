package com.anyplan75.phonecam

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * OM4 기준. 2026-12-19: Assist 04/01 Δ660은 gain만 키워도 「여전히 느림」
 * → OM5/6와 같이 **04/0C + Mimo**. 축 부호(틸트−·요=roll)는 유지.
 */
class Om4BaselineTest {
    private val om4 = GimbalProtocolAdapters.make(OsmoMobileKind.OM4)

    private fun hex(b: ByteArray) = DumlFrame.toHex(b, 64)

    @Test
    fun handshakeIsMimoThenCommonFpv() {
        val (frames, next) = om4.handshakeFrames(0x100)
        assertTrue(frames.size > 4)
        assertEquals(0x100 + frames.size, next)
        assertEquals(2, DumlFrame.modeValue(frames.last()))
        // Mimo 준비 뒤 공통 꼬리(상태·깨우기·keepalive·FPV).
        assertEquals("04/65", "%02x/%02x".format(frames[0][9].toInt() and 0xFF, frames[0][10].toInt() and 0xFF))
    }

    @Test
    fun mimoHeartbeatPresent() {
        val (hb, _) = om4.heartbeatFrames(0x200)
        assertTrue(hb.isNotEmpty())
    }

    @Test
    fun scaleIsAssistRefForSpeedMapping() {
        assertEquals(27f, om4.maxStickDps, 0f)
        assertEquals(660f, om4.stickAxisPeakDelta, 0f)
        assertEquals(OsmoStickCommand.SPEED, om4.stickCommand)
        assertEquals(8, om4.stopBurstCount)
    }

    @Test
    fun stickFramesAreSpeedWithTiltInvertedRollSeparate() {
        // 풀스틱 팬 → 04/0C 1200 (120°/s). 틸트 입력+ → pitch 칸 −(틸트 반전).
        assertEquals("551504a90204070040040cb0040000000080031a44", hex(om4.stickFrame(7, 1f, 0f, 0f)))
        assertArrayEquals(intArrayOf(0, -1200, 0), DumlFrame.speedValues(om4.stickFrame(7, 0f, 1f, 0f)))
        assertArrayEquals(intArrayOf(0, 0, 1200), DumlFrame.speedValues(om4.stickFrame(7, 0f, 0f, 1f)))
        assertArrayEquals(intArrayOf(720, -720, 0), DumlFrame.speedValues(om4.stickFrame(7, 0.6f, 0.6f, 0f)))
    }
}
