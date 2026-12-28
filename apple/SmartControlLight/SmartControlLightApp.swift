import SwiftUI
import UIKit

/// Smart Control - LIGHT: 울란지 조명 두 대의 리모컨(아이폰 전용).
/// 폰 → 와이파이 → S3 보드 → 블루투스 → 조명 길만 씁니다. 폰이 조명에 직접 붙지 않습니다.
@main
struct SmartControlLightApp: App {
    @StateObject private var desk = LightDesk()
    @Environment(\.scenePhase) private var scenePhase

    /// 앱 이름은 `Support/SmartControlLight-Info.plist` 에서만 바꿉니다.
    static let title = Bundle.main.object(forInfoDictionaryKey: "SmartAppTitle") as? String ?? ""

    var body: some Scene {
        WindowGroup {
            LightRootView(desk: desk)
                .onAppear { follow(scenePhase) }
                .onChange(of: scenePhase) { follow($0) }
        }
    }

    /// 알림 센터를 잠깐 내리는 정도로는 끊지 않고, 앱이 뒤로 갈 때만 끊습니다. 조명은 그대로입니다.
    private func follow(_ phase: ScenePhase) {
        switch phase {
        case .active:
            desk.setActive(true)
            UIApplication.shared.isIdleTimerDisabled = true
        case .background:
            desk.setActive(false)
            UIApplication.shared.isIdleTimerDisabled = false
        default:
            break
        }
    }
}
