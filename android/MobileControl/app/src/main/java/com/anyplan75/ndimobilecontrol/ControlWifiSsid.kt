package com.anyplan75.ndimobilecontrol

import android.annotation.SuppressLint
import android.content.Context
import android.net.wifi.WifiManager

/** 현재 연결 Wi‑Fi SSID(예: JMEDIA 5G). */
object ControlWifiSsid {
    @SuppressLint("MissingPermission")
    fun current(context: Context): String {
        return try {
            val wifi = context.applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
            @Suppress("DEPRECATION")
            val raw = wifi.connectionInfo?.ssid ?: return ""
            var s = raw.trim()
            if (s == "<unknown ssid>" || s == "0x" || s.equals("unknown ssid", ignoreCase = true)) {
                return ""
            }
            if (s.startsWith("\"") && s.endsWith("\"") && s.length >= 2) {
                s = s.substring(1, s.length - 1)
            }
            s.trim()
        } catch (_: Exception) {
            ""
        }
    }
}
