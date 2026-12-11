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
        }
        #if os(macOS)
        .defaultSize(width: 1280, height: 800)
        #endif
    }
}
