import Foundation

/// NDI 송출·수신 **자리**.
/// 제어 TCP·Host·BLE Write와 스레드·소켓 공유 금지. SDK 미연동. soft/hard·해상도/FPS 「된다」 금지.
@MainActor
final class PhoneCamNdiBridge: ObservableObject {
    @Published private(set) var sourceName: String
    @Published private(set) var sending = false
    @Published private(set) var note = "NDI SDK 미연동 · 자리만"
    @Published private(set) var resolutionText: String? = nil
    @Published private(set) var fpsText: String? = nil

    static let isolationNote = "NDI≠control/Heartbeat/BLE Write · queue/socket 분리"
    static let queueLabel = PhoneCamProto.ndiQueueLabel
    /// 카메라 폰 앱 표시명(문서·TF용).
    static let appDisplayName = "NDI Mobile Camera"

    init(deviceId: String) {
        sourceName = "NDIMobileCamera-\(deviceId)"
    }

    func startPlaceholder() {
        sending = false
        resolutionText = nil
        fpsText = nil
        note = "NDI SDK 미연동 · 이름만 \(sourceName) · \(Self.isolationNote)"
    }

    func stop() {
        sending = false
        resolutionText = nil
        fpsText = nil
        note = "NDI 중지(자리) · 제어/BLE 소켓과 무관"
    }
}
