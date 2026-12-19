import Combine
import CoreGraphics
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
    /// Camera `gimbalKind` 코드(OM4/OM6/OM7). 속도 3단 표.
    @Published var remoteGimbalKind = ""
    @Published var bleStatus = ""
    @Published var ndiName = ""
    @Published var deviceName = ""
    @Published var ipDraft = ""
    @Published var logLine = ""
    @Published var hostMode = false
    @Published var hostClients = 0
    /// 0=lock 1=follow 2=fpv. UI 선택 표시용.
    @Published var selectedMode = 1
    /// 피사체추적 ON(UI 녹색). Vision→TrackingController→BLE.
    @Published private(set) var subjectTracking = false
    /// Control: Camera `subjectTrackState` 미러(박스·단계).
    @Published private(set) var remoteTrackPhase: SubjectTrackPhase = .idle
    @Published private(set) var remoteTrackTarget: SubjectTrackTarget?
    @Published var remoteTrackRegion: SubjectTrackRegion = .upperBody
    /// Camera 호스트용 추적 서비스(Control 칸 Session에도 두지만 relayOnly면 원격만).
    let subjectTracker = SubjectTrackingService()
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

    /// 저장된 마지막 IP 표시 문자열(이 칸 전용).
    var lastHostLabel: String {
        guard let h = socket.storedLastHost else { return "없음" }
        return "\(h):\(socket.storedLastPort)"
    }

    let discovery = PhoneCamDiscovery()
    let ble: PhoneCamBleGimbal
    let wake = PhoneCamWakeLock()
    let ndi: PhoneCamNdiBridge
    /// Control 칸 번호. TCP·Osmo 저장 키를 칸마다 분리.
    let slotIndex: Int
    /// Control: 직접 BLE 끔 · 폰 WiFi(TCP 9091) 경유만(원거리).
    var relayOnly: Bool = false
    /// PTZ Control 전용: NDI 수신 프레임을 로컬 Vision으로 추적 → stickOutput(Visca).
    /// Osmo Camera/Control에서는 false 유지(BLE·TCP 경로 그대로).
    var ptzLocalTrackMode: Bool = false
    /// PTZ ONVIF JPEG 미리보기·추적(NDI 없이도 영상). Osmo 빌드는 쓰지 않음.
    let onvifPreview = PtzOnvifPreview()

    private let socket: PhoneCamControlSocket
    private var host: PhoneCamHost?
    private let shortId: String
    private var smokeTask: Task<Void, Never>?
    private var bleForward: AnyCancellable?
    /// NDI @Published(송출방향 등) → Session UI 즉시 갱신. 중첩 Observable 미전파 방지.
    private var ndiForward: AnyCancellable?
    private var onvifForward: AnyCancellable?
    private var trackBag = Set<AnyCancellable>()
    /// hello로 받은 원격 Camera NDI 이름 — 칸 바인딩 검증용.
    @Published private(set) var remoteNdiName = ""
    /// Camera NDI 송출 추정(표시용 · 송출은 항상 ON).
    @Published var remoteNdiSending = true
    /// Camera 앨범 REC 추정(Control REC/STOP).
    @Published var remoteRecording = false
    private var bindTask: Task<Void, Never>?

    /// NDI·TCP 광고에 붙는 짧은 id. 실행마다 바꾸면 Control 미리보기·칸 바인딩이 끊김.
    private static let deviceShortIdKey = "phonecam.deviceShortId"

    init(slotIndex: Int = 0) {
        self.slotIndex = slotIndex
        let id: String = {
            if let saved = UserDefaults.standard.string(forKey: Self.deviceShortIdKey)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               saved.count >= 4 {
                return String(saved.prefix(4)).uppercased()
            }
            let fresh = String(UUID().uuidString.prefix(4)).uppercased()
            UserDefaults.standard.set(fresh, forKey: Self.deviceShortIdKey)
            return fresh
        }()
        shortId = id
        ndi = PhoneCamNdiBridge(deviceId: id)
        ble = PhoneCamBleGimbal(slotIndex: slotIndex)
        socket = PhoneCamControlSocket(slotIndex: slotIndex)
        // Osmo BLE 연결·phase가 바뀌면 Session이 즉시 다시 알림(재진입/새로고침 없이).
        bleForward = Publishers.CombineLatest3(ble.$phase, ble.$linkedName, ble.$handshakeDone)
            .receive(on: RunLoop.main)
            .sink { [weak self] phase, name, handshake in
                guard let self else { return }
                // Control(relayOnly): 로컬 BLE 미러가 TCP 원격 bleStatus(online)를
                // 「끊김」으로 덮어 Osmo 기종 표시가 사라지는 버그 방지.
                if !self.relayOnly {
                    self.applyBleMirror(phase: phase, name: name)
                }
                if self.hostMode {
                    self.host?.broadcastBleStatus()
                    // OM4/6/7 공통: BLE 준비·짐벌 장착 회전 뒤 캡처/NDI 재개(지연 재시도 포함).
                    if handshake, phase == .ready || phase == .writing {
                        self.ndi.ensureCaptureRunning()
                        for delay in [0.5, 1.5, 3.0] {
                            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                                self?.ndi.kickSendIfStalled()
                            }
                        }
                    }
                }
            }
        // 가로/세로 송출 토글 등 ndi @Published가 화면에 바로 안 보이던 원인.
        ndiForward = ndi.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
        subjectTracker.attach(ble: ble, ndi: ndi)
        // NDI 추적: ONVIF 미리보기가 돌면 NDI 프레임은 추적에 안 씀(이중 입력 방지).
        ndi.setTrackingFrameHandler { [weak self] pb, portrait in
            guard let self else { return }
            if self.ptzLocalTrackMode, self.onvifPreview.isRunning { return }
            self.subjectTracker.ingestFrame(pb, portrait: portrait, front: false, zoom: Float(self.ndi.zoomFactor))
        }
        onvifPreview.onFrame = { [weak self] pb, portrait in
            guard let self, self.ptzLocalTrackMode else { return }
            self.subjectTracker.ingestFrame(pb, portrait: portrait, front: false, zoom: 1)
        }
        onvifForward = onvifPreview.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
        // 유실·정지 후 enabled=false가 UI 토글에 반영 + Control에 박스 미러.
        subjectTracker.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                if self.subjectTracking != self.subjectTracker.enabled {
                    self.subjectTracking = self.subjectTracker.enabled
                }
                if self.ptzLocalTrackMode {
                    self.mirrorLocalTrackToRemoteOverlay()
                } else {
                    self.pushTrackStateToControl(force: false)
                }
                self.objectWillChange.send()
            }
            .store(in: &trackBag)
        socket.onState = { [weak self] st in
            Task { @MainActor in
                self?.linkState = st
                self?.refreshLinkWarn()
            }
        }
        socket.onSendPortrait = { [weak self] p in
            Task { @MainActor in
                if self?.remoteSendPortrait != p { self?.remoteSendPortrait = p }
            }
        }
        socket.onCalibration = { [weak self] c in
            Task { @MainActor in
                if self?.remoteCalibration != c { self?.remoteCalibration = c }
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
                guard let self else { return }
                // 칸 NDI가 있는데 hello NDI가 다른 폰이면 즉시 끊음(교차 페어 금지).
                let slotHint = self.ndiName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !slotHint.isEmpty, !ndiName.isEmpty,
                   !Self.namesLikelyMatch(ndiName, slotHint) {
                    self.disconnect()
                    self.logLine = "칸\(self.slotIndex + 1) TCP 거절 · hello=\(ndiName) ≠ \(slotHint)"
                    return
                }
                if !name.isEmpty { self.deviceName = name }
                if !ndiName.isEmpty {
                    self.remoteNdiName = ndiName
                    // 수신 중 NDI 이름은 유지. hello의 광고명만 기기표시로.
                    if self.ndiName.isEmpty { self.ndiName = ndiName }
                }
                // 빈 gimbal/ble도 반영(idle로 내리기 · online으로 올리기).
                self.gimbalName = gimbal
                self.bleStatus = ble
                self.remoteGimbalKind = self.socket.remoteGimbalKind
            }
        }
        socket.onLog = { [weak self] line in
            Task { @MainActor in self?.logLine = line }
        }
        socket.onSubjectTrackState = { [weak self] fields in
            Task { @MainActor in self?.applyRemoteTrackState(fields) }
        }
        if let last = socket.storedLastHost {
            let port = socket.storedLastPort
            ipDraft = port == PhoneCamProto.controlPort ? last : "\(last):\(port)"
        }
    }

    /// Camera `subjectTrackState` → Control 오버레이.
    private func applyRemoteTrackState(_ fields: [String: Any]) {
        let on = (fields["on"] as? Bool) ?? ((fields["on"] as? Int).map { $0 != 0 } ?? false)
        subjectTracking = on
        let phaseRaw = (fields["phase"] as? String) ?? "idle"
        remoteTrackPhase = SubjectTrackPhase(rawValue: phaseRaw) ?? (on ? .hunting : .idle)
        if let regionRaw = fields["region"] as? String,
           let region = SubjectTrackRegion(rawValue: regionRaw) {
            remoteTrackRegion = region
        }
        var locked = (fields["locked"] as? Bool) ?? ((fields["locked"] as? Int).map { $0 != 0 } ?? false)
        // phase=locked 인데 locked 플래그가 빠지면 주황으로 남는 문제 방지.
        if remoteTrackPhase == .locked { locked = true }
        if let l = Self.cgFloatVal(fields["l"]),
           let t = Self.cgFloatVal(fields["t"]),
           let r = Self.cgFloatVal(fields["r"]),
           let b = Self.cgFloatVal(fields["b"]),
           r > l, b > t {
            remoteTrackTarget = SubjectTrackTarget(
                rect: CGRect(x: l, y: t, width: r - l, height: b - t),
                locked: locked
            )
        } else if !on {
            remoteTrackTarget = nil
            remoteTrackPhase = .idle
        } else if locked, remoteTrackTarget != nil {
            remoteTrackTarget = SubjectTrackTarget(rect: remoteTrackTarget!.rect, locked: true)
        }
    }

    private static func cgFloatVal(_ any: Any?) -> CGFloat? {
        if let f = any as? CGFloat { return f }
        if let d = any as? Double { return CGFloat(d) }
        if let f = any as? Float { return CGFloat(f) }
        if let n = any as? NSNumber { return CGFloat(n.doubleValue) }
        if let i = any as? Int { return CGFloat(i) }
        return nil
    }

    /// Camera Host → Control 박스 push.
    private func pushTrackStateToControl(force: Bool) {
        guard hostMode, let host else { return }
        let out = subjectTracker.output
        let region = subjectTracker.settings.region.rawValue
        host.broadcastSubjectTrackState(
            on: subjectTracker.enabled,
            phase: out.phase.rawValue,
            locked: subjectTracker.isStickArmed || (out.target?.locked ?? false),
            rect: out.target?.rect,
            region: region,
            force: force
        )
    }

    /// Control 칸이 읽는 @Published 값으로 Osmo 상태를 바로 미러.
    private func applyBleMirror(phase: PhoneCamBleGimbal.Phase, name: String) {
        objectWillChange.send()
        switch phase {
        case .ready, .writing:
            let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !n.isEmpty { gimbalName = n }
            bleStatus = "연결됨"
            lastCommandNote = n.isEmpty ? "연결됨 · Osmo" : "연결됨 · \(n)"
        case .scanning:
            bleStatus = "스캔 중"
        case .connecting:
            bleStatus = "연결 중"
        case .failed:
            bleStatus = "실패"
            lastCommandNote = "실패 · 다시 스캔"
        case .idle:
            // 캡처/화면은 살아 있는데 BLE만 잠깐 idle이면 「끊김」이 과함(준 TF89).
            let previewAlive = ndi.sending || ndi.previewImage != nil || (ndi.captureSession?.isRunning == true)
            bleStatus = previewAlive ? "재연결…" : "끊김"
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
        guard let host = socket.storedLastHost else {
            detail = "저장된 IP 없음"
            lastCommandNote = detail
            return
        }
        let port = socket.storedLastPort
        ipDraft = port == PhoneCamProto.controlPort ? host : "\(host):\(port)"
        connect(host: host, port: port)
        lastCommandNote = "마지막IP \(host):\(port)"
    }

    /// 시트 등장 시 마지막 IP로 한 번 자동재접속(저장된 값 있을 때만).
    func tryAutoReconnectLast() {
        guard autoReconnectEnabled else { return }
        guard socket.storedLastHost != nil else { return }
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
        // 칸 Osmo 잔여 표시 제거(끊긴 뒤에도 기종·online이 남던 버그).
        gimbalName = ""
        remoteGimbalKind = ""
        bleStatus = ""
        remoteNdiName = ""
        deviceName = ""
    }

    /// 로컬 Osmo BLE가 붙었거나 Camera 호스트 모드면 이 기기에서 DUML 직접.
    /// Control(relayOnly)은 절대 로컬 BLE로 안 보냄 — 칸별 폰 경유만.
    private var drivesLocalBle: Bool {
        if relayOnly { return false }
        return ble.isDriveReady || hostMode
    }

    /// Camera hello/pong/status `ble` 필드가 쓰기 가능(앱 점유)인지.
    var remoteBleOnline: Bool {
        let s = bleStatus.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if s == "online" || s == "loopback" || s == "writing" || s == "ready" { return true }
        if s.contains("ready") { return true }
        // 「연결됨」만 인정. 「연결 중」「끊김」제외.
        if s.contains("연결"), !s.contains("중"), !s.contains("끊") { return true }
        return false
    }

    /// 이 칸 TCP가 hint(칸 NDI)와 맞는지.
    /// hello `remoteNdiName`만 — 칸 ndiName 자가매치·deviceName 추정 금지.
    private func tcpMatchesHint(_ hint: String) -> Bool {
        let h = hint.trimmingCharacters(in: .whitespacesAndNewlines)
        if h.isEmpty { return true }
        if !remoteNdiName.isEmpty, Self.namesLikelyMatch(remoteNdiName, h) { return true }
        return false
    }

    /// 폰캠 NDI 선택 시 TCP 9091 자동 바인딩(Osmo는 Camera BLE → 경유).
    /// 칸마다 소켓·lastHost 분리. 힌트 불일치 폰캠에 붙지 않음(전역 몰아보내기 방지).
    func bindPhoneCamControl(hintName: String? = nil, force: Bool = false) {
        let hint = (hintName ?? ndiName).trimmingCharacters(in: .whitespacesAndNewlines)
        if !force, linkState == .online, tcpMatchesHint(hint) {
            detail = "온라인 · 경유 유지 · 칸\(slotIndex + 1)"
            socket.sendBleEnsure()
            return
        }
        if linkState == .online, !tcpMatchesHint(hint) {
            disconnect()
            remoteNdiName = ""
        }
        bindTask?.cancel()
        // 1) 저장 호스트는 힌트 없을 때만 즉시 시도.
        // 힌트 있으면 Bonjour 일치 후에만(옛 IP가 다른 폰이면 칸 교차).
        if hint.isEmpty, let last = socket.storedLastHost, !last.isEmpty {
            let port = socket.storedLastPort
            ipDraft = port == PhoneCamProto.controlPort ? last : "\(last):\(port)"
            connect(host: last, port: port)
        }
        // 2) Bonjour — 힌트와 이름 맞는 폰캠만. 힌트 있으면 ‘첫 후보’ 폴백 없음.
        discovery.start()
        bindTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let deadline = Date().addingTimeInterval(10)
            while Date() < deadline {
                if Task.isCancelled { return }
                if self.linkState == .online {
                    // hello 전일 수 있음 — 잠깐 대기 후 불일치면 끊고 계속 탐색.
                    try? await Task.sleep(nanoseconds: 400_000_000)
                    if Task.isCancelled { return }
                    if self.tcpMatchesHint(hint) || hint.isEmpty {
                        self.socket.sendBleEnsure()
                        return
                    }
                    self.disconnect()
                    self.remoteNdiName = ""
                }
                let lan = self.discovery.found.filter {
                    !$0.host.hasPrefix("127.") && $0.host.lowercased() != "localhost"
                }
                if !hint.isEmpty,
                   let hit = lan.first(where: { Self.namesLikelyMatch($0.name, hint) }) {
                    self.ipDraft = hit.port == PhoneCamProto.controlPort ? hit.host : "\(hit.host):\(hit.port)"
                    self.connect(host: hit.host, port: hit.port)
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    continue
                }
                // 힌트 있을 때 1대 폴백 금지(와이드↔갤럭시 교차·Osmo 안 뜸).
                if hint.isEmpty, lan.count == 1, let only = lan.first {
                    self.ipDraft = only.port == PhoneCamProto.controlPort ? only.host : "\(only.host):\(only.port)"
                    self.connect(host: only.host, port: only.port)
                    return
                }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
            if self.linkState != .online {
                self.logLine = "칸\(self.slotIndex + 1) 폰캠 TCP 미발견 · 힌트=\(hint)"
            }
        }
    }

    /// NDI 광고명 · mDNS 표시명 일치(접두·괄호 무시 후 **완전 일치만**).
    static func namesLikelyMatch(_ a: String, _ b: String) -> Bool {
        let x = normalizeCamName(a)
        let y = normalizeCamName(b)
        if x.isEmpty || y.isEmpty { return false }
        // contains 부분일치 금지 — 같은 커스텀명·Osmo 교차 바인딩 원인.
        return x == y
    }

    private static func normalizeCamName(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // NDI `호스트 (RoninPhoneCam-…)` → 괄호 **안** 스트림명 우선.
        // 괄호 앞만 쓰면 머신명↔Camera sourceName 불일치로 TCP/Osmo가 거절됨.
        if let open = s.firstIndex(of: "("), let close = s.lastIndex(of: ")"), close > open {
            let inner = s[s.index(after: open)..<close]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !inner.isEmpty { s = String(inner) }
        }
        for p in [
            "roninphonecam-", "roninphonecam",
            "ndi mobile camera-", "ndi mobile camera",
            "phonecam-", "phonecam",
        ] {
            if s.hasPrefix(p) { s = String(s.dropFirst(p.count)) }
        }
        return s.trimmingCharacters(in: CharacterSet(charactersIn: "-_ ").union(.whitespacesAndNewlines))
    }

    /// 조이스틱. 이 칸 TCP가 칸 NDI와 맞을 때만 전송(다른 폰 교차 조작 금지).
    func setStick(pan: Float, tilt: Float, roll: Float = 0) {
        if !ndiName.isEmpty, linkState == .online, !tcpMatchesHint(ndiName) {
            lastCommandNote = "스틱 재바인딩+전송 · 칸\(slotIndex + 1)"
            bindPhoneCamControl(hintName: ndiName, force: true)
            // 줌과 동일: 재바인딩만 하고 return 하면 이번 입력이 버려짐.
            socket.setControl(["pan": pan, "tilt": tilt, "roll": roll])
            return
        }
        socket.setControl(["pan": pan, "tilt": tilt, "roll": roll])
        if drivesLocalBle {
            ble.setStick(pan: pan, tilt: tilt, roll: roll)
        }
    }

    /// 폰 카메라 디지털 줌(1…). Osmo BLE 줌 아님 — 이 칸 TCP Camera만.
    func setZoom(_ factor: Float) {
        let z = max(1, factor)
        if !ndiName.isEmpty, linkState == .online, !tcpMatchesHint(ndiName) {
            lastCommandNote = String(format: "줌 재바인딩+전송 ×%.1f · 칸%d", z, slotIndex + 1)
            bindPhoneCamControl(hintName: ndiName, force: true)
            // 예전: return만 해서 이번 줌이 버려짐 → 재바인딩 후에도 반드시 전송.
            socket.setControl(["zoom": z])
            return
        }
        socket.setControl(["zoom": z])
        if hostMode || ble.loopbackEnabled {
            ndi.setZoom(CGFloat(z))
        }
        lastCommandNote = String(format: "줌 ×%.1f · 칸%d", z, slotIndex + 1)
    }

    /// 미리보기 스틸 → 앨범. BLE 셔터 아님. 셔터음은 Control 설정 저장값.
    func captureStill() {
        let sound = PhoneCamProto.shutterSoundEnabled
        socket.setControl(["still": 1, "shutterSound": sound ? 1 : 0])
        if hostMode || ble.loopbackEnabled {
            ndi.captureStillToPhotos(playSound: sound)
        }
        lastCommandNote = sound ? "스틸 요청 · 폰 카메라" : "스틸 요청 · 무음"
    }

    /// Camera 앨범 REC ON/OFF(원격). 송출은 끄지 않음.
    func toggleRemoteRecord() {
        let next = !remoteRecording
        socket.setControl(["rec": next ? 1 : 0, "ndiSend": 1])
        if hostMode || ble.loopbackEnabled {
            if next { ndi.startLocalRecording() } else { ndi.stopLocalRecording() }
        }
        remoteRecording = next
        remoteNdiSending = true
        lastCommandNote = next ? "Camera REC(앨범) ON" : "Camera REC STOP · 송출 유지"
    }

    /// 하위 호환: 예전 REC=송출 토글 → 이제는 송출 유지 + REC.
    func toggleNdiSend() {
        toggleRemoteRecord()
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

    func autoCalibrate() {
        socket.sendCalibrate()
        if drivesLocalBle {
            ble.autoCalibrate()
        }
        lastCommandNote = "자동 캘리브레이션 보냄"
    }

    func adjustRoll(step: Int) {
        socket.sendRollAdjust(step: step)
        if drivesLocalBle {
            ble.adjustRoll(step: step)
        }
        lastCommandNote = step < 0 ? "수평 조정 ◀ 보냄" : "수평 조정 ▶ 보냄"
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

    /// PTZ: 로컬 Vision 출력을 Control 오버레이 칸에 맞춤(원격 TCP 미러와 같은 필드).
    private func mirrorLocalTrackToRemoteOverlay() {
        let out = subjectTracker.output
        subjectTracking = subjectTracker.enabled
        remoteTrackPhase = out.phase
        remoteTrackTarget = out.target
        remoteTrackRegion = subjectTracker.settings.region
    }

    /// 피사체추적 토글. OFF→ON(주황)→LOCKED(초록·stickArmed)→OFF. Follow(1) 금지.
    func toggleSubjectTracking() {
        if ptzLocalTrackMode {
            _ = subjectTracker.armOrDisable()
            subjectTracking = subjectTracker.enabled
            mirrorLocalTrackToRemoteOverlay()
            let hasFrame = onvifPreview.previewImage != nil || ndi.previewImage != nil
            if !subjectTracker.enabled {
                lastCommandNote = "PTZ 추적 끔 · Visca 정지"
            } else if subjectTracker.isStickArmed {
                lastCommandNote = "PTZ 추적 LOCKED · Visca"
            } else if !hasFrame {
                lastCommandNote = "PTZ 추적 ON · 미리보기 오면 인식"
            } else {
                lastCommandNote = "PTZ 추적 ON · 탭/잠금"
            }
            return
        }
        if drivesLocalBle || hostMode {
            let on = subjectTracker.armOrDisable()
            subjectTracking = subjectTracker.enabled
            socket.sendSubjectTrack(on)
            pushTrackStateToControl(force: true)
            if !subjectTracker.enabled {
                lastCommandNote = "피사체추적 끔 · 정지×3"
            } else if subjectTracker.isStickArmed {
                lastCommandNote = "피사체추적 LOCKED · stick"
            } else {
                lastCommandNote = "피사체추적 ON · 탭/잠금으로 stick"
            }
            return
        }
        // Control → Camera: ON일 때 한 번 더 누르면 화면 중앙 시드 탭(LOCKED).
        if subjectTracking {
            if remoteTrackPhase != .locked {
                subjectTrackTap(at: CGPoint(x: 0.5, y: 0.42))
                return
            }
            setSubjectTracking(false)
            return
        }
        setSubjectTracking(true)
    }

    func setSubjectTracking(_ on: Bool) {
        // Follow(1)로 바꾸지 않음 — OM6/OM7 홈이 위로 감(준 TF75).
        if ptzLocalTrackMode {
            subjectTracker.setEnabled(on)
            mirrorLocalTrackToRemoteOverlay()
            lastCommandNote = on ? "PTZ 추적 ON · 탭으로 잠금" : "PTZ 추적 끔 · Visca 정지"
            return
        }
        if drivesLocalBle || hostMode {
            subjectTracker.setEnabled(on)
            subjectTracking = subjectTracker.enabled
            socket.sendSubjectTrack(on)
            pushTrackStateToControl(force: true)
            lastCommandNote = on
                ? "피사체추적 ON · 탭으로 잠금"
                : "피사체추적 끔 · 정지×3"
        } else {
            // Control → Camera TCP (mode Follow 보내지 않음)
            subjectTracking = on
            socket.sendSubjectTrack(on)
            if on {
                // 첫 state 오기 전 주황 가이드(Camera와 동일 UX).
                remoteTrackPhase = .hunting
                let seed = SubjectTrackRegionBox.seed(
                    around: CGPoint(x: 0.5, y: 0.42),
                    region: remoteTrackRegion,
                    frameAspect: remotePreviewAspect
                )
                remoteTrackTarget = SubjectTrackTarget(rect: seed, locked: false)
            } else {
                remoteTrackPhase = .idle
                remoteTrackTarget = nil
            }
            lastCommandNote = on ? "피사체추적 ON · Camera에 요청" : "피사체추적 끔 · Camera에 요청"
        }
    }

    /// Control NDI 미리보기 탭 → Camera Vision 잠금(또는 PTZ 로컬 Vision).
    func subjectTrackTap(at normalized: CGPoint) {
        let nx = min(1, max(0, normalized.x))
        let ny = min(1, max(0, normalized.y))
        if ptzLocalTrackMode || drivesLocalBle || hostMode {
            // 추적 OFF면 먼저 ON 후 잠금(탭 한 번에 stickArmed).
            if !subjectTracker.enabled {
                subjectTracker.setEnabled(true)
            }
            subjectTracker.tap(at: CGPoint(x: nx, y: ny))
            subjectTracking = subjectTracker.enabled
            if ptzLocalTrackMode {
                mirrorLocalTrackToRemoteOverlay()
            } else {
                pushTrackStateToControl(force: true)
            }
            lastCommandNote = ptzLocalTrackMode ? "PTZ 추적 탭 · LOCKED" : "추적 탭 · LOCKED"
            return
        }
        guard subjectTracking else { return }
        socket.sendSubjectTrackTap(nx: Double(nx), ny: Double(ny))
        // 주황 박스가 있으면 그 자리를 시드로(빗나간 탭도 초록).
        let seedCenter: CGPoint
        if let t = remoteTrackTarget, !t.locked {
            seedCenter = CGPoint(x: t.rect.midX, y: t.rect.midY)
        } else {
            seedCenter = CGPoint(x: nx, y: ny)
        }
        let seed = SubjectTrackRegionBox.seed(around: seedCenter, region: remoteTrackRegion, frameAspect: remotePreviewAspect)
        remoteTrackPhase = .locked
        remoteTrackTarget = SubjectTrackTarget(rect: seed, locked: true)
        lastCommandNote = "추적 탭 · Camera에 보냄"
    }

    /// Control/Camera 구역(머리·상반신·몸전체).
    func setSubjectTrackRegion(_ region: SubjectTrackRegion) {
        remoteTrackRegion = region
        if ptzLocalTrackMode || drivesLocalBle || hostMode {
            subjectTracker.applyRegion(region)
            if ptzLocalTrackMode {
                mirrorLocalTrackToRemoteOverlay()
            } else {
                pushTrackStateToControl(force: true)
            }
            lastCommandNote = "추적구역 \(region.titleKo)"
            return
        }
        socket.sendSubjectTrackRegion(region.rawValue)
        if subjectTracking {
            let seed = SubjectTrackRegionBox.seed(around: CGPoint(x: 0.5, y: 0.42), region: region, frameAspect: remotePreviewAspect)
            remoteTrackTarget = SubjectTrackTarget(
                rect: seed,
                locked: remoteTrackPhase == .locked
            )
        }
        lastCommandNote = "추적구역 \(region.titleKo) · Camera"
    }

    /// Control이 받은 미리보기 비율. 없으면 가로 16:9.
    private var remotePreviewAspect: CGFloat {
        if let img = ndi.previewImage, img.height > 0 {
            return CGFloat(img.width) / CGFloat(img.height)
        }
        return 16.0 / 9.0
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

    /// Control: 원격 Camera 송출 방향(세로=true). 모르면 수신 프레임 비율로 추정.
    @Published var remoteSendPortrait: Bool?
    /// Camera가 pong으로 알려 준 Osmo 자동 캘리브레이션 진행.
    @Published var remoteCalibration: OsmoCalibration?

    func setRemoteSendPortrait(_ on: Bool) {
        socket.sendSendPortrait(on)
        remoteSendPortrait = on
        lastCommandNote = on ? "Camera 세로 송출 요청" : "Camera 가로 송출 요청"
    }

    func setBlackout(_ on: Bool) {
        socket.sendBlackout(on)
        if !hostMode { blackout = on }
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

    /// 커스텀 NDI 이름 적용 후 mDNS 광고명을 sourceName에 맞춤.
    func refreshHostAdvertisement() {
        host?.refreshAdvertisement()
    }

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
        h.trackingStickArmed = { [weak self] in
            self?.subjectTracker.isStickArmed == true
        }
        h.onSubjectTrack = { [weak self] on in
            Task { @MainActor in
                guard let self else { return }
                self.subjectTracker.applyRemote(on: on)
                self.subjectTracking = self.subjectTracker.enabled
                self.pushTrackStateToControl(force: true)
                self.lastCommandNote = on ? "Control → 피사체추적 ON" : "Control → 피사체추적 끔"
            }
        }
        h.onSubjectTrackTap = { [weak self] nx, ny in
            Task { @MainActor in
                guard let self else { return }
                if !self.subjectTracker.enabled {
                    self.subjectTracker.setEnabled(true)
                }
                self.subjectTracker.tap(at: CGPoint(x: nx, y: ny))
                self.subjectTracking = self.subjectTracker.enabled
                self.pushTrackStateToControl(force: true)
                self.lastCommandNote = "Control → 추적탭 LOCKED"
            }
        }
        h.onSubjectTrackRegion = { [weak self] raw in
            Task { @MainActor in
                guard let self else { return }
                let region = SubjectTrackRegion(rawValue: raw) ?? .upperBody
                self.remoteTrackRegion = region
                self.subjectTracker.applyRegion(region)
                self.pushTrackStateToControl(force: true)
            }
        }
        h.onManualStick = { [weak self] pan, tilt, roll in
            Task { @MainActor in
                self?.subjectTracker.noteManualStick(pan: pan, tilt: tilt, roll: roll)
                if self?.subjectTracker.enabled == false {
                    self?.subjectTracking = false
                }
                self?.pushTrackStateToControl(force: true)
            }
        }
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
