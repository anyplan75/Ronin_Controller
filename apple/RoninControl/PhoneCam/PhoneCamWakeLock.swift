import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// 폰 측 화면 유지·블랙아웃 플래그. 제어 소켓과 분리된 단순 헬퍼.
@MainActor
final class PhoneCamWakeLock: ObservableObject {
    @Published private(set) var awake = false
    @Published private(set) var blackout = false

    func setWake(_ on: Bool) {
        awake = on
        #if canImport(UIKit) && !os(macOS)
        UIApplication.shared.isIdleTimerDisabled = on
        #endif
    }

    func setBlackout(_ on: Bool) {
        blackout = on
        if on { setWake(true) }
    }
}
