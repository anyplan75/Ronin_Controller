import SwiftUI

/// Smart Control - RONIN: 로닌 RS2·SC 전용 조종 앱(맥·아이패드·아이폰).
/// 조명·고프로·PTZ·NDI 영상은 넣지 않습니다. 보드 명령 코드는 RoninControl 과 같은 파일을 씁니다.
@main
struct SmartControlRoninApp: App {
    @StateObject private var desk: RoninDesk

    init() {
        // 보드 펌웨어 올리기는 RoninControl 이 맡습니다. 이 앱은 조종만 합니다.
        BoardOta.uploadsEnabled = false
        _desk = StateObject(wrappedValue: RoninDesk())
    }

    var body: some Scene {
        WindowGroup("Smart Control - RONIN") {
            RoninControlRootView(desk: desk)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                #if os(macOS)
                .frame(minWidth: 1000, minHeight: 680)
                #endif
        }
        #if os(macOS)
        .defaultSize(width: 1440, height: 900)
        .windowResizability(.contentMinSize)
        #endif
    }
}
