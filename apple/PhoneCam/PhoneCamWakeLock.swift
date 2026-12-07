import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// 폰 측 화면 유지·라이브 딤/블랙아웃. 제어 소켓·NDI와 분리된 단순 헬퍼.
/// 블랙아웃 = WakeLock ON + 최저 밝기(가능하면). 송출(NDI 자리)은 끄지 않음.
@MainActor
final class PhoneCamWakeLock: ObservableObject {
    @Published private(set) var awake = false
    @Published private(set) var blackout = false
    @Published private(set) var note = "화면잠금 대기"
    /// 블랙아웃 직전 밝기(복원용). UIKit 없으면 nil.
    private var savedBrightness: CGFloat?

    func setWake(_ on: Bool) {
        awake = on
        #if canImport(UIKit) && !os(macOS)
        UIApplication.shared.isIdleTimerDisabled = on
        #endif
        if on {
            note = blackout ? "깨움 · 블랙아웃" : "깨움 · 화면유지"
        } else if !blackout {
            note = "화면잠금 허용"
        }
    }

    /// 라이브 딤/블랙아웃. NDI 송출 자리는 건드리지 않음(호스트가 유지).
    func setBlackout(_ on: Bool) {
        if on {
            #if canImport(UIKit) && !os(macOS)
            if savedBrightness == nil {
                savedBrightness = UIScreen.main.brightness
            }
            // 최저 밝기. 완전 0은 일부 기기에서 복원이 까다로워 아주 작은 값.
            UIScreen.main.brightness = 0.01
            #endif
            blackout = true
            setWake(true)
            note = "블랙아웃 · 최저밝기 · 송출유지"
        } else {
            blackout = false
            #if canImport(UIKit) && !os(macOS)
            if let b = savedBrightness {
                UIScreen.main.brightness = b
            }
            savedBrightness = nil
            #endif
            note = awake ? "깨움 · 블랙아웃 해제" : "블랙아웃 해제"
        }
    }
}
