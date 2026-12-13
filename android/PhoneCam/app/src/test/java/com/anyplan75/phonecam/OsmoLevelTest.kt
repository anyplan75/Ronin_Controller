package com.anyplan75.phonecam

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

/**
 * OM6 홈 수평 맞춤: 04/05 자세 읽기 + 한 수씩 계획(OsmoLevel).
 * 자세 프레임 두 장은 OM6 실기 BLE 캡처(수평 · 위로 약 28° 든 상태) 원본 바이트.
 */
class OsmoLevelTest {
    private fun bytes(hex: String) = ByteArray(hex.length / 2) { hex.substring(it * 2, it * 2 + 2).toInt(16).toByte() }

    private val levelFrame = bytes(
        "553e044b0402b7b600040504f90000f9ff8400a7ff0001b56b5500fe390000ee00c803dd302f3f00332dbf41733b3e90ea4dbe000000000100000000cda6",
    )
    private val tiltedFrame = bytes(
        "553e044b04023356000405aaf900001d0184000afe0101be1a5c00bada0000900158031130183f6874dfbe36410cbf6431ca3e00000000010000000059be",
    )

    @Test
    fun parsesAttitudeFromCapture() {
        val a = DumlFrame.attitude(levelFrame)
        assertNotNull(a)
        assertEquals(-178.8f, a!!.yaw, 0.05f)
        assertEquals(0f, a.roll, 0.05f)
        assertEquals(-0.7f, a.pitch, 0.05f)
        val b = DumlFrame.attitude(tiltedFrame)!!
        assertEquals(-162.2f, b.yaw, 0.05f)
        assertEquals(28.5f, b.pitch, 0.05f)
    }

    @Test
    fun ignoresOtherFrames() {
        assertNull(DumlFrame.attitude(DumlFrame.recenter(3)))
        val broken = levelFrame.copyOf().also { it[20] = (it[20] + 1).toByte() }
        assertNull("CRC 깨진 프레임", DumlFrame.attitude(broken))
    }

    @Test
    fun levelAlreadyDoesNothing() {
        assertNull(OsmoLevel.plan(-0.7f, 0f, OsmoLevel.Axis(), OsmoLevel.Axis()))
    }

    @Test
    fun tiltedPlansTiltOnlyTowardLevel() {
        val p = OsmoLevel.Axis()
        val r = OsmoLevel.Axis()
        val s = OsmoLevel.plan(28.5f, 0f, p, r)!!
        assertTrue("위로 든 만큼 아래로", s.tilt < 0f)
        assertEquals(0f, s.roll, 0f)
        assertTrue("최대 속도 이하", abs(s.tilt) * 120f <= OsmoLevel.MAX_DPS + 0.01f)
        assertTrue(s.durationMs in 250L..2000L)
    }

    /** 부호가 반대인 기기: 한 수 뒤 오차가 커지면 부호를 뒤집어 다음 수는 반대로. */
    @Test
    fun flipsSignWhenErrorGrows() {
        val p = OsmoLevel.Axis()
        val r = OsmoLevel.Axis()
        OsmoLevel.learn(p, 28.5f)
        val first = OsmoLevel.plan(28.5f, 0f, p, r)!!
        OsmoLevel.learn(p, 40f)
        assertEquals(-1f, p.sign, 0f)
        val second = OsmoLevel.plan(40f, 0f, p, r)!!
        assertTrue("두 번째 수는 반대 방향", first.tilt * second.tilt < 0f)
    }

    /** 움직이지 않는 축은 두 번 뒤 포기 → 무한 반복 없음. */
    @Test
    fun givesUpOnDeadAxis() {
        val p = OsmoLevel.Axis()
        val r = OsmoLevel.Axis()
        OsmoLevel.learn(p, 10f)
        OsmoLevel.plan(10f, 0f, p, r)
        OsmoLevel.learn(p, 10.1f)
        OsmoLevel.plan(10.1f, 0f, p, r)
        OsmoLevel.learn(p, 10.1f)
        assertEquals(false, p.alive)
        assertNull(OsmoLevel.plan(10.1f, 0f, p, r))
    }

    /** 반만 움직였으면 다음 수 배율을 두 배로. */
    @Test
    fun adjustsGainFromMeasuredMove() {
        val p = OsmoLevel.Axis()
        val r = OsmoLevel.Axis()
        OsmoLevel.learn(p, 20f)
        OsmoLevel.plan(20f, 0f, p, r)
        OsmoLevel.learn(p, 10f)
        assertEquals(2f, p.gain, 0.01f)
    }
}
