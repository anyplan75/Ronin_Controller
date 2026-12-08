import SwiftUI

/// ASC/TestFlight 별도 앱: NDI Mobile Camera (카메라 폰 호스트).
/// 번들 com.anyplan75.NDIMobileCamera. 컨트롤러는 NDI Mobile Control.
@main
struct NDIMobileCameraApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor(PhoneCamOrientationAppDelegate.self) private var orientationDelegate
    #endif

    var body: some Scene {
        WindowGroup {
            NDIMobileCameraHostScreen()
        }
    }
}
