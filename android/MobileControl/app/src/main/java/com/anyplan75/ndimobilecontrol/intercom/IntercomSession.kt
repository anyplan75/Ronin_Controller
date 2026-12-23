package com.anyplan75.ndimobilecontrol.intercom

import android.content.Context
import android.os.Handler
import android.os.Looper
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

/**
 * 스마트인터컴과 같은 이름·전화번호·비밀번호 로그인 뒤 방에 들어갑니다.
 * 지시(자막·상용구)와 내 탈리만 받습니다.
 */
class IntercomSession(
    private val ctx: Context,
    private val surface: Surface,
    private val onChange: () -> Unit,
) {
    enum class Surface { CAMERA, CONTROL }

    var settings: IntercomSettings = IntercomStore.load(ctx)
        private set
    var status: String = ""
        private set
    var joined: Boolean = false
        private set
    var tally: String = "none"
        private set
    var floatText: String? = null
        private set
    var overlapRooms: List<String> = emptyList()
        private set

    private val ui = Handler(Looper.getMainLooper())
    private val http = OkHttpClient.Builder()
        .connectTimeout(30, TimeUnit.SECONDS)
        .readTimeout(30, TimeUnit.SECONDS)
        .build()
    private var socket: WebSocket? = null
    private var selfPeerId: String? = null
    private val ackSeq = AtomicInteger(0)
    private var pendingAck: ((JSONObject?) -> Unit)? = null
    private var hideRun: Runnable? = null
    private var reconnectRun: Runnable? = null
    private var engineReady = false
    private var pendingDisplayPublish = false

    fun applySettings(next: IntercomSettings) {
        val displayChanged = next.display != settings.display
        // 표시만 바꿀 때 방을 나갔다 들어오면, 다른 앱이 아직 옛 값을 다시 알려 선택이 되돌아갈 수 있습니다.
        val rejoinNeeded = !joined
            || next.enabled != settings.enabled
            || next.nickname != settings.nickname
            || next.phone != settings.phone
            || next.password != settings.password
            || next.role != settings.role
            || next.channel != settings.channel
            || next.roomId != settings.roomId
            || next.signalingUrl != settings.signalingUrl
        settings = next
        IntercomStore.save(ctx, next)
        if (rejoinNeeded || !next.enabled || !next.canJoin()) {
            if (displayChanged) pendingDisplayPublish = true
            startIfNeeded()
        } else if (displayChanged) {
            publishDisplay()
        }
    }

    fun showsOnThisSurface(): Boolean {
        if (surface == Surface.CONTROL) return true
        return settings.display == IntercomStore.DISPLAY_ALSO_CAMERA
    }

    fun startIfNeeded() {
        reconnectRun?.let { ui.removeCallbacks(it) }
        stopSocket()
        joined = false
        tally = "none"
        floatText = null
        // 컨트롤만이어도 방에는 남아 표시 위치 맞춤을 받습니다. 플로팅만 숨깁니다.
        if (!settings.enabled) {
            status = ""
            notifyUi()
            return
        }
        if (!settings.canJoin()) {
            status = "인터컴: 이름·전화번호·비밀번호·서버를 설정에서 확인하세요"
            notifyUi()
            return
        }
        status = "인터컴 입장 중…"
        notifyUi()
        Thread { joinBlocking() }.start()
    }

    fun stop() {
        reconnectRun?.let { ui.removeCallbacks(it) }
        hideRun?.let { ui.removeCallbacks(it) }
        stopSocket()
        joined = false
    }

    private fun joinBlocking() {
        try {
            val base = settings.resolvedUrl()
            val login = ensureLogin(base)
            settings.nickname = login.name
            settings.phone = login.phone
            settings.loginToken = login.token
            settings.loginExp = login.exp
            settings.password = ""
            IntercomStore.save(ctx, settings)
            val minted = mintJoinToken(base, login.token, settings.roomId)
            overlapRooms = emptyList()
            settings.roomId = minted.second
            IntercomStore.save(ctx, settings)
            val peerId = IntercomStore.peerId(ctx)
            selfPeerId = peerId
            connectSocket(base)
            val role = if (settings.role == "mid") "mid" else "crew"
            val channel = if (settings.channel in listOf("ALL", "VIDEO", "AUDIO", "LIGHT", "FLOOR")) {
                settings.channel
            } else {
                "VIDEO"
            }
            val payload = JSONObject()
                .put("roomId", minted.second)
                .put("nickname", login.name)
                .put("role", role)
                .put("channel", channel)
                .put("peerId", peerId)
                .put("joinToken", minted.first)
                .put("loginToken", login.token)
            val ack = emitAck("room:join", payload)
            if (ack == null || !ack.optBoolean("ok", false)) {
                throw IllegalStateException(ack?.optString("message") ?: "입장에 실패했습니다")
            }
            joined = true
            status = "인터컴 연결 · ${login.name}"
            applySelf(ack)
            if (pendingDisplayPublish) {
                pendingDisplayPublish = false
                publishDisplay()
            }
            notifyUi()
        } catch (e: Exception) {
            if (e is LoginOverlap) {
                overlapRooms = e.rooms
                status = e.message ?: "열린 방이 여러 개입니다. 목록에서 고르세요"
            } else {
                status = e.message?.ifBlank { null } ?: "인터컴 연결 실패"
            }
            joined = false
            stopSocket()
            notifyUi()
        }
    }

    private data class LoginResult(val token: String, val exp: Long, val name: String, val phone: String)
    private class LoginOverlap(message: String, val rooms: List<String>) : Exception(message)

    private fun ensureLogin(base: String): LoginResult {
        val password = settings.password.trim()
        if (password.length >= 4) return login(base, password)
        if (settings.hasFreshLoginToken()) {
            return LoginResult(
                settings.loginToken.trim(),
                settings.loginExp,
                settings.nickname.trim(),
                settings.resolvedPhone(),
            )
        }
        error("비밀번호를 입력하세요")
    }

    private fun login(base: String, password: String): LoginResult {
        val name = settings.nickname.trim()
        val phone = settings.resolvedPhone()
        if (name.isEmpty()) error("이름을 입력하세요")
        if (phone.isEmpty()) error("전화번호는 숫자 10~11자리여야 합니다")
        val body = JSONObject()
            .put("name", name)
            .put("phone", phone)
            .put("password", password)
            .toString()
            .toRequestBody("application/json; charset=utf-8".toMediaType())
        val req = Request.Builder().url("$base/api/login").post(body).build()
        http.newCall(req).execute().use { resp ->
            val text = resp.body?.string().orEmpty()
            val obj = runCatching { JSONObject(text) }.getOrNull()
            val token = obj?.optString("token").orEmpty()
            if (!resp.isSuccessful || token.isBlank()) {
                error(obj?.optString("message") ?: "이름·전화번호·비밀번호를 확인하세요")
            }
            return LoginResult(
                token,
                obj?.optLong("exp") ?: 0L,
                obj?.optString("name")?.ifBlank { name } ?: name,
                obj?.optString("phone")?.ifBlank { phone } ?: phone,
            )
        }
    }

    private fun mintJoinToken(base: String, loginToken: String, roomId: String): Pair<String, String> {
        val bodyObj = JSONObject().put("loginToken", loginToken)
        val picked = roomId.trim().uppercase()
        if (picked.isNotEmpty()) bodyObj.put("roomId", picked)
        val body = bodyObj.toString()
            .toRequestBody("application/json; charset=utf-8".toMediaType())
        val req = Request.Builder().url("$base/api/login-join").post(body).build()
        http.newCall(req).execute().use { resp ->
            val text = resp.body?.string().orEmpty()
            val obj = runCatching { JSONObject(text) }.getOrNull()
            if (resp.code == 409) {
                val rooms = mutableListOf<String>()
                val arr = obj?.optJSONArray("rooms")
                if (arr != null) {
                    for (i in 0 until arr.length()) {
                        val id = arr.optJSONObject(i)?.optString("roomId").orEmpty().trim().uppercase()
                        if (id.isNotEmpty()) rooms.add(id)
                    }
                }
                throw LoginOverlap(obj?.optString("message") ?: "열린 방이 여러 개입니다. 목록에서 고르세요", rooms)
            }
            val token = obj?.optString("token").orEmpty()
            val gotRoom = obj?.optString("roomId").orEmpty().trim().uppercase()
            if (!resp.isSuccessful || token.isBlank() || gotRoom.isBlank()) {
                error(obj?.optString("message") ?: "로그인 뒤 입장하지 못했습니다")
            }
            return token to gotRoom
        }
    }

    private fun connectSocket(base: String) {
        val wsBase = when {
            base.startsWith("https://") -> "wss://" + base.removePrefix("https://")
            base.startsWith("http://") -> "ws://" + base.removePrefix("http://")
            else -> base
        }
        val url = "$wsBase/socket.io/?EIO=4&transport=websocket"
        val open = CountDownLatch(1)
        engineReady = false
        val req = Request.Builder().url(url).build()
        socket = http.newWebSocket(req, object : WebSocketListener() {
            override fun onMessage(webSocket: WebSocket, text: String) {
                handleEngine(webSocket, text, open)
            }

            override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
                handleDrop()
            }

            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                if (!engineReady) open.countDown()
                handleDrop()
            }
        })
        if (!open.await(30, TimeUnit.SECONDS) || !engineReady) {
            error("서버 연결 시간 초과")
        }
    }

    private fun handleEngine(ws: WebSocket, text: String, open: CountDownLatch) {
        if (text.isEmpty()) return
        when (text[0]) {
            '0' -> ws.send("40")
            '2' -> ws.send("3" + text.drop(1))
            '4' -> handleSocketIo(text.drop(1), open)
            '1' -> handleDrop()
        }
    }

    private fun handleSocketIo(rest: String, open: CountDownLatch) {
        if (rest.isEmpty()) return
        when (rest[0]) {
            '0' -> {
                engineReady = true
                open.countDown()
            }
            '2' -> {
                val body = rest.drop(1).dropWhile { it.isDigit() }
                val arr = runCatching { JSONArray(body) }.getOrNull() ?: return
                val name = arr.optString(0)
                val payload = arr.opt(1)
                ui.post { handleEvent(name, payload) }
            }
            '3' -> {
                val digits = rest.drop(1).takeWhile { it.isDigit() }
                val json = rest.drop(1 + digits.length)
                val arr = runCatching { JSONArray(json) }.getOrNull()
                val obj = arr?.optJSONObject(0)
                pendingAck?.invoke(obj)
                pendingAck = null
            }
        }
    }

    private fun emitAck(event: String, payload: JSONObject): JSONObject? {
        val id = ackSeq.incrementAndGet()
        val latch = CountDownLatch(1)
        var result: JSONObject? = null
        pendingAck = {
            result = it
            latch.countDown()
        }
        val arr = JSONArray().put(event).put(payload)
        socket?.send("42$id$arr")
        latch.await(30, TimeUnit.SECONDS)
        return result
    }

    private fun handleEvent(name: String, payload: Any?) {
        val dict = payload as? JSONObject ?: return
        when (name) {
            "caption:text" -> {
                val text = dict.optString("text").trim()
                if (text.isEmpty()) return
                val remote = IntercomStore.displayFromMarker(text)
                if (remote != null) {
                    if (dict.optString("fromPeerId") != selfPeerId) applyRemoteDisplay(remote)
                    return
                }
                if (dict.optString("fromPeerId") == selfPeerId) return
                val nick = dict.optString("nickname").ifBlank { "인터컴" }
                val hold = if (dict.optBoolean("interim", false)) 12_000L else 8_000L
                showFloat("$nick: $text", hold)
            }
            "macro:event" -> {
                if (dict.optString("fromPeerId") == selfPeerId) return
                val label = dict.optString("label").trim()
                if (label.isEmpty()) return
                val nick = dict.optString("nickname").ifBlank { "인터컴" }
                showFloat("$nick: [$label]", 8_000L)
            }
            "peer:updated" -> {
                val peer = dict.optJSONObject("peer") ?: dict
                applyPeer(peer)
                notifyUi()
            }
            "room:state" -> {
                applySelf(dict)
                notifyUi()
            }
            "peer:joined" -> {
                if (joined) publishDisplay()
            }
        }
    }

    private fun publishDisplay() {
        if (!joined) return
        val payload = JSONObject()
            .put("text", IntercomStore.displayMarker(settings.display))
            .put("interim", true)
        val arr = JSONArray().put("caption:text").put(payload)
        socket?.send("42$arr")
    }

    private fun applyRemoteDisplay(display: String) {
        if (settings.display == display) return
        settings.display = display
        IntercomStore.save(ctx, settings)
        notifyUi()
    }

    private fun applySelf(ack: JSONObject) {
        ack.optJSONObject("self")?.let {
            applyPeer(it)
            return
        }
        val room = ack.optJSONObject("room") ?: ack
        val parts = room.optJSONArray("participants") ?: return
        for (i in 0 until parts.length()) {
            val peer = parts.optJSONObject(i) ?: continue
            if (peer.optString("peerId") == selfPeerId) {
                applyPeer(peer)
                return
            }
        }
    }

    private fun applyPeer(peer: JSONObject) {
        if (peer.optString("peerId") != selfPeerId) return
        tally = peer.optString("tally", "none")
    }

    private fun showFloat(text: String, hold: Long) {
        floatText = text
        hideRun?.let { ui.removeCallbacks(it) }
        val run = Runnable {
            if (floatText == text) {
                floatText = null
                notifyUi()
            }
        }
        hideRun = run
        ui.postDelayed(run, hold)
        notifyUi()
    }

    private fun handleDrop() {
        if (!joined && status.isEmpty()) return
        joined = false
        if (settings.enabled) {
            status = "인터컴 연결 끊김"
            notifyUi()
            val run = Runnable { startIfNeeded() }
            reconnectRun = run
            ui.postDelayed(run, 1500)
        }
    }

    private fun stopSocket() {
        try {
            socket?.send("42[\"room:leave\"]")
        } catch (_: Exception) {
        }
        socket?.close(1000, null)
        socket = null
        engineReady = false
        pendingAck = null
    }

    private fun notifyUi() {
        ui.post { onChange() }
    }
}
