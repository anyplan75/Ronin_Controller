package com.anyplan75.ndimobilecontrol

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

/** 뮤뱅 프리셋: 9개 · 이름 겹침 없음 · 모든 콤보가 제자리(시작점)로 돌아오는 모양. */
class MusicBankComboTest {
    @Test
    fun nineUniqueKoreanTitles() {
        val all = MusicBankCombo.all
        assertEquals(9, all.size)
        assertEquals(9, all.map { it.id }.toSet().size)
        assertEquals(9, all.map { it.title }.toSet().size)
        assertEquals(listOf("줌펌프", "좌우휩", "고저킥", "크래시줌", "줌휩", "푸시인아웃", "오빗왕복", "대각X휩", "회오리줌"), all.map { it.title })
    }

    @Test
    fun everyComboReturnsToStart() {
        for (c in MusicBankCombo.all) {
            val pan = c.steps.sumOf { it.p * it.d }
            val tilt = c.steps.sumOf { it.t * it.d }
            val yaw = c.steps.sumOf { it.r * it.d }
            assertTrue("${c.title} 팬 합 $pan", abs(pan) < 1e-6)
            assertTrue("${c.title} 틸트 합 $tilt", abs(tilt) < 1e-6)
            assertTrue("${c.title} 요 합 $yaw", abs(yaw) < 1e-6)
            assertEquals("${c.title} 마지막 줌", 1f, c.steps.last().z, 1e-6f)
            assertTrue("${c.title} 짧게(5초 안)", c.steps.sumOf { it.d } <= 5.0)
            assertTrue(c.steps.all { abs(it.p) <= 1f && abs(it.t) <= 1f && abs(it.r) <= 1f && it.z in 1f..3f })
        }
    }
}
