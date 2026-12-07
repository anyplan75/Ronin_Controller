import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// CompatibleNavigation 은 PhoneCam/PhoneCamNavigation.swift (공유).

/// 실행 기기·OS를 한 줄로 적습니다. 구형 iPad 문제 추적에 씁니다.
enum DeviceBootLog {
    static var line: String {
        #if os(iOS)
        return "기기 \(machineIdentifier) · \(UIDevice.current.model) · iOS \(UIDevice.current.systemVersion)"
        #elseif os(macOS)
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "기기 Mac · macOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
        #else
        return "기기 알 수 없음"
        #endif
    }

    static var machineIdentifier: String {
        var sys = utsname()
        uname(&sys)
        return withUnsafePointer(to: &sys.machine) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) }
        }
    }
}
