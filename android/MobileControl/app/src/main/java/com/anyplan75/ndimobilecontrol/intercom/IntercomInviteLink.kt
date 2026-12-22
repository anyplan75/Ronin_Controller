package com.anyplan75.ndimobilecontrol.intercom

import android.net.Uri

/** 스마트인터컴 QR·문자 초대와 같은 규칙. */
object IntercomInviteLink {
    fun parse(raw: String): Pair<String?, String?> {
        val text = raw.trim()
        if (text.isEmpty()) return null to null
        val uri = runCatching { Uri.parse(text) }.getOrNull()
        if (uri != null && (uri.scheme == "http" || uri.scheme == "https") && !uri.host.isNullOrBlank()) {
            val secret = (uri.getQueryParameter("k") ?: uri.getQueryParameter("invite"))?.trim()
            val port = if (uri.port > 0) ":${uri.port}" else ""
            val signaling = "${uri.scheme}://${uri.host}$port"
            if (!secret.isNullOrBlank() && secret.length >= 4) return secret to signaling
        }
        if (text.length >= 4 && text.matches(Regex("^[A-Za-z0-9]+$"))) return text to null
        return null to null
    }
}
