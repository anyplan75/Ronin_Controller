import AVFoundation
import AudioToolbox
import CoreGraphics
import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// NDI 송출·수신. 제어 TCP·Host·BLE Write와 스레드·소켓 공유 금지.
/// soft/hard ° 추측 없음. 실기 눈확인 전 「된다」 금지.
@MainActor
final class PhoneCamNdiBridge: ObservableObject {
    @Published private(set) var sourceName: String
    @Published var customNameDraft: String
    @Published private(set) var sending = false
    @Published private(set) var receiving = false
    /// 앨범 동영상 저장(REC). NDI 송출과 별개 — 끄면 목록에서 사라짐.
    @Published private(set) var recording = false
    @Published private(set) var note = "NDI 준비"
    @Published private(set) var resolutionText: String? = nil
    @Published private(set) var fpsText: String? = nil
    @Published private(set) var previewImage: CGImage? = nil
    /// 송출 중인 캡처 세션 — Camera 로컬 라이브뷰(미리보기 레이어)용. 수신(Control)은 nil.
    @Published private(set) var captureSession: AVCaptureSession? = nil
    /// 지금 화면(UI) 방향 각도. 같은 기준(세로90·오른가로0·왼가로180·역세로270).
    @Published private(set) var interfaceAngle: CGFloat = 90
    /// 미리보기 레이어가 적용한 각도. 추적 버퍼가 이 값을 따름.
    private var previewRotationAngle: CGFloat?
    @Published private(set) var sdkLinked = false
    /// 폰 카메라 디지털 줌(공개 AVCapture). 짐벌 BLE 줌 아님.
    @Published private(set) var zoomFactor: CGFloat = 1
    @Published private(set) var zoomMax: CGFloat = 1
    @Published private(set) var lastStillNote = ""
    /// NDI 송출 방향. false=가로(기본 1920×1080), true=세로(1080×1920). UI 화면 방향과 별개.
    @Published private(set) var sendPortrait = false
    static let isolationNote = "NDI≠control/Heartbeat/BLE Write · queue/socket 분리"
    static let queueLabel = PhoneCamProto.ndiQueueLabel
    static let appDisplayName = "NDI Mobile Camera"
    static let sourcePrefix = "RoninPhoneCam"
    static let customNameKey = "[로닌컨트롤]_ndi_cam_custom_name"

    private let deviceId: String
    private var engine: PhoneCamNdiEngine
    private var trackingFrameHandler: ((CVPixelBuffer, Bool) -> Void)?

    init(deviceId: String) {
        self.deviceId = deviceId
        let saved = Self.loadSavedCustomName()
        let resolved = Self.resolveSourceName(custom: saved, deviceId: deviceId)
        sourceName = resolved
        customNameDraft = saved ?? ""
        engine = PhoneCamNdiEngine(sourceName: resolved)
        sdkLinked = PhoneCamNdi_initialize()
        if sdkLinked {
            note = "NDI SDK 링크됨 · \(sourceName) · \(Self.isolationNote)"
        } else {
            note = "NDI SDK 미링크 · Vendor/NDI 설치 후 빌드 · \(Self.isolationNote)"
        }
        if UserDefaults.standard.object(forKey: "[로닌컨트롤]_cam_edit_quality") != nil {
            editQuality = UserDefaults.standard.bool(forKey: "[로닌컨트롤]_cam_edit_quality")
        }
        proResLike = UserDefaults.standard.bool(forKey: "[로닌컨트롤]_cam_prores_like")
        wireEngine()
    }

    /// 사용자 지정 이름 저장·적용. 빈 값이면 RoninPhoneCam-<id>. 광고명은 항상 RoninPhoneCam- 접두.
    @discardableResult
    func applyCustomNameFromDraft() -> String {
        let trimmed = customNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: Self.customNameKey)
        } else {
            let safe = Self.sanitize(trimmed)
            UserDefaults.standard.set(safe, forKey: Self.customNameKey)
            customNameDraft = safe
        }
        let resolved = Self.resolveSourceName(custom: Self.loadSavedCustomName(), deviceId: deviceId)
        rebuildEngine(sourceName: resolved)
        return resolved
    }

    func startSending() {
        #if canImport(UIKit) && !os(macOS)
        UIApplication.shared.isIdleTimerDisabled = true
        #endif
        requestCameraThen {
            self.refreshPreviewOrientationForDevice()
            self.engine.startSending()
        }
    }

    /// 짐벌 전환·방향 흔들림 뒤 캡처가 멈췄으면 다시 돌림(전체 teardown 없이).
    func ensureCaptureRunning() {
        refreshPreviewOrientationForDevice()
        engine.ensureCaptureRunning()
    }

    /// OM4/6/7 장착·BLE 연결 뒤 송출이 죽었으면 전체 재송출(검정 화면 공통 복구).
    func kickSendIfStalled() {
        refreshPreviewOrientationForDevice()
        engine.kickSendIfStalled()
    }

    /// 호스트 켤 때 호출. 실제 송출 시작.
    func startPlaceholder() {
        startSending()
    }

    func startReceiving(nameHint: String? = nil) {
        #if canImport(UIKit) && !os(macOS)
        UIApplication.shared.isIdleTimerDisabled = true
        #endif
        engine.startReceiving(nameHint: nameHint)
    }

    func stop() {
        #if canImport(UIKit) && !os(macOS)
        UIApplication.shared.isIdleTimerDisabled = false
        #endif
        engine.stopAll()
        sending = false
        receiving = false
        resolutionText = nil
        fpsText = nil
        previewImage = nil
        captureSession = nil
        zoomFactor = 1
        note = "NDI 중지 · 제어/BLE 소켓과 무관"
    }

    /// 수신 미리보기를 바로 비움(카메라 해제·TCP 끊김). 프레임이 다시 오면 다시 그림.
    func clearReceivedPreview(note: String) {
        engine.clearReceivedPreview(note: note)
    }

    /// 송출만 가로↔세로. 기기 화면 회전과 무관.
    /// UI(@Published)를 먼저 바꾸고, 캡처 각도 적용은 엔진 큐에서(멈춤 체감 분리).
    func setSendPortrait(_ portrait: Bool) {
        guard sendPortrait != portrait else { return }
        sendPortrait = portrait
        note = portrait ? "NDI 송출 세로 · Control 즉시 반영" : "NDI 송출 가로 · Control 즉시 반영"
        // 캡처/프리뷰 각도는 유지 · 다음 NDI 프레임부터 가로/세로 바뀜.
        engine.setSendPortrait(portrait)
        objectWillChange.send()
    }

    func toggleSendOrientation() {
        setSendPortrait(!sendPortrait)
    }

    /// 미리보기와 같은 기준 각도. 추적 버퍼(캡처 connection)만 맞춤. 미리보기 레이어는 호출측이 이미 맞춤.
    func notePreviewRotationAngle(_ angle: CGFloat) {
        previewRotationAngle = angle
        engine.setPreviewRotationAngle(angle)
    }

    /// 기기 회전 시 캡처 프리뷰 각도만 갱신(송출 토글과 무관).
    /// 회전 알림이 UI 회전보다 먼저 올 수 있어 조금 뒤에 몇 번 더 읽음(같으면 무시).
    func refreshPreviewOrientationForDevice() {
        applyCurrentInterfaceAngle()
        for delay in [0.15, 0.4, 0.8] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.applyCurrentInterfaceAngle()
            }
        }
        observeInterfaceGeometry()
    }

    private func applyCurrentInterfaceAngle() {
        guard let angle = PhoneCamNdiEngine.settledInterfaceAngle(keeping: interfaceAngle) else { return }
        if abs(interfaceAngle - angle) >= 0.5 { interfaceAngle = angle }
        engine.setInterfaceAngle(angle)
    }

    #if canImport(UIKit) && !os(macOS)
    private var geometryObservation: NSKeyValueObservation?
    #endif

    /// UI 회전이 끝나 scene 방향이 확정되는 순간(가로 좌↔우 포함)을 바로 받음.
    private func observeInterfaceGeometry() {
        #if canImport(UIKit) && !os(macOS)
        guard geometryObservation == nil,
              let scene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene }).first
        else { return }
        geometryObservation = scene.observe(\.effectiveGeometry, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.applyCurrentInterfaceAngle() }
        }
        #endif
    }

    /// 디지털 줌 1…device.max. BLE DUML 줌 명령 없음.
    func setZoom(_ factor: CGFloat) {
        engine.setZoom(factor) { [weak self] current, maxZ in
            Task { @MainActor in
                self?.zoomFactor = current
                self?.zoomMax = max(1, maxZ)
            }
        }
    }

    /// 저장 기본=편집용 최고품질. ProRes급은 설정 토글(HEVC/고비트 자리).
    @Published var editQuality: Bool = true {
        didSet { UserDefaults.standard.set(editQuality, forKey: "[로닌컨트롤]_cam_edit_quality") }
    }
    @Published var proResLike: Bool = false {
        didSet { UserDefaults.standard.set(proResLike, forKey: "[로닌컨트롤]_cam_prores_like") }
    }

    /// 앨범 동영상 REC/STOP. NDI 송출은 끄지 않음(Control 목록 유지).
    func toggleLocalRecording() {
        if recording {
            stopLocalRecording()
        } else {
            startLocalRecording()
        }
    }

    func startLocalRecording() {
        guard !recording else { return }
        #if canImport(UIKit) && !os(macOS)
        UIApplication.shared.isIdleTimerDisabled = true
        #endif
        if !sending { startSending() }
        engine.setRecording(true)
        recording = true
        note = "REC · 앨범 저장 중 · 송출 유지"
    }

    func stopLocalRecording() {
        guard recording else { return }
        engine.setRecording(false)
        recording = false
        note = sending ? "NDI 송출 중 · REC 저장 완료" : "REC 저장 완료"
    }

    /// 미리보기 프레임을 앨범에 저장(공개 Photos). 짐벌 촬영 버튼 BLE 아님.
    /// playSound=false면 조용한 행사용(설정 OFF·Control 전달).
    func captureStillToPhotos(playSound: Bool = true) {
        #if canImport(UIKit) && !os(macOS)
        guard let img = previewImage else {
            lastStillNote = "미리보기 프레임 없음"
            return
        }
        let ui = UIImage(cgImage: img)
        // 셔터음: 설정·Control 플래그. 기본 ON(시스템 사진 소리).
        if playSound {
            AudioServicesPlaySystemSound(1108)
        }
        if editQuality || proResLike, let data = ui.jpegData(compressionQuality: 1.0) {
            // 최고품질 JPEG로 앨범 저장(미리보기 해상도).
            if let image = UIImage(data: data) {
                UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
            } else {
                UIImageWriteToSavedPhotosAlbum(ui, nil, nil, nil)
            }
            lastStillNote = proResLike ? "스틸 · ProRes급(최고JPEG)" : "스틸 · 최고품질"
        } else {
            UIImageWriteToSavedPhotosAlbum(ui, nil, nil, nil)
            lastStillNote = "스틸 저장 요청 · 앨범 권한 필요"
        }
        #else
        lastStillNote = "스틸은 iOS만"
        #endif
    }

    private func rebuildEngine(sourceName: String) {
        let wasSending = sending
        let keepPortrait = sendPortrait
        engine.stopAll()
        self.sourceName = sourceName
        engine = PhoneCamNdiEngine(sourceName: sourceName)
        engine.setSendPortrait(keepPortrait)
        engine.setInterfaceAngle(interfaceAngle)
        if let previewAngle = previewRotationAngle {
            engine.setPreviewRotationAngle(previewAngle)
        }
        wireEngine()
        note = sdkLinked
            ? "이름 적용 · \(sourceName) · \(Self.isolationNote)"
            : "NDI SDK 미링크 · \(sourceName)"
        if wasSending {
            startSending()
        }
    }

    private func wireEngine() {
        engine.onUI = { [weak self] snap in
            Task { @MainActor in
                guard let self else { return }
                self.sending = snap.sending
                self.receiving = snap.receiving
                self.recording = snap.recording
                self.note = snap.note
                self.resolutionText = snap.resolution
                self.fpsText = snap.fps
                if self.previewImage !== snap.preview { self.previewImage = snap.preview }
                if self.captureSession !== snap.captureSession { self.captureSession = snap.captureSession }
                self.sdkLinked = snap.sdkLinked
            }
        }
        engine.onCaptureFrame = trackingFrameHandler
        engine.onRecvFrame = trackingFrameHandler
    }

    /// 피사체 추적용 프레임 훅. 캡처(Camera) 또는 NDI 수신(PTZ Control)에서 호출.
    func setTrackingFrameHandler(_ handler: ((CVPixelBuffer, Bool) -> Void)?) {
        trackingFrameHandler = handler
        engine.onCaptureFrame = handler
        engine.onRecvFrame = handler
    }

    private func requestCameraThen(_ work: @escaping @MainActor () -> Void) {
        #if canImport(UIKit)
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            work()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { ok in
                Task { @MainActor in
                    if ok {
                        work()
                    } else {
                        self.sending = false
                        self.note = "카메라 권한 거부 · 설정에서 허용 후 다시 송출"
                    }
                }
            }
        default:
            sending = false
            note = "카메라 권한 필요 · 설정 → NDI Mobile Camera → 카메라"
        }
        #else
        work()
        #endif
    }

    static func loadSavedCustomName() -> String? {
        let v = UserDefaults.standard.string(forKey: customNameKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (v?.isEmpty == false) ? v : nil
    }

    /// NDI 광고 이름. 접두 유지 + **deviceId 접미**(같은 커스텀명 충돌·Osmo 교차 방지).
    static func resolveSourceName(custom: String?, deviceId: String) -> String {
        let id = deviceId.trimmingCharacters(in: .whitespacesAndNewlines)
        let safeId = id.isEmpty ? "cam" : id
        guard let custom, !custom.isEmpty else {
            return "\(sourcePrefix)-\(safeId)"
        }
        let body = stripSourcePrefix(sanitize(custom))
        if body.isEmpty {
            return "\(sourcePrefix)-\(safeId)"
        }
        if body.caseInsensitiveCompare(safeId) == .orderedSame ||
            body.lowercased().hasSuffix("-\(safeId.lowercased())") {
            return String("\(sourcePrefix)-\(body)".prefix(48))
        }
        return String("\(sourcePrefix)-\(body)-\(safeId)".prefix(48))
    }

    /// 이미 붙은 RoninPhoneCam 접두·구분자를 걷어 중복을 막는다.
    static func stripSourcePrefix(_ raw: String) -> String {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let p = sourcePrefix.lowercased()
        while t.lowercased().hasPrefix(p) {
            t = String(t.dropFirst(sourcePrefix.count))
                .trimmingCharacters(in: CharacterSet(charactersIn: "- _"))
        }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /**
     * UI 표시용 이름 = **저장 이름만**.
     * `RoninPhoneCam-` · LOCALHOST · IP · 괄호 호스트는 절대 보이지 않게 한다.
     * 검색·매칭·수신은 전체 NDI 이름을 그대로 쓴다.
     */
    static func displayLabel(fromNdiName raw: String, limit: Int = 24) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return "카메라" }
        var parts: [String] = []
        if let open = t.firstIndex(of: "("), let close = t.lastIndex(of: ")"), open < close {
            let before = String(t[..<open]).trimmingCharacters(in: .whitespacesAndNewlines)
            let inner = String(t[t.index(after: open)..<close]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !before.isEmpty { parts.append(before) }
            if !inner.isEmpty { parts.append(inner) }
        }
        parts.append(t)
        // 저장 본문 후보만. Ronin 광고·호스트 조각은 제외.
        func usable(_ s: String) -> String? {
            var body = stripSourcePrefix(s)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            // 남은 `이름 (host)` 꼬리 제거
            if let open = body.firstIndex(of: "("), let close = body.lastIndex(of: ")"), open < close {
                let head = String(body[..<open]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !head.isEmpty { body = head }
            }
            if body.isEmpty { return nil }
            if isJunkHostLabel(body) { return nil }
            let lower = body.lowercased()
            if lower.contains("roninphonecam") || lower.contains("localhost") { return nil }
            if lower.hasPrefix("ronin") { return nil }
            return String(body.prefix(limit))
        }
        // 1) RoninPhoneCam 본문 우선 (저장 이름)
        for c in parts {
            let lower = c.lowercased()
            if lower.contains("roninphonecam") || lower.hasPrefix("phonecam") {
                if let s = usable(c) { return s }
            }
        }
        // 2) 그 외 짧은 비호스트 조각
        let ranked = parts.sorted { $0.count < $1.count }
        for c in ranked {
            if let s = usable(c) { return s }
        }
        return "카메라"
    }

    /// NDI 호스트/루프백 찌꺼기. UI 이름에 쓰지 않음.
    static func isJunkHostLabel(_ raw: String) -> Bool {
        let h = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if h.isEmpty { return true }
        if h.contains("localhost") { return true }
        if h.contains("127.0.0.1") || h == "::1" { return true }
        if h.range(of: #"^\d{1,3}(\.\d{1,3}){3}(:\d+)?$"#, options: .regularExpression) != nil {
            return true
        }
        return false
    }

    /// NDI/Bonjour에 안전한 짧은 이름.
    static func sanitize(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let mapped = trimmed.map { ch -> Character in
            if ch.isLetter || ch.isNumber || ch == "-" || ch == "_" || ch == " " {
                return ch
            }
            return "-"
        }
        let collapsed = String(mapped)
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let clipped = String(collapsed.prefix(48))
        return clipped.isEmpty ? "\(sourcePrefix)-cam" : clipped
    }
}

// MARK: - NDI 전용 엔진 (제어 큐와 분리)

private struct PhoneCamNdiUISnapshot {
    var sending = false
    var receiving = false
    var recording = false
    var note = ""
    var resolution: String?
    var fps: String?
    var preview: CGImage?
    var captureSession: AVCaptureSession?
    var sdkLinked = false
}

private final class PhoneCamNdiEngine: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let queue = DispatchQueue(label: PhoneCamProto.ndiQueueLabel, qos: .userInitiated)
    var onUI: ((PhoneCamNdiUISnapshot) -> Void)?
    /// 송출용 원본 프레임(추적 샘플링). (buffer, portraitHint)
    var onCaptureFrame: ((CVPixelBuffer, Bool) -> Void)?
    /// NDI 수신 프레임(PTZ Control 로컬 추적). 캡처와 동일 시그니처.
    var onRecvFrame: ((CVPixelBuffer, Bool) -> Void)?
    private weak var cameraDevice: AVCaptureDevice?
    private weak var videoConnection: AVCaptureConnection?

    private let sourceName: String
    private var sendRef: PhoneCamNdiSendRef?
    private var recvRef: PhoneCamNdiRecvRef?
    private var captureSession: AVCaptureSession?
    /// false=가로 송출(기본), true=세로 송출.
    private var sendPortrait = false
    private var recvLoopRunning = false
    private var frameCountWindow = 0
    private var fpsWindowStarted = Date()
    private var measuredFps: Double?
    private var snap = PhoneCamNdiUISnapshot()
    private var lastUIPublish = Date.distantPast
    /// NDI 송출 적응: 기본 720p(1) · 혼잡→480. 화질↓ OK·끊김 불가. 캡처·프리뷰 유지.
    private var sendTier = 1
    private var adaptBadStreak = 0
    private var adaptGoodStreak = 0
    private var lastAdaptEval = Date.distantPast
    private var recvNameHint: String = ""
    private var scaleBGRA: UnsafeMutablePointer<UInt8>?
    private var scaleBGRABytes = 0
    private var assetWriter: AVAssetWriter?
    private var assetInput: AVAssetWriterInput?
    private var pixelAdaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var recordURL: URL?
    private var recordStarted = false
    private var wantRecording = false
    /// 송출 유지 의도 — 인터럽트 종료 시 자동 재개.
    private var wantSending = false
    private var captureObservers: [NSObjectProtocol] = []
    /// 마지막 캡처 샘플 시각. isRunning이어도 프레임이 안 오면(검정) 강제 재송출.
    private var lastCaptureFrameAt = Date.distantPast
    /// 프레임 정체 강제 재시작 쿨다운(연타 방지).
    private var lastForceRestartAt = Date.distantPast
    private var frameWatchTimer: DispatchSourceTimer?

    init(sourceName: String) {
        self.sourceName = sourceName
        super.init()
        snap.sdkLinked = PhoneCamNdi_isAvailable()
    }

    deinit {
        for o in captureObservers {
            NotificationCenter.default.removeObserver(o)
        }
    }

    /// 앨범 동영상 저장 ON/OFF. NDI send와 독립.
    func setRecording(_ on: Bool) {
        queue.async { [weak self] in
            guard let self else { return }
            self.wantRecording = on
            if on {
                self.beginRecordingLocked()
            } else {
                self.finishRecordingLocked()
            }
        }
    }

    func setSendPortrait(_ portrait: Bool) {
        queue.async { [weak self] in
            guard let self else { return }
            // 송출 방향만 바꿈. 캡처/로컬 프리뷰 각도는 기기 방향 유지(프리뷰≠송출).
            guard self.sendPortrait != portrait else { return }
            self.sendPortrait = portrait
            // Control 미리보기 종횡비 즉시 — 쓰로틀 우회.
            self.lastUIPublish = .distantPast
            self.lastPublishedPreviewPortrait = nil
            self.publish()
        }
    }

    func startSending() {
        queue.async { [weak self] in
            guard let self else { return }
            self.wantSending = true
            self.startFrameWatchLocked()
            self.lastCaptureFrameAt = .distantPast
            self.stopRecvLocked()
            self.teardownCaptureLocked()
            self.destroySendLocked()
            guard PhoneCamNdi_initialize() else {
                self.snap.sending = false
                self.snap.sdkLinked = false
                self.snap.note = "NDI SDK 초기화 실패 · 송출 불가 · \(PhoneCamNdiBridge.isolationNote)"
                self.publish()
                return
            }
            let created = sourceName.withCString { PhoneCamNdi_sendCreate($0) }
            guard let created else {
                self.snap.sending = false
                self.snap.sdkLinked = true
                self.snap.note = "NDI send 생성 실패 · \(self.sourceName)"
                self.publish()
                return
            }
            self.sendRef = created
            let ok = self.startCaptureLocked()
            self.snap.sending = ok
            self.snap.receiving = false
            self.snap.sdkLinked = true
            self.snap.note = ok
                ? "NDI 송출 중 · \(self.sourceName) · 수신기에 이 이름으로 보여야 함"
                : "카메라 세션 실패 · 권한·다른 앱 점유 확인 · \(self.sourceName)"
            if !ok {
                self.destroySendLocked()
            }
            self.publish()
        }
    }

    /// 인터럽트·짐벌 전환 뒤 세션이 멈췄거나 프레임이 멎었으면 재개/재송출.
    func ensureCaptureRunning() {
        queue.async { [weak self] in
            guard let self else { return }
            self.wantSending = true
            self.startFrameWatchLocked()
            if self.captureNeedsForceRestartLocked() {
                self.forceRestartCaptureLocked(reason: "캡처 프레임 정체 · 재송출")
                return
            }
            if let session = self.captureSession {
                if !session.isRunning {
                    session.startRunning()
                    self.snap.sending = session.isRunning
                    self.snap.note = session.isRunning
                        ? "NDI 송출 재개 · \(self.sourceName)"
                        : "카메라 세션 재개 실패 · 다시 송출"
                    self.publish()
                    if !session.isRunning {
                        self.forceRestartCaptureLocked(reason: "세션 재개 실패 · 전체 재송출")
                    }
                }
                return
            }
            self.startSending()
        }
    }

    /// sending 표기·세션·NDI·프레임이 어긋나면(짐벌 장착 공통) 전체 재송출.
    func kickSendIfStalled() {
        queue.async { [weak self] in
            guard let self, self.wantSending else { return }
            self.startFrameWatchLocked()
            if self.captureNeedsForceRestartLocked() {
                self.forceRestartCaptureLocked(reason: "카메라/NDI/프레임 정지 · 재송출")
            } else if !self.snap.sending {
                self.snap.sending = true
                self.publish()
            }
        }
    }

    /// isRunning만으로는 검정(인터럽트·어댑터)을 못 봄 — 최근 프레임 필수.
    private func captureNeedsForceRestartLocked() -> Bool {
        let session = captureSession
        if session == nil || session?.isRunning != true || sendRef == nil { return true }
        // 송출 직후 1.2초는 첫 프레임 대기.
        if lastCaptureFrameAt == .distantPast { return false }
        return Date().timeIntervalSince(lastCaptureFrameAt) > 1.5
    }

    private func forceRestartCaptureLocked(reason: String) {
        let now = Date()
        guard now.timeIntervalSince(lastForceRestartAt) >= 2.0 else { return }
        lastForceRestartAt = now
        wantSending = true
        snap.note = reason
        // 미리보기 레이어가 죽은 세션을 붙잡고 있지 않게 한 번 비움.
        snap.captureSession = nil
        publish()
        teardownCaptureLocked()
        destroySendLocked()
        startSending()
    }

    private func startFrameWatchLocked() {
        guard frameWatchTimer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 2.0, repeating: 2.0)
        t.setEventHandler { [weak self] in
            guard let self, self.wantSending else { return }
            if self.captureNeedsForceRestartLocked() {
                self.forceRestartCaptureLocked(reason: "프레임 워치독 · 재송출")
            }
        }
        t.resume()
        frameWatchTimer = t
    }

    private func stopFrameWatchLocked() {
        frameWatchTimer?.cancel()
        frameWatchTimer = nil
    }

    func startReceiving(nameHint: String?) {
        queue.async { [weak self] in
            guard let self else { return }
            self.teardownCaptureLocked()
            self.destroySendLocked()
            self.stopRecvLocked()
            guard PhoneCamNdi_initialize() else {
                self.snap.receiving = false
                self.snap.sdkLinked = false
                self.snap.note = "NDI SDK 초기화 실패 · 수신 불가"
                self.publish()
                return
            }
            let hint = (nameHint?.isEmpty == false) ? nameHint! : self.sourceName
            self.recvNameHint = hint
            // 구도 미리보기 전용 lowest 대역. Camera 송출 본체와 분리.
            let recv = "RoninControl-preview".withCString { PhoneCamNdi_recvCreate($0, true) }
            guard let recv else {
                self.snap.receiving = false
                self.snap.note = "NDI recv 생성 실패"
                self.publish()
                return
            }
            self.recvRef = recv
            let connected = hint.withCString { PhoneCamNdi_recvConnectByNameContains(recv, $0, 6000) }
            self.snap.receiving = connected
            self.snap.sending = false
            self.snap.sdkLinked = true
            self.snap.note = connected
                ? "NDI 수신 · \(hint)"
                : "NDI 소스 미발견 · \(hint) · 멀티캐스트/같은 LAN 확인"
            self.publish()
            // 미발견이어도 루프 유지·재연결(끊김 불가).
            self.recvLoopRunning = true
            self.runRecvLoopLocked()
        }
    }

    func stopAll() {
        queue.async { [weak self] in
            guard let self else { return }
            self.wantSending = false
            self.wantRecording = false
            self.stopFrameWatchLocked()
            self.finishRecordingLocked(save: true)
            self.teardownCaptureLocked()
            self.destroySendLocked()
            self.stopRecvLocked()
            self.lastCaptureFrameAt = .distantPast
            self.snap.sending = false
            self.snap.receiving = false
            self.snap.recording = false
            self.snap.preview = nil
            self.snap.captureSession = nil
            self.snap.resolution = nil
            self.snap.fps = nil
            self.snap.note = "NDI 중지 · 제어/BLE 소켓과 무관"
            self.publish()
        }
    }

    private func publish() {
        onUI?(snap)
    }

    private var lastPublishedPreviewPortrait: Bool?
    private var lastRecvPortrait: Bool?

    private func publishThrottled() {
        let now = Date()
        // 기기 회전으로 프리뷰 각도·종횡비가 바뀌면 인터벌 무시 → 화면 즉시.
        let previewPortrait: Bool? = {
            guard let img = snap.preview else { return nil }
            return img.height > img.width
        }()
        let aspectChanged =
            previewPortrait != nil &&
            lastPublishedPreviewPortrait != nil &&
            previewPortrait != lastPublishedPreviewPortrait
        if !aspectChanged, now.timeIntervalSince(lastUIPublish) < 0.2 { return }
        lastUIPublish = now
        if let previewPortrait { lastPublishedPreviewPortrait = previewPortrait }
        publish()
    }

    private func startCaptureLocked() -> Bool {
        let session = AVCaptureSession()
        session.beginConfiguration()
        // 기본 1080p. 기종이 못 하면 720p → VGA 순으로 내린다.
        if session.canSetSessionPreset(.hd1920x1080) {
            session.sessionPreset = .hd1920x1080
        } else if session.canSetSessionPreset(.hd1280x720) {
            session.sessionPreset = .hd1280x720
        } else {
            session.sessionPreset = .vga640x480
        }
        guard
            let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
                ?? AVCaptureDevice.default(for: .video),
            let input = try? AVCaptureDeviceInput(device: device),
            session.canAddInput(input)
        else {
            session.commitConfiguration()
            return false
        }
        cameraDevice = device
        session.addInput(input)
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)
        ]
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(output) else {
            session.commitConfiguration()
            return false
        }
        session.addOutput(output)
        videoConnection = output.connection(with: .video)
        applyVideoOrientationLocked()
        session.commitConfiguration()
        session.startRunning()
        captureSession = session
        snap.captureSession = session
        installCaptureObserversLocked(session)
        publish()
        // 재시작 시 기본 1×로 돌아가므로 Control 줌 pending 복구.
        applyPendingZoomLocked()
        frameCountWindow = 0
        fpsWindowStarted = Date()
        return session.isRunning
    }

    /// OM 클램프 회전·앱 인터럽트 뒤 캡처가 멈추면 자동 재개.
    private func installCaptureObserversLocked(_ session: AVCaptureSession) {
        for o in captureObservers {
            NotificationCenter.default.removeObserver(o)
        }
        captureObservers.removeAll()
        let center = NotificationCenter.default
        let ended = center.addObserver(
            forName: AVCaptureSession.interruptionEndedNotification,
            object: session,
            queue: nil
        ) { [weak self] _ in
            self?.queue.async {
                guard let self, self.wantSending else { return }
                self.snap.note = "카메라 인터럽트 종료 · 재개"
                self.publish()
                self.ensureCaptureRunning()
            }
        }
        let runtime = center.addObserver(
            forName: AVCaptureSession.runtimeErrorNotification,
            object: session,
            queue: nil
        ) { [weak self] note in
            self?.queue.async {
                guard let self, self.wantSending else { return }
                let err = (note.userInfo?[AVCaptureSessionErrorKey] as? NSError)?.localizedDescription ?? "runtime"
                self.snap.note = "카메라 오류 · 재송출 · \(err)"
                self.publish()
                self.teardownCaptureLocked()
                self.startSending()
            }
        }
        let interrupted = center.addObserver(
            forName: AVCaptureSession.wasInterruptedNotification,
            object: session,
            queue: nil
        ) { [weak self] _ in
            self?.queue.async {
                guard let self else { return }
                // isRunning이 true로 남아 검정이 되는 경우가 많음 — 프레임 시각을 과거로 밀어 워치독이 잡게 함.
                self.lastCaptureFrameAt = Date().addingTimeInterval(-5)
                self.snap.note = "카메라 인터럽트 · 복구 예약"
                self.publish()
                for delay in [0.6, 1.8, 3.5] {
                    self.queue.asyncAfter(deadline: .now() + delay) { [weak self] in
                        guard let self, self.wantSending else { return }
                        if self.captureNeedsForceRestartLocked() {
                            self.forceRestartCaptureLocked(reason: "인터럽트 후 프레임 없음 · 재송출")
                        }
                    }
                }
            }
        }
        captureObservers = [ended, runtime, interrupted]
    }

    /// 캡처(추적 버퍼) 각도. 미리보기 레이어가 쓰는 각도가 있으면 그걸 따르고, 없으면 UI 방향.
    /// 미리보기 레이어 자체는 여기서 돌리지 않음. 송출 `sendPortrait`와 분리.
    /// landscapeLeft=180 · landscapeRight=0 — 둘 다 “눈과 같게”(한쪽만 뒤집힘 방지).
    private func applyVideoOrientationLocked() {
        guard let conn = videoConnection else { return }
        let angle = previewRotationAngleCached ?? interfaceRotationAngleCached
        if #available(iOS 17.0, *) {
            if conn.isVideoRotationAngleSupported(angle) {
                if abs(conn.videoRotationAngle - angle) > 0.5 {
                    conn.videoRotationAngle = angle
                }
                applyPendingZoomLocked()
                return
            }
        }
        // 실행 중 변경 가능. 세션을 멈췄다 켜면 로컬 미리보기가 멈추고 검게 됨.
        if conn.isVideoOrientationSupported, conn.videoOrientation != Self.videoOrientation(forAngle: angle) {
            conn.videoOrientation = Self.videoOrientation(forAngle: angle)
        }
        applyPendingZoomLocked()
    }

    /// 백 카메라 기준 각도: 세로90 · 오른가로0 · 왼가로180 · 역세로270.
    private var interfaceRotationAngleCached: CGFloat = 90
    /// 미리보기 RotationCoordinator가 실제로 적용한 각도. nil이면 UI 방향.
    private var previewRotationAngleCached: CGFloat?

    private static func videoOrientation(forAngle angle: CGFloat) -> AVCaptureVideoOrientation {
        switch Int(angle.rounded()) {
        case 0: return .landscapeRight
        case 180: return .landscapeLeft
        case 270: return .portraitUpsideDown
        default: return .portrait
        }
    }

    #if canImport(UIKit) && !os(macOS)
    private static func rotationAngle(from orient: UIInterfaceOrientation) -> CGFloat {
        switch orient {
        case .landscapeRight: return 0
        case .landscapeLeft: return 180
        case .portraitUpsideDown: return 270
        default: return 90
        }
    }
    #endif

    /// 확정된 UI 방향만. unknown·bounds 추측으로 좌/우 가로를 섞지 않음(플리커·뒤집힘 원인).
    /// 메인 스레드에서만 호출.
    fileprivate static func settledInterfaceAngle(keeping previous: CGFloat) -> CGFloat? {
        #if canImport(UIKit) && !os(macOS)
        for scene in UIApplication.shared.connectedScenes {
            guard let win = scene as? UIWindowScene else { continue }
            let o = win.interfaceOrientation
            if o != .unknown {
                return rotationAngle(from: o)
            }
        }
        // scene 없으면 세로/가로만 bounds로. 가로는 좌·우를 모름 → 이전 가로 유지.
        let portraitByBounds = UIScreen.main.bounds.height >= UIScreen.main.bounds.width
        if portraitByBounds { return 90 }
        if abs(previous - 0) < 0.5 || abs(previous - 180) < 0.5 { return previous }
        return nil
        #else
        return nil
        #endif
    }

    /// UI가 실제로 돈 방향(scene 기준)을 캡처에 바로 적용. 디바운스 없음 —
    /// scene 방향은 지원 방향 중 확정값만 주므로 중간값(눕힘·뒤집힘)이 없음.
    func setInterfaceAngle(_ angle: CGFloat) {
        queue.async { [weak self] in
            guard let self else { return }
            if abs(self.interfaceRotationAngleCached - angle) < 0.5 { return }
            self.interfaceRotationAngleCached = angle
            // 미리보기 각도가 아직 없으면 UI 방향으로 캡처. 있으면 미리보기 기준 유지.
            if self.previewRotationAngleCached == nil {
                self.applyVideoOrientationLocked()
            }
        }
    }

    /// 미리보기 레이어가 적용한 각도. UI orientation과 갈라지면 추적 버퍼는 이 값을 씀.
    func setPreviewRotationAngle(_ angle: CGFloat) {
        queue.async { [weak self] in
            guard let self else { return }
            if let prev = self.previewRotationAngleCached, abs(prev - angle) < 0.5 { return }
            self.previewRotationAngleCached = angle
            self.applyVideoOrientationLocked()
        }
    }

    private func teardownCaptureLocked() {
        for o in captureObservers {
            NotificationCenter.default.removeObserver(o)
        }
        captureObservers.removeAll()
        captureSession?.stopRunning()
        captureSession = nil
        snap.captureSession = nil
        cameraDevice = nil
        videoConnection = nil
        sendTier = 0
        adaptBadStreak = 0
        adaptGoodStreak = 0
        if let scaleBGRA {
            scaleBGRA.deallocate()
            self.scaleBGRA = nil
            scaleBGRABytes = 0
        }
        if let rotateBGRA {
            rotateBGRA.deallocate()
            self.rotateBGRA = nil
            rotateBGRABytes = 0
        }
    }

    private func tierName(_ tier: Int) -> String {
        switch tier {
        case 1: return "720p"
        case 2: return "480p"
        default: return "1080p"
        }
    }

    private func tierMaxLong(_ tier: Int) -> Int {
        switch tier {
        case 1: return 1280
        case 2: return 854
        default: return 1920
        }
    }

    /// 송출 FPS로 단계 조절. 기본 720p, 나쁘면 바로 480, 좋아지면 천천히 복귀.
    private func evaluateSendAdaptLocked(fps: Double) {
        let congested = fps < 22
        let healthy = fps >= 26
        if congested {
            adaptBadStreak += 1
            adaptGoodStreak = 0
            if adaptBadStreak >= 1, sendTier < 2 {
                sendTier += 1
                adaptBadStreak = 0
                snap.note = "NDI 적응 ↓\(tierName(sendTier)) · 끊김방지"
            }
        } else if healthy {
            adaptGoodStreak += 1
            adaptBadStreak = 0
            if adaptGoodStreak >= 8, sendTier > 0 {
                sendTier -= 1
                adaptGoodStreak = 0
                snap.note = "NDI 적응 ↑\(tierName(sendTier))"
            }
        } else {
            adaptBadStreak = 0
            adaptGoodStreak = 0
        }
    }

    /// BGRA 최근접 축소. 필요 없으면 nil(원본 사용).
    private func downscaleBGRAIfNeeded(
        src: UnsafePointer<UInt8>,
        width: Int,
        height: Int,
        stride: Int,
        tier: Int
    ) -> (ptr: UnsafePointer<UInt8>, w: Int, h: Int, stride: Int)? {
        guard tier > 0 else { return nil }
        let maxLong = tierMaxLong(tier)
        let longEdge = max(width, height)
        guard longEdge > maxLong else { return nil }
        let scale = CGFloat(maxLong) / CGFloat(longEdge)
        var nw = (Int(CGFloat(width) * scale) / 2) * 2
        var nh = (Int(CGFloat(height) * scale) / 2) * 2
        nw = max(2, nw)
        nh = max(2, nh)
        let dstStride = nw * 4
        let need = dstStride * nh
        if scaleBGRA == nil || scaleBGRABytes < need {
            scaleBGRA?.deallocate()
            scaleBGRA = UnsafeMutablePointer<UInt8>.allocate(capacity: need)
            scaleBGRABytes = need
        }
        guard let dst = scaleBGRA else { return nil }
        for y in 0..<nh {
            let sy = (y * height) / nh
            let dstRow = dst.advanced(by: y * dstStride)
            let srcRow = src.advanced(by: sy * stride)
            for x in 0..<nw {
                let sx = (x * width) / nw
                let di = x * 4
                let si = sx * 4
                dstRow[di] = srcRow[si]
                dstRow[di + 1] = srcRow[si + 1]
                dstRow[di + 2] = srcRow[si + 2]
                dstRow[di + 3] = srcRow[si + 3]
            }
        }
        return (UnsafePointer(dst), nw, nh, dstStride)
    }

    /// 캡처 재시작·방향 변경 뒤에도 복구할 줌(1…).
    private var pendingZoomFactor: CGFloat = 1

    /// 디지털 줌. 캡처 전이면 pending만 저장 → startCapture 후 재적용.
    func setZoom(_ factor: CGFloat, done: @escaping (CGFloat, CGFloat) -> Void) {
        queue.async {
            let want = max(1, min(6, factor))
            self.pendingZoomFactor = want
            guard let device = self.cameraDevice else {
                // 송출 전·재구성 중 — 나중에 applyPendingZoomLocked.
                done(want, 6)
                return
            }
            #if os(macOS)
            // 맥 카메라에는 줌 기능이 없다.
            done(1, 1)
            #else
            let applied = self.applyZoomLocked(want, device: device)
            let maxZ = min(device.activeFormat.videoMaxZoomFactor, 6)
            done(applied, max(1, maxZ))
            #endif
        }
    }

    #if !os(macOS)
    @discardableResult
    private func applyZoomLocked(_ factor: CGFloat, device: AVCaptureDevice) -> CGFloat {
        // activeFormat.max만 쓰면 일부 기기·프리셋에서 1×로 굳어 줌 무반응.
        let formatMax = device.activeFormat.videoMaxZoomFactor
        let deviceMax: CGFloat = {
            if #available(iOS 15.0, *) {
                return device.maxAvailableVideoZoomFactor
            }
            return formatMax
        }()
        let maxZ = min(max(formatMax, deviceMax), 6)
        let z = max(1, min(max(1, maxZ), factor))
        do {
            try device.lockForConfiguration()
            if device.isRampingVideoZoom { device.cancelVideoZoomRamp() }
            device.videoZoomFactor = z
            device.unlockForConfiguration()
            pendingZoomFactor = z
            return device.videoZoomFactor
        } catch {
            // 잠금 실패 시 한 틱 뒤 재시도(송출 재구성 직후).
            let want = z
            queue.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                guard let self, let dev = self.cameraDevice else { return }
                _ = self.applyZoomLocked(want, device: dev)
            }
            return device.videoZoomFactor
        }
    }
    #endif

    private func applyPendingZoomLocked() {
        #if !os(macOS)
        guard let device = cameraDevice else { return }
        guard pendingZoomFactor > 1.001 else { return }
        _ = applyZoomLocked(pendingZoomFactor, device: device)
        #endif
    }

    private func destroySendLocked() {
        if let send = sendRef {
            PhoneCamNdi_sendDestroy(send)
        }
        sendRef = nil
    }

    private func destroyRecvLocked() {
        if let recv = recvRef {
            PhoneCamNdi_recvDestroy(recv)
        }
        recvRef = nil
    }

    private func stopRecvLocked() {
        recvLoopRunning = false
        destroyRecvLocked()
    }

    private func clearPreviewLocked(note: String) {
        snap.preview = nil
        snap.receiving = false
        snap.resolution = nil
        snap.fps = nil
        snap.note = note
        publish()
    }

    /// Control: 카메라 TCP가 끊기면 NDI 무프레임 판정을 기다리지 않고 바로 비움. 프레임이 다시 오면 다시 그림.
    func clearReceivedPreview(note: String) {
        queue.async { [weak self] in
            guard let self, self.recvRef != nil, self.snap.preview != nil else { return }
            self.clearPreviewLocked(note: note)
        }
    }

    private func runRecvLoopLocked() {
        var skip = 0
        var lastFrameAt = Date()
        while recvLoopRunning {
            guard let recv = recvRef else { break }
            var data: UnsafeMutablePointer<UInt8>?
            var w: Int32 = 0
            var h: Int32 = 0
            var stride: Int32 = 0
            // 구도만: 타임아웃 짧게, 프레임 일부 스킵.
            let ok = PhoneCamNdi_recvCaptureBGRA(recv, &data, &w, &h, &stride, 40)
            if !ok || data == nil {
                let now = Date()
                // 1초 무프레임 → 마지막 프레임을 남기지 않음(잔상 금지).
                if snap.preview != nil, now.timeIntervalSince(lastFrameAt) >= 1.0 {
                    clearPreviewLocked(note: "NDI 신호 없음 · \(recvNameHint)")
                }
                // 죽은 이름에 재연결하지 않음 — Control 칸이 receiving=false를 보고 비움.
                if now.timeIntervalSince(lastFrameAt) >= 2.0, snap.receiving {
                    snap.receiving = false
                    snap.note = "NDI 신호 없음 · \(recvNameHint)"
                    publish()
                }
                continue
            }
            guard let data else { continue }
            lastFrameAt = Date()
            snap.receiving = true
            // 카메라가 가로↔세로 송출을 바꾸면 첫 프레임을 건너뛰지 않고 바로 화면에.
            let framePortrait = h > w
            let aspectChanged = framePortrait != lastRecvPortrait
            skip += 1
            if !aspectChanged, skip % 2 != 0 {
                free(data)
                continue
            }
            let image = Self.makeCGImage(bgra: data, width: Int(w), height: Int(h), stride: Int(stride))
            // PTZ 로컬 추적: 수신 BGRA → 픽셀버퍼(캡처 추적과 같은 훅).
            if let handler = onRecvFrame, skip % 2 == 0,
               let pb = Self.makePixelBuffer(bgra: data, width: Int(w), height: Int(h), stride: Int(stride)) {
                handler(pb, framePortrait)
            }
            free(data)
            tickFpsLocked()
            snap.resolution = "\(w)×\(h) · 구도"
            snap.fps = measuredFps.map { String(format: "%.0f", $0) }
            if let image {
                snap.preview = image
                lastRecvPortrait = framePortrait
            }
            // UI ~8fps. 송출과 무관.
            let now = Date()
            if aspectChanged || now.timeIntervalSince(lastUIPublish) >= 0.12 {
                lastUIPublish = now
                publish()
            }
        }
    }

    private func tickFpsLocked() {
        frameCountWindow += 1
        let elapsed = Date().timeIntervalSince(fpsWindowStarted)
        if elapsed >= 1.0 {
            measuredFps = Double(frameCountWindow) / elapsed
            frameCountWindow = 0
            fpsWindowStarted = Date()
        }
    }

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        // sendRef가 없어도 프레임 심박·추적은 유지(TF83: send 없으면 샘플 전부 검정+미추종).
        lastCaptureFrameAt = Date()
        guard let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        tickFpsLocked()
        let w = CVPixelBufferGetWidth(pb)
        let h = CVPixelBufferGetHeight(pb)
        // 피사체 추적: NDI 송출 실패와 분리 — 캡처만 살아 있으면 aim 유지.
        if frameCountWindow % 2 == 0 {
            onCaptureFrame?(pb, h > w)
        }
        guard let send = sendRef else { return }
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return }
        let stride = CVPixelBufferGetBytesPerRow(pb)
        let ptr = base.assumingMemoryBound(to: UInt8.self)
        let now = Date()
        if now.timeIntervalSince(lastAdaptEval) >= 1.0, let fps = measuredFps {
            lastAdaptEval = now
            evaluateSendAdaptLocked(fps: fps)
        }
        // 실측 FPS에 가깝게. 고정 30/1만 쓰면 수신이 어긋날 수 있음.
        let fpsN = Int32(max(15, min(60, Int((measuredFps ?? 30).rounded()))))
        let tier = sendTier
        // 프리뷰 = 캡처 그대로(기기 방향). 송출만 sendPortrait에 맞춰 회전.
        var workPtr: UnsafePointer<UInt8> = UnsafePointer(ptr)
        var workW = w
        var workH = h
        var workStride = stride
        let bufPortrait = workH > workW
        if sendPortrait != bufPortrait,
           let rotated = rotateBGRA90CW(src: workPtr, width: workW, height: workH, stride: workStride) {
            workPtr = rotated.ptr
            workW = rotated.w
            workH = rotated.h
            workStride = rotated.stride
        }
        let sendW: Int
        let sendH: Int
        let sendStride: Int
        let sendPtr: UnsafePointer<UInt8>
        if let scaled = downscaleBGRAIfNeeded(src: workPtr, width: workW, height: workH, stride: workStride, tier: tier) {
            sendPtr = scaled.ptr
            sendW = scaled.w
            sendH = scaled.h
            sendStride = scaled.stride
        } else {
            sendPtr = workPtr
            sendW = workW
            sendH = workH
            sendStride = workStride
        }
        PhoneCamNdi_sendBGRA(send, sendPtr, Int32(sendW), Int32(sendH), Int32(sendStride), fpsN, 1)
        if wantRecording {
            appendRecordingLocked(pixelBuffer: pb, sampleBuffer: sampleBuffer)
        }
        snap.sending = true
        snap.recording = wantRecording && assetWriter != nil
        let tierTag = tier > 0 ? " →\(tierName(tier))적응" : ""
        let orientTag = sendPortrait ? "세로송출" : "가로송출"
        snap.resolution = "\(sendW)×\(sendH) · \(orientTag)\(tierTag)"
        snap.fps = measuredFps.map { String(format: "%.0f", $0) }
        let recTag = snap.recording ? " · REC" : ""
        snap.note = "NDI 송출 중 · \(sourceName) · \(sendW)×\(sendH) · \(orientTag)\(tierTag)\(recTag)"
        // 화면 라이브뷰는 미리보기 레이어. 이 이미지는 스틸 저장용(기기 방향 버퍼 · 송출 회전 전).
        if frameCountWindow % 8 == 0 {
            snap.preview = Self.makeCGImage(bgra: UnsafeMutablePointer(mutating: ptr), width: w, height: h, stride: stride)
        }
        publishThrottled()
    }

    /// BGRA 90° 시계방향. 송출 가로↔세로만.
    private var rotateBGRA: UnsafeMutablePointer<UInt8>?
    private var rotateBGRABytes = 0

    private func rotateBGRA90CW(
        src: UnsafePointer<UInt8>,
        width: Int,
        height: Int,
        stride: Int
    ) -> (ptr: UnsafePointer<UInt8>, w: Int, h: Int, stride: Int)? {
        let nw = height
        let nh = width
        let dstStride = nw * 4
        let need = dstStride * nh
        if rotateBGRA == nil || rotateBGRABytes < need {
            rotateBGRA?.deallocate()
            rotateBGRA = UnsafeMutablePointer<UInt8>.allocate(capacity: need)
            rotateBGRABytes = need
        }
        guard let dst = rotateBGRA else { return nil }
        for y in 0..<height {
            let srcRow = src.advanced(by: y * stride)
            for x in 0..<width {
                let di = ((x * nw) + (height - 1 - y)) * 4
                let si = x * 4
                dst[di] = srcRow[si]
                dst[di + 1] = srcRow[si + 1]
                dst[di + 2] = srcRow[si + 2]
                dst[di + 3] = srcRow[si + 3]
            }
        }
        return (UnsafePointer(dst), nw, nh, dstStride)
    }

    private func beginRecordingLocked() {
        finishRecordingLocked(save: false)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("RoninPhoneCam_\(Int(Date().timeIntervalSince1970)).mp4")
        do {
            let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
            let settings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.hevc,
                AVVideoWidthKey: 1280,
                AVVideoHeightKey: 720,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: 8_000_000,
                    AVVideoExpectedSourceFrameRateKey: 30
                ]
            ]
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
            input.expectsMediaDataInRealTime = true
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(
                assetWriterInput: input,
                sourcePixelBufferAttributes: [
                    kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)
                ]
            )
            guard writer.canAdd(input) else {
                snap.note = "REC 실패 · writer input"
                publish()
                return
            }
            writer.add(input)
            guard writer.startWriting() else {
                snap.note = "REC 실패 · \(writer.error?.localizedDescription ?? "writer")"
                publish()
                return
            }
            assetWriter = writer
            assetInput = input
            pixelAdaptor = adaptor
            recordURL = url
            recordStarted = false
            snap.recording = true
            snap.note = "REC · 앨범 저장 중 · 송출 유지"
            publish()
        } catch {
            snap.note = "REC 실패 · \(error.localizedDescription)"
            publish()
        }
    }

    private func appendRecordingLocked(pixelBuffer: CVPixelBuffer, sampleBuffer: CMSampleBuffer) {
        guard let writer = assetWriter, let input = assetInput, let adaptor = pixelAdaptor else {
            beginRecordingLocked()
            return
        }
        let t = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        if !recordStarted {
            writer.startSession(atSourceTime: t)
            recordStarted = true
        }
        guard input.isReadyForMoreMediaData else { return }
        _ = adaptor.append(pixelBuffer, withPresentationTime: t)
    }

    private func finishRecordingLocked(save: Bool = true) {
        guard let writer = assetWriter else {
            snap.recording = false
            return
        }
        let url = recordURL
        assetInput?.markAsFinished()
        writer.finishWriting { [weak self] in
            self?.queue.async {
                guard let self else { return }
                self.assetWriter = nil
                self.assetInput = nil
                self.pixelAdaptor = nil
                self.recordURL = nil
                self.recordStarted = false
                self.snap.recording = false
                if save, writer.status == .completed, let url {
                    #if canImport(UIKit) && !os(macOS)
                    UISaveVideoAtPathToSavedPhotosAlbum(url.path, nil, nil, nil)
                    self.snap.note = "REC 저장 · 앨범 · 송출 유지"
                    // 앨범 복사 후 임시파일 삭제(바로 지우면 저장 실패).
                    self.queue.asyncAfter(deadline: .now() + 8) {
                        try? FileManager.default.removeItem(at: url)
                    }
                    #else
                    self.snap.note = "REC 저장 · \(url.lastPathComponent)"
                    #endif
                } else if save {
                    self.snap.note = "REC 저장 실패 · \(writer.error?.localizedDescription ?? "status")"
                    if let url { try? FileManager.default.removeItem(at: url) }
                } else if let url {
                    try? FileManager.default.removeItem(at: url)
                }
                self.publish()
            }
        }
        assetWriter = nil
        assetInput = nil
        pixelAdaptor = nil
        recordURL = nil
        recordStarted = false
    }

    private static func makeCGImage(bgra: UnsafePointer<UInt8>, width: Int, height: Int, stride: Int) -> CGImage? {
        guard width > 0, height > 0, stride >= width * 4 else { return nil }
        let cs = CGColorSpaceCreateDeviceRGB()
        // 미리보기용 복사(원본 버퍼가 곧 unlock됨).
        let bytes = stride * height
        let copy = UnsafeMutablePointer<UInt8>.allocate(capacity: bytes)
        copy.assign(from: bgra, count: bytes)
        defer { copy.deallocate() }
        guard let ctx = CGContext(
            data: copy,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: stride,
            space: cs,
            bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        ) else { return nil }
        return ctx.makeImage()
    }

    /// NDI 수신 BGRA → Vision용 픽셀버퍼(복사). 실패 시 nil.
    private static func makePixelBuffer(bgra: UnsafePointer<UInt8>, width: Int, height: Int, stride: Int) -> CVPixelBuffer? {
        guard width > 0, height > 0, stride >= width * 4 else { return nil }
        var buf: CVPixelBuffer?
        let attrs: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true
        ]
        let st = CVPixelBufferCreate(
            nil, width, height, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &buf
        )
        guard st == kCVReturnSuccess, let pb = buf else { return nil }
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return nil }
        let dstStride = CVPixelBufferGetBytesPerRow(pb)
        let dst = base.assumingMemoryBound(to: UInt8.self)
        for y in 0..<height {
            let srcRow = bgra.advanced(by: y * stride)
            let dstRow = dst.advanced(by: y * dstStride)
            dstRow.update(from: srcRow, count: width * 4)
        }
        return pb
    }
}
