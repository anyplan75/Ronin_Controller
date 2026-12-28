import SwiftUI
import UIKit

/// Smart Control - GOPRO: 고프로·액션 5 프로 리모컨(아이폰 전용).
/// 폰 → 와이파이 → 올리맥스 보드 → 블루투스 → 카메라 길만 씁니다. 폰이 카메라에 직접 붙지 않습니다.
@main
struct SmartControlGoProApp: App {
    @StateObject private var desk = GoProDesk()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            GoProRootView(desk: desk)
                .onAppear { follow(scenePhase) }
                .onChange(of: scenePhase) { follow($0) }
        }
    }

    /// 알림 센터를 잠깐 내리는 정도로는 끊지 않고, 앱이 뒤로 갈 때만 끊습니다. 카메라 녹화는 그대로입니다.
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
