package com.anyplan75.phonecam

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** TargetState·소스 전환 D클램프 — Vision/ML Kit 없이. */
class TrackingPipelineTest {
    @Test
    fun targetStateAsTargetSymmetric() {
        val s = TargetState(0.5f, 0.4f, 0.2f, 0.3f, TargetSource.FACE, 0.9f, 1L)
        val t = s.asTarget(true)
        assertEquals(0.4f, t.left, 1e-3f)
        assertEquals(0.25f, t.top, 1e-3f)
        assertEquals(0.6f, t.right, 1e-3f)
        assertEquals(0.55f, t.bottom, 1e-3f)
        assertTrue(t.locked)
    }

    @Test
    fun sourceSwitchKeepsFiniteYaw() {
        val c = SubjectTrackingController(
            SubjectTrackingSettings(deadzone = 0.02f, emaAlpha = 0f, pGain = 1f, dGain = 0.5f, maxSpeed = 1f),
        )
        c.start()
        c.update(0.8f, 0.5f, null, true, nowMs = 1_000L)
        c.noteSourceSwitch()
        val out = c.update(0.2f, 0.5f, null, true, nowMs = 1_050L, dtSeconds = 0.05)
        assertTrue(out.yaw.isFinite() && kotlin.math.abs(out.yaw) <= 1f + 1e-3f)
    }

    @Test
    fun deadzoneFloorFivePercent() {
        assertEquals(0.05f, SubjectTrackingController.DEADZONE_FLOOR, 1e-6f)
    }

    @Test
    fun om4LightEmaNoEdgeStack() {
        // 준 TF109: 이중 스무딩 제거. OM4 EMA=0.12, OM5 프로필 상수와 무관.
        assertEquals(0.12f, SubjectTrackingController.OM4_EMA_ALPHA, 1e-6f)
        assertEquals(0.05f, SubjectTrackingController.DEADZONE_FLOOR, 1e-6f)
    }
}
