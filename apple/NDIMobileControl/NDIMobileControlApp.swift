import SwiftUI

/// 별도 컨트롤러 앱: Smart Control - OZMO (Mac / iPad / iPhone). 예전 이름은 NDI Mobile Control.
/// 번들 com.anyplan75.NDIMobileControl(업데이트 설치·저장값 유지를 위해 예전 그대로). 카메라 호스트는 NDI Mobile Camera.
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

/// 화면에 보이는 제목. 기기 찾기·통신·저장에는 쓰지 않는다. 글자는 Support/NDIMobileControl-Info.plist 에서 바꾼다.
enum SmartAppName {
    static let title = Bundle.main.object(forInfoDictionaryKey: "SmartAppTitle") as? String ?? ""
}
