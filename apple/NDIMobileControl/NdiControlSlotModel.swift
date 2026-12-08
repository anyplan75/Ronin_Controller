import Combine
import Foundation

/// 한 칸: NDI 미리보기(모든 소스) + 조종 백엔드(Osmo·Camera TCP·Visca PTZ).
@MainActor
final class NdiControlSlotModel: ObservableObject {
    enum DriveKind: String, CaseIterable, Identifiable {
        case previewOnly = "미리보기만"
        /// Control ↔ Osmo 직접 BLE(근거리).
        case osmoBle = "Osmo 직접 BLE"
        /// Control ↔ 폰 Camera TCP ↔ 폰의 Osmo BLE(거리·와이파이).
        case cameraTcp = "Osmo 폰 경유"
        case viscaPtz = "Visca PTZ"

        var id: String { rawValue }

        var shortTitle: String {
            switch self {
            case .previewOnly: return "미리보기"
            case .osmoBle: return "직접BLE"
            case .cameraTcp: return "폰경유"
            case .viscaPtz: return "PTZ"
            }
        }
    }

    let index: Int
    let session: PhoneCamSession

    struct PosePreset: Identifiable, Codable, Equatable {
        var id: String
        var title: String
        /// 자리: 수신 측 자세 복원 키. soft/hard 실측 전 라벨만.
        var note: String
    }

    @Published var presets: [PosePreset]
    @Published var selectedPresetId: String?
    @Published var driveKind: DriveKind = .previewOnly
    @Published var ptzHostDraft: String = "192.168.10.203"
    @Published var ptzViscaPort: Int = 1259
    @Published var driveNote: String = ""
    /// 0느림 1보통 2빠름 — 장소 스냅샷에 포함
    @Published var speedTier: Int = 1
    /// 폰 디지털 줌 표시(1.0…). PTZ는 Visca 연속 줌으로만.
    @Published var zoomFactor: Float = 1.0
    /// 가로(false)·세로(true) 송출 요청 표시.
    @Published var portraitSend: Bool = false

    /// 레거시 단독 키(장소 도입 전). 장소 저장이 우선.
    private let presetsKey: String
    private let driveKey: String
    private var lastPtzSent = Date.distantPast
    /// 장소 저장 콜백(루트에서 붙임).
    var onAppSettingsChanged: (() -> Void)?
    private var sessionBag = Set<AnyCancellable>()

    init(index: Int) {
        self.index = index
        self.session = PhoneCamSession()
        self.presetsKey = "[로닌컨트롤]_ndi_ctrl_presets_\(index)"
        self.driveKey = "[로닌컨트롤]_ndi_ctrl_drive_\(index)"
        if let data = UserDefaults.standard.data(forKey: presetsKey),
           let decoded = try? JSONDecoder().decode([PosePreset].self, from: data),
           !decoded.isEmpty {
            presets = decoded
        } else {
            presets = Self.makePresets(count: 8)
        }
        if let raw = UserDefaults.standard.string(forKey: driveKey),
           let kind = Self.parseDriveKind(raw) {
            driveKind = kind
        }
        if let host = UserDefaults.standard.string(forKey: driveKey + "_host"), !host.isEmpty {
            ptzHostDraft = host
        }
        let port = UserDefaults.standard.integer(forKey: driveKey + "_port")
        if port > 0 { ptzViscaPort = port }
        // Session/Osmo BLE 변경 → 칸·패드·상태줄 즉시 갱신(재진입 없이).
        session.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &sessionBag)
        // writing 깜빡임은 무시 — 패드 드래그 중 UI 재생성으로 stick이 끊기던 원인.
        session.ble.$phase
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] phase in
                guard let self else { return }
                guard phase != .writing else { return }
                if phase == .ready {
                    if self.driveKind != .osmoBle && self.driveKind != .cameraTcp {
                        self.driveKind = .osmoBle
                        self.saveDrive()
                    }
                    if self.driveKind == .osmoBle {
                        self.driveNote = self.osmoPairLine
                    }
                } else if self.driveKind == .osmoBle {
                    self.driveNote = self.osmoPairLine
                }
            }
            .store(in: &sessionBag)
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
        presets = snap.presets.isEmpty ? Self.makePresets(count: 8) : snap.presets
        selectedPresetId = snap.selectedPresetId
        driveKind = Self.parseDriveKind(snap.driveKind) ?? .previewOnly
        ptzHostDraft = snap.ptzHost
        ptzViscaPort = snap.ptzViscaPort > 0 ? snap.ptzViscaPort : 1259
        speedTier = max(0, min(2, snap.speedTier))
        session.ipDraft = snap.ipDraft
        session.selectedMode = max(0, min(2, snap.selectedMode))
        session.gimbalName = snap.gimbalNameHint
        session.ndiName = snap.ndiName
        if snap.ndiName.isEmpty {
            session.ndi.stop()
        } else {
            session.ndi.startReceiving(nameHint: snap.ndiName)
        }
        // 저장 driveKind보다 연결된 카메라 종류가 우선(폰↔PTZ 엇갈림 방지).
        syncDriveToConnectedCam()
        // 폰캠이면 장소의 BLE/WiFi 선택을 다시 살림.
        if isPhoneCamConnected,
           let saved = Self.parseDriveKind(snap.driveKind),
           saved == .osmoBle || saved == .cameraTcp {
            driveKind = saved
        }
        if driveKind == .cameraTcp {
            let host = snap.ipDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            if !host.isEmpty, !host.lowercased().contains("127.0.0.1"), host.lowercased() != "localhost" {
                session.connectFromDraft()
            }
        }
        saveDrive()
        savePresets()
        driveNote = "장소 세팅 적용 · \(driveKind.shortTitle)"
    }

    private func bumpPlace() {
        onAppSettingsChanged?()
    }

    private static func makePresets(count: Int) -> [PosePreset] {
        (1...count).map { PosePreset(id: "p\($0)", title: "P\($0)", note: "빈 자리") }
    }

    /// 예전 「Osmo BLE」「Camera TCP」 저장값도 읽음.
    static func parseDriveKind(_ raw: String) -> DriveKind? {
        if let k = DriveKind(rawValue: raw) { return k }
        switch raw {
        case "Osmo BLE": return .osmoBle
        case "Camera TCP": return .cameraTcp
        default: return nil
        }
    }

    /// 폰캠(NDI Mobile Camera iPhone·Galaxy 등) → Osmo.
    /// NDI 전체 이름·괄호 안 소스·기기 호스트 패턴까지 본다(커스텀 이름·Bonjour 단축명 대비).
    static func isPhoneCamNdi(_ name: String) -> Bool {
        let raw = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty { return false }
        let parts = ndiNameParts(raw)
        for part in parts where phoneCamTokenMatch(part) {
            return true
        }
        return false
    }

    /// "HOST (source)" / 전체 / 조각으로 나눠 검사.
    private static func ndiNameParts(_ raw: String) -> [String] {
        var out: [String] = [raw]
        let n = raw.lowercased()
        out.append(n)
        if let open = raw.lastIndex(of: "("), let close = raw.lastIndex(of: ")"), open < close {
            let inner = String(raw[raw.index(after: open)..<close])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !inner.isEmpty {
                out.append(inner)
                out.append(inner.lowercased())
            }
            let host = String(raw[..<open]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !host.isEmpty {
                out.append(host)
                out.append(host.lowercased())
            }
        }
        return out
    }

    private static func phoneCamTokenMatch(_ part: String) -> Bool {
        let n = part.lowercased()
        // 앱·프로토콜 표식(최우선)
        if n.contains("roninphonecam") { return true }
        if n.contains("phonecam") { return true }
        if n.contains("ndimobilecamera") { return true }
        if n.contains("ndi mobile camera") { return true }
        if n.contains("ndi-mobile-camera") { return true }
        if n.contains("mobile camera") { return true }
        // 커스텀이어도 Camera가 붙인 접두 `RoninPhoneCam-…`
        if n.hasPrefix("roninphonecam-") { return true }
        // iPhone / iPad 호스트(NDI Mobile Camera 송출 흔한 형태)
        if n.contains("iphone") || n.contains("ipad") { return true }
        // Galaxy·Pixel 등 Android 폰 호스트
        if n.contains("galaxy") || n.contains("pixel") { return true }
        if n.range(of: #"\bsm-[a-z0-9]+"#, options: .regularExpression) != nil { return true }
        if n.contains("android") && (n.contains("phone") || n.contains("cam")) { return true }
        return false
    }

    /// PTZ는 Visca/ONVIF/명시 PTZ만. 폰캠·일반 NDI 오인 금지.
    static func isCertainPtzNdi(_ name: String) -> Bool {
        let raw = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty { return false }
        if isPhoneCamNdi(raw) { return false }
        let n = raw.lowercased()
        if n.contains("visca") { return true }
        if n.contains("onvif") { return true }
        // 단어 경계에 가까운 ptz만(일반 문자열 오인↓)
        if n.range(of: #"(^|[^a-z0-9])ptz([^a-z0-9]|$)"#, options: .regularExpression) != nil {
            return true
        }
        return false
    }

    var isPhoneCamConnected: Bool {
        Self.isPhoneCamNdi(session.ndiName)
    }

    var isCertainPtzConnected: Bool {
        Self.isCertainPtzNdi(session.ndiName)
    }

    /// NDI 힌트만. Osmo BLE/WiFi는 **명시 UI**가 우선(자동이 선택 덮지 않음).
    func syncDriveToConnectedCam() {
        let name = session.ndiName.trimmingCharacters(in: .whitespacesAndNewlines)
        // 이미 Osmo 경로를 고른 칸은 NDI 없어도 유지.
        if driveKind == .osmoBle || driveKind == .cameraTcp {
            return
        }
        if name.isEmpty {
            return
        }
        if Self.isCertainPtzNdi(name) {
            applyAutoDrive(.viscaPtz, note: "PTZ · Visca")
            return
        }
        // 폰캠 NDI면 WiFi(폰경유) 힌트만(이미 Osmo면 위에서 return).
        if Self.isPhoneCamNdi(name), driveKind == .previewOnly {
            applyAutoDrive(.cameraTcp, note: session.wifiOsmoLine)
            session.ensurePhoneCamTcpLink()
        }
    }

    private func applyAutoDrive(_ kind: DriveKind, note: String) {
        guard driveKind != kind else {
            if driveNote != note { driveNote = note }
            return
        }
        driveKind = kind
        saveDrive()
        driveNote = note
        bumpPlace()
    }

    /// 명시 UI: 직접 BLE ↔ 폰경유 WiFi. NDI 폰 연결과 무관.
    func setOsmoLink(_ kind: DriveKind) {
        guard kind == .osmoBle || kind == .cameraTcp else { return }
        setDriveKind(kind)
        if kind == .cameraTcp {
            session.ensurePhoneCamTcpLink()
            driveNote = session.wifiOsmoLine
        } else {
            driveNote = osmoPairLine
        }
    }

    func ensurePresetCount(_ count: Int) {
        if presets.count < count {
            let start = presets.count + 1
            for i in start...count {
                presets.append(PosePreset(id: "p\(i)", title: "P\(i)", note: "빈 자리"))
            }
            savePresets()
            bumpPlace()
        } else if presets.count > count {
            // 초과 칸은 비어 있을 때만 줄임(저장된 칸 유지).
            while presets.count > count {
                guard let last = presets.last, !isPresetSaved(last.id) else { break }
                presets.removeLast()
            }
            if presets.count > count {
                presets = Array(presets.prefix(count))
            }
            savePresets()
            bumpPlace()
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

    /// 세로 줌 ±/−. Osmo/폰=디지털 줌, PTZ=Visca 연속 줌.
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

    /// 페이더로 고른 줌 배율 적용.
    func applyZoomFactor() {
        switch driveKind {
        case .previewOnly:
            return
        case .osmoBle, .cameraTcp:
            session.setZoom(max(1, min(6, zoomFactor)))
        case .viscaPtz:
            break
        }
    }

    private func speedZoom() -> Float {
        switch speedTier {
        case 0: return 0.25
        case 2: return 0.9
        default: return 0.5
        }
    }

    /// Camera 호스트에 가로↔세로 송출 전환 요청.
    func togglePortrait() {
        portraitSend.toggle()
        session.setSendPortrait(portraitSend)
        driveNote = portraitSend ? "세로 송출 요청" : "가로 송출 요청"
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
            case .previewOnly: return session.ndiName.isEmpty ? "미리보기" : session.ndiName
            }
        }()
        presets[i].note = "앱저장 \(host) · \(session.ndiName.isEmpty ? "NDI—" : session.ndiName)"
        selectedPresetId = id
        savePresets()
        driveNote = "앱 프리셋 \(presets[i].title) 저장(기기 미기록)"
        session.lastCommandNote = driveNote
        bumpPlace()
    }

    /// 앱 칸만 비움. 기기 본체 프리셋은 안 건드림.
    func clearPreset(_ id: String) {
        guard let i = presets.firstIndex(where: { $0.id == id }) else { return }
        presets[i].note = "빈 자리"
        presets[i].title = "P\(i + 1)"
        if selectedPresetId == id { selectedPresetId = nil }
        savePresets()
        driveNote = "앱 프리셋 칸 삭제(기기 미터치)"
        session.lastCommandNote = driveNote
        bumpPlace()
    }

    /// 앱에 적어 둔 이름·메모만 고름. 기기 memory recall 금지. 호출 시 홈(제자리)만(자리).
    func recallPreset(_ id: String) {
        selectedPresetId = id
        recenter()
        if let p = presets.first(where: { $0.id == id }) {
            driveNote = "앱 프리셋 \(p.title) 호출(기기 프리셋 안 씀)"
            session.lastCommandNote = driveNote
        }
    }

    // MARK: - 공통 패드 → 백엔드 라우팅

    var driveStatusTitle: String {
        switch driveKind {
        case .previewOnly:
            return session.ndiName.isEmpty ? "미리보기만" : "NDI·조종없음"
        case .osmoBle:
            return osmoPairLine
        case .cameraTcp:
            return session.wifiOsmoLine
        case .viscaPtz:
            let h = ptzHostDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            return h.isEmpty ? "PTZ IP" : "PTZ \(h)"
        }
    }

    /// Osmo 페어 상태 한 줄 고정. 스캔 → 목록 탭 → 연결됨. 애매한 중간 문구 없음.
    var osmoPairLine: String {
        let ble = session.ble
        if ble.isDriveReady {
            let n = ble.linkedName.trimmingCharacters(in: .whitespacesAndNewlines)
            return "연결됨 · \(n.isEmpty ? "Osmo" : n)"
        }
        switch ble.phase {
        case .scanning:
            let count = ble.showAllNearby ? ble.rawNearby.count : ble.seen.count
            return count > 0 ? "목록 탭" : "스캔 중"
        case .connecting:
            return "연결 중"
        case .failed:
            return "실패 · 다시 스캔"
        case .idle, .ready, .writing:
            return "끊김"
        }
    }

    var driveStatusReady: Bool {
        switch driveKind {
        case .previewOnly: return false
        case .osmoBle: return session.ble.isDriveReady
        case .cameraTcp: return session.linkState == .online
        case .viscaPtz:
            return !ptzHostDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    func setStick(pan: Float, tilt: Float, roll: Float = 0) {
        setAxes(pan: pan, tilt: tilt, yaw: roll, zoom: 0)
    }

    /// 원형=팬/틸트. 모서리 요=Osmo roll. 모서리 줌=PTZ Visca zoom.
    func setAxes(pan: Float, tilt: Float, yaw: Float = 0, zoom: Float = 0) {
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

    func recenter() {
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

    /// 피사체추적 토글(미모 후보). ActiveTrack 전용 DUML 없음 · Follow+가운데.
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

    /// 폰 카메라 스틸 → 앨범. BLE 셔터 아님.
    func captureStill() {
        switch driveKind {
        case .osmoBle, .cameraTcp:
            session.captureStill()
            driveNote = session.lastCommandNote
        case .viscaPtz, .previewOnly:
            driveNote = "스틸은 Osmo·폰경유만"
        }
        bumpPlace()
    }
}
