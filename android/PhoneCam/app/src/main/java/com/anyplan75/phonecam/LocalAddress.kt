package com.anyplan75.phonecam

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import java.net.Inet4Address
import java.net.NetworkInterface

/**
 * 폰이 붙인 활성 Wi‑Fi(또는 이더넷) IPv4 하나.
 * 169.254·cellular·VPN·루프백은 제외. NIC 전체 순환 금지.
 */
object LocalAddress {
    fun preferredIpv4(context: Context): String {
        fromActiveWifiOrEthernet(context)?.let { return it }
        fromWifiInterfaces()?.let { return it }
        return "IP 없음 · Wi‑Fi 연결 확인"
    }

    /** 호환: preferred 하나만. */
    fun ipv4List(context: Context): List<String> {
        val one = preferredIpv4(context)
        return if (one.startsWith("IP 없음")) emptyList() else listOf(one)
    }

    fun summaryLine(context: Context): String = preferredIpv4(context)

    private fun fromActiveWifiOrEthernet(context: Context): String? {
        val cm = context.getSystemService(ConnectivityManager::class.java) ?: return null
        val network = cm.activeNetwork ?: return null
        val caps = cm.getNetworkCapabilities(network) ?: return null
        if (caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) return null
        val wifi = caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)
        val eth = caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
        if (!wifi && !eth) return null
        val lp = cm.getLinkProperties(network) ?: return null
        for (link in lp.linkAddresses) {
            val addr = link.address
            if (addr is Inet4Address && isUsableLan(addr.hostAddress)) {
                return addr.hostAddress
            }
        }
        return null
    }

    /** 기본 라우트가 셀룰러여도 올라간 wlan/eth IPv4. */
    private fun fromWifiInterfaces(): String? {
        try {
            val en = NetworkInterface.getNetworkInterfaces() ?: return null
            while (en.hasMoreElements()) {
                val nif = en.nextElement()
                if (!nif.isUp || nif.isLoopback) continue
                val name = nif.name.lowercase()
                if (isExcludedIface(name)) continue
                val prefer = name.startsWith("wlan") || name.startsWith("eth") ||
                    name.contains("wifi")
                if (!prefer) continue
                ipv4On(nif)?.let { return it }
            }
            val en2 = NetworkInterface.getNetworkInterfaces() ?: return null
            while (en2.hasMoreElements()) {
                val nif = en2.nextElement()
                if (!nif.isUp || nif.isLoopback) continue
                if (isExcludedIface(nif.name.lowercase())) continue
                ipv4On(nif)?.let { return it }
            }
        } catch (_: Exception) {
        }
        return null
    }

    private fun ipv4On(nif: NetworkInterface): String? {
        val addrs = nif.inetAddresses
        while (addrs.hasMoreElements()) {
            val a = addrs.nextElement()
            if (a is Inet4Address && isUsableLan(a.hostAddress)) return a.hostAddress
        }
        return null
    }

    private fun isExcludedIface(name: String): Boolean {
        return name.startsWith("rmnet") || name.startsWith("ccmni") ||
            name.startsWith("tun") || name.startsWith("ppp") ||
            name.startsWith("lo") || name.startsWith("dummy")
    }

    private fun isUsableLan(host: String?): Boolean {
        if (host.isNullOrBlank()) return false
        if (host.contains(':')) return false
        if (host.startsWith("127.")) return false
        if (host.startsWith("169.254.")) return false
        return true
    }
}
