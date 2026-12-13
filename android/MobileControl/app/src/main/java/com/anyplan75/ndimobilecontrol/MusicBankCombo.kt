package com.anyplan75.ndimobilecontrol

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin

/**
 * 뮤직뱅크 프리셋 9개(iOS `MusicBankCombo.swift`와 같은 수치).
 *
 * 지금 화각에서 시작해 같은 화각으로 끝남. 홈(recenter)은 앞뒤 모두 보내지 않음(준 2026-12-12).
 * - 각 단계: 팬·틸트·요(p·t·r, -1…1 속도)를 d초 동안 보내고, 줌은 시작 배율 × z까지 d초에 걸쳐 바꿈.
 * - 모든 콤보는 p·t·r × 초의 합이 0(제자리로 돌아오는 모양)이고 마지막 줌 배수는 1.
 * - 끝나면 완전 정지(Camera가 04/0C 기종엔 정지 프레임을 여러 장 보냄)하고 줌을 시작 배율로.
 * 속도단(느림·보통·빠름)과 무관한 고정 값 — 짧고 화려한 MV 동작 기준.
 */
object MusicBankCombo {
    data class Step(val p: Float, val t: Float, val r: Float, val z: Float, val d: Double)

    data class Combo(val id: String, val title: String, val steps: List<Step>)

    private const val WHIP = 0.9f
    private const val KICK = 0.8f

    private fun move(p: Float = 0f, t: Float = 0f, r: Float = 0f, z: Float = 1f, d: Double) = Step(p, t, r, z, d)

    /** 원을 n방향으로 나눠 한 바퀴(합 0). 앞 반 바퀴에 줌인, 뒤 반 바퀴에 줌아웃. */
    private fun circle(a: Float, n: Int, d: Double, zPeak: Float): List<Step> = (0 until n).map { k ->
        val ang = 2 * PI * k / n
        val zt = if (k < n / 2) zPeak else 1f
        move(p = (a * cos(ang)).toFloat(), t = (a * sin(ang)).toFloat(), z = zt, d = d)
    }

    val all: List<Combo> = listOf(
        Combo("mb1", "줌펌프", List(3) {
            listOf(move(z = 2.0f, d = 0.30), move(z = 1f, d = 0.30))
        }.flatten()),
        Combo("mb2", "좌우휩", listOf(
            move(p = WHIP, d = 0.22),
            move(p = -WHIP, d = 0.44),
            move(p = WHIP, d = 0.44),
            move(p = -WHIP, d = 0.44),
            move(p = WHIP, d = 0.22),
        )),
        Combo("mb3", "고저킥", listOf(
            move(t = KICK, d = 0.22),
            move(t = -KICK, d = 0.44),
            move(t = KICK, d = 0.44),
            move(t = -KICK, d = 0.44),
            move(t = KICK, d = 0.22),
        )),
        Combo("mb4", "크래시줌", listOf(
            move(z = 3.0f, d = 0.15),
            move(z = 3.0f, d = 0.50),
            move(z = 1f, d = 0.15),
            move(z = 1f, d = 0.30),
            move(z = 3.0f, d = 0.15),
            move(z = 3.0f, d = 0.50),
            move(z = 1f, d = 0.15),
        )),
        Combo("mb5", "줌휩", listOf(
            move(p = WHIP, z = 1.8f, d = 0.25),
            move(z = 1.8f, d = 0.20),
            move(p = -WHIP, z = 1f, d = 0.25),
            move(p = -WHIP, z = 1.8f, d = 0.25),
            move(z = 1.8f, d = 0.20),
            move(p = WHIP, z = 1f, d = 0.25),
        )),
        Combo("mb6", "푸시인아웃", listOf(
            move(t = 0.15f, z = 2.2f, d = 1.2),
            move(z = 2.2f, d = 0.4),
            move(t = -0.15f, z = 1f, d = 1.2),
        )),
        Combo("mb7", "오빗왕복", listOf(
            move(p = 0.5f, r = 0.25f, z = 1.3f, d = 0.7),
            move(p = -0.5f, r = -0.25f, z = 1.3f, d = 1.4),
            move(p = 0.5f, r = 0.25f, z = 1f, d = 0.7),
        )),
        Combo("mb8", "대각X휩", listOf(
            move(p = WHIP, t = KICK, d = 0.22),
            move(p = -WHIP, t = -KICK, d = 0.44),
            move(p = WHIP, t = KICK, d = 0.22),
            move(d = 0.10),
            move(p = WHIP, t = -KICK, d = 0.22),
            move(p = -WHIP, t = KICK, d = 0.44),
            move(p = WHIP, t = -KICK, d = 0.22),
        )),
        Combo("mb9", "회오리줌", circle(0.8f, 8, 0.18, 1.6f)),
    )

    fun byId(id: String?): Combo? = all.firstOrNull { it.id == id }
}
