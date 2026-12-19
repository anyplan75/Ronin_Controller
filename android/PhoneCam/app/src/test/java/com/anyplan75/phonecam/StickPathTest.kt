package com.anyplan75.phonecam

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** Control 대각(팬+틸트 동시) → LatestQueue → Adapter → stick 프레임까지 두 축이 같이 나가는지. */
class StickPathTest {
    private fun axesJoystick(frame: ByteArray): IntArray {
        fun u16(i: Int) = (frame[i].toInt() and 0xFF) or ((frame[i + 1].toInt() and 0xFF) shl 8)
        return intArrayOf(u16(11), u16(13), u16(15))
    }

    private fun frameFor(kind: OsmoMobileKind, keys: Map<String, Any?>): ByteArray {
        val q = LatestQueue()
        q.merge(keys, 1)
        val snap = q.take()!!
        val a = GimbalProtocolAdapters.make(kind)
        return a.stickFrame(7, snap.keys["pan"] ?: 0f, snap.keys["tilt"] ?: 0f, snap.keys["roll"] ?: 0f)
    }

    @Test
    fun diagonalKeepsBothAxesForEveryKind() {
        val keys = mapOf<String, Any?>("pan" to 0.6, "tilt" to 0.6, "roll" to 0.0)
        for (kind in OsmoMobileKind.values()) {
            val f = frameFor(kind, keys)
            assertTrue(DumlFrame.isValid(f))
            when (GimbalProtocolAdapters.make(kind).stickCommand) {
                OsmoStickCommand.SPEED -> {
                    val (pan, tilt, roll) = DumlFrame.speedValues(f)!!
                    assertTrue("$kind pan=$pan", pan != 0)
                    assertTrue("$kind tilt=$tilt", tilt != 0)
                    assertEquals("$kind roll", 0, roll)
                }
                OsmoStickCommand.JOYSTICK -> {
                    val (tilt, roll, pan) = axesJoystick(f).toList()
                    assertTrue("$kind tilt=$tilt", tilt != 1024)
                    assertTrue("$kind pan=$pan", pan != 1024)
                    assertEquals("$kind roll", 1024, roll)
                }
            }
        }
    }

    @Test
    fun partialKeysMergeBeforeTake() {
        val q = LatestQueue()
        q.merge(mapOf("pan" to 0.5), 1)
        q.merge(mapOf("tilt" to -0.5), 2)
        val s = q.take()!!
        assertEquals(0.5f, s.keys["pan"]!!, 1e-6f)
        assertEquals(-0.5f, s.keys["tilt"]!!, 1e-6f)
    }

    @Test
    fun om4DiagonalBytesMatchIos() {
        // iOS DumlFrame.stick(seq:7, panDps:0.6*27, pitchDps:-0.6*27, peak 660) 과 같은 값.
        val f = frameFor(OsmoMobileKind.OM4, mapOf("pan" to 0.6, "tilt" to 0.6, "roll" to 0.0))
        val (tilt, roll, pan) = axesJoystick(f).toList()
        assertEquals(1024 - 396, tilt)
        assertEquals(1024, roll)
        assertEquals(1024 + 396, pan)
        assertEquals(22, f.size)
    }
}
