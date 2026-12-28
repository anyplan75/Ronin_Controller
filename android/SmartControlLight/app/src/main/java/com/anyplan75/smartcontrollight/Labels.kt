package com.anyplan75.smartcontrollight

import android.graphics.Color

/** Smart Control - RONIN, GOPRO 와 같은 색입니다. 빨강은 녹화의 색이라 여기서는 쓰지 않습니다. */
object Theme {
    val ink = Color.rgb(237, 240, 242)
    val dim = Color.rgb(152, 156, 162)
    val panel = Color.rgb(15, 18, 20)
    val bar = Color.rgb(9, 11, 12)
    val card = Color.rgb(31, 33, 38)
    val accent = Color.rgb(56, 122, 242)
    val online = Color.rgb(89, 209, 115)
    val waiting = Color.rgb(242, 199, 71)
    val idle = Color.argb(90, 255, 255, 255)
    val box = Color.argb(15, 255, 255, 255)
    val line = Color.argb(31, 255, 255, 255)
}

/** 화면에 쓰는 글과 색입니다. 아이폰의 `LightLabel` 과 같은 글을 씁니다. */
object Labels {
    fun board(board: LightState.Board) = when (board) {
        LightState.Board.OFFLINE -> "보드 연결 안 됨" to Theme.idle
        LightState.Board.CONNECTING -> "보드에 붙는 중" to Theme.waiting
        LightState.Board.CHECKING -> "보드 확인 중" to Theme.waiting
        LightState.Board.ONLINE -> "보드 연결됨" to Theme.online
        LightState.Board.BUSY -> "조명 찾는 중" to Theme.waiting
        LightState.Board.SILENT -> "보드 응답 대기" to Theme.waiting
        LightState.Board.WRONG -> "조명 보드가 아님" to Theme.waiting
    }

    fun link(link: LightState.Link) = when (link) {
        LightState.Link.UNKNOWN -> "조명 확인 안 됨" to Theme.idle
        LightState.Link.LINKED -> "조명 연결됨" to Theme.online
        LightState.Link.LOST -> "조명 끊김" to Theme.waiting
    }

    /** 고른 값이 어디까지 갔는지입니다. 조명이 답한 것이 아니므로 「켜짐」이라고 쓰지 않습니다. */
    fun sent(light: LightState.Light, phase: LightState.Phase): Pair<String, Int> {
        val told = light.told?.text.orEmpty()
        return when (phase) {
            LightState.Phase.NONE -> "아직 보낸 값 없음" to Theme.dim
            LightState.Phase.SENDING -> "보내는 중" to Theme.waiting
            LightState.Phase.HELD -> "아직 못 보냄 · 다시 붙으면 보냅니다" to Theme.waiting
            LightState.Phase.FAILED -> "보내지 못함" to Theme.waiting
            LightState.Phase.TAKEN -> "보드가 받음 · $told" to Theme.accent
            LightState.Phase.PASSED -> "보드가 조명에 보냄 · $told" to Theme.online
            LightState.Phase.STALE -> "끊기기 전 보낸 값 · $told" to Theme.dim
        }
    }
}
