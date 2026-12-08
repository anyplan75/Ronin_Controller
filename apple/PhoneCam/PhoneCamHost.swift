import Foundation
import Network
#if canImport(UIKit)
import UIKit
#endif

/// 카메라 폰 TCP 서버(9091). 컨트롤러 ctrl/ping → BLE 짐벌 · status/pong.
/// NDI와 소켓 공유 없음.
final class PhoneCamHost {
    var onLog: ((String) -> Void)?
    var onClientCount: ((Int) -> Void)?
    /// Latest-Wins 적용 직후 (pan,tilt,roll,seq). 스모크·로그용.
    var onCtrlApplied: ((Float, Float, Float, Int) -> Void)?

    fileprivate let workQueue = DispatchQueue(label: PhoneCamProto.hostQueueLabel)
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: PhoneCamHostClient] = [:]
    private let deviceId: String
    private let displayName: String
    private weak var ble: PhoneCamBleGimbal?
    private weak var wake: PhoneCamWakeLock?
    private weak var ndi: PhoneCamNdiBridge?
    private let ctrlQueue = PhoneCamLatestQueue()
    private var applyTimer: DispatchSourceTimer?

    init(deviceId: String, displayName: String) {
        self.deviceId = deviceId
        self.displayName = displayName
    }

    @MainActor
    func attach(ble: PhoneCamBleGimbal, wake: PhoneCamWakeLock, ndi: PhoneCamNdiBridge) {
        self.ble = ble
        self.wake = wake
        self.ndi = ndi
    }

    func start() {
        workQueue.async {
            self.stopLocked()
            do {
                let listener = try NWListener(
                    using: .tcp,
                    on: NWEndpoint.Port(rawValue: UInt16(PhoneCamProto.controlPort))!
                )
                listener.service = NWListener.Service(
                    name: self.displayName,
                    type: PhoneCamProto.bonjourType,
                    txtRecord: NWTXTRecord([
                        "id": self.deviceId,
                        "name": self.displayName,
                        "v": "\(PhoneCamProto.version)"
                    ])
                )
                listener.stateUpdateHandler = { [weak self] state in
                    self?.workQueue.async {
                        switch state {
                        case .ready:
                            self?.onLog?("호스트 \(PhoneCamProto.controlPort) 준비 · mDNS")
                        case .failed(let err):
                            self?.onLog?("호스트 실패 \(err.localizedDescription)")
                        default:
                            break
                        }
                    }
                }
                listener.newConnectionHandler = { [weak self] conn in
                    self?.workQueue.async { self?.accept(conn) }
                }
                listener.start(queue: self.workQueue)
                self.listener = listener
                self.startApplyTimer()
            } catch {
                self.onLog?("호스트 시작 실패 \(error.localizedDescription)")
            }
        }
    }

    func stop() {
        workQueue.async { self.stopLocked() }
    }

    private func stopLocked() {
        applyTimer?.cancel()
        applyTimer = nil
        for c in connections.values { c.cancel() }
        connections.removeAll()
        listener?.cancel()
        listener = nil
        onClientCount?(0)
    }

    private func accept(_ conn: NWConnection) {
        let client = PhoneCamHostClient(conn: conn, host: self)
        connections[ObjectIdentifier(client)] = client
        onClientCount?(connections.count)
        client.start()
        onLog?("컨트롤러 접속")
    }

    fileprivate func drop(_ client: PhoneCamHostClient) {
        connections.removeValue(forKey: ObjectIdentifier(client))
        onClientCount?(connections.count)
    }

    private func startApplyTimer() {
        applyTimer?.cancel()
        let t = DispatchSource.makeTimerSource(queue: workQueue)
        t.schedule(deadline: .now() + 0.04, repeating: 0.04)
        t.setEventHandler { [weak self] in
            self?.applyLatest()
        }
        t.resume()
        applyTimer = t
    }

    private func applyLatest() {
        guard let snap = ctrlQueue.take() else { return }
        let pan = Self.floatVal(snap.keys["pan"])
        let tilt = Self.floatVal(snap.keys["tilt"])
        let roll = Self.floatVal(snap.keys["roll"])
        let zoom = snap.keys["zoom"] != nil ? Self.floatVal(snap.keys["zoom"]) : nil
        let seq = snap.seq
        Task { @MainActor in
            // Latest-Wins 스냅샷 → BLE/루프백 DUML stick·deadman(0×3).
            self.ble?.setStick(pan: pan, tilt: tilt, roll: roll)
            if let zoom {
                self.ndi?.setZoom(CGFloat(zoom))
            }
            self.onCtrlApplied?(pan, tilt, roll, seq)
        }
    }

    private static func floatVal(_ any: Any?) -> Float {
        if let f = any as? Float { return f }
        if let d = any as? Double { return Float(d) }
        if let n = any as? NSNumber { return n.floatValue }
        if let i = any as? Int { return Float(i) }
        return 0
    }

    fileprivate func handle(_ msg: PhoneCamMessage, from client: PhoneCamHostClient) {
        switch msg.op {
        case "hello":
            Task { @MainActor in
                client.send(self.makeHelloOk())
            }
        case "ping":
            let echo = msg.fields["ts"] as? Int ?? 0
            Task { @MainActor in
                // Heartbeat마다 짐벌/BLE 상태를 같이 밀어 Control 칸이 즉시 갱신.
                client.send(PhoneCamMessage.pong(echoTs: echo, batt: Self.batteryPercent(), tempC: nil))
                client.send(self.makeStatus())
            }
        case "ctrl":
            if let keys = msg.fields["keys"] as? [String: Any] {
                ctrlQueue.merge(keys)
                if let track = keys["track"] as? Int, track != 0 {
                    Task { @MainActor in
                        self.ble?.setMode(1)
                        self.onLog?("피사체추적 · Follow(가운데 기준)")
                    }
                }
                if keys["still"] != nil {
                    Task { @MainActor in
                        self.ndi?.captureStillToPhotos()
                        self.onLog?("스틸(폰 카메라 프레임) · BLE 촬영 아님")
                    }
                }
                if keys["portrait"] != nil {
                    let on: Bool = {
                        if let b = keys["portrait"] as? Bool { return b }
                        if let i = keys["portrait"] as? Int { return i != 0 }
                        if let n = keys["portrait"] as? NSNumber { return n.intValue != 0 }
                        return false
                    }()
                    Task { @MainActor in
                        self.ndi?.setSendPortrait(on)
                        self.onLog?(on ? "세로 송출" : "가로 송출")
                    }
                }
            }
        case "recenter":
            Task { @MainActor in self.ble?.recenter() }
        case "panic":
            Task { @MainActor in
                self.ble?.panicStop()
                self.onLog?("패닉스톱 적용 · 0×3 + recenter")
            }
        case "mode":
            let m = (msg.fields["mode"] as? Int) ?? 1
            Task { @MainActor in self.ble?.setMode(UInt8(clamping: m)) }
        case "blackout":
            let on = msg.fields["on"] as? Bool ?? false
            Task { @MainActor in self.wake?.setBlackout(on) }
        case "wake":
            let on = msg.fields["on"] as? Bool ?? true
            Task { @MainActor in self.wake?.setWake(on) }
        default:
            break
        }
    }

    /// Control에 Osmo 연결 변화를 바로 알림(hello 이후에도).
    func broadcastGimbalStatus() {
        workQueue.async {
            Task { @MainActor in
                let msg = self.makeStatus()
                self.workQueue.async {
                    for c in self.connections.values { c.send(msg) }
                }
            }
        }
    }

    @MainActor
    fileprivate func makeHelloOk() -> PhoneCamMessage {
        PhoneCamMessage.helloOk(
            deviceId: deviceId,
            name: displayName,
            ndiName: ndi?.sourceName ?? "RoninPhoneCam-\(deviceId)",
            gimbal: gimbalLabel(),
            ble: ble?.bleStatusText ?? "idle"
        )
    }

    @MainActor
    fileprivate func makeStatus() -> PhoneCamMessage {
        PhoneCamMessage.status(
            batt: Self.batteryPercent(),
            tempC: nil,
            awake: true,
            blackout: wake?.blackout ?? false,
            ndiName: ndi?.sourceName ?? "",
            gimbal: gimbalLabel(),
            ble: ble?.bleStatusText ?? "idle"
        )
    }

    @MainActor
    private func gimbalLabel() -> String {
        let n = ble?.linkedName.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !n.isEmpty { return n }
        return ble?.linkedKind.title ?? "?"
    }

    @MainActor
    private static func batteryPercent() -> Int? {
        #if canImport(UIKit) && !os(macOS)
        UIDevice.current.isBatteryMonitoringEnabled = true
        let v = UIDevice.current.batteryLevel
        if v < 0 { return nil }
        return Int((v * 100).rounded())
        #else
        return nil
        #endif
    }
}

private final class PhoneCamHostClient {
    private let conn: NWConnection
    private weak var host: PhoneCamHost?
    private var buffer = Data()

    init(conn: NWConnection, host: PhoneCamHost) {
        self.conn = conn
        self.host = host
    }

    func start() {
        let q = host?.workQueue ?? .main
        conn.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.receive()
            case .failed, .cancelled:
                self.host?.workQueue.async { self.host?.drop(self) }
            default:
                break
            }
        }
        conn.start(queue: q)
    }

    func cancel() {
        conn.cancel()
    }

    func send(_ msg: PhoneCamMessage) {
        guard let line = msg.encodeLine(), let data = line.data(using: .utf8) else { return }
        conn.send(content: data, completion: .contentProcessed { _ in })
    }

    private func receive() {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                self.buffer.append(data)
                self.drain()
            }
            if error != nil || isComplete {
                self.host?.workQueue.async { self.host?.drop(self) }
                self.conn.cancel()
                return
            }
            self.receive()
        }
    }

    private func drain() {
        while let range = buffer.range(of: Data([0x0A])) {
            let lineData = buffer.subdata(in: buffer.startIndex..<range.lowerBound)
            buffer.removeSubrange(buffer.startIndex...range.lowerBound)
            guard let text = String(data: lineData, encoding: .utf8),
                  let msg = PhoneCamMessage.decode(text)
            else { continue }
            host?.handle(msg, from: self)
        }
    }
}
