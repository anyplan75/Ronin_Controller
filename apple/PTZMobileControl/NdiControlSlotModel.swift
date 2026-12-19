import Combine
import Foundation

/// PTZ 전용 칸: NDI 또는 ONVIF 미리보기 + Visca PTZ + 로컬 피사체 추적.
/// Osmo BLE·Camera TCP 칩/경로는 이 앱에 없음.
@MainActor
final class NdiControlSlotModel: ObservableObject {
    enum DriveKind: String, CaseIterable, Identifiable {
        case previewOnly = "미리보기만"
        case osmoBle = "Osmo BLE"
        case cameraTcp = "Camera TCP"
        case viscaPtz = "Visca PTZ"

        var id: String { rawValue }

        var shortTitle: String {
            switch self {
            case .previewOnly: return "미리보기"
            case .osmoBle: return "Osmo"
            case .cameraTcp: return "TCP"
            case .viscaPtz: return "PTZ"
            }
        }
    }

    let index: Int
    let session: PhoneCamSession

    /// 뮤뱅 프리셋: 첫 탭으로 강조만 된 칸(3초 안에 같은 칸 다시 탭 = 실행). 저장 안 함.
    @Published private(set) var armedComboId: String?
    /// 지금 재생 중인 뮤뱅 콤보.
    @Published private(set) var runningComboId: String?
    @Published var driveKind: DriveKind = .previewOnly
    @Published var ptzHostDraft: String = "192.168.10.203"
    @Published var ptzViscaPort: Int = 1259
    /// ONVIF 로그인(고급). 값은 열쇠고리에만 저장.
    @Published var ptzUserDraft: String = ""
    @Published var ptzPasswordDraft: String = ""
    @Published var driveNote: String = ""
    /// ONVIF 찾기 목록(카메라 시트).
    @Published var onvifHosts: [OnvifStream.Found] = []
    @Published var onvifSearching = false
    /// 0느림 1보통 2빠름 — 장소 스냅샷에 포함
    @Published var speedTier: Int = 1
    /// Control25 세로 줌 페이더 표시값.
    @Published var zoomFactor: Float = 1.0

    private let driveKey: String
    private var lastPtzSent = Date.distantPast
    private var lastPtzAbsZoomSent = Date.distantPast
    private var lastPtzAbsZoomNorm: Double = -1
    /// 장소 저장 콜백(루트에서 붙임).
    var onAppSettingsChanged: (() -> Void)?
    private var sessionBag = Set<AnyCancellable>()

    init(index: Int) {
        self.index = index
        self.session = PhoneCamSession(slotIndex: index)
        self.session.relayOnly = true
        self.session.ptzLocalTrackMode = true
        // PTZ 앱: BLE 검색·페어 안 함.
        self.session.ble.disconnect()
        self.driveKey = "[로닌컨트롤]_ptz_ctrl_drive_\(index)"
        self.driveKind = .viscaPtz
        if let host = UserDefaults.standard.string(forKey: driveKey + "_host"), !host.isEmpty {
            ptzHostDraft = host
        }
        let savedCred = OnvifStream.loadCredentials(host: ptzHostDraft)
        ptzUserDraft = savedCred.user
        // 비밀번호는 화면에 다시 안 채움(열쇠고리만).
        let port = UserDefaults.standard.integer(forKey: driveKey + "_port")
        if port > 0 { ptzViscaPort = port }
        if UserDefaults.standard.object(forKey: driveKey + "_speed") != nil {
            speedTier = max(0, min(2, UserDefaults.standard.integer(forKey: driveKey + "_speed")))
        } else {
            speedTier = 1
        }
        // NDI 인식 → Visca 팬·틸트(요/roll 무시). Osmo BLE stick 경로 없음.
        session.subjectTracker.stickOutput = { [weak self] pan, tilt, _ in
            guard let self else { return }
            self.sendTrackVisca(pan: pan, tilt: tilt)
        }
        session.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &sessionBag)
        startRecoveryWatch()
        saveDrive()
        driveNote = "PTZ · Visca"
    }

    /// 추적 stick → Visca 연속 이동. 손 떼기/정지는 0 축 또는 stop.
    private func sendTrackVisca(pan: Float, tilt: Float) {
        let host = ptzHostDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty else { return }
        if abs(pan) < 0.02, abs(tilt) < 0.02 {
            let port = UInt16(ptzViscaPort)
            Task { _ = await Visca.stop(host: host, port: port) }
            return
        }
        let now = Date()
        guard now.timeIntervalSince(lastPtzSent) >= 0.06 else { return }
        lastPtzSent = now
        let port = UInt16(ptzViscaPort)
        let tierScale: Float = speedTier == 0 ? 0.35 : (speedTier == 2 ? 1.0 : 0.65)
        Task {
            _ = await Visca.drive(
                host: host,
                port: port,
                pan: Double(pan * tierScale),
                tilt: Double(tilt * tierScale),
                zoom: 0
            )
        }
    }

    // MARK: 폰 재연결 자동 복구 — 카메라 다시 선택과 같은 동작

    private var recoveryTimer: Timer?
    private var ndiDownSince: Date?
    private var tcpDownSince: Date?
    private var lastLinkState: PhoneCamLinkState = .offline
    /// 이 연결에서 프레임(receiving)을 한 번이라도 봤는지 — 첫 프레임 전엔 타임아웃으로 비우지 않음.
    private var sawPreview = false
    /// TCP가 살아 있는 동안 NDI만 잠깐 끊겼을 때 같은 이름으로 재수신한 횟수(죽은 이름 고착 방지 상한).
    private var softNdiRecoveries = 0

    private func startRecoveryWatch() {
        recoveryTimer?.invalidate()
        recoveryTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.recoveryTick() }
        }
    }

    /// 예전에 쓰던 자동 재부착용. 지금은 잔존 연결 방지로 비움만 하고 다시 안 붙임.
    @Published private(set) var lostNdiName = ""

    /// 앱 시작·프레임 타임아웃·TCP 끊김: NDI·ONVIF·TCP 표시를 즉시 비움(자동 재부착 없음).
    func clearStaleConnection(reason: String) {
        let name = session.ndiName.trimmingCharacters(in: .whitespacesAndNewlines)
        let onvifHost = session.onvifPreview.activeHost
        cancelCombo()
        lostNdiName = ""
        session.ndi.stop()
        session.ndi.clearReceivedPreview(note: reason)
        session.onvifPreview.stop()
        session.ndiName = ""
        session.gimbalName = ""
        session.bleStatus = ""
        session.disconnect()
        session.ble.disconnect()
        syncDriveToConnectedCam()
        ndiDownSince = nil
        tcpDownSince = nil
        sawPreview = false
        softNdiRecoveries = 0
        lastLinkState = .offline
        let label = name.isEmpty ? (onvifHost.isEmpty ? "" : "PTZ") : name
        session.logLine = label.isEmpty
            ? "칸\(index + 1) \(reason)"
            : "칸\(index + 1) \(reason) · 비움(\(label))"
        bumpPlace()
    }

    /// 카메라 시트에서 PTZ(ONVIF) 고름 → 미리보기·Visca 호스트.
    func selectOnvifHost(_ host: String, endpoint: String = "") {
        let clean = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        // NDI와 동시 수신 안 함(미리보기 한 경로).
        session.ndi.stop()
        session.ndi.clearReceivedPreview(note: "ONVIF")
        session.ndiName = ""
        ptzHostDraft = clean
        driveKind = .viscaPtz
        saveDrive()
        session.onvifPreview.start(
            host: clean,
            endpoint: endpoint,
            user: ptzUserDraft,
            password: ptzPasswordDraft
        )
        driveNote = "PTZ · ONVIF"
        session.logLine = "칸\(index + 1) ONVIF 연결"
        enablePtzTrackOnConnect()
        bumpPlace()
    }

    func refreshOnvifHosts() {
        guard !onvifSearching else { return }
        onvifSearching = true
        Task {
            let found = await OnvifStream.discover(includeDefault: "192.168.10.203")
            onvifHosts = found
            onvifSearching = false
        }
    }

    func savePtzCredentials() {
        let host = ptzHostDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty else { return }
        OnvifStream.saveCredentials(host: host, user: ptzUserDraft, password: ptzPasswordDraft)
        if session.onvifPreview.isRunning || session.onvifPreview.activeHost == host {
            selectOnvifHost(host)
        }
    }

    func takeLostNdiName() -> String {
        defer { lostNdiName = "" }
        return lostNdiName
    }

    private func recoveryTick() {
        let name = session.ndiName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            ndiDownSince = nil
            tcpDownSince = nil
            return
        }
        let now = Date()
        let link = session.linkState
        // Camera TCP가 온라인→끊김이면 칸을 바로 비움(잔상·잔존 이름 금지).
        if isPhoneCamConnected, lastLinkState == .online, link != .online {
            lastLinkState = link
            clearStaleConnection(reason: "카메라 끊김")
            return
        }
        lastLinkState = link

        if session.ndi.receiving {
            sawPreview = true
            ndiDownSince = nil
            softNdiRecoveries = 0
        } else if sawPreview {
            // 프레임을 받은 뒤 끊김. TCP가 살아 있으면(짐벌 전환·캡처 인터럽트)
            // 같은 이름으로 NDI만 다시 붙임. 죽은 이름 고착은 2회로 제한.
            ndiDownSince = ndiDownSince ?? now
            let tcpAlive = isPhoneCamConnected && link == .online
            let grace: TimeInterval = tcpAlive ? 4 : 2
            if let t = ndiDownSince, now.timeIntervalSince(t) >= grace {
                if tcpAlive, softNdiRecoveries < 2, !name.isEmpty {
                    softNdiRecoveries += 1
                    ndiDownSince = nil
                    sawPreview = false
                    session.ndi.stop()
                    session.ndi.startReceiving(nameHint: name)
                    session.logLine = "칸\(index + 1) NDI 재수신(\(softNdiRecoveries)) · \(name)"
                    return
                }
                clearStaleConnection(reason: "신호 없음")
                return
            }
        } else {
            ndiDownSince = nil
        }
        tcpDownSince = (isPhoneCamConnected && link != .online) ? (tcpDownSince ?? now) : nil
        if let t = tcpDownSince, now.timeIntervalSince(t) >= 3 {
            clearStaleConnection(reason: "조종 끊김")
            return
        }
    }

    /// 장소용 앱 로컬 스냅샷(칸·연결·프리셋·속도·모드). 기기 memory 아님.
    func makeSnapshot() -> NdiSlotSnapshot {
        NdiSlotSnapshot(
            ndiName: session.ndiName,
            driveKind: driveKind.rawValue,
            ptzHost: ptzHostDraft,
            ptzViscaPort: ptzViscaPort,
            ipDraft: session.ipDraft,
            speedTier: speedTier,
            selectedMode: session.selectedMode,
            gimbalNameHint: session.gimbalName
        )
    }

    /// 장소에서 불러오기. NDI 수신만 다시 붙임. Visca memory/기기 프리셋 안 씀.
    func applySnapshot(_ snap: NdiSlotSnapshot) {
        driveKind = .viscaPtz
        ptzHostDraft = snap.ptzHost
        ptzViscaPort = snap.ptzViscaPort > 0 ? snap.ptzViscaPort : 1259
        speedTier = max(0, min(2, snap.speedTier))
        session.ipDraft = snap.ipDraft
        session.gimbalName = ""
        session.bleStatus = ""
        session.ndiName = snap.ndiName
        if snap.ndiName.isEmpty {
            session.ndi.stop()
        } else {
            session.ndi.startReceiving(nameHint: snap.ndiName)
        }
        syncDriveToConnectedCam()
        saveDrive()
        driveNote = "장소 세팅 적용 · PTZ"
    }

    /// NDI 이름에 폰캠 표식(RoninPhoneCam / PhoneCam / NDI Mobile Camera).
    static func isPhoneCamNdi(_ name: String) -> Bool {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if n.isEmpty { return false }
        if n.contains("roninphonecam") { return true }
        if n.contains("phonecam") { return true }
        if n.contains("ndimobilecamera") { return true }
        if n.contains("ndi mobile camera") { return true }
        return false
    }

    /// Visca / ONVIF / 단어 경계 ptz 만 확실 PTZ. 「그 외=PTZ」 금지.
    static func isCertainPtzNdi(_ name: String) -> Bool {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if n.isEmpty { return false }
        if n.contains("visca") || n.contains("onvif") { return true }
        guard let re = try? NSRegularExpression(pattern: #"(^|[^a-z0-9])ptz([^a-z0-9]|$)"#) else {
            return false
        }
        let range = NSRange(n.startIndex..<n.endIndex, in: n)
        return re.firstMatch(in: n, options: [], range: range) != nil
    }

    var isPhoneCamConnected: Bool {
        Self.isPhoneCamNdi(session.ndiName)
    }

    /// PTZ 앱: NDI가 있으면 Visca 고정. 폰캠/Osmo로 바꾸지 않음.
    func syncDriveToConnectedCam() {
        let name = session.ndiName.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty {
            driveNote = "카메라 없음 · PTZ IP로 조종 가능"
            bumpPlace()
            return
        }
        if driveKind != .viscaPtz {
            driveKind = .viscaPtz
            saveDrive()
        }
        driveNote = Self.isCertainPtzNdi(name) ? "PTZ · Visca · \(name)" : "NDI · Visca · \(name)"
        enablePtzTrackOnConnect()
        bumpPlace()
    }

    /// 연결되면 앱 Vision 추적 자동 ON(카메라 본체 추적 아님).
    private func enablePtzTrackOnConnect() {
        guard driveKind == .viscaPtz else { return }
        let host = ptzHostDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty else { return }
        if !session.subjectTracker.enabled {
            session.setSubjectTracking(true)
        }
        driveNote = session.lastCommandNote.isEmpty
            ? "PTZ 추적 ON · 연결"
            : session.lastCommandNote
    }

    private func bumpPlace() {
        onAppSettingsChanged?()
    }

    /// Control25 세로 줌 페이더(+/- 탭). PTZ는 절대 비율.
    func nudgeZoom(delta: Float) {
        switch driveKind {
        case .previewOnly:
            return
        case .osmoBle, .cameraTcp:
            zoomFactor = max(1.0, min(6.0, zoomFactor + delta))
            session.setZoom(zoomFactor)
        case .viscaPtz:
            applyZoomFader(factor: zoomFactor + (delta >= 0 ? 0.25 : -0.25))
        }
    }

    /// 세로 슬라이더. PTZ = Visca 절대 줌 비율(1x…6x → 0…1). 연속 Tele/Wide 아님.
    func applyZoomFader(factor: Float) {
        let next = max(1.0, min(6.0, factor))
        switch driveKind {
        case .previewOnly:
            return
        case .osmoBle, .cameraTcp:
            zoomFactor = next
            session.setZoom(zoomFactor)
        case .viscaPtz:
            zoomFactor = next
            sendPtzAbsoluteZoom(factor: next)
        }
    }

    /// 절대 줌은 손 떼도 그 비율에 고정. 연속 줌 stop 호출 안 함(끝에서 잠기던 원인).
    func endZoomFader() {
        // no-op for absolute Visca Direct Zoom
    }

    /// UI 1…6 → Visca Direct Zoom 0…1 (`81 01 04 47`).
    private func sendPtzAbsoluteZoom(factor: Float) {
        let host = ptzHostDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty else { return }
        let norm = Double((max(1, min(6, factor)) - 1) / 5)
        let now = Date()
        if abs(norm - lastPtzAbsZoomNorm) < 0.008,
           now.timeIntervalSince(lastPtzAbsZoomSent) < 0.25 {
            return
        }
        guard now.timeIntervalSince(lastPtzAbsZoomSent) >= 0.08
                || abs(norm - lastPtzAbsZoomNorm) >= 0.04 else { return }
        lastPtzAbsZoomSent = now
        lastPtzAbsZoomNorm = norm
        let port = UInt16(ptzViscaPort)
        Task {
            _ = await Visca.zoomAbsolute(host: host, port: port, zoom: norm)
        }
    }

    func saveDrive() {
        UserDefaults.standard.set(driveKind.rawValue, forKey: driveKey)
        UserDefaults.standard.set(ptzHostDraft, forKey: driveKey + "_host")
        UserDefaults.standard.set(ptzViscaPort, forKey: driveKey + "_port")
        UserDefaults.standard.set(speedTier, forKey: driveKey + "_speed")
    }

    func setDriveKind(_ kind: DriveKind) {
        // PTZ 앱: Visca 고정. 미리보기만/Osmo/TCP 토글 없음(카메라 선택만).
        _ = kind
        driveKind = .viscaPtz
        saveDrive()
        bumpPlace()
    }

    func setSpeedTier(_ tier: Int) {
        speedTier = max(0, min(2, tier))
        saveDrive()
        bumpPlace()
    }

    // MARK: - 뮤직뱅크 프리셋(지금 화각 → 콤보 → 같은 화각)

    private static let armWindow: TimeInterval = 3
    private static let comboZoomTick: TimeInterval = 0.04

    /// 같은 칸을 3초 안에 두 번 눌러야 실행. 첫 탭은 칸 강조만(안내 문구 없음).
    func tapCombo(_ id: String) {
        let now = Date()
        if armedComboId == id, now.timeIntervalSince(armedAt) <= Self.armWindow {
            armedComboId = nil
            runCombo(id)
            return
        }
        armedComboId = id
        armedAt = now
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.armWindow) { [weak self] in
            guard let self, self.armedComboId == id, self.armedAt == now else { return }
            self.armedComboId = nil
        }
    }

    private func runCombo(_ id: String) {
        guard let combo = MusicBankCombo.byId(id), driveKind != .previewOnly else { return }
        cancelCombo()
        // recenter 점프 금지 — 콤보 궤적(합 0)이 시작점으로 자연 마무리(준 2026-12-15).
        // 패드를 막 놓은 직후면 정지 프레임이 다 나갈 때까지 잠깐 기다림.
        let settle = 0.35
        comboZoomStart = zoomFactor
        runningComboId = id
        comboTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(settle * 1_000_000_000))
            var zFrom: Float = 1
            for step in combo.steps {
                guard let self, !Task.isCancelled else { return }
                let zooming = abs(step.z - zFrom) > 0.001
                let ptzZoom: Float = self.driveKind == .viscaPtz && zooming ? (step.z > zFrom ? 0.7 : -0.7) : 0
                self.sendAxes(pan: step.p, tilt: step.t, yaw: step.r, zoom: ptzZoom)
                let start = Date()
                if zooming, self.driveKind == .osmoBle || self.driveKind == .cameraTcp {
                    while !Task.isCancelled {
                        let f = Float(min(1, Date().timeIntervalSince(start) / max(0.001, step.d)))
                        self.sendComboZoom(zFrom + (step.z - zFrom) * f)
                        if f >= 1 { break }
                        try? await Task.sleep(nanoseconds: UInt64(Self.comboZoomTick * 1_000_000_000))
                    }
                }
                let left = step.d - Date().timeIntervalSince(start)
                if left > 0 { try? await Task.sleep(nanoseconds: UInt64(left * 1_000_000_000)) }
                zFrom = step.z
            }
            guard let self, !Task.isCancelled else { return }
            // 끝: 속도 0으로 자연 정지 → 줌만 시작 배율. recenter(홈 점프) 금지.
            self.sendDeadman()
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled else { return }
            self.sendDeadman()
            self.runningComboId = nil
            self.comboTask = nil
            self.sendComboZoom(1)
        }
    }

    /// 줌 배율 = 콤보 시작 배율 × mul.
    private func sendComboZoom(_ mul: Float) {
        guard driveKind == .osmoBle || driveKind == .cameraTcp else { return }
        zoomFactor = max(1, min(6, comboZoomStart * mul))
        session.setZoom(zoomFactor)
    }

    /// 재생 중이면 멈추고 줌만 시작 배율로 되돌림(이동은 손으로 이어서 하므로 홈 안 보냄).
    private func cancelCombo() {
        comboTask?.cancel()
        comboTask = nil
        guard runningComboId != nil else { return }
        runningComboId = nil
        sendComboZoom(1)
    }

    private var armedAt = Date.distantPast
    private var comboTask: Task<Void, Never>?
    private var comboZoomStart: Float = 1

    // MARK: - 공통 패드 → 백엔드 라우팅

    var driveStatusTitle: String {
        switch driveKind {
        case .previewOnly:
            return session.ndiName.isEmpty ? "미리보기만" : "NDI·조종없음"
        case .osmoBle:
            return osmoPairLine
        case .cameraTcp:
            return session.linkState == .online ? "Camera TCP" : "TCP 미연결"
        case .viscaPtz:
            let h = ptzHostDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            return h.isEmpty ? "PTZ · IP 미입력" : "PTZ · Visca"
        }
    }

    /// 폰캠 경유: TCP 온라인이고 Camera Osmo가 쓰기 가능.
    var isRelayDriveReady: Bool {
        isPhoneCamConnected && session.linkState == .online && session.remoteBleOnline
    }

    /// 속도 3단 표를 고를 기종. 직접 BLE면 연결 기종 · 폰캠 경유면 gimbalKind 우선·이름 감지.
    /// 「OM7 · 광고명」처럼 라벨에 기종이 있으면 remoteGimbalKind가 비어도 wide 표를 씀(준 TF88 속도 변화 0).
    var osmoKind: OsmoMobileKind {
        // Control은 relayOnly. 폰캠 칸은 driveKind가 osmoBle여도 스틱을 Camera TCP로 보냄.
        // 로컬 BLE는 끊겨 linkedKind가 unknown → 예전엔 BASE 표(느림 0.60)만 나감.
        // OM7 3단·OM4 표는 Camera가 알려 준 gimbalKind를 써야 함.
        if session.relayOnly {
            return Self.remoteOsmoKind(code: session.remoteGimbalKind, label: session.gimbalName)
        }
        if driveKind == .osmoBle {
            let linked = session.ble.linkedKind
            if linked != .unknown { return linked }
            return OsmoMobileKind.detect(name: session.ble.linkedName) ?? .unknown
        }
        return Self.remoteOsmoKind(code: session.remoteGimbalKind, label: session.gimbalName)
    }

    static func remoteOsmoKind(code: String, label: String) -> OsmoMobileKind {
        switch code.uppercased() {
        case "OM4": return .om4
        case "OM5": return .om5
        case "OM6": return .om6
        case "OM7": return .om7
        default: break
        }
        return OsmoMobileKind.detect(name: label)
            ?? OsmoMobileKind.detect(name: code)
            ?? .unknown
    }

    /// 점유(ready)면 기종명. TCP 온라인일 때만 — 끊긴 ble/gimbal 잔여 캐시 무시.
    var osmoPairLine: String {
        guard isPhoneCamConnected else {
            return driveKind == .previewOnly ? "미리보기" : "폰캠 필요"
        }
        switch session.linkState {
        case .online:
            if session.remoteBleOnline {
                let g = session.gimbalName.trimmingCharacters(in: .whitespacesAndNewlines)
                return g.isEmpty ? "Osmo" : g
            }
            let st = session.bleStatus.lowercased()
            if st == "linking" { return "Camera 검색 중" }
            return "미연결"
        case .connecting, .discovering, .reconnecting:
            return "TCP 연결 중…"
        case .offline:
            return "미연결"
        }
    }

    var driveStatusReady: Bool {
        switch driveKind {
        case .previewOnly: return false
        case .osmoBle, .cameraTcp:
            return isRelayDriveReady
        case .viscaPtz:
            return !ptzHostDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    func setStick(pan: Float, tilt: Float, roll: Float = 0) {
        setAxes(pan: pan, tilt: tilt, yaw: roll, zoom: 0)
    }

    /// 원형=팬/틸트. 모서리 요=Osmo roll. 모서리 줌=PTZ Visca zoom.
    func setAxes(pan: Float, tilt: Float, yaw: Float = 0, zoom: Float = 0) {
        guard driveKind != .previewOnly else { return }
        cancelCombo()
        // 패드가 움직이면 추적 양보(Osmo와 동일 UX).
        session.subjectTracker.noteManualStick(pan: pan, tilt: tilt, roll: yaw)
        sendAxes(pan: pan, tilt: tilt, yaw: yaw, zoom: zoom)
    }

    private func sendAxes(pan: Float, tilt: Float, yaw: Float, zoom: Float) {
        switch driveKind {
        case .previewOnly:
            return
        case .osmoBle, .cameraTcp:
            session.setStick(pan: pan, tilt: tilt, roll: yaw)
        case .viscaPtz:
            let host = ptzHostDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !host.isEmpty else { return }
            let now = Date()
            guard now.timeIntervalSince(lastPtzSent) >= 0.06 else { return }
            lastPtzSent = now
            let port = UInt16(ptzViscaPort)
            Task {
                _ = await Visca.drive(
                    host: host,
                    port: port,
                    pan: Double(pan),
                    tilt: Double(tilt),
                    zoom: Double(zoom)
                )
            }
        }
    }

    func deadman() {
        guard driveKind != .previewOnly else { return }
        cancelCombo()
        sendDeadman()
    }

    private func sendDeadman() {
        switch driveKind {
        case .previewOnly:
            return
        case .osmoBle, .cameraTcp:
            session.deadman()
        case .viscaPtz:
            let host = ptzHostDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !host.isEmpty else { return }
            let port = UInt16(ptzViscaPort)
            Task { _ = await Visca.stop(host: host, port: port) }
        }
    }

    func panicStop() {
        cancelCombo()
        switch driveKind {
        case .previewOnly:
            driveNote = "미리보기만 · 정지할 조종 없음"
        case .osmoBle, .cameraTcp:
            session.panicStop()
        case .viscaPtz:
            let host = ptzHostDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !host.isEmpty else { return }
            let port = UInt16(ptzViscaPort)
            Task {
                let ok = await Visca.stop(host: host, port: port)
                await MainActor.run {
                    driveNote = ok ? "PTZ 정지" : "PTZ 정지 실패"
                    session.lastCommandNote = driveNote
                }
            }
        }
    }

    /// Osmo 캘리브레이션은 Camera 경유(TCP)가 붙어 있을 때만.
    var canCalibrateOsmo: Bool {
        (driveKind == .osmoBle || driveKind == .cameraTcp) && isPhoneCamConnected && session.linkState == .online
    }

    func autoCalibrateOsmo() -> Bool {
        guard canCalibrateOsmo else { return false }
        session.autoCalibrate()
        return true
    }

    /// step: -1 왼쪽 · +1 오른쪽.
    func adjustOsmoRoll(step: Int) -> Bool {
        guard canCalibrateOsmo else { return false }
        session.adjustRoll(step: step)
        return true
    }

    func recenter() {
        cancelCombo()
        switch driveKind {
        case .previewOnly:
            driveNote = "미리보기만 · 홈 없음"
        case .osmoBle, .cameraTcp:
            session.recenter()
        case .viscaPtz:
            let host = ptzHostDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !host.isEmpty else { return }
            let port = UInt16(ptzViscaPort)
            Task {
                // 기기 Visca Home. 절대각 0·앱/기기 memory 프리셋 아님.
                let ok = await Visca.home(host: host, port: port)
                await MainActor.run {
                    driveNote = ok ? "PTZ 기기 홈" : "PTZ 홈 실패"
                    session.lastCommandNote = driveNote
                }
            }
        }
    }

    func setMode(_ mode: Int) {
        switch driveKind {
        case .osmoBle, .cameraTcp:
            session.setMode(mode)
        case .viscaPtz, .previewOnly:
            driveNote = "모드(Lock/Follow/FPV)는 Osmo·Camera TCP만"
        }
    }

    /// PTZ 피사체 추적: NDI 프레임 인식 → Visca 팬·틸트.
    func toggleSubjectTracking() {
        guard driveKind == .viscaPtz else {
            driveNote = "PTZ Visca일 때만 추적"
            bumpPlace()
            return
        }
        let host = ptzHostDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if host.isEmpty {
            driveNote = "PTZ IP를 먼저 입력"
            bumpPlace()
            return
        }
        session.toggleSubjectTracking()
        driveNote = session.lastCommandNote
        bumpPlace()
    }
}
