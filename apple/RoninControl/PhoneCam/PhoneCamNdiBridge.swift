import Foundation

/// NDI 송출·수신 **자리**.
/// 규칙(가드):
/// - 제어 TCP(`PhoneCamProto.controlQueueLabel`)·Host 큐·BLE write 루프와 **스레드·소켓 공유 금지**
/// - Heartbeat ping/pong·ctrl JSON을 이 타입이 보내거나 받지 않음
/// - 블랙아웃/WakeLock은 화면만. 이 브릿지의 `sending`/이름을 끄지 않음
/// MVP: SDK 없음. 이름만 보관. soft/hard·실수신 「된다」 금지.
@MainActor
final class PhoneCamNdiBridge: ObservableObject {
    @Published private(set) var sourceName: String
    @Published private(set) var sending = false
    @Published private(set) var note = "NDI SDK 미연동 · 자리만"

    /// 제어 큐 라벨을 절대 쓰지 않는다는 문서용 상수(시험이 문자열 검사).
    static let isolationNote = "NDI≠control/Heartbeat · queue/socket 분리"

    init(deviceId: String) {
        sourceName = "RoninPhoneCam-\(deviceId)"
    }

    func startPlaceholder() {
        // SDK 자리: 송출 시작을 「된다」로 쓰지 않음. sending=false 유지.
        sending = false
        note = "NDI SDK 미연동 · 이름만 \(sourceName) · \(Self.isolationNote)"
    }

    func stop() {
        sending = false
        note = "NDI 중지(자리) · 제어 소켓과 무관"
    }
}
