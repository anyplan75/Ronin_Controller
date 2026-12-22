package com.anyplan75.ndimobilecontrol.intercom

import android.content.Context
import com.anyplan75.ndimobilecontrol.BuildConfig
import java.util.UUID

/** 입장 값. 비밀번호는 기기 SharedPreferences에만 둡니다. */
data class IntercomSettings(
    var enabled: Boolean,
    var nickname: String,
    var phone: String,
    var password: String,
    var inviteSecret: String,
    var role: String,
    var channel: String,
    var display: String,
    var signalingUrl: String,
) {
    fun resolvedPhone(): String = IntercomStore.digitsPhone(phone)

    fun resolvedUrl(): String {
        val saved = signalingUrl.trim().trimEnd('/')
        if (saved.isNotEmpty()) return saved
        val baked = BuildConfig.INTERCOM_SIGNALING_URL.trim().trimEnd('/')
        if (baked.isNotEmpty()) return baked
        return if (BuildConfig.DEBUG) "http://127.0.0.1:3100" else ""
    }

    fun canJoin(): Boolean =
        enabled &&
            nickname.trim().isNotEmpty() &&
            resolvedPhone().isNotEmpty() &&
            password.trim().length >= 4 &&
            inviteSecret.trim().length >= 4 &&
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

    private const val PREF = "ndi_intercom"

    fun load(ctx: Context): IntercomSettings {
        val p = ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE)
        return IntercomSettings(
            enabled = p.getBoolean("enabled", false),
            nickname = p.getString("nickname", "") ?: "",
            phone = p.getString("phone", "") ?: "",
            password = p.getString("password", "") ?: "",
            inviteSecret = p.getString("secret", "") ?: "",
            role = p.getString("role", "mid") ?: "mid",
            channel = p.getString("channel", "VIDEO") ?: "VIDEO",
            display = p.getString("display", DISPLAY_ALSO_CAMERA) ?: DISPLAY_ALSO_CAMERA,
            signalingUrl = p.getString("url", "") ?: "",
        )
    }

    fun save(ctx: Context, s: IntercomSettings) {
        ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE).edit()
            .putBoolean("enabled", s.enabled)
            .putString("nickname", s.nickname)
            .putString("phone", s.phone)
            .putString("password", s.password)
            .putString("secret", s.inviteSecret)
            .putString("role", s.role)
            .putString("channel", s.channel)
            .putString("display", s.display)
            .putString("url", s.signalingUrl)
            .apply()
    }

    fun persistUrl(ctx: Context, url: String) {
        ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE).edit()
            .putString("url", url.trim().trimEnd('/'))
            .apply()
    }

    fun digitsPhone(raw: String): String {
        val digits = raw.filter { it.isDigit() }
        return if (digits.length in 10..11) digits else ""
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
