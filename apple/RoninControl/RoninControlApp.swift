import SwiftUI
#if os(iOS)
import UIKit
#endif

@main
struct RoninControlApp: App {
    @StateObject private var studio = Studio()
    #if os(iOS)
    /// 세로 금지 · 가로(landscape)만.
    @UIApplicationDelegateAdaptor(LandscapeAppDelegate.self) private var appDelegate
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
/// iPad·아이폰 모두 가로만 허용합니다(세로 회전 없음).
final class LandscapeAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        .landscape
    }
}
#endif
