import SwiftUI

/// ASC/TestFlight 별도 앱: NDI Mobile Camera (카메라 폰 호스트).
/// 번들 com.anyplan75.NDIMobileCamera. 컨트롤러는 Smart Control - OZMO(예전 이름 NDI Mobile Control).
/// 화면 방향은 사용자가 기기를 돌림 — UI orientation 강제 없음.
@main
struct NDIMobileCameraApp: App {
    var body: some Scene {
        WindowGroup {
            NDIMobileCameraHostScreen()
        }
    }
}
