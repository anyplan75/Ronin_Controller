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
    fun rightOfCenterPositiveYaw() {
        val c = SubjectTrackingController(
            SubjectTrackingSettings(deadzone = 0.02f, emaAlpha = 0f, pGain = 1f, dGain = 0f, maxSpeed = 1f),
        )
        c.start()
        val out = c.update(0.8f, 0.5f, null, true, nowMs = 1_000L)
        assertTrue(out.yaw > 0.2f)
        assertEquals(0f, out.pitch, 1e-3f)
        assertEquals(SubjectTrackPhase.LOCKED, out.phase)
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
        assertTrue(a > 0 && b < 0)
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
}
