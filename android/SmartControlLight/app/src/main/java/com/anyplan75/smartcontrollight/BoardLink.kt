package com.anyplan75.smartcontrollight

import android.net.Network
import java.util.concurrent.TimeUnit
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import org.json.JSONException
import org.json.JSONObject

/** 화면 스레드에서 차례로 돌립니다. 시험에서는 스레드 하나짜리로 바꿉니다. */
interface Loop {
    /** 돌려받은 함수를 부르면 취소됩니다. */
    fun post(delayMs: Long = 0, work: () -> Unit): () -> Unit
}

/** 보드에 붙는 길. 아이폰의 `BoardLane` 과 같은 이름과 주소입니다. S3 보드에는 PoE가 없습니다. */
enum class BoardLane(val key: String, val title: String, val host: String, val detail: String) {
    LAN("lan", "같은 와이파이", "192.168.10.153", "192.168.10.153:82"),
    AP("ap", "기판 핫스팟", "192.168.4.1", "S3-Ulanzi · 192.168.4.1:82");

    companion object {
        const val PORT = 82
        fun of(key: String?) = entries.firstOrNull { it.key == key } ?: LAN
    }
}

/**
 * S3 보드 웹소켓. 아이폰의 `BoardLink` 와 같은 규칙으로 붙고 다시 붙습니다.
 * 소켓이 실제로 열리기 전에는 온라인이라고 하지 않습니다.
 */
class BoardLink(
    private val loop: Loop,
    private val onState: (LightState.Connection) -> Unit,
    private val onMessage: (JSONObject) -> Unit,
) {
    /** 보드 핫스팟처럼 인터넷이 없는 와이파이에서는 안드로이드가 데이터망으로 보내려 합니다. 와이파이에 묶습니다. */
    var network: Network? = null

    // 보드는 끊긴 조명에 붙는 동안 몇 초씩 ping 에도 답하지 못합니다. 그래서 pingInterval 을 쓰지 않고 LightState.stuck 이 판단합니다.
    private val client = OkHttpClient.Builder()
        .callTimeout(6, TimeUnit.SECONDS)
        .retryOnConnectionFailure(false)
        .build()
    private var socket: WebSocket? = null
    private var opened = false
    private var url = ""
    private var delay = FIRST_DELAY
    private var cancelRetry: () -> Unit = {}
    private var cancelOffline: () -> Unit = {}

    fun connect(host: String, port: Int) {
        close()
        url = "ws://$host:$port/"
        delay = FIRST_DELAY
        onState(LightState.Connection.CONNECTING)
        waitOffline()
        open()
    }

    fun disconnect() {
        close()
        onState(LightState.Connection.OFFLINE)
    }

    /** 남은 글을 다 내보낸 뒤 닫습니다. 앱이 뒤로 갈 때 마지막 값을 잃지 않게 합니다. */
    fun finish(last: List<JSONObject>) {
        val old = socket
        if (opened && old != null && last.isNotEmpty()) {
            socket = null
            last.forEach { old.send(it.toString()) }
            old.close(1000, null)
        }
        disconnect()
    }

    /** 부른 순서대로 나갑니다. 실패하면 소켓이 닫히고 다시 붙습니다. */
    fun send(message: JSONObject) {
        if (opened) socket?.send(message.toString())
    }

    private fun close() {
        cancelRetry()
        cancelOffline()
        opened = false
        socket?.cancel()
        socket = null
    }

    private fun open() {
        val bound = network?.let { client.newBuilder().socketFactory(it.socketFactory).build() } ?: client
        socket = bound.newWebSocket(Request.Builder().url(url).build(), object : WebSocketListener() {
            override fun onOpen(webSocket: WebSocket, response: Response) = on(webSocket) {
                cancelOffline()
                delay = FIRST_DELAY
                opened = true
                onState(LightState.Connection.ONLINE)
            }

            override fun onMessage(webSocket: WebSocket, text: String) = on(webSocket) {
                val message = try {
                    JSONObject(text)
                } catch (_: JSONException) {
                    null // 읽을 수 없는 글은 상태를 바꾸지 않습니다.
                }
                message?.let(onMessage)
            }

            override fun onClosing(webSocket: WebSocket, code: Int, reason: String) = on(webSocket) { drop() }

            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) = on(webSocket) { drop() }
        })
    }

    /** 이미 버린 소켓의 늦은 소식은 듣지 않습니다. */
    private fun on(from: WebSocket, work: () -> Unit) {
        loop.post { if (from === socket) work() }
    }

    private fun drop() {
        socket?.cancel()
        socket = null
        if (opened) {
            opened = false
            onState(LightState.Connection.CONNECTING)
            waitOffline()
        }
        cancelRetry()
        cancelRetry = loop.post(delay) { open() }
        delay = minOf(delay * 8 / 5, LAST_DELAY)
    }

    /** 4초 넘게 못 붙으면 「연결 안 됨」으로 보여 주고, 뒤에서는 계속 다시 붙습니다. */
    private fun waitOffline() {
        cancelOffline()
        cancelOffline = loop.post(OFFLINE_AFTER) { onState(LightState.Connection.OFFLINE) }
    }

    private companion object {
        const val FIRST_DELAY = 1_000L
        const val LAST_DELAY = 8_000L
        const val OFFLINE_AFTER = 4_000L
    }
}
