import Foundation

/// 앱 패드 → C3 저지연 rate/zoom/stop (UDP 8282 바이너리).
/// 페어·prepare·상태는 WS:82. SC Force는 이 경로로 스틱을 보냅니다.
enum RoninUdp {
    static let port: UInt16 = 8282

    /// RATE 10B: 'R''C' ver=1 cmd=1 pan_i16 pitch_i16 roll_i16 (°/s×10, LE)
    static func sendRate(host: String, panDps: Double, pitchDps: Double, rollDps: Double = 0) {
        var packet = Data([0x52, 0x43, 0x01, 0x01]) // RC v1 rate
        packet.append(contentsOf: i16le(panDps * 10))
        packet.append(contentsOf: i16le(pitchDps * 10))
        packet.append(contentsOf: i16le(rollDps * 10))
        send(host: host, packet: packet)
    }

    /// STOP 4B: 'R''C' ver=1 cmd=3
    static func sendStop(host: String) {
        send(host: host, packet: Data([0x52, 0x43, 0x01, 0x03]))
    }

    /// ZOOM 6B: 'R''C' ver=1 cmd=2 speed_i16 (SC는 FW에서 자리만)
    static func sendZoom(host: String, speed: Int) {
        var packet = Data([0x52, 0x43, 0x01, 0x02])
        packet.append(contentsOf: i16le(Double(speed)))
        send(host: host, packet: packet)
    }

    /// CFG 25B: 'R''C' ver=1 cmd=4 flags soft/hard×6 rate×3 hold — 즉시적용(ack 없음).
    static func sendConfig(host: String, cfg: RoninRuntimeConfig, persist: Bool) {
        var packet = Data([0x52, 0x43, 0x01, 0x04, persist ? 0x01 : 0x00])
        packet.append(contentsOf: i16le(cfg.softPan))
        packet.append(contentsOf: i16le(cfg.hardPan))
        packet.append(contentsOf: i16le(cfg.softTilt))
        packet.append(contentsOf: i16le(cfg.hardTilt))
        packet.append(contentsOf: i16le(cfg.softRoll))
        packet.append(contentsOf: i16le(cfg.hardRoll))
        packet.append(contentsOf: i16le(cfg.ratePan * 10))
        packet.append(contentsOf: i16le(cfg.ratePitch * 10))
        packet.append(contentsOf: i16le(cfg.rateRoll * 10))
        packet.append(contentsOf: u16le(cfg.holdGapMs))
        send(host: host, packet: packet)
    }

    private static func i16le(_ value: Double) -> [UInt8] {
        let clamped = max(-32768.0, min(32767.0, value.rounded()))
        var v = Int16(clamped)
        return withUnsafeBytes(of: &v) { Array($0) }
    }

    private static func u16le(_ value: Double) -> [UInt8] {
        let clamped = max(0.0, min(65535.0, value.rounded()))
        var v = UInt16(clamped)
        return withUnsafeBytes(of: &v) { Array($0) }
    }

    private static func send(host: String, packet: Data) {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return }
        defer { close(fd) }
        var dest = sockaddr_in()
        dest.sin_family = sa_family_t(AF_INET)
        dest.sin_port = port.bigEndian
        guard inet_pton(AF_INET, host, &dest.sin_addr) == 1 else { return }
        _ = packet.withUnsafeBytes { buffer in
            withUnsafePointer(to: &dest) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { pointer in
                    sendto(fd, buffer.baseAddress, buffer.count, 0, pointer, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
    }
}
