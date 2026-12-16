import SwiftUI

/// 별도 컨트롤러 앱: NDI Mobile Control (Mac / iPad / iPhone).
/// 번들 com.anyplan75.NDIMobileControl. 카메라 호스트는 NDI Mobile Camera.
@main
struct NDIMobileControlApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor(PhoneCamOrientationAppDelegate.self) private var orientationDelegate
    #endif

    var body: some Scene {
        WindowGroup {
            NdiControlRootView()
                // 맥·iPad: 창/화면 가로 100%(좌우 검은 여백 방지). 아이폰 분기는 Root 내부 chrome.
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        #if os(macOS)
        .defaultSize(width: 1440, height: 900)
        .windowResizability(.contentMinSize)
        #endif
    }
}
