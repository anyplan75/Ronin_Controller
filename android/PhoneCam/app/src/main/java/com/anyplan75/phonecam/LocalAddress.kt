package com.anyplan75.phonecam

import java.net.NetworkInterface

/** Wi‑Fi/로컬 IPv4 목록. 클라우드·암호 없음. */
object LocalAddress {
    fun ipv4List(): List<String> {
        val out = linkedSetOf<String>()
        try {
            val en = NetworkInterface.getNetworkInterfaces() ?: return emptyList()
            while (en.hasMoreElements()) {
                val nif = en.nextElement()
                if (!nif.isUp || nif.isLoopback) continue
                val addrs = nif.inetAddresses
                while (addrs.hasMoreElements()) {
                    val a = addrs.nextElement()
                    val host = a.hostAddress ?: continue
                    if (a.isLoopbackAddress) continue
                    // IPv4 only
                    if (host.contains(':')) continue
                    out.add(host)
                }
            }
        } catch (_: Exception) {
        }
        return out.toList()
    }

    fun summaryLine(): String {
        val list = ipv4List()
        if (list.isEmpty()) return "IP 없음 · Wi‑Fi 연결 확인"
        return list.joinToString(" · ")
    }
}
