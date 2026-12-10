import Darwin
import Foundation

/// 폰이 붙인 활성 Wi‑Fi IPv4 하나. 169.254·cellular·VPN·루프백 제외. NIC 순환 금지.
enum PhoneCamLocalAddress {
    /// 표시·로그용. 없으면 안내 문구.
    static func preferred() -> String {
        if let ip = preferredIpv4() { return ip }
        return "IP 없음 · Wi‑Fi 연결 확인"
    }

    static func ipv4List() -> [String] {
        if let ip = preferredIpv4() { return [ip] }
        return []
    }

    static func summaryLine() -> String { preferred() }

    /// 하위 호환: 전환 인덱스 무시하고 preferred만.
    static func pick(at index: inout Int) -> String? {
        index = 0
        return preferredIpv4()
    }

    private static func preferredIpv4() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        var en0: String?
        var otherWifi: String?
        var fallback: String?

        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let p = ptr {
            defer { ptr = p.pointee.ifa_next }
            let flags = Int32(p.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0
            let isLoop = (flags & IFF_LOOPBACK) != 0
            guard isUp, !isLoop else { continue }
            guard let addr = p.pointee.ifa_addr else { continue }
            guard addr.pointee.sa_family == sa_family_t(AF_INET) else { continue }

            let ifName = String(cString: p.pointee.ifa_name)
            let lower = ifName.lowercased()
            // cellular · VPN · 개인핫스팟 브리지·AWDL 등 제외
            if lower.hasPrefix("pdp_ip") || lower.hasPrefix("utun") || lower.hasPrefix("ipsec") ||
                lower.hasPrefix("awdl") || lower.hasPrefix("llw") || lower.hasPrefix("XHC") ||
                lower.hasPrefix("ap") && lower != "en0" {
                continue
            }

            var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let saLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let result = getnameinfo(
                addr,
                saLen,
                &hostname,
                socklen_t(hostname.count),
                nil,
                0,
                NI_NUMERICHOST
            )
            guard result == 0 else { continue }
            let ip = String(cString: hostname)
            guard isUsableLan(ip) else { continue }

            if lower == "en0" {
                en0 = ip
            } else if lower.hasPrefix("en") {
                if otherWifi == nil { otherWifi = ip }
            } else if fallback == nil {
                fallback = ip
            }
        }
        return en0 ?? otherWifi ?? fallback
    }

    private static func isUsableLan(_ ip: String) -> Bool {
        if ip.isEmpty { return false }
        if ip.hasPrefix("127.") { return false }
        if ip.hasPrefix("169.254.") { return false }
        return true
    }
}
