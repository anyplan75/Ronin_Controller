package com.anyplan75.phonecam

import java.nio.ByteBuffer
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/** 송출 크기·방향, 화질 단계 조절, fps 고정 판단, 카메라 버퍼 복사. */
class NdiSendPolicyTest {
    private fun SendAdapt.run(seconds: Int, captured: Int, sent: Int, dropped: Int): List<Int> =
        List(seconds) { onSecond(captured, sent, dropped) }

    // ---- 화질 단계 ----

    @Test
    fun startsAt720p() {
        assertEquals(1, SendAdapt.START_TIER)
        assertEquals(1, SendAdapt().tier)
    }

    @Test
    fun darkSceneLowCameraFpsIsNotCongestion() {
        for (fps in listOf(24, 20, 15, 10, 7)) {
            val a = SendAdapt()
            assertTrue(a.run(7, fps, fps, 0).all { it == 0 })
            assertEquals("카메라 ${fps}fps", 1, a.tier)
        }
    }

    @Test
    fun senderFallingBehindLowersAtOnce() {
        val a = SendAdapt()
        assertEquals(1, a.onSecond(30, 21, 9))
        assertEquals(2, a.tier)
        // 480p가 바닥.
        assertEquals(0, a.onSecond(30, 10, 20))
        assertEquals(2, a.tier)
    }

    @Test
    fun blockedSendLowers() {
        val a = SendAdapt()
        assertEquals(1, a.onSecond(30, 0, 30))
    }

    @Test
    fun lowCameraFpsButSenderStillBehindLowers() {
        val a = SendAdapt()
        assertEquals(1, a.onSecond(15, 9, 6))
    }

    @Test
    fun fewDropsKeepTierAndDelayRecovery() {
        val a = SendAdapt()
        assertTrue(a.run(60, 30, 26, 4).all { it == 0 })
        assertEquals(1, a.tier)
    }

    @Test
    fun tinyWindowDoesNotLower() {
        // 카메라를 다시 열 때처럼 몇 장만 센 1초.
        assertEquals(0, SendAdapt().onSecond(3, 1, 2))
    }

    @Test
    fun recoversAfterEightGoodSeconds() {
        val a = SendAdapt()
        a.onSecond(30, 15, 15)
        assertEquals(2, a.tier)
        assertTrue(a.run(7, 30, 30, 0).all { it == 0 })
        assertEquals(-1, a.onSecond(30, 29, 1))
        assertEquals(1, a.tier)
    }

    @Test
    fun recoversEvenInDarkness() {
        val a = SendAdapt()
        a.onSecond(30, 15, 15)
        a.run(8, 15, 15, 0)
        assertEquals(1, a.tier)
    }

    @Test
    fun nothingSentDoesNotRaise() {
        val a = SendAdapt()
        a.run(60, 30, 0, 0)
        assertEquals(1, a.tier)
    }

    @Test
    fun failedClimbWaitsLongerEachTime() {
        val a = SendAdapt()
        val waits = List(6) {
            var n = 0
            do n++ while (a.onSecond(30, 30, 0) != -1)
            assertEquals(0, a.tier)
            assertEquals(1, a.onSecond(30, 15, 15))
            n
        }
        assertEquals(listOf(8, 16, 32, 64, 128, 128), waits)
    }

    @Test
    fun slow1080RetryDoesNotSlow480Recovery() {
        val a = SendAdapt()
        repeat(4) {
            while (a.onSecond(30, 30, 0) != -1) Unit
            a.onSecond(30, 15, 15)
        }
        a.onSecond(30, 15, 15)
        assertEquals(2, a.tier)
        a.run(8, 30, 30, 0)
        assertEquals(1, a.tier)
    }

    @Test
    fun heldClimbClearsPenalty() {
        val a = SendAdapt()
        a.run(8, 30, 30, 0)
        a.onSecond(30, 15, 15) // 바로 실패 → 다음은 16초
        a.run(16, 30, 30, 0)
        assertEquals(0, a.tier)
        a.run(30, 30, 30, 0) // 30초 버팀
        a.onSecond(30, 15, 15)
        assertEquals(1, a.tier)
        a.run(8, 30, 30, 0)
        assertEquals(0, a.tier)
    }

    @Test
    fun resetReturnsToStart() {
        val a = SendAdapt()
        a.onSecond(30, 0, 30)
        a.reset()
        assertEquals(SendAdapt.START_TIER, a.tier)
    }

    // ---- 송출 크기·방향 ----

    @Test
    fun planSizes() {
        assertEquals(SendPlan(0, 1920, 1080), SendPlan.of(1920, 1080, 0, false, 0))
        assertEquals(SendPlan(0, 1280, 720), SendPlan.of(1920, 1080, 0, false, 1))
        assertEquals(SendPlan(0, 854, 480), SendPlan.of(1920, 1080, 0, false, 2))
        assertEquals(SendPlan(180, 1280, 720), SendPlan.of(1920, 1080, 180, false, 1))
        assertEquals(SendPlan(90, 720, 1280), SendPlan.of(1920, 1080, 90, true, 1))
        assertEquals(SendPlan(270, 480, 854), SendPlan.of(1920, 1080, 270, true, 2))
    }

    /** 예전 orientI420ForSend: 세운 뒤 가로/세로가 안 맞으면 +90 한 번 더. */
    @Test
    fun planRotationMatchesOldTwoStep() {
        for (deg in listOf(-90, 0, 90, 180, 270, 360)) {
            for (portrait in listOf(false, true)) {
                var w = 1920
                var h = 1080
                var total = ((deg % 360) + 360) % 360
                if (total % 180 != 0) { val t = w; w = h; h = t }
                if ((h > w) != portrait) { total = (total + 90) % 360; val t = w; w = h; h = t }
                assertEquals(SendPlan(total, w, h), SendPlan.of(1920, 1080, deg, portrait, 0))
            }
        }
    }

    @Test
    fun planNeverEnlargesAndStaysEven() {
        assertEquals(SendPlan(0, 640, 480), SendPlan.of(640, 480, 0, false, 1))
        for (w in 700..1930 step 7) for (h in 401..1090 step 13) for (tier in 0..2) for (deg in listOf(0, 90)) {
            val p = SendPlan.of(w, h, deg, false, tier)
            assertTrue(p.width % 2 == 0 && p.height % 2 == 0)
            assertTrue(maxOf(p.width, p.height) <= maxOf(w, h))
            assertFalse(p.height > p.width)
        }
    }

    // ---- fps 고정 ----

    @Test
    fun fixedFpsOnlyWhenDeviceListsIt() {
        assertTrue(CameraFps.supportsFixed(listOf(15 to 15, 7 to 30, 30 to 30, 60 to 60)))
        assertFalse(CameraFps.supportsFixed(listOf(15 to 30, 7 to 30, 24 to 24, 60 to 60)))
        assertFalse(CameraFps.supportsFixed(emptyList()))
    }

    // ---- 카메라 버퍼 복사 ----

    /** [rowStride]·[pixelStride]로 흩어 놓은 버퍼. 마지막 줄은 실제 폰처럼 쓰는 만큼만 있음. */
    private fun plane(w: Int, h: Int, rowStride: Int, pixelStride: Int, value: (Int, Int) -> Int): ByteBuffer {
        val b = ByteArray((h - 1) * rowStride + (w - 1) * pixelStride + 1) { 0x7E }
        for (y in 0 until h) for (x in 0 until w) b[y * rowStride + x * pixelStride] = value(x, y).toByte()
        return ByteBuffer.wrap(b)
    }

    @Test
    fun packDropsRowAndPixelStride() {
        val value = { x: Int, y: Int -> x * 7 + y * 31 }
        for ((w, h) in listOf(8 to 6, 7 to 5, 1 to 1)) {
            val want = ByteArray(w * h) { value(it % w, it / w).toByte() }
            for (pixelStride in 1..2) for (pad in listOf(0, 1, 24)) {
                val got = I420Planes.pack(plane(w, h, w * pixelStride + pad, pixelStride, value), w * pixelStride + pad, pixelStride, w, h, ByteArray(0))
                assertArrayEquals("$w×$h 점간격 $pixelStride 여백 $pad", want, got)
            }
        }
    }

    @Test
    fun packReusesBufferAndLeavesSourcePosition() {
        val src = plane(4, 4, 6, 1) { x, y -> x + y }
        val reuse = ByteArray(64)
        assertSame(reuse, I420Planes.pack(src, 6, 1, 4, 4, reuse))
        assertEquals(0, src.position())
    }

    @Test
    fun nv21PutsVBeforeU() {
        val got = byteArrayOf(1, 2, 3, 4, 0, 0)
        I420Planes.fillNv21Chroma(got, byteArrayOf(50), byteArrayOf(60), 2, 2)
        assertArrayEquals(byteArrayOf(1, 2, 3, 4, 60, 50), got)
    }
}
