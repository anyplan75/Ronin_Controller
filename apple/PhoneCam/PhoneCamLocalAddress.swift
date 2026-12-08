import Darwin
import Foundation

/// Wi‑Fi/로컬 IPv4 목록. 클라우드·암호 없음.
enum PhoneCamLocalAddress {
    /// en0·en1 등 IPv4. 없으면 빈 배열.
    static func ipv4List() -> [String] {
        var addresses: [String] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let p = ptr {
            defer { ptr = p.pointee.ifa_next }
            let flags = Int32(p.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0
            let isLoop = (flags & IFF_LOOPBACK) != 0
            guard isUp, !isLoop else { continue }
            guard let addr = p.pointee.ifa_addr else { continue }
            guard addr.pointee.sa_family == sa_family_t(AF_INET) else { continue }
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
            if !ip.isEmpty, !addresses.contains(ip) {
                addresses.append(ip)
            }
        }
        return addresses
    }

    static func summaryLine() -> String {
        let list = ipv4List()
        if list.isEmpty {
            return "IP 없음 · Wi‑Fi 연결 확인"
        }
        return list.joined(separator: " · ")
    }

    /// IP 전환용. 목록이 비면 nil. index는 순환.
    static func pick(at index: inout Int) -> String? {
        let list = ipv4List()
        guard !list.isEmpty else { return nil }
        if index < 0 || index >= list.count { index = 0 }
        let chosen = list[index]
        index = (index + 1) % list.count
        return chosen
    }

    static func preferred() -> String {
        ipv4List().first ?? "IP 없음"
    }
}
