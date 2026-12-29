package com.anyplan75.phonecam

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt
import kotlin.random.Random

/**
 * 추적 따라가는 속도 3단. 짐벌은 계산 모형이다(출력 1.0 = 가정한 °/s, 반응 지연 포함).
 * 실제 OM4 속도를 잰 값이 아니다. 아이폰은 `test/swift/track_speed_main.swift`가 같은 상황을 검사한다.
 */
class TrackSpeedTest {
    private data class Rig(val speed: Double, val fov: Double, val periodMs: Int, val delayMs: Int)
    private class Trace(val error: List<Double>, val speed: List<Double>) // 10ms 간격

    /** 수정 전 OM4 추적(한 축). 놓치면 마지막 자리로 계속 밀었다. 비교용. */
    private class Before {
        private var out = 0.0
        private var prev: Double? = null
        fun step(x: Double, dt: Double): Double {
            val raw = x - 0.5
            val e = if (abs(raw) < 0.05) 0.0 else raw - (if (raw > 0) 0.05 else -0.05)
            val d = prev?.let { (e - it) / dt } ?: 0.0
            prev = e
            val goal = 0.3 * out + 0.7 * (11 * e + d).coerceIn(-1.0, 1.0)
            out += (goal - out).coerceIn(-0.18, 0.18)
            return out
        }
    }

    private fun run(
        seconds: Double, rig: Rig, tier: Int?, shake: Double = 0.0,
        lost: ClosedFloatingPointRange<Double>? = null, target: (Double) -> Double,
    ): Trace {
        val ctl = SubjectTrackingController()
        ctl.start(hunting = false)
        ctl.speedTier = tier ?: SubjectTrackSpeed.NORMAL
        val before = Before()
        val smooth = SubjectTrackBoxSmooth()
        val random = Random(42)
        // 수정 전 추적은 33ms 간격 전송이라 10ms 전송보다 약 1/3 속도로 본다(추정).
        val full = if (tier == null) rig.speed / 3 else rig.speed
        var camera = 0.0; var velocity = 0.0; var sent = 0.0; var seen = 0.5
        var ema: Double? = null
        var next = 0; var last = -rig.periodMs
        val queue = ArrayDeque<Pair<Int, Double>>()
        val error = ArrayList<Double>(); val speed = ArrayList<Double>()
        for (ms in 0 until (seconds * 1000).toInt()) {
            val t = ms / 1000.0
            if (ms >= next) {
                val dt = (ms - last) / 1000.0
                last = ms
                next = ms + rig.periodMs + random.nextInt(17) - 8
                val fresh = lost == null || t !in lost
                if (fresh) seen = 0.5 + (target(t) - camera) / rig.fov + shake * (random.nextDouble() * 2 - 1)
                ema = ema?.let { 0.15 * it + 0.85 * seen } ?: seen
                smooth.apply(ema.toFloat(), 0.5f, 0.16f, 0.4f)
                val out = if (tier == null) {
                    before.step(smooth.cx.toDouble(), dt)
                } else {
                    -ctl.update(smooth.cx, 0.5f, null, true, 1_000L + ms, dt, OsmoMobileKind.OM4, fresh).yaw.toDouble()
                }
                queue.add((ms + rig.delayMs) to out)
            }
            while (queue.isNotEmpty() && queue.first().first <= ms) sent = queue.removeFirst().second
            velocity += (sent * full - velocity) * 0.001 / 0.12
            camera += velocity * 0.001
            if (ms % 10 == 0) { error.add((target(t) - camera) / rig.fov); speed.add(velocity) }
        }
        return Trace(error, speed)
    }

    private data class Score(
        val move: Double, val stop: Double, val reverse: Double, val lost: Double,
        val shake: Double, val jump: Double, val reach: Double, val top: Double, val behind: Double,
    )

    private fun jump(v: List<Double>) = (10 until v.size).maxOf { abs(v[it] - v[it - 10]) }
    private fun spread(v: List<Double>): Double {
        val mean = v.average()
        return sqrt(v.sumOf { (it - mean) * (it - mean) } / v.size)
    }

    private fun score(rig: Rig, tier: Int?): Score {
        val walk = 10.0
        val move = run(8.0, rig, tier) { 0.35 * rig.fov }
        val stop = run(9.0, rig, tier, 0.003) { walk * min(4.0, max(0.0, it - 0.5)) }
        val reverse = run(12.0, rig, tier, 0.003) { if (it < 4) walk * it else max(0.0, walk * (8 - it)) }
        val shake = run(12.0, rig, tier, 0.010) { 0.2 * rig.fov }
        val lost = run(8.0, rig, tier, lost = 0.5..1.3) { 0.35 * rig.fov }
        val fast = run(3.5, rig, tier) { 20 * max(0.0, it - 0.5) }
        return Score(
            max(0.0, -move.error.min()), max(0.0, -stop.error.drop(450).min()),
            max(0.0, reverse.error.drop(800).max()), max(0.0, -lost.error.min()),
            spread(shake.speed.drop(600)), listOf(move, stop, reverse, lost).maxOf { jump(it.speed) },
            (move.error.indexOfLast { abs(it) > 0.08 } + 1) / 100.0, move.speed.max(), fast.error.max(),
        )
    }

    private fun worst(speed: Double, tier: Int?): Score {
        val all = listOf(65.0, 40.0).flatMap { fov ->
            listOf(67 to 80, 67 to 140, 100 to 180).map { score(Rig(speed, fov, it.first, it.second), tier) }
        }
        val s = Score(
            all.maxOf { it.move }, all.maxOf { it.stop }, all.maxOf { it.reverse }, all.maxOf { it.lost },
            all.maxOf { it.shake }, all.maxOf { it.jump }, all.maxOf { it.reach }, all.maxOf { it.top }, all.maxOf { it.behind },
        )
        println(
            "%.0f %s | %.3f | %.3f | %.3f | %.3f | %.2f | %.1f | %.2f | %.1f | %.2f".format(
                speed, tier?.let { NAMES[it] } ?: "수정 전",
                s.move, s.stop, s.reverse, s.lost, s.shake, s.jump, s.reach, s.top, s.behind,
            ),
        )
        return s
    }

    @Test
    fun everyTierIsSmoothAndOrdered() {
        println("가정 최고속도 · 단 | 이동 지나침 | 정지 지나침 | 반전 지나침 | 놓침 지나침 | 떨림 °/s | 0.1초 속도 변화 °/s | 도착 초 | 최고 °/s | 20°/s 대상 최대 뒤처짐")
        val results = listOf(30.0, 45.0, 60.0).map { speed -> Triple(speed, worst(speed, null), (0..2).map { worst(speed, it) }) }
        for ((speed, before, tiers) in results) {
            tiers.forEachIndexed { i, s ->
                // 데드존(0.05) 안의 지나침은 되돌아오는 움직임을 만들지 않는다.
                assertTrue("$speed ${NAMES[i]} 지나침 $s", maxOf(s.move, s.stop, s.reverse, s.lost) < 0.05)
                assertTrue("$speed ${NAMES[i]} 떨림 $s", s.shake < 0.3)
            }
            assertTrue("$speed 도착 순서 $tiers", tiers[0].reach > tiers[1].reach && tiers[1].reach > tiers[2].reach)
            assertTrue("$speed 최고속도 순서 $tiers", tiers[0].top < tiers[1].top && tiers[1].top < tiers[2].top)
            assertTrue("$speed 보통이 수정 전보다 빠름", tiers[1].top > before.top && tiers[1].behind < before.behind)
        }
    }

    @Test
    fun tierChangeWhileTrackingAppliesAtOnceWithoutJump() {
        val c = SubjectTrackingController().apply { start(hunting = false) }
        var now = 1_000L
        fun step(): Float {
            now += 70
            return abs(c.update(0.95f, 0.5f, null, true, now, 0.07, OsmoMobileKind.OM4).yaw)
        }
        repeat(40) { step() }
        val normal = step()
        assertEquals(0.76f, normal, 0.01f)
        c.speedTier = 2
        val first = step()
        assertTrue(first > normal && first - normal <= 2.3f * 0.07f + 1e-4f)
        repeat(20) { step() }
        assertEquals(0.88f, step(), 0.01f)
        c.speedTier = 0
        val slower = step()
        assertTrue(slower < 0.88f && 0.88f - slower <= 2.8f * 0.07f + 1e-2f)
        repeat(20) { step() }
        assertEquals(0.62f, step(), 0.01f)
    }

    @Test
    fun otherModelsKeepNormalAndFollowTierOrder() {
        for (kind in listOf(OsmoMobileKind.OM5, OsmoMobileKind.OM6, OsmoMobileKind.OM7)) {
            for (x in listOf(0.62f, 0.95f)) {
                val out = (0..2).map { tier ->
                    val c = SubjectTrackingController().apply { start(hunting = false); speedTier = tier }
                    var v = 0f
                    repeat(60) { v = abs(c.update(x, 0.5f, null, true, 1_000L + it * 70, 0.07, kind).yaw) }
                    v
                }
                assertTrue("$kind $x $out", out[0] < out[1] && out[1] < out[2])
                // 수정 전 식: P × 기종 배율, 최고 0.55.
                assertEquals("$kind 보통 그대로", min(0.55f, 1.55f * 0.35f * (x - 0.5f)), out[1], 1e-4f)
            }
        }
    }

    @Test
    fun unknownTierIsNormalAndValuesMatchIphone() {
        assertEquals(listOf(1, 1, 1, 0, 1, 2), listOf(null, -1, 3, 0, 1, 2).map { SubjectTrackSpeed.tier(it) })
        var dir = java.io.File("").absoluteFile
        while (!java.io.File(dir, "apple/PhoneCam").isDirectory) dir = dir.parentFile
        val swift = java.io.File(dir, "apple/PhoneCam/SubjectTrackingController.swift").readText()
        for (p in SubjectTrackSpeed.OM4) {
            val line = "Profile(ceiling: %.2f, gain: %s, accel: %s, brake: %s)".format(p.ceiling, p.gain, p.accel, p.brake)
            assertTrue("아이폰에 없음: $line", swift.contains(line))
        }
        assertTrue(swift.contains("otherFactor: [Float] = [${SubjectTrackSpeed.OTHER_FACTOR.joinToString(", ")}]"))
    }

    private companion object { val NAMES = listOf("느림", "보통", "빠름") }
}
