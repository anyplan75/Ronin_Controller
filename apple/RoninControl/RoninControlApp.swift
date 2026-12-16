import SwiftUI
#if os(iOS)
import UIKit
#endif

@main
struct RoninControlApp: App {
    @StateObject private var studio = Studio()
    #if os(iOS)
    /// 아이폰: 가로·세로. 아이패드: 가로만(기존 규칙 유지).
    @UIApplicationDelegateAdaptor(RoninOrientationDelegate.self) private var appDelegate
    #endif

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(studio)
                .environmentObject(studio.boardSocket)
                .environmentObject(studio.c3Bag)
        }
        #if os(macOS)
        .defaultSize(width: 1180, height: 800)
        #endif
    }
}

struct RootView: View {
    @EnvironmentObject private var studio: Studio

    var body: some View {
        StudioControlScreen()
            .task {
                studio.note(DeviceBootLog.line)
                await studio.refresh()
            }
    }
}

#if os(iOS)
/// 아이폰은 세로·가로 모두, 아이패드는 가로만.
final class RoninOrientationDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        if UIDevice.current.userInterfaceIdiom == .phone {
            return .allButUpsideDown
        }
        return .landscape
    }
}
#endif
