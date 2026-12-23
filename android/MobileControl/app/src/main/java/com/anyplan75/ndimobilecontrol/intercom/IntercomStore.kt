package com.anyplan75.ndimobilecontrol.intercom

import android.content.Context
import com.anyplan75.ndimobilecontrol.BuildConfig
import java.util.UUID

/** 로그인 입장 값. 비밀번호는 저장하지 않고, 로그인 티켓만 기기에 둡니다. */
data class IntercomSettings(
    var enabled: Boolean,
    var nickname: String,
    var phone: String,
    var password: String,
    var loginToken: String,
    var loginExp: Long,
    var role: String,
    var channel: String,
    var roomId: String,
    var display: String,
    var signalingUrl: String,
) {
    fun resolvedUrl(): String {
        val saved = signalingUrl.trim().trimEnd('/')
        if (saved.isNotEmpty()) return saved
        val baked = BuildConfig.INTERCOM_SIGNALING_URL.trim().trimEnd('/')
        if (baked.isNotEmpty()) return baked
        return if (BuildConfig.DEBUG) "http://127.0.0.1:3100" else ""
    }

    fun resolvedPhone(): String = IntercomStore.digitsPhone(phone)

    fun hasFreshLoginToken(): Boolean {
        val token = loginToken.trim()
        return token.isNotEmpty() && loginExp > (System.currentTimeMillis() / 1000L) + 30
    }

    fun canJoin(): Boolean =
        enabled &&
            nickname.trim().isNotEmpty() &&
            resolvedPhone().isNotEmpty() &&
            (password.trim().length >= 4 || hasFreshLoginToken()) &&
            resolvedUrl().isNotEmpty()
}

object IntercomStore {
    const val DISPLAY_CONTROL_ONLY = "controlOnly"
    const val DISPLAY_ALSO_CAMERA = "alsoCamera"
    const val DISPLAY_MARKER_PREFIX = "NDI표시:"

    fun displayMarker(display: String): String {
        val value = if (display == DISPLAY_CONTROL_ONLY) DISPLAY_CONTROL_ONLY else DISPLAY_ALSO_CAMERA
        return DISPLAY_MARKER_PREFIX + value
    }

    fun displayFromMarker(text: String): String? {
        val trimmed = text.trim()
        if (!trimmed.startsWith(DISPLAY_MARKER_PREFIX)) return null
        val value = trimmed.removePrefix(DISPLAY_MARKER_PREFIX)
        return if (value == DISPLAY_CONTROL_ONLY || value == DISPLAY_ALSO_CAMERA) value else null
    }

    fun digitsPhone(raw: String): String {
        val digits = raw.filter { it.isDigit() }
        return if (digits.length == 10 || digits.length == 11) digits else ""
    }

    private const val PREF = "ndi_intercom"

    fun load(ctx: Context): IntercomSettings {
        val p = ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE)
        p.edit().remove("secret").remove("password").apply()
        return IntercomSettings(
            enabled = p.getBoolean("enabled", false),
            nickname = p.getString("nickname", "") ?: "",
            phone = p.getString("phone", "") ?: "",
            password = "",
            loginToken = p.getString("loginToken", "") ?: "",
            loginExp = p.getLong("loginExp", 0L),
            role = p.getString("role", "mid") ?: "mid",
            channel = p.getString("channel", "VIDEO") ?: "VIDEO",
            roomId = p.getString("roomId", "") ?: "",
            display = p.getString("display", DISPLAY_ALSO_CAMERA) ?: DISPLAY_ALSO_CAMERA,
            signalingUrl = p.getString("url", "") ?: "",
        )
    }

    fun save(ctx: Context, s: IntercomSettings) {
        ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE).edit()
            .putBoolean("enabled", s.enabled)
            .putString("nickname", s.nickname)
            .putString("phone", s.phone)
            .putString("loginToken", s.loginToken)
            .putLong("loginExp", s.loginExp)
            .putString("role", s.role)
            .putString("channel", s.channel)
            .putString("roomId", s.roomId)
            .putString("display", s.display)
            .putString("url", s.signalingUrl)
            .remove("secret")
            .remove("password")
            .apply()
    }

    fun persistUrl(ctx: Context, url: String) {
        ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE).edit()
            .putString("url", url.trim().trimEnd('/'))
            .apply()
    }

    fun peerId(ctx: Context): String {
        val p = ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE)
        val saved = p.getString("peerId", "") ?: ""
        if (saved.isNotEmpty()) return saved
        val id = UUID.randomUUID().toString()
        p.edit().putString("peerId", id).apply()
        return id
    }
}
