package com.anyplan75.phonecam

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * OM4 기준(실기 성공 2대, 2026-12-12 · git 태그 `om4-baseline-2026-12-12`) 고정.
 * 기대 바이트는 DUML 규격(CRC8 0x77 · CRC16 0x3692)으로 따로 계산한 값.
 * 이 시험이 깨지면 OM4 회귀 — 다른 기종은 각 Adapter에서만 바꾼다.
 */
class Om4BaselineTest {
    private val om4 = GimbalProtocolAdapters.make(OsmoMobileKind.OM4)

    private fun hex(b: ByteArray) = DumlFrame.toHex(b, 64)

    private fun stick(pan: Float, tilt: Float, roll: Float): String {
        val (p, t, r) = om4.clampStick(pan, tilt, roll)
        return hex(DumlFrame.stick(7, p, t, r, om4.maxStickDps, om4.stickAxisPeakDelta))
    }

    @Test
    fun handshakeIsStatusWakeKeepaliveFpv() {
        val (frames, next) = om4.handshakeFrames(0x100)
        assertEquals(
            listOf(
                "550d043302040001000001c7ee",
                "551004560204010140040f2301004740",
                "550e046602040201400410125be5",
                "550f04a20204030140044c0200f306",
            ),
            frames.map { hex(it) },
        )
        assertEquals(0x104, next)
    }

    @Test
    fun noExtraHeartbeat() {
        assertEquals(0, om4.heartbeatFrames(0x200).first.size)
    }

    @Test
    fun om6AddsMimoSetupBeforeCommonHandshake() {
        val (frames, next) = GimbalProtocolAdapters.make(OsmoMobileKind.OM6).handshakeFrames(0x100)
        assertEquals(9, frames.size)
        assertEquals(0x109, next)
        assertEquals("04/65 04/1e 04/0f 04/0f 04/6d", frames.take(5).joinToString(" ") {
            "%02x/%02x".format(it[9].toInt() and 0xFF, it[10].toInt() and 0xFF)
        })
        // 공통 4장(상태·깨우기·keepalive·FPV)은 OM4와 같음 — OM6도 FPV(2)로 홈·요 개방 유지.
        val om4Tail = om4.handshakeFrames(0x105).first
        assertEquals(om4Tail.map { hex(it) }, frames.drop(5).map { hex(it) })
        assertEquals(2, DumlFrame.modeValue(om4Tail.last()))
        assertEquals(2, DumlFrame.modeValue(frames.last()))
    }

    @Test
    fun scaleIsAssistFullDelta() {
        assertEquals(27f, om4.maxStickDps, 0f)
        assertEquals(660f, om4.stickAxisPeakDelta, 0f)
    }

    @Test
    fun onlyOm4PanTiltIsSentFaster() {
        assertEquals(10L, om4.stickIntervalMs(roll = 0f, fromPad = true))
        assertEquals("추적(아이폰과 같은 간격)", 10L, om4.stickIntervalMs(roll = 0f, fromPad = false))
        assertEquals("요 04/0C", 33L, om4.stickIntervalMs(roll = 1f, fromPad = true))
        for (k in OsmoMobileKind.values().filter { it != OsmoMobileKind.OM4 }) {
            val a = GimbalProtocolAdapters.make(k)
            for (pad in listOf(true, false)) {
                assertEquals("$k 손조작=$pad", 33L, a.stickIntervalMs(0f, pad))
            }
        }
    }

    @Test
    fun modeFramesAreNotRecenter() {
        val fpv = DumlFrame.mode(8, 2)
        val follow = DumlFrame.mode(9, 1)
        val home = DumlFrame.recenter(10)
        assertEquals(2, DumlFrame.modeValue(fpv))
        assertEquals(1, DumlFrame.modeValue(follow))
        assertEquals(null, DumlFrame.modeValue(home))
        assertTrue(DumlFrame.isRecenter(home))
    }

    @Test
    fun stickFramesTiltInvertedRollSeparate() {
        assertEquals("551604fc020407004004010004000494060000024e0d", stick(1f, 0f, 0f))
        assertEquals("551604fc020407004004016c010004000400000229e1", stick(0f, 1f, 0f))
        assertEquals("551604fc02040700400401000494060004000002c973", stick(0f, 0f, 1f))
        assertEquals("551604fc02040700400401740200048c05000002790a", stick(0.6f, 0.6f, 0f))
    }
}
