import Combine
import Foundation

/// 한 칸: NDI 미리보기(모든 소스) + 조종 백엔드(Osmo·Camera TCP·Visca PTZ).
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

    struct PosePreset: Identifiable, Codable, Equatable {
        var id: String
        var title: String
        var note: String
        /// 홈(제자리)부터 보낸 스틱 기록. 호출 = 홈 → 같은 기록 재생(짐벌이 각도를 알려 주지 않아 기록 재생 방식).
        var path: [PoseSeg]? = nil
        /// 폰 카메라 줌 배율(Osmo·Camera 경유만).
        var zoom: Float? = nil
        /// false면 홈을 누르지 않은 채 움직인 기록이라 위치가 어긋날 수 있음.
        var fromHome: Bool? = nil
    }

    /// 스틱 한 구간: 값(pan·tilt·roll·zoom, 속도단 반영된 값)을 d초 동안 보냄.
    struct PoseSeg: Codable, Equatable {
        var p: Float
        var t: Float
        var r: Float
        var z: Float
        var d: Double
    }

    @Published var presets: [PosePreset]
    @Published var selectedPresetId: String?
    /// 프리셋 저장·호출 결과를 프리셋 칸 위에 잠깐 보여 줌(상태줄에 안 나오는 driveNote 대신).
    @Published var presetToast = ""
    @Published var driveKind: DriveKind = .previewOnly
    @Published var ptzHostDraft: String = "192.168.10.203"
    @Published var ptzViscaPort: Int = 1259
    @Published var driveNote: String = ""
    /// 0느림 1보통 2빠름 — 장소 스냅샷에 포함
    @Published var speedTier: Int = 1
    /// Control25 세로 줌 페이더 표시값.
    @Published var zoomFactor: Float = 1.0

    /// 레거시 단독 키(장소 도입 전). 장소 저장이 우선.
    private let presetsKey: String
    private let driveKey: String
    private var lastPtzSent = Date.distantPast
    /// 장소 저장 콜백(루트에서 붙임).
    var onAppSettingsChanged: (() -> Void)?
    private var sessionBag = Set<AnyCancellable>()

    init(index: Int) {
        self.index = index
        self.session = PhoneCamSession(slotIndex: index)
        self.session.relayOnly = true
        // Control은 직접 BLE 안 씀 — 혹시 붙어 있으면 끊음.
        self.session.ble.disconnect()
        self.presetsKey = "[로닌컨트롤]_ndi_ctrl_presets_\(index)"
        self.driveKey = "[로닌컨트롤]_ndi_ctrl_drive_\(index)"
        if let data = UserDefaults.standard.data(forKey: presetsKey),
           let decoded = try? JSONDecoder().decode([PosePreset].self, from: data),
           !decoded.isEmpty {
            presets = decoded
        } else {
            presets = Self.makePresets(count: 9)
        }
        if let raw = UserDefaults.standard.string(forKey: driveKey),
           let kind = DriveKind(rawValue: raw) {
            driveKind = kind
        }
        if let host = UserDefaults.standard.string(forKey: driveKey + "_host"), !host.isEmpty {
            ptzHostDraft = host
        }
        let port = UserDefaults.standard.integer(forKey: driveKey + "_port")
        if port > 0 { ptzViscaPort = port }
        // 속도단: Android와 동일 로드. 스케일 판 바뀌면 보통으로 리셋(시작점 통일).
        let ver = UserDefaults.standard.integer(forKey: OsmoStickSpeed.scaleVersionKey)
        if ver != OsmoStickSpeed.scaleVersion {
            speedTier = OsmoStickSpeed.startTier
            UserDefaults.standard.set(OsmoStickSpeed.scaleVersion, forKey: OsmoStickSpeed.scaleVersionKey)
            UserDefaults.standard.set(speedTier, forKey: driveKey + "_speed")
        } else if UserDefaults.standard.object(forKey: driveKey + "_speed") != nil {
            speedTier = max(0, min(2, UserDefaults.standard.integer(forKey: driveKey + "_speed")))
        } else {
            speedTier = OsmoStickSpeed.startTier
        }
        // Session/Osmo BLE 변경 → 칸·패드·상태줄 즉시 갱신(재진입 없이).
        session.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &sessionBag)
        session.ble.$phase
            .receive(on: RunLoop.main)
            .sink { [weak self] phase in
                guard let self else { return }
                if phase == .ready || phase == .writing {
                    if self.driveKind != .osmoBle {
                        self.driveKind = .osmoBle
                        self.saveDrive()
                    }
                    self.driveNote = self.osmoPairLine
                } else if self.driveKind == .osmoBle {
                    self.driveNote = self.osmoPairLine
                }
            }
            .store(in: &sessionBag)
        startRecoveryWatch()
    }

    // MARK: 폰 재연결 자동 복구 — 카메라 다시 선택과 같은 동작

    private var recoveryTimer: Timer?
    private var ndiDownSince: Date?
    private var tcpDownSince: Date?
    private var osmoDownSince: Date?
    private var lastRecoveryAt = Date.distantPast
    private var lastLinkState: PhoneCamLinkState = .offline

    private func startRecoveryWatch() {
        recoveryTimer?.invalidate()
        recoveryTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.recoveryTick() }
        }
    }

    /// 수동 재선택(`applyNdi`)과 같은 순서: NDI 수신 새로 · 조종 경로 동기 · TCP 바인딩 · Osmo 확인.
    func reselectCamera(reason: String) {
        let name = session.ndiName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        lastRecoveryAt = Date()
        // 미리보기가 살아 있으면 수신을 다시 만들지 않음(깜빡임 방지).
        if !session.ndi.receiving { session.ndi.startReceiving(nameHint: name) }
        syncDriveToConnectedCam()
        if isPhoneCamConnected {
            session.bindPhoneCamControl(hintName: name, force: session.linkState != .online)
        }
        session.logLine = "칸\(index + 1) 자동 복구 · \(reason)"
    }

    /// 끊긴 카메라 이름. 칸은 비우고(「해제」와 같음) 같은 이름이 NDI 목록에 다시 뜨면 루트가 다시 붙임.
    @Published private(set) var lostNdiName = ""

    private func releaseLostCamera(name: String) {
        cancelReplay()
        lostNdiName = name
        session.ndi.stop()
        session.ndi.clearReceivedPreview(note: "카메라 끊김 · 칸 비움")
        session.ndiName = ""
        session.gimbalName = ""
        session.disconnect()
        syncDriveToConnectedCam()
        ndiDownSince = nil
        tcpDownSince = nil
        osmoDownSince = nil
        session.logLine = "칸\(index + 1) 카메라 끊김 · 비움(\(name))"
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
            osmoDownSince = nil
            return
        }
        let now = Date()
        let link = session.linkState
        // TCP가 다시 붙은 순간 = 폰 재연결 → 재선택과 같이 바로 복구.
        if isPhoneCamConnected, link == .online, lastLinkState != .online,
           now.timeIntervalSince(lastRecoveryAt) > 1.5 {
            lastLinkState = link
            reselectCamera(reason: "폰 재연결")
            return
        }
        if isPhoneCamConnected, lastLinkState == .online, link != .online {
            lastLinkState = link
            releaseLostCamera(name: name)
            return
        }
        lastLinkState = link

        ndiDownSince = session.ndi.receiving ? nil : (ndiDownSince ?? now)
        tcpDownSince = (isPhoneCamConnected && link != .online) ? (tcpDownSince ?? now) : nil
        let wantOsmo = isPhoneCamConnected && (driveKind == .osmoBle || driveKind == .cameraTcp)
        osmoDownSince = (wantOsmo && link == .online && !session.remoteBleOnline) ? (osmoDownSince ?? now) : nil

        guard now.timeIntervalSince(lastRecoveryAt) >= 5 else { return }
        if let t = ndiDownSince, now.timeIntervalSince(t) >= 4 {
            reselectCamera(reason: "미리보기 끊김")
        } else if let t = tcpDownSince, now.timeIntervalSince(t) >= 4 {
            reselectCamera(reason: "조종 끊김")
        } else if let t = osmoDownSince, now.timeIntervalSince(t) >= 3,
                  now.timeIntervalSince(lastRecoveryAt) >= 10 {
            reselectCamera(reason: "Osmo 확인")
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
            gimbalNameHint: session.gimbalName,
            presets: presets,
            selectedPresetId: selectedPresetId
        )
    }

    /// 장소에서 불러오기. NDI 수신만 다시 붙임. Visca memory/Osmo 기기 프리셋 안 씀.
    func applySnapshot(_ snap: NdiSlotSnapshot) {
        presets = snap.presets.isEmpty ? Self.makePresets(count: 9) : snap.presets
        ensurePresetCount(9)
        selectedPresetId = snap.selectedPresetId
        driveKind = DriveKind(rawValue: snap.driveKind) ?? .previewOnly
        ptzHostDraft = snap.ptzHost
        ptzViscaPort = snap.ptzViscaPort > 0 ? snap.ptzViscaPort : 1259
        // 장소 스냅 속도단(스케일 마이그레이션은 NdiPlaceStore에서 보통으로 맞춤).
        speedTier = max(0, min(2, snap.speedTier))
        session.ipDraft = snap.ipDraft
        session.selectedMode = max(0, min(2, snap.selectedMode))
        // 장소 기종 힌트는 표시용으로 넣지 않음 — 잔여 Osmo 페어로 보임 방지.
        session.gimbalName = ""
        session.bleStatus = ""
        session.ndiName = snap.ndiName
        if snap.ndiName.isEmpty {
            session.ndi.stop()
        } else {
            session.ndi.startReceiving(nameHint: snap.ndiName)
        }
        // 저장 driveKind보다 연결된 카메라 종류가 우선(폰↔PTZ 엇갈림 방지).
        syncDriveToConnectedCam()
        // 폰캠이면 장소의 BLE/TCP 선택을 다시 살림.
        if isPhoneCamConnected,
           let saved = DriveKind(rawValue: snap.driveKind),
           saved == .osmoBle || saved == .cameraTcp {
            driveKind = saved
        }
        // cameraTcp도 힌트 바인딩만(옛 IP 즉시 접속 금지 — 다른 폰 교차).
        if driveKind == .cameraTcp || driveKind == .osmoBle, isPhoneCamConnected {
            session.bindPhoneCamControl(hintName: snap.ndiName, force: true)
        }
        saveDrive()
        savePresets()
        driveNote = "장소 세팅 적용 · \(driveKind.shortTitle)"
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

    /// 연결된 NDI 종류로 조종 경로 맞춤. 폰→Osmo(경유 TCP) · 확실 PTZ만 Visca · 그 외→미리보기.
    func syncDriveToConnectedCam() {
        let name = session.ndiName.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty {
            if driveKind != .previewOnly {
                driveKind = .previewOnly
                saveDrive()
                driveNote = "카메라 없음"
                bumpPlace()
            }
            return
        }
        if Self.isPhoneCamNdi(name) {
            if driveKind != .osmoBle && driveKind != .cameraTcp {
                driveKind = .osmoBle
                saveDrive()
            }
            // Camera에 붙은 Osmo를 Control이 쓰려면 TCP 9091 바인딩 필수.
            session.bindPhoneCamControl(hintName: name)
            driveNote = osmoPairLine
            bumpPlace()
            return
        }
        if Self.isCertainPtzNdi(name) {
            if driveKind != .viscaPtz {
                driveKind = .viscaPtz
                saveDrive()
                driveNote = "PTZ · Visca"
                bumpPlace()
            }
            return
        }
        if driveKind != .previewOnly {
            driveKind = .previewOnly
            saveDrive()
            driveNote = "미리보기만"
            bumpPlace()
        }
    }

    private func bumpPlace() {
        onAppSettingsChanged?()
    }

    private static func makePresets(count: Int) -> [PosePreset] {
        (1...count).map { PosePreset(id: "p\($0)", title: "P\($0)", note: "빈 자리") }
    }

    func ensurePresetCount(_ count: Int) {
        if presets.count < count {
            let start = presets.count + 1
            for i in start...count {
                presets.append(PosePreset(id: "p\(i)", title: "P\(i)", note: "빈 자리"))
            }
        } else if presets.count > count {
            while presets.count > count {
                guard let last = presets.last, !isPresetSaved(last.id) else { break }
                presets.removeLast()
            }
            if presets.count > count {
                presets = Array(presets.prefix(count))
            }
        } else {
            return
        }
        savePresets()
        bumpPlace()
    }

    /// Control25 세로 줌 페이더.
    func nudgeZoom(delta: Float) {
        switch driveKind {
        case .previewOnly:
            return
        case .osmoBle, .cameraTcp:
            zoomFactor = max(1.0, min(6.0, zoomFactor + delta))
            session.setZoom(zoomFactor)
        case .viscaPtz:
            let z: Float = delta >= 0 ? speedZoom() : -speedZoom()
            setAxes(pan: 0, tilt: 0, yaw: 0, zoom: z)
        }
    }

    private func speedZoom() -> Float {
        switch speedTier {
        case 0: return 0.25
        case 2: return 0.9
        default: return 0.5
        }
    }

    func renamePreset(_ id: String, title: String) {
        guard let i = presets.firstIndex(where: { $0.id == id }) else { return }
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        presets[i].title = t.isEmpty ? "P\(i + 1)" : String(t.prefix(16))
        savePresets()
        bumpPlace()
    }

    func savePresets() {
        if let data = try? JSONEncoder().encode(presets) {
            UserDefaults.standard.set(data, forKey: presetsKey)
        }
    }

    func saveDrive() {
        UserDefaults.standard.set(driveKind.rawValue, forKey: driveKey)
        UserDefaults.standard.set(ptzHostDraft, forKey: driveKey + "_host")
        UserDefaults.standard.set(ptzViscaPort, forKey: driveKey + "_port")
        UserDefaults.standard.set(speedTier, forKey: driveKey + "_speed")
    }

    func setDriveKind(_ kind: DriveKind) {
        driveKind = kind
        saveDrive()
        driveNote = "조종 \(kind.shortTitle)"
        bumpPlace()
    }

    func setSpeedTier(_ tier: Int) {
        speedTier = max(0, min(2, tier))
        saveDrive()
        bumpPlace()
    }

    /// 앱에만 저장된 칸인지(기기 본체 프리셋과 무관).
    func isPresetSaved(_ id: String) -> Bool {
        guard let p = presets.first(where: { $0.id == id }) else { return false }
        let n = p.note.trimmingCharacters(in: .whitespacesAndNewlines)
        return !n.isEmpty && n != "빈 자리"
    }

    /// Control 앱 UserDefaults에만 저장. PTZ/Osmo/로닌 기기 프리셋(Visca memory 등)은 절대 안 씀.
    func capturePreset(_ id: String, titleOverride: String? = nil) {
        guard let i = presets.firstIndex(where: { $0.id == id }) else { return }
        if let titleOverride {
            let t = titleOverride.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { presets[i].title = String(t.prefix(16)) }
        }
        let host: String = {
            switch driveKind {
            case .viscaPtz: return ptzHostDraft
            case .cameraTcp: return session.deviceName.isEmpty ? session.detail : session.deviceName
            case .osmoBle: return session.ble.linkedName.isEmpty ? "Osmo" : session.ble.linkedName
            case .previewOnly:
                return session.ndiName.isEmpty
                    ? "미리보기"
                    : PhoneCamNdiBridge.displayLabel(fromNdiName: session.ndiName, limit: 16)
            }
        }()
        let cam = session.ndiName.isEmpty
            ? "NDI—"
            : PhoneCamNdiBridge.displayLabel(fromNdiName: session.ndiName, limit: 16)
        presets[i].note = "앱저장 \(host) · \(cam)"
        snapPoseLog()
        presets[i].path = poseLog
        presets[i].zoom = (driveKind == .osmoBle || driveKind == .cameraTcp) ? zoomFactor : nil
        presets[i].fromHome = poseFromHome
        selectedPresetId = id
        savePresets()
        if poseLog.isEmpty {
            driveNote = "앱 프리셋 \(presets[i].title) 저장 · 이동 기록 없음(호출=홈만) · 홈 → 패드로 움직인 뒤 저장"
        } else if poseFromHome {
            driveNote = "앱 프리셋 \(presets[i].title) 저장 · 홈에서 \(Self.pathSummary(poseLog))"
        } else {
            driveNote = "앱 프리셋 \(presets[i].title) 저장 · 홈 기준 아님(가운데 홈 누른 뒤 움직이고 저장하면 정확)"
        }
        session.lastCommandNote = driveNote
        presetToast = driveNote
        bumpPlace()
    }

    /// 앱 칸만 비움. 기기 본체 프리셋은 안 건드림.
    func clearPreset(_ id: String) {
        guard let i = presets.firstIndex(where: { $0.id == id }) else { return }
        presets[i].note = "빈 자리"
        presets[i].title = "P\(i + 1)"
        presets[i].path = nil
        presets[i].zoom = nil
        presets[i].fromHome = nil
        if selectedPresetId == id { selectedPresetId = nil }
        savePresets()
        driveNote = "앱 프리셋 칸 삭제(기기 미터치)"
        session.lastCommandNote = driveNote
        bumpPlace()
    }

    /// 홈 → 저장된 스틱 기록 재생. 기기 memory recall 금지. 재생 중 패드를 만지면 재생 멈춤.
    func recallPreset(_ id: String) {
        guard let p = presets.first(where: { $0.id == id }) else { return }
        selectedPresetId = id
        cancelReplay()
        // 홈 직후 그대로면 recenter를 또 보내지 않음(연속 recenter가 짐벌 버튼 연타처럼 처리될 여지 제거).
        let sinceHome = Date().timeIntervalSince(lastRecenterAt)
        let atHome = poseFromHome && poseLog.isEmpty && poseCam == session.ndiName
            && (liveSeg.map { max(abs($0.p), abs($0.t), abs($0.r), abs($0.z)) <= 0.01 } ?? true)
        if !atHome { recenter() }
        if let z = p.zoom, driveKind == .osmoBle || driveKind == .cameraTcp {
            zoomFactor = max(1, min(6, z))
            session.setZoom(zoomFactor)
        }
        let path = isPresetSaved(id) ? (p.path ?? []) : []
        guard !path.isEmpty, driveKind != .previewOnly else {
            driveNote = isPresetSaved(id)
                ? "\(p.title) 위치 기록 없음 → 홈만 · 홈 누르고 패드로 움직인 뒤 길게 눌러 다시 저장"
                : "앱 프리셋 \(p.title) · 홈"
            session.lastCommandNote = driveNote
            presetToast = driveNote
            return
        }
        poseFromHome = p.fromHome ?? false
        driveNote = "앱 프리셋 \(p.title) · \(atHome ? "홈에서 바로" : "홈 →") \(Self.pathSummary(path)) 재생 중…"
        session.lastCommandNote = driveNote
        presetToast = driveNote
        let fullSettle = driveKind == .viscaPtz ? 3.0 : 2.5
        let settle = atHome ? max(0.2, fullSettle - sinceHome) : fullSettle
        replayTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(settle * 1_000_000_000))
            for seg in path {
                guard let self, !Task.isCancelled else { return }
                self.replaySeg = seg
                self.replaySegStart = Date()
                self.sendAxes(pan: seg.p, tilt: seg.t, yaw: seg.r, zoom: seg.z)
                try? await Task.sleep(nanoseconds: UInt64(max(0, seg.d) * 1_000_000_000))
                guard !Task.isCancelled else { return }
                self.poseLog.append(seg)
                self.replaySeg = nil
            }
            guard let self, !Task.isCancelled else { return }
            self.sendDeadman()
            self.replayTask = nil
            self.driveNote = "앱 프리셋 \(p.title) 도착"
            self.session.lastCommandNote = self.driveNote
            self.presetToast = self.driveNote
        }
    }

    // MARK: - 프리셋 기록(홈부터 보낸 스틱)

    private var poseLog: [PoseSeg] = []
    private var poseFromHome = false
    private var poseCam = ""
    private var liveSeg: PoseSeg?
    private var liveSince = Date()
    private var replayTask: Task<Void, Never>?
    private var replaySeg: PoseSeg?
    private var replaySegStart = Date()
    /// UserDefaults·장소 JSON 크기 상한. 넘치면 이웃 구간을 가중평균으로 합침(이동량 합은 유지).
    private static let maxPoseSegs = 300

    private var lastRecenterAt = Date.distantPast

    /// 「3.2초 · 팬 +1.4 틸트 −0.6」 — 값×초 합. + = 오른쪽/위. 실기에서 방향이 맞는지 보는 용도.
    static func pathSummary(_ path: [PoseSeg]) -> String {
        let secs = path.reduce(0) { $0 + $1.d }
        let pan = path.reduce(0) { $0 + Double($1.p) * $1.d }
        let tilt = path.reduce(0) { $0 + Double($1.t) * $1.d }
        return String(format: "%.1f초 · 팬 %+.1f 틸트 %+.1f", secs, pan, tilt)
    }

    private func resetPoseLog(fromHome: Bool) {
        liveSeg = nil
        poseLog = []
        poseFromHome = fromHome
        poseCam = session.ndiName
    }

    /// 재생을 멈추고, 실제로 간 만큼만 기록에 남김.
    private func cancelReplay() {
        guard let task = replayTask else { return }
        task.cancel()
        replayTask = nil
        if var seg = replaySeg {
            seg.d = Date().timeIntervalSince(replaySegStart)
            appendPose(seg)
            replaySeg = nil
        }
    }

    private func logAxes(pan: Float, tilt: Float, yaw: Float, zoom: Float) {
        if session.ndiName != poseCam { resetPoseLog(fromHome: false) }
        let now = Date()
        closeLiveSeg(now: now)
        liveSeg = PoseSeg(p: pan, t: tilt, r: yaw, z: zoom, d: 0)
        liveSince = now
    }

    private func closeLiveSeg(now: Date) {
        guard var seg = liveSeg else { return }
        liveSeg = nil
        seg.d = now.timeIntervalSince(liveSince)
        appendPose(seg)
    }

    /// 저장 직전: 누르고 있는 구간도 지금까지만큼 넣고 이어서 기록.
    private func snapPoseLog() {
        guard let held = liveSeg else { return }
        let now = Date()
        closeLiveSeg(now: now)
        liveSeg = held
        liveSince = now
    }

    private func appendPose(_ seg: PoseSeg) {
        guard seg.d > 0.005, max(abs(seg.p), abs(seg.t), abs(seg.r), abs(seg.z)) > 0.01 else { return }
        if let last = poseLog.last,
           abs(last.p - seg.p) < 0.02, abs(last.t - seg.t) < 0.02,
           abs(last.r - seg.r) < 0.02, abs(last.z - seg.z) < 0.02 {
            poseLog[poseLog.count - 1] = Self.merge(last, seg)
        } else {
            poseLog.append(seg)
        }
        if poseLog.count > Self.maxPoseSegs {
            poseLog = stride(from: 0, to: poseLog.count, by: 2).map { i in
                i + 1 < poseLog.count ? Self.merge(poseLog[i], poseLog[i + 1]) : poseLog[i]
            }
        }
    }

    private static func merge(_ a: PoseSeg, _ b: PoseSeg) -> PoseSeg {
        let d = a.d + b.d
        let wa = Float(a.d / d), wb = Float(b.d / d)
        return PoseSeg(p: a.p * wa + b.p * wb, t: a.t * wa + b.t * wb,
                       r: a.r * wa + b.r * wb, z: a.z * wa + b.z * wb, d: d)
    }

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
            return h.isEmpty ? "PTZ IP" : "PTZ \(h)"
        }
    }

    /// 폰캠 경유: TCP 온라인이고 Camera Osmo가 쓰기 가능.
    var isRelayDriveReady: Bool {
        isPhoneCamConnected && session.linkState == .online && session.remoteBleOnline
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
        cancelReplay()
        logAxes(pan: pan, tilt: tilt, yaw: yaw, zoom: zoom)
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
        cancelReplay()
        logAxes(pan: 0, tilt: 0, yaw: 0, zoom: 0)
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
        cancelReplay()
        closeLiveSeg(now: Date())
        if driveKind == .osmoBle || driveKind == .cameraTcp {
            resetPoseLog(fromHome: true)
            lastRecenterAt = Date()
        }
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
        cancelReplay()
        if driveKind != .previewOnly {
            resetPoseLog(fromHome: true)
            lastRecenterAt = Date()
        }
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
                let ok = await Visca.absolute(host: host, port: port, pan: 0, tilt: 0, zoom: 0)
                await MainActor.run {
                    driveNote = ok ? "PTZ 홈" : "PTZ 홈 실패"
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

    /// Control25 피사체 추적(Osmo·폰 TCP).
    func toggleSubjectTracking() {
        switch driveKind {
        case .osmoBle, .cameraTcp:
            session.toggleSubjectTracking()
            driveNote = session.lastCommandNote
        case .viscaPtz, .previewOnly:
            driveNote = "추적은 Osmo·폰경유만"
        }
        bumpPlace()
    }
}
