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
    /// 0=lock 1=follow 2=fpv. UI 선택 표시용.
    @Published var selectedMode = 1
    /// 피사체추적(가운데 기준). 검증된 DUML은 Follow(1)로 진입. ActiveTrack 전용 프레임은 자리만.
    @Published private(set) var subjectTracking = false
    @Published var lastCommandNote = ""
    /// 워치독·실패 재연결 횟수.
    @Published private(set) var reconnectCount = 0
    /// 지연/연결 경고 문구(빈 문자열=정상).
    @Published private(set) var linkWarn = ""
    /// 시트 열릴 때 마지막 IP 자동재접속 시도 여부.
    @Published var autoReconnectEnabled = true
    /// 127.0.0.1 루프백 Heartbeat 스모크 결과. NDI와 무관.
    @Published var smokeNote = ""
    @Published private(set) var smokeRunning = false

    /// 저장된 마지막 IP 표시 문자열.
    var lastHostLabel: String {
        guard let h = PhoneCamControlSocket.lastHost else { return "없음" }
        return "\(h):\(PhoneCamControlSocket.lastPort)"
    }

    let discovery = PhoneCamDiscovery()
    let ble = PhoneCamBleGimbal()
    let wake = PhoneCamWakeLock()
    let ndi: PhoneCamNdiBridge

    private let socket = PhoneCamControlSocket()
    private var host: PhoneCamHost?
    private let shortId: String
    private var smokeTask: Task<Void, Never>?
    private var bleForward: AnyCancellable?

    init() {
        let id = String(UUID().uuidString.prefix(4)).uppercased()
        shortId = id
        ndi = PhoneCamNdiBridge(deviceId: id)
        // Osmo BLE 연결·phase가 바뀌면 Session이 즉시 다시 알림(재진입/새로고침 없이).
        // writing 깜빡임은 미러하지 않음(패드 드래그 유지).
        bleForward = Publishers.CombineLatest3(ble.$phase, ble.$linkedName, ble.$handshakeDone)
            .receive(on: RunLoop.main)
            .sink { [weak self] phase, name, _ in
                guard phase != .writing else { return }
                self?.applyBleMirror(phase: phase, name: name)
                // Camera 호스트면 접속 중인 Control에 Osmo 상태 즉시 푸시.
                if self?.hostMode == true {
                    self?.host?.broadcastGimbalStatus()
                }
            }
        socket.onState = { [weak self] st in
            Task { @MainActor in
                self?.linkState = st
                self?.refreshLinkWarn()
            }
        }
        socket.onReconnectCount = { [weak self] n in
            Task { @MainActor in self?.reconnectCount = n }
        }
        socket.onStatus = { [weak self] batt, temp, rtt, bo, detail in
            Task { @MainActor in
                if let batt { self?.battery = batt }
                if let temp { self?.tempC = temp }
                if let rtt { self?.rttMs = rtt }
                self?.blackout = bo
                if !detail.isEmpty { self?.detail = detail }
                self?.refreshLinkWarn()
            }
        }
        socket.onHello = { [weak self] _, name, ndiName, gimbal, ble in
            Task { @MainActor in
                // 폰 경유 Osmo 상태(helloOk·status). 빈 필드는 덮지 않음.
                if !name.isEmpty { self?.deviceName = name }
                if !ndiName.isEmpty { self?.ndiName = ndiName }
                if !gimbal.isEmpty { self?.gimbalName = gimbal }
                if !ble.isEmpty { self?.bleStatus = ble }
                self?.objectWillChange.send()
            }
        }
        socket.onLog = { [weak self] line in
            Task { @MainActor in self?.logLine = line }
        }
        if let last = PhoneCamControlSocket.lastHost {
            let port = PhoneCamControlSocket.lastPort
            ipDraft = port == PhoneCamProto.controlPort ? last : "\(last):\(port)"
        }
    }

    /// 로컬 BLE(호스트·Control 직접) 미러. 폰 경유는 hello/status의 bleStatus·gimbalName.
    private func applyBleMirror(phase: PhoneCamBleGimbal.Phase, name: String) {
        objectWillChange.send()
        // Control이 TCP로 붙인 원격 상태를 로컬 idle이 덮어쓰지 않음.
        if !hostMode, linkState == .online, !bleStatus.isEmpty {
            return
        }
        switch phase {
        case .ready, .writing:
            let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !n.isEmpty { gimbalName = n }
            bleStatus = "online"
            lastCommandNote = n.isEmpty ? "연결됨 · Osmo" : "연결됨 · \(n)"
        case .scanning:
            bleStatus = "linking"
        case .connecting:
            bleStatus = "linking"
        case .failed:
            bleStatus = "fail"
            lastCommandNote = "실패 · 다시 스캔"
        case .idle:
            bleStatus = "idle"
        }
    }

    /// 폰 경유(TCP) Osmo 한 줄. Control 칸·패드가 씀.
    var wifiOsmoLine: String {
        switch linkState {
        case .online:
            let g = gimbalName.trimmingCharacters(in: .whitespacesAndNewlines)
            let b = bleStatus.lowercased()
            if b.contains("online") || b.contains("연결") || b == "ready" || b == "writing" {
                return "WiFi · 연결됨 · \(g.isEmpty ? "Osmo" : g)"
            }
            if b.contains("link") || b.contains("연결 중") || b.contains("스캔") {
                return "WiFi · Osmo 연결 중"
            }
            if b.contains("fail") || b.contains("실패") {
                return "WiFi · Osmo 실패"
            }
            if b.contains("idle") || b.contains("끊") || b.isEmpty {
                return "WiFi · 폰연결 · Osmo 없음"
            }
            return "WiFi · \(b)\(g.isEmpty ? "" : " · \(g)")"
        case .connecting, .reconnecting:
            return "WiFi · 연결 중"
        case .discovering:
            return "WiFi · 폰 찾는 중"
        case .offline:
            return "WiFi · 끊김"
        }
    }

    /// 폰캠 NDI 선택 시 TCP 자동 시도(마지막 IP → 발견 목록).
    func ensurePhoneCamTcpLink() {
        if linkState == .online || linkState == .connecting || linkState == .reconnecting {
            return
        }
        if PhoneCamControlSocket.lastHost != nil {
            tryAutoReconnectLast()
            return
        }
        startDiscover()
        let found = discovery.found
        if let first = found.first {
            connectFound(first)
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
        ipDraft = port == PhoneCamProto.controlPort ? host : "\(host):\(port)"
        socket.connect(host: host, port: port)
    }

    func connectFound(_ item: PhoneCamDiscovery.Found) {
        connect(host: item.host, port: item.port)
    }

    /// IP 직접 입력. `host` 또는 `host:port`.
    func connectFromDraft() {
        let parsed = Self.parseHostPort(ipDraft)
        guard let host = parsed.host, !host.isEmpty else {
            detail = "IP를 입력하세요"
            lastCommandNote = detail
            return
        }
        connect(host: host, port: parsed.port)
        lastCommandNote = "IP 접속 \(host):\(parsed.port)"
    }

    func reconnectLast() {
        guard let host = PhoneCamControlSocket.lastHost else {
            detail = "저장된 IP 없음"
            lastCommandNote = detail
            return
        }
        let port = PhoneCamControlSocket.lastPort
        ipDraft = port == PhoneCamProto.controlPort ? host : "\(host):\(port)"
        connect(host: host, port: port)
        lastCommandNote = "마지막IP \(host):\(port)"
    }

    /// 시트 등장 시 마지막 IP로 한 번 자동재접속(저장된 값 있을 때만).
    func tryAutoReconnectLast() {
        guard autoReconnectEnabled else { return }
        guard PhoneCamControlSocket.lastHost != nil else { return }
        guard linkState == .offline else { return }
        lastCommandNote = "자동재접속 · \(lastHostLabel)"
        reconnectLast()
    }

    /// 지연·재연결 경고. NDI·soft/hard 무관.
    func refreshLinkWarn() {
        if linkState == .reconnecting {
            linkWarn = "재연결 #\(reconnectCount) · 신호 확인"
            return
        }
        if linkState == .offline {
            linkWarn = reconnectCount > 0 ? "끊김 · 재연결 \(reconnectCount)회 시도함" : ""
            return
        }
        guard linkState == .online, let rtt = rttMs else {
            linkWarn = ""
            return
        }
        if rtt >= PhoneCamProto.rttBadMs {
            linkWarn = "지연 나쁨 \(rtt)ms"
        } else if rtt >= PhoneCamProto.rttWarnMs {
            linkWarn = "지연 주의 \(rtt)ms"
        } else {
            linkWarn = ""
        }
    }

    func disconnect() {
        socket.disconnect()
        linkState = .offline
        detail = "끊음"
    }

    /// 로컬 Osmo BLE가 붙었거나 Camera 호스트 모드면 이 기기에서 DUML 직접.
    private var drivesLocalBle: Bool {
        ble.isDriveReady || hostMode
    }

    /// 조이스틱 정규화. 손 떼면 0,0,0 deadman.
    /// TCP(카메라 폰 경유) + 로컬 BLE(Control에 짐벌이 붙을 때) 병행.
    func setStick(pan: Float, tilt: Float, roll: Float = 0) {
        socket.setControl(["pan": pan, "tilt": tilt, "roll": roll])
        if drivesLocalBle {
            ble.setStick(pan: pan, tilt: tilt, roll: roll)
        }
    }

    /// 폰 카메라 디지털 줌(1…). 짐벌 BLE 줌 명령 없음.
    func setZoom(_ factor: Float) {
        let z = max(1, factor)
        socket.setControl(["zoom": z])
        if hostMode || ble.loopbackEnabled {
            ndi.setZoom(CGFloat(z))
        }
        lastCommandNote = String(format: "줌 ×%.1f", z)
    }

    /// NDI 송출 가로↔세로. Camera 호스트가 keys.portrait 로 적용.
    func setSendPortrait(_ portrait: Bool) {
        socket.setControl(["portrait": portrait ? 1 : 0])
        if hostMode || ble.loopbackEnabled {
            ndi.setSendPortrait(portrait)
        }
        lastCommandNote = portrait ? "세로 송출 요청" : "가로 송출 요청"
    }

    /// 미리보기 스틸 → 앨범. BLE 셔터 아님.
    func captureStill() {
        socket.setControl(["still": 1])
        if hostMode || ble.loopbackEnabled {
            ndi.captureStillToPhotos()
        }
        lastCommandNote = "스틸 요청 · 폰 카메라"
    }

    func deadman() {
        setStick(pan: 0, tilt: 0, roll: 0)
    }

    func panicStop() {
        socket.sendPanic()
        if drivesLocalBle {
            ble.panicStop()
        }
        lastCommandNote = "패닉스톱 · 0×3 + recenter"
    }

    func recenter() {
        socket.sendRecenter()
        if drivesLocalBle {
            ble.recenter()
        }
        lastCommandNote = "제자리(recenter) 보냄"
    }

    func setMode(_ mode: Int) {
        let m = max(0, min(2, mode))
        subjectTracking = false
        selectedMode = m
        socket.sendMode(m)
        if drivesLocalBle {
            ble.setMode(UInt8(m))
        }
        let name = m == 0 ? "Lock" : (m == 1 ? "Follow" : "FPV")
        lastCommandNote = "모드 \(name)(\(m)) 보냄"
    }

    /// 피사체추적 토글. 가운데 프레임 기준 → Follow(1). ActiveTrack 전용 DUML 없음.
    func toggleSubjectTracking() {
        if subjectTracking {
            subjectTracking = false
            setMode(0)
            lastCommandNote = "피사체추적 끔 · Lock"
            return
        }
        subjectTracking = true
        selectedMode = 1
        socket.sendMode(1)
        socket.setControl(["track": 1, "trackCenter": 1])
        if drivesLocalBle {
            ble.setMode(1)
        }
        lastCommandNote = "피사체추적 ON · 가운데 기준 Follow"
    }

    static func parseHostPort(_ text: String) -> (host: String?, port: Int) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return (nil, PhoneCamProto.controlPort) }
        if let idx = trimmed.lastIndex(of: ":") {
            let host = String(trimmed[..<idx])
            let portText = String(trimmed[trimmed.index(after: idx)...])
            if let p = Int(portText), p > 0, p < 65536, !host.isEmpty {
                return (host, p)
            }
        }
        return (trimmed, PhoneCamProto.controlPort)
    }

    func setBlackout(_ on: Bool) {
        socket.sendBlackout(on)
        // 호스트(이 기기=폰)면 로컬 딤도 즉시. NDI 자리는 유지.
        if hostMode {
            wake.setBlackout(on)
            blackout = on
        }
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
        // 표시/제어 이름은 사용자가 저장한 NDI 이름을 우선.
        let name = ndi.sourceName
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

    /// recenter·mode 루프백 경로 스모크(NDI·soft/hard 무관).
    func startCommandPathSmoke() {
        smokeTask?.cancel()
        smokeRunning = true
        smokeNote = "명령 스모크 · recenter/mode"
        ble.enableLoopback(kind: .om5)
        startHostMode(scanBle: false)
        smokeTask = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            self.connect(host: "127.0.0.1")
            let onlineDeadline = Date().addingTimeInterval(6)
            while Date() < onlineDeadline {
                if Task.isCancelled { return }
                if self.linkState == .online { break }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            guard self.linkState == .online else {
                self.smokeNote = "명령 스모크 실패 · 온라인 안 됨"
                self.smokeRunning = false
                return
            }
            self.recenter()
            let recenterOk = await self.waitRecenter(seconds: 3)
            guard recenterOk else {
                self.smokeNote = "명령 스모크 실패 · recenter 미확인"
                self.smokeRunning = false
                return
            }
            self.setMode(2)
            let modeOk = await self.waitMode(2, seconds: 3)
            guard modeOk else {
                self.smokeNote = "명령 스모크 실패 · mode FPV 미확인"
                self.smokeRunning = false
                return
            }
            let parsed = Self.parseHostPort("192.168.10.50:9091")
            guard parsed.host == "192.168.10.50", parsed.port == 9091 else {
                self.smokeNote = "명령 스모크 실패 · IP 파서"
                self.smokeRunning = false
                return
            }
            self.smokeNote = "명령 스모크 OK · recenter · FPV · IP파서"
            self.smokeRunning = false
            self.logLine = self.smokeNote
        }
    }

    private func waitRecenter(seconds: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if Task.isCancelled { return false }
            if ble.lastWasRecenter { return true }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return ble.lastWasRecenter
    }

    private func waitMode(_ mode: UInt8, seconds: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if Task.isCancelled { return false }
            if ble.lastModeValue == mode { return true }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return ble.lastModeValue == mode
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
