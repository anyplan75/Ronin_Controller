package com.anyplan75.phonecam

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

/** PD·데드존·유실·정지 버스트 — Vision/BLE 없이. */
class SubjectTrackingControllerTest {
    @Test
    fun deadzoneZeroSpeed() {
        val c = SubjectTrackingController(SubjectTrackingSettings(deadzone = 0.07f, emaAlpha = 0f))
        c.start()
        val out = c.update(0.52f, 0.50f, null, false, nowMs = 1_000L)
        assertEquals(0f, out.yaw, 1e-4f)
        assertEquals(0f, out.pitch, 1e-4f)
        assertEquals(SubjectTrackPhase.HUNTING, out.phase)
    }

    @Test
    fun rightOfCenterNegativeYawClosedLoop() {
        // 화면 오른쪽 → −yaw(roll) — 닫힌루프 폭주 방지(준 TF90).
        val c = SubjectTrackingController(
            SubjectTrackingSettings(deadzone = 0.02f, emaAlpha = 0f, pGain = 1f, dGain = 0f, maxSpeed = 1f),
        )
        c.start()
        val out = c.update(0.8f, 0.5f, null, true, nowMs = 1_000L)
        assertTrue(out.yaw < -0.2f)
        assertEquals(0f, out.pitch, 1e-3f)
        assertEquals(SubjectTrackPhase.LOCKED, out.phase)
    }

    @Test
    fun modelMulAppliedOnceInPd() {
        val base = SubjectTrackingController(
            SubjectTrackingSettings(deadzone = 0.02f, emaAlpha = 0f, pGain = 1f, dGain = 0f, maxSpeed = 1f),
        )
        base.start()
        val unk = base.update(0.8f, 0.5f, null, true, nowMs = 1_000L, modelKind = OsmoMobileKind.UNKNOWN).yaw
        val om4 = SubjectTrackingController(
            SubjectTrackingSettings(deadzone = 0.02f, emaAlpha = 0f, pGain = 1f, dGain = 0f, maxSpeed = 1f),
        )
        om4.start()
        val y4 = om4.update(0.8f, 0.5f, null, true, nowMs = 1_000L, modelKind = OsmoMobileKind.OM4).yaw
        assertTrue("OM4 mul 적용 후 같은 부호", unk < 0f && y4 < 0f)
        assertTrue("OM4 첫 출발은 보통 단 가속 한도 안", kotlin.math.abs(y4) <= SubjectTrackSpeed.OM4[1].accel * SubjectTrackingController.OM4_MAX_STEP_SECONDS + 1e-4f)
        assertTrue("느림 최대 출력도 예전 추적 정지에 가깝던 0.60보다 큼", SubjectTrackSpeed.OM4[0].ceiling > 0.60f)
        assertTrue("천장 클램프", kotlin.math.abs(y4) <= 1f + 1e-3f)
        assertEquals(5.0f, OsmoModelGain.trackMultiplier(OsmoMobileKind.OM4), 1e-6f)
        assertEquals(0.35f, OsmoModelGain.trackMultiplier(OsmoMobileKind.OM6), 1e-6f)
        assertEquals(0.35f, OsmoModelGain.trackMultiplier(OsmoMobileKind.OM5), 1e-6f)
    }

    @Test
    fun invertXFlipsYaw() {
        val base = SubjectTrackingController(
            SubjectTrackingSettings(deadzone = 0.02f, emaAlpha = 0f, pGain = 1f, dGain = 0f, maxSpeed = 1f),
        )
        base.start()
        val a = base.update(0.8f, 0.5f, null, true, nowMs = 1_000L).yaw
        val inv = SubjectTrackingController(
            SubjectTrackingSettings(
                deadzone = 0.02f, emaAlpha = 0f, pGain = 1f, dGain = 0f, maxSpeed = 1f, invertX = true,
            ),
        )
        inv.start()
        val b = inv.update(0.8f, 0.5f, null, true, nowMs = 1_000L).yaw
        assertTrue(a < 0 && b > 0)
        assertEquals(a, -b, 1e-3f)
    }

    @Test
    fun zoomReducesMaxSpeed() {
        val c = SubjectTrackingController(
            SubjectTrackingSettings(
                deadzone = 0f, emaAlpha = 0f, pGain = 10f, dGain = 0f, maxSpeed = 0.6f, zoomFactor = 3f,
            ),
        )
        c.start()
        val out = c.update(1f, 0.5f, null, true, nowMs = 1_000L)
        assertEquals(0.2f, abs(out.yaw), 1e-3f) // 0.6 / 3
    }

    @Test
    fun lostThenStopBurst() {
        val c = SubjectTrackingController()
        c.start()
        c.update(0.6f, 0.5f, null, true, nowMs = 1_000L)
        val searching = c.update(null, null, null, false, nowMs = 1_500L)
        assertEquals(SubjectTrackPhase.SEARCHING, searching.phase)
        val stopping = c.update(null, null, null, false, nowMs = 1_000L + 1600L)
        assertEquals(SubjectTrackPhase.STOPPING, stopping.phase)
        assertEquals(0f, stopping.yaw, 0f)
        // 정지 패킷 3회
        var last = stopping
        repeat(SubjectTrackingController.STOP_PACKET_COUNT) {
            last = c.update(null, null, null, false, nowMs = 3_000L + it)
        }
        assertEquals(SubjectTrackPhase.IDLE, last.phase)
    }

    @Test
    fun pickAutoPrefersLargerOrCenter() {
        val big = SubjectTrackPicker.Box(0.1f, 0.1f, 0.5f, 0.7f)
        val smallCenter = SubjectTrackPicker.Box(0.45f, 0.45f, 0.55f, 0.55f)
        val pick = SubjectTrackPicker.pickAuto(listOf(smallCenter, big))
        assertEquals(big, pick)
    }

    @Test
    fun regionBoxHeadSmallerThanFullBody() {
        val faceL = 0.4f
        val faceT = 0.2f
        val faceR = 0.5f
        val faceB = 0.32f
        val head = SubjectTrackRegionBox.fromDetection(faceL, faceT, faceR, faceB, SubjectTrackRegion.HEAD)
        val upper = SubjectTrackRegionBox.fromDetection(faceL, faceT, faceR, faceB, SubjectTrackRegion.UPPER_BODY)
        val full = SubjectTrackRegionBox.fromDetection(faceL, faceT, faceR, faceB, SubjectTrackRegion.FULL_BODY)
        assertTrue(head.height < upper.height)
        assertTrue(upper.height < full.height)
        assertTrue(head.width <= upper.width + 1e-4f)
    }

    @Test
    fun headRegionCropsUpperBodyBoxToHead() {
        // 가로 16:9에서 픽셀로 아주 긴 박스만 상반신으로 자른다.
        val body = SubjectTrackRegionBox.fromDetection(0.44f, 0.08f, 0.56f, 0.78f, SubjectTrackRegion.HEAD)
        val face = SubjectTrackRegionBox.fromDetection(0.42f, 0.12f, 0.58f, 0.36f, SubjectTrackRegion.HEAD)
        assertTrue("긴 박스를 머리로 고르면 높이가 작아야 함", body.height < 0.28f)
        assertTrue(body.top <= 0.10f)
        assertTrue("가로 얼굴은 머리 박스로 유지", face.height > 0.18f)
    }

    @Test
    fun om4EmaNearPassthroughForCatchup() {
        // OM4: 흔들림을 줄이되 천장·P는 유지.
        assertEquals(0.20f, SubjectTrackingController.OM4_EMA_ALPHA, 1e-6f)
        assertEquals(2.2f, SubjectTrackingController.OM4_P_GAIN_FLOOR, 1e-6f)
        assertEquals(5.0f, OsmoModelGain.trackMultiplier(OsmoMobileKind.OM4), 1e-6f)
    }

    @Test
    fun om4SoftDeadzoneDoesNotJump() {
        assertEquals(0f, SubjectTrackingController.softDeadzone(0.04f, 0.05f), 1e-6f)
        assertEquals(0.03f, SubjectTrackingController.softDeadzone(0.08f, 0.05f), 1e-6f)
        assertEquals(-0.03f, SubjectTrackingController.softDeadzone(-0.08f, 0.05f), 1e-6f)
    }

    @Test
    fun lockRejectsFarTarget() {
        assertTrue(SubjectTrackLock.nearLock(0.52f, 0.50f, 0.50f, 0.50f, 0.20f, 0.30f))
        assertTrue(!SubjectTrackLock.nearLock(0.90f, 0.20f, 0.40f, 0.50f, 0.16f, 0.24f))
    }

    @Test
    fun boxSmoothLimitsSizeJump() {
        val s = SubjectTrackBoxSmooth()
        s.apply(0.5f, 0.5f, 0.20f, 0.30f)
        s.apply(0.5f, 0.5f, 0.50f, 0.70f)
        assertTrue("한 프레임에 크기가 두 배로 뛰지 않음", s.w < 0.24f)
        assertTrue(s.h < 0.35f)
    }

    @Test
    fun regionSeedAroundTapStaysInUnitSquare() {
        val seed = SubjectTrackRegionBox.seed(0.05f, 0.95f, SubjectTrackRegion.FULL_BODY)
        assertTrue(seed.left >= 0f && seed.top >= 0f)
        assertTrue(seed.right <= 1f && seed.bottom <= 1f)
        assertTrue(seed.width > 0.02f && seed.height > 0.02f)
    }

    @Test
    fun portraitSeedKeepsLandscapePixelRatio() {
        val land = SubjectTrackRegionBox.seed(0.5f, 0.42f, SubjectTrackRegion.UPPER_BODY, frameAspect = 16f / 9f)
        val port = SubjectTrackRegionBox.seed(0.5f, 0.42f, SubjectTrackRegion.UPPER_BODY, frameAspect = 9f / 16f)
        // 가로 1920×1080 · 세로 1080×1920에서 같은 픽셀 크기.
        val landPxW = land.width * 1920f
        val landPxH = land.height * 1080f
        val portPxW = port.width * 1080f
        val portPxH = port.height * 1920f
        assertEquals(landPxW, portPxW, 1f)
        assertEquals(landPxH, portPxH, 1f)
        assertTrue("세로 시드가 가로 정규화 그대로면 박스가 길어짐", port.height < land.height)
    }

    @Test
    fun unlockedHuntingKeepsStickZero() {
        val c = SubjectTrackingController(
            SubjectTrackingSettings(deadzone = 0.02f, emaAlpha = 0f, pGain = 1f, dGain = 0f, maxSpeed = 1f),
        )
        c.start(hunting = true)
        // 자동 인물(몸 중심이 아래) — 잠금 전엔 틸트 올리지 않음.
        val box = SubjectTrackTarget(0.3f, 0.6f, 0.7f, 0.95f, locked = false)
        val out = c.update(0.5f, 0.8f, box, false, nowMs = 1_000L)
        assertEquals(0f, out.yaw, 1e-4f)
        assertEquals(0f, out.pitch, 1e-4f)
        assertEquals(SubjectTrackPhase.HUNTING, out.phase)
        assertTrue(out.target != null) // 박스는 표시
    }

    @Test
    fun targetAboveCenterRaisesPitchWhenLocked() {
        val c = SubjectTrackingController(
            SubjectTrackingSettings(deadzone = 0.02f, emaAlpha = 0f, pGain = 1f, dGain = 0f, maxSpeed = 1f),
        )
        c.start()
        // 화면 Y 위(0.2) → errY=-0.3 → pitch = -errY > 0 (카메라 위).
        val out = c.update(0.5f, 0.2f, null, true, nowMs = 1_000L)
        assertTrue(out.pitch > 0.2f)
        assertEquals(0f, out.yaw, 1e-3f)
    }
}
