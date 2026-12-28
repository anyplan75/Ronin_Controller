package com.anyplan75.phonecam

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/**
 * OM6·OM5 이동 = 속도 04/0C. OM4는 04/01(Om4BaselineTest).
 * 기대 바이트는 DUML 규격(CRC8 0x77 · CRC16 0x3692)으로 따로 계산한 값.
 * 머리 `55 15 04 a9`는 om-research(OM2~OM4 실기)의 속도 프레임 머리와 같다.
 */
class Om6SpeedTest {
    private val om6 = GimbalProtocolAdapters.make(OsmoMobileKind.OM6)
    private val om4 = GimbalProtocolAdapters.make(OsmoMobileKind.OM4)

    private fun hex(b: ByteArray) = DumlFrame.toHex(b, 64)

    @Test
    fun om6SendsSpeedFrames() {
        assertEquals(OsmoStickCommand.SPEED, om6.stickCommand)
        assertEquals("551504a90204070040040cb0040000000080031a44", hex(om6.stickFrame(7, 1f, 0f, 0f)))
        assertEquals("551504a90204070040040c00000000b0048003fb0f", hex(om6.stickFrame(7, 0f, 1f, 0f)))
    }

    /**
     * TF69: 요 → 롤 칸만 · 팬 칸 0. TF68의 「요를 팬 칸에 합산」은 홈이 위를 본 상태의 착시였음
     * (위를 보면 롤 회전이 화면에선 팬처럼 보임). 홈 수평은 OsmoLevel이 맞춤.
     */
    @Test
    fun om6YawDrivesRollChannelOnly() {
        assertArrayEquals(intArrayOf(0, 0, -600), DumlFrame.speedValues(om6.stickFrame(7, 0f, 0f, -0.5f)))
        assertArrayEquals(intArrayOf(0, 0, 1200), DumlFrame.speedValues(om6.stickFrame(7, 0f, 0f, 1f)))
        // 팬만 → 롤 칸 0(요가 팬에 끌려가지 않음).
        assertArrayEquals(intArrayOf(1200, 0, 0), DumlFrame.speedValues(om6.stickFrame(7, 1f, 0f, 0f)))
        assertArrayEquals(intArrayOf(1200, 0, -1200), DumlFrame.speedValues(om6.stickFrame(7, 1f, 0f, -1f)))
        assertEquals(true, om6.levelsAfterRecenter)
        assertEquals(false, om4.levelsAfterRecenter)
        // OM7도 홈 뒤 OsmoLevel(준: 홈이 약간 위를 봄).
        assertEquals(true, GimbalProtocolAdapters.make(OsmoMobileKind.OM7).levelsAfterRecenter)
        // OM7 틸트만 → 팬 칸 0. pan+=tilt면 피치가 팬에도 실림.
        val om7 = GimbalProtocolAdapters.make(OsmoMobileKind.OM7)
        assertArrayEquals(intArrayOf(0, 1200, 0), DumlFrame.speedValues(om7.stickFrame(7, 0f, 1f, 0f)))
        assertArrayEquals(intArrayOf(0, 0, 1200), DumlFrame.speedValues(om7.stickFrame(7, 0f, 0f, 1f)))
    }

    @Test
    fun om6StopFrameIsZeroSpeed() {
        assertEquals("551504a90204070040040c0000000000008001142e", hex(om6.stopFrame(7)!!))
        assertArrayEquals(intArrayOf(0, 1200, 0), DumlFrame.speedValues(om6.stickFrame(7, 0f, 1f, 0f)))
    }

    /** 손 뗀 뒤 아래로 흐름: FPV 유지(홈·요) · 정지 프레임 여러 장 · 아주 작은 입력은 0. */
    @Test
    fun om6HoldsStillAfterRelease() {
        assertEquals(2, om6.driveMode)
        assertEquals(2, DumlFrame.modeValue(om6.handshakeFrames(0).first.last()))
        assertEquals(8, om6.stopBurstCount)
        assertArrayEquals(intArrayOf(0, 0, 0), DumlFrame.speedValues(om6.stickFrame(7, 0.01f, -0.015f, 0.005f)))
    }

    @Test
    fun om4StaysOnJoystick() {
        assertEquals(OsmoStickCommand.JOYSTICK, om4.stickCommand)
        assertNull(om4.stopFrame(7))
        assertEquals(0L, om4.stickMinIntervalMs)
        assertEquals(0L, om6.stickMinIntervalMs)
        assertEquals(0L, GimbalProtocolAdapters.make(OsmoMobileKind.OM7).stickMinIntervalMs)
        assertEquals(2, om4.driveMode)
        assertEquals(2, DumlFrame.modeValue(om4.handshakeFrames(0).first.last()))
        assertEquals(0, om4.stopBurstCount)
        val (p, t, r) = om4.clampStick(0.6f, 0.6f, 0f)
        assertEquals(
            hex(DumlFrame.stick(7, p, t, r, om4.maxStickDps, om4.stickAxisPeakDelta)),
            hex(om4.stickFrame(7, 0.6f, 0.6f, 0f)),
        )
    }

    /** OM4 요만 04/0C. 팬·틸트만이면 04/01 바이트 그대로 · 요를 팬에 섞지 않음. */
    @Test
    fun om4YawUsesSpeedFrame() {
        assertEquals(OsmoStickCommand.JOYSTICK, om4.commandFor(0f))
        assertEquals(OsmoStickCommand.JOYSTICK, om4.commandFor(0.019f))
        assertEquals(OsmoStickCommand.SPEED, om4.commandFor(-0.02f))
        assertArrayEquals(intArrayOf(0, 0, 300), DumlFrame.speedValues(om4.stickFrame(7, 0f, 0f, 1f)))
        assertArrayEquals(intArrayOf(0, 0, -150), DumlFrame.speedValues(om4.stickFrame(7, 0f, 0f, -0.5f)))
        // 같이 누른 팬·틸트는 04/01 실측 속도. 틸트 부호는 04/01과 반대.
        assertArrayEquals(intArrayOf(180, -180, 300), DumlFrame.speedValues(om4.stickFrame(7, 1f, -1f, 1f)))
        assertNull(DumlFrame.speedValues(om4.stickFrame(7, 1f, 1f, 0f)))
        // 다른 기종은 기본 명령 그대로.
        assertEquals(OsmoStickCommand.SPEED, om6.commandFor(0f))
        assertEquals(OsmoStickCommand.JOYSTICK, GimbalProtocolAdapters.make(OsmoMobileKind.OSMO_OTHER).commandFor(1f))
    }

    /**
     * OM5: 준 2026-12-19 줌만·스틱 무반응 → OM6와 같이 04/0C.
     * 축은 그대로(팬/틸트/롤 분리). 홈 수평 맞춤은 아직 끔.
     */
    @Test
    fun om5SendsSpeedLikeOm6() {
        val om5 = GimbalProtocolAdapters.make(OsmoMobileKind.OM5)
        assertEquals(OsmoStickCommand.SPEED, om5.stickCommand)
        assertEquals(OsmoMobileKind.OM5, OsmoMobileKind.detect("Osmo Mobile 5"))
        assertEquals(OsmoMobileKind.OM5, OsmoMobileKind.detect("HG211-abc"))
        assertEquals(false, om5.levelsAfterRecenter)
        assertEquals(8, om5.stopBurstCount)
        assertEquals(2, om5.driveMode)
        assertEquals("551504a90204070040040cb0040000000080031a44", hex(om5.stickFrame(7, 1f, 0f, 0f)))
        assertArrayEquals(intArrayOf(0, 1200, 0), DumlFrame.speedValues(om5.stickFrame(7, 0f, 1f, 0f)))
        assertArrayEquals(intArrayOf(0, 0, 1200), DumlFrame.speedValues(om5.stickFrame(7, 0f, 0f, 1f)))
        assertArrayEquals(intArrayOf(0, 0, 0), DumlFrame.speedValues(om5.stickFrame(7, 0.01f, -0.015f, 0.005f)))
        // Mimo 준비 프레임이 공통 핸드셰이크 앞에 붙음.
        val (hs, _) = om5.handshakeFrames(0)
        assertEquals(true, hs.size > 4)
        assertEquals(2, DumlFrame.modeValue(hs.last()))
    }
}
