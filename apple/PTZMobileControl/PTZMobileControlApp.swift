import SwiftUI

/// PTZ 전용 컨트롤러 앱: PTZ Mobile Control (iPad 가로 기준 · Mac).
/// 번들 com.anyplan75.PTZMobileControl.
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
