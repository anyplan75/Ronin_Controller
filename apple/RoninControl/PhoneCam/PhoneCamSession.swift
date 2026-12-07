import Combine
import Foundation

/// 컨트롤러 측 상태머신 + UI 모델. 기존 Studio/보드 소켓과 분리.
@MainActor
final class PhoneCamSession: ObservableObject {
    @Published private(set) var linkState: PhoneCamLinkState = .offline
    @Published var detail = "오프라인"
    @Published var battery: Int?
    @Published var tempC: Double?
    @Published var rttMs: Int?
    @Published var blackout = false
    @Published var gimbalName = ""
    @Published var bleStatus = ""
    @Published var ndiName = ""
    @Published var deviceName = ""
    @Published var ipDraft = ""
    @Published var logLine = ""
    @Published var hostMode = false
    @Published var hostClients = 0
    /// 127.0.0.1 루프백 Heartbeat 스모크 결과. NDI와 무관.
    @Published var smokeNote = ""
    @Published private(set) var smokeRunning = false

    let discovery = PhoneCamDiscovery()
    let ble = PhoneCamBleGimbal()
    let wake = PhoneCamWakeLock()
    let ndi: PhoneCamNdiBridge

    private let socket = PhoneCamControlSocket()
    private var host: PhoneCamHost?
    private let shortId: String
    private var smokeTask: Task<Void, Never>?

    init() {
        let id = String(UUID().uuidString.prefix(4)).uppercased()
        shortId = id
        ndi = PhoneCamNdiBridge(deviceId: id)
        socket.onState = { [weak self] st in
            Task { @MainActor in self?.linkState = st }
        }
        socket.onStatus = { [weak self] batt, temp, rtt, bo, detail in
            Task { @MainActor in
                if let batt { self?.battery = batt }
                if let temp { self?.tempC = temp }
                if let rtt { self?.rttMs = rtt }
                self?.blackout = bo
                if !detail.isEmpty { self?.detail = detail }
            }
        }
        socket.onHello = { [weak self] _, name, ndiName in
            Task { @MainActor in
                self?.deviceName = name
                self?.ndiName = ndiName
            }
        }
        socket.onLog = { [weak self] line in
            Task { @MainActor in self?.logLine = line }
        }
        if let last = PhoneCamControlSocket.lastHost {
            ipDraft = last
        }
    }

    func startDiscover() {
        linkState = .discovering
        discovery.start()
        detail = discovery.phase
    }

    func stopDiscover() {
        discovery.stop()
    }

    func connect(host: String, port: Int = PhoneCamProto.controlPort) {
        stopDiscover()
        linkState = .connecting
        detail = "\(host):\(port)"
        socket.connect(host: host, port: port)
    }

    func connectFound(_ item: PhoneCamDiscovery.Found) {
        connect(host: item.host, port: item.port)
    }

    func reconnectLast() {
        guard let host = PhoneCamControlSocket.lastHost else {
            detail = "저장된 IP 없음"
            return
        }
        connect(host: host, port: PhoneCamControlSocket.lastPort)
    }

    func disconnect() {
        socket.disconnect()
        linkState = .offline
        detail = "끊음"
    }

    /// 조이스틱 정규화. 손 떼면 0,0,0 deadman.
    func setStick(pan: Float, tilt: Float, roll: Float = 0) {
        socket.setControl(["pan": pan, "tilt": tilt, "roll": roll])
    }

    func deadman() {
        setStick(pan: 0, tilt: 0, roll: 0)
    }

    func recenter() {
        socket.sendRecenter()
    }

    func setMode(_ mode: Int) {
        socket.sendMode(mode)
    }

    func setBlackout(_ on: Bool) {
        socket.sendBlackout(on)
    }

    func setWake(_ on: Bool) {
        socket.sendWake(on)
    }

    // MARK: - 폰 호스트 모드

    func startHostMode(scanBle: Bool = true) {
        if host != nil {
            hostMode = true
            if scanBle { ble.startScan() }
            return
        }
        hostMode = true
        let name = "PhoneCam-\(shortId)"
        ndi.startPlaceholder()
        wake.setWake(true)
        let h = PhoneCamHost(deviceId: shortId, displayName: name)
        h.onLog = { [weak self] line in
            Task { @MainActor in self?.logLine = line }
        }
        h.onClientCount = { [weak self] n in
            Task { @MainActor in self?.hostClients = n }
        }
        h.attach(ble: ble, wake: wake, ndi: ndi)
        h.start()
        host = h
        if scanBle { ble.startScan() }
        detail = "호스트 \(name) · :\(PhoneCamProto.controlPort)"
    }

    func stopHostMode() {
        stopHeartbeatSmoke(keepHost: false)
        host?.stop()
        host = nil
        ble.disconnect()
        ble.stopScan()
        wake.setWake(false)
        wake.setBlackout(false)
        ndi.stop()
        hostMode = false
        hostClients = 0
        detail = "호스트 중지"
    }

    // MARK: - Heartbeat 로컬 스모크 (NDI 자리 유지 · soft/hard 무관)

    /// 같은 기기에서 호스트를 켠 뒤 127.0.0.1 로 붙어 helloOk·pong RTT를 확인합니다.
    func startHeartbeatSmoke() {
        smokeTask?.cancel()
        smokeRunning = true
        smokeNote = "스모크 시작 · 호스트 + 127.0.0.1"
        rttMs = nil
        ble.enableLoopback(kind: .om5)
        startHostMode(scanBle: false)
        smokeTask = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            self.connect(host: "127.0.0.1", port: PhoneCamProto.controlPort)
            let deadline = Date().addingTimeInterval(6)
            while Date() < deadline {
                if Task.isCancelled { return }
                if self.linkState == .online, let rtt = self.rttMs {
                    self.smokeNote = "스모크 OK · helloOk · Heartbeat RTT \(rtt)ms"
                    self.smokeRunning = false
                    self.logLine = self.smokeNote
                    return
                }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            self.smokeNote = "스모크 실패 · \(self.linkState.title) · \(self.detail)"
            self.smokeRunning = false
            self.logLine = self.smokeNote
        }
    }

    /// 조이스틱 Latest-Wins → Host → DUML stick/deadman 끝까지(루프백).
    func startStickPathSmoke() {
        smokeTask?.cancel()
        smokeRunning = true
        smokeNote = "Stick경로 스모크 · LVW→Host→DUML"
        ble.enableLoopback(kind: .om5)
        startHostMode(scanBle: false)
        host?.onCtrlApplied = { [weak self] pan, tilt, roll, seq in
            Task { @MainActor in
                self?.logLine = String(format: "ctrl 적용 seq=%d pan=%.2f tilt=%.2f roll=%.2f", seq, pan, tilt, roll)
            }
        }
        smokeTask = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            self.connect(host: "127.0.0.1", port: PhoneCamProto.controlPort)
            let onlineDeadline = Date().addingTimeInterval(6)
            while Date() < onlineDeadline {
                if Task.isCancelled { return }
                if self.linkState == .online { break }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            guard self.linkState == .online else {
                self.smokeNote = "Stick경로 실패 · 온라인 안 됨 · \(self.detail)"
                self.smokeRunning = false
                return
            }
            // speed: pan=+1 → ±27°/s 스케일 → pan axis 1424
            self.setStick(pan: 1, tilt: 0, roll: 0)
            let speedOk = await self.waitAxes(pan: 1424, tilt: 1024, roll: 1024, seconds: 3)
            guard speedOk else {
                self.smokeNote = "Stick경로 실패 · speed pan=\(self.ble.lastPanAxis) (기대 1424)"
                self.smokeRunning = false
                return
            }
            // deadman 0×3 → center 1024×3
            self.deadman()
            let deadOk = await self.waitAxes(pan: 1024, tilt: 1024, roll: 1024, seconds: 3)
            guard deadOk else {
                self.smokeNote = "Stick경로 실패 · deadman pan=\(self.ble.lastPanAxis) (기대 1024)"
                self.smokeRunning = false
                return
            }
            let hexShort = String(self.ble.lastDumlHex.prefix(24))
            self.smokeNote = "Stick경로 OK · speed→deadman · DUML \(hexShort)…"
            self.smokeRunning = false
            self.logLine = self.smokeNote
        }
    }

    private func waitAxes(pan: UInt16, tilt: UInt16, roll: UInt16, seconds: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if Task.isCancelled { return false }
            if ble.lastPanAxis == pan, ble.lastTiltAxis == tilt, ble.lastRollAxis == roll {
                return true
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return ble.lastPanAxis == pan && ble.lastTiltAxis == tilt && ble.lastRollAxis == roll
    }

    func stopHeartbeatSmoke(keepHost: Bool = true) {
        smokeTask?.cancel()
        smokeTask = nil
        smokeRunning = false
        disconnect()
        if smokeNote.contains("OK") == false {
            smokeNote = "스모크 중지"
        }
        if !keepHost {
            host?.onCtrlApplied = nil
            host?.stop()
            host = nil
            hostMode = false
            hostClients = 0
            ble.disableLoopback()
            wake.setWake(false)
            ndi.stop()
        }
    }
}
