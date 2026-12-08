import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// iOS 15에서도 Navigation을 열 수 있게 맞춥니다. iOS 16+ 는 NavigationStack.
/// (PhoneCam 공유 파일을 RoninControl 타깃에서 빼면서 여기로 옮김)
struct CompatibleNavigation<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        if #available(iOS 16.0, macOS 13.0, *) {
            NavigationStack { content() }
        } else {
            NavigationView { content() }
            #if os(iOS)
                .navigationViewStyle(.stack)
            #endif
        }
    }
}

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
