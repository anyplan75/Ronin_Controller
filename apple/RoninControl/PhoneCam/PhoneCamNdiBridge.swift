import Foundation

/// NDI 송출·수신 자리. 제어 TCP/BLE 와 스레드·소켓을 공유하지 않습니다.
/// MVP: SDK 없음. 이름만 보관. 「된다」로 쓰지 말 것.
@MainActor
final class PhoneCamNdiBridge: ObservableObject {
    @Published private(set) var sourceName: String
    @Published private(set) var sending = false
    @Published private(set) var note = "NDI SDK 미연동 · 자리만"

    init(deviceId: String) {
        sourceName = "RoninPhoneCam-\(deviceId)"
    }

    func startPlaceholder() {
        sending = false
        note = "NDI SDK 미연동 · 이름만 \(sourceName)"
    }

    func stop() {
        sending = false
        note = "NDI 중지(자리)"
    }
}
