import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Control 화면 크롬 분기. 아이폰(세로 1칸)과 맥·iPad(3열)을 섞지 않는다.
enum NdiControlLayoutChrome: Equatable {
    /// iPhone: 탭 1칸 + 세로 압축 레이아웃
    case phonePortrait
    /// Mac / iPad: 카메라 3열 동시 제어
    case desktopThreeCam

    static var current: NdiControlLayoutChrome {
        #if os(iOS)
        if UIDevice.current.userInterfaceIdiom == .phone {
            return .phonePortrait
        }
        #endif
        return .desktopThreeCam
    }

    var isPhonePortrait: Bool { self == .phonePortrait }
}

private struct NdiControlLayoutChromeKey: EnvironmentKey {
    static let defaultValue: NdiControlLayoutChrome = .desktopThreeCam
}

extension EnvironmentValues {
    var ndiControlLayoutChrome: NdiControlLayoutChrome {
        get { self[NdiControlLayoutChromeKey.self] }
        set { self[NdiControlLayoutChromeKey.self] = newValue }
    }
}
