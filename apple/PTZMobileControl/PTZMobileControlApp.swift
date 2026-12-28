import SwiftUI

/// PTZ 전용 컨트롤러 앱: Smart Control - PTZ (iPad 가로 기준 · Mac). 예전 이름은 PTZ Mobile Control.
/// 번들 com.anyplan75.PTZMobileControl(업데이트 설치·저장값 유지를 위해 예전 그대로).
/// Osmo BLE·폰캠 TCP는 쓰지 않음. NDI 미리보기 + Visca 팬·틸트·줌 + 로컬 피사체 추적.
@main
struct PTZMobileControlApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor(PhoneCamOrientationAppDelegate.self) private var orientationDelegate
    #endif

    var body: some Scene {
        WindowGroup {
            NdiControlRootView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        #if os(macOS)
        .defaultSize(width: 1440, height: 900)
        .windowResizability(.contentMinSize)
        #endif
    }
}

/// 화면에 보이는 제목. 기기 찾기·통신·저장에는 쓰지 않는다. 글자는 Support/PTZMobileControl-Info.plist 에서 바꾼다.
enum SmartAppName {
    static let title = Bundle.main.object(forInfoDictionaryKey: "SmartAppTitle") as? String ?? ""
}
