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
            #if os(iOS)
            .onAppear {
                RoninOrientationDelegate.applyCaptureForceIfNeeded()
            }
            #endif
    }
}

#if os(iOS)
/// 아이폰은 세로·가로 모두, 아이패드는 가로만.
/// UserDefaults `proUICaptureForce` = landscape|portrait 이면 캡처용으로 해당 방향만 고정합니다(눈확인 스크린샷).
final class RoninOrientationDelegate: NSObject, UIApplicationDelegate {
    private static let captureForceKey = "proUICaptureForce"

    static var captureForceMask: UIInterfaceOrientationMask? {
        switch UserDefaults.standard.string(forKey: captureForceKey)?.lowercased() {
        case "landscape": return .landscape
        case "portrait": return .portrait
        default: return nil
        }
    }

    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        if let forced = Self.captureForceMask {
            return forced
        }
        if UIDevice.current.userInterfaceIdiom == .phone {
            return .allButUpsideDown
        }
        return .landscape
    }

    func applicationDidBecomeActive(_ application: UIApplication) {
        Self.applyCaptureForceIfNeeded()
    }

    static func applyCaptureForceIfNeeded() {
        guard let mask = captureForceMask else { return }
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
            scene.windows.forEach { $0.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations() }
        }
    }
}
#endif
