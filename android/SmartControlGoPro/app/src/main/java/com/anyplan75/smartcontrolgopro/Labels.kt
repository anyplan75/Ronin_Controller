package com.anyplan75.smartcontrolgopro

import android.graphics.Color
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/** Smart Control - RONIN 과 같은 색입니다. 빨강은 녹화에만 씁니다. */
object Theme {
    val ink = Color.rgb(237, 240, 242)
    val dim = Color.rgb(152, 156, 162)
    val panel = Color.rgb(15, 18, 20)
    val bar = Color.rgb(9, 11, 12)
    val card = Color.rgb(31, 33, 38)
    val accent = Color.rgb(56, 122, 242)
    val online = Color.rgb(89, 209, 115)
    val waiting = Color.rgb(242, 199, 71)
    val record = Color.rgb(240, 69, 69)
    val idle = Color.argb(90, 255, 255, 255)
    val box = Color.argb(15, 255, 255, 255)
    val line = Color.argb(31, 255, 255, 255)
    val stop = Color.argb(41, 255, 255, 255)
}

/** 화면에 쓰는 글과 색입니다. 아이폰의 `GoProLabel` 과 같은 글을 씁니다. */
object Labels {
    fun board(board: HubState.Board) = when (board) {
        HubState.Board.OFFLINE -> "보드 연결 안 됨" to Theme.idle
        HubState.Board.CONNECTING -> "보드에 붙는 중" to Theme.waiting
        HubState.Board.CHECKING -> "보드 확인 중" to Theme.waiting
        HubState.Board.ONLINE -> "보드 연결됨" to Theme.online
    }

    fun link(link: HubState.Link) = when (link) {
        HubState.Link.UNKNOWN -> "카메라 확인 안 됨" to Theme.idle
        HubState.Link.FOUND -> "보드가 찾음" to Theme.accent
        HubState.Link.ANSWERED -> "카메라 응답 확인" to Theme.online
        HubState.Link.MISSING -> "보드에 안 보임" to Theme.waiting
    }

    fun record(record: HubState.Record) = when (record) {
        HubState.Record.RECORDING -> "녹화 중"
        HubState.Record.STOPPED -> "정지"
        HubState.Record.UNKNOWN -> "녹화 모름"
    }

    fun kind(camera: HubState.Camera) = when {
        camera.isAction -> "액션"
        camera.controllable -> "고프로"
        else -> "인스타360"
    }

    fun target(target: String) = if (target == "all") "모두" else target

    /** 지금은 모르지만 마지막으로 확인한 녹화 상태가 있으면 시각과 함께 보여 줍니다. */
    fun last(camera: HubState.Camera): String? {
        val start = camera.lastStart ?: return null
        val at = camera.lastAt ?: return null
        if (camera.record != HubState.Record.UNKNOWN) return null
        val time = SimpleDateFormat("HH:mm", Locale.KOREA).format(Date((at * 1000).toLong()))
        return "${time}에는 ${if (start) "녹화 중" else "정지"}이었습니다."
    }
}
