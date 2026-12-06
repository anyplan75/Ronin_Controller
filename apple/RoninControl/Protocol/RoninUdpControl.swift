import Foundation
import Network

/// App→C3 UDP 바이너리(A1). rate/zoom/stop 만. 페어·OTA는 WS.
/// 패킷: 'R''C' ver=1 + cmd. °/s·줌은 int16 LE(×10 / raw).
final class RoninUdpControl: @unchecked Sendable {
    static let defaultPort: UInt16 = 8282

    private let queue = DispatchQueue(label: "ronin.udp")
    private var connection: NWConnection?
    private var host = ""
    private var port: UInt16 = RoninUdpControl.defaultPort
    private(set) var ready = false

    func attach(host: String, port: UInt16 = RoninUdpControl.defaultPort) {
        let h = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !h.isEmpty else { return }
        if h == self.host, port == self.port, connection != nil, ready { return }
        detach()
        self.host = h
        self.port = port
        let endpoint = NWEndpoint.hostPort(
            host: NWEndpoint.Host(h),
            port: NWEndpoint.Port(rawValue: port) ?? 8282
        )
        let conn = NWConnection(to: endpoint, using: .udp)
        connection = conn
        conn.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.ready = true
            case .failed, .cancelled:
                self.ready = false
            default:
                break
            }
        }
        conn.start(queue: queue)
    }

    func detach() {
        connection?.cancel()
        connection = nil
        ready = false
        host = ""
    }

    /// 첫 송신 전 짧게 대기(UDP 경로 기동).
    func waitReady(timeoutMs: Int = 200) async -> Bool {
        if ready { return true }
        let steps = max(1, timeoutMs / 10)
        for _ in 0..<steps {
            if ready { return true }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return ready
    }

    @discardableResult
    func sendRate(panDps: Double, pitchDps: Double, rollDps: Double = 0) -> Bool {
        var buf = [UInt8](repeating: 0, count: 10)
        buf[0] = 0x52 // R
        buf[1] = 0x43 // C
        buf[2] = 1
        buf[3] = 1 // rate
        writeI16(&buf, 4, Int16(clamping: Int((panDps * 10).rounded())))
        writeI16(&buf, 6, Int16(clamping: Int((pitchDps * 10).rounded())))
        writeI16(&buf, 8, Int16(clamping: Int((rollDps * 10).rounded())))
        return send(buf)
    }

    @discardableResult
    func sendZoom(speed: Int) -> Bool {
        var buf = [UInt8](repeating: 0, count: 6)
        buf[0] = 0x52
        buf[1] = 0x43
        buf[2] = 1
        buf[3] = 2
        writeI16(&buf, 4, Int16(clamping: speed))
        return send(buf)
    }

    @discardableResult
    func sendStop() -> Bool {
        let buf: [UInt8] = [0x52, 0x43, 1, 3]
        return send(buf)
    }

    private func writeI16(_ buf: inout [UInt8], _ offset: Int, _ value: Int16) {
        let u = UInt16(bitPattern: value)
        buf[offset] = UInt8(u & 0xFF)
        buf[offset + 1] = UInt8(u >> 8)
    }

    private func send(_ bytes: [UInt8]) -> Bool {
        // UDP 는 ready 콜백 전에도 송신이 된다. ready 를 강제하면
        // 첫 틱이 WS 폴백(절대각 원샷)으로 떨어져 「잠깐 움직이고 멈춤」이 난다.
        guard let conn = connection else { return false }
        let data = Data(bytes)
        conn.send(content: data, completion: .contentProcessed { _ in })
        return true
    }
}
