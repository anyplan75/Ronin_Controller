#if canImport(UIKit)
import Combine
import SwiftUI
import UIKit

/// iPhone: 기본 가로. 세로로 바꿀 때만 버튼으로 전환.
/// iPad는 타깃 Info 방향 그대로(여기서 잠그지 않음).
final class PhoneCamOrientationLock: ObservableObject {
    static let shared = PhoneCamOrientationLock()

    /// true면 세로, false면 가로(기본).
    @Published private(set) var prefersPortrait = false

    var buttonTitle: String {
        prefersPortrait ? "가로로" : "세로로"
    }

    var maskForPhone: UIInterfaceOrientationMask {
        prefersPortrait ? .portrait : .landscape
    }

    func togglePhoneOrientation() {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        prefersPortrait.toggle()
        applyNow()
    }

    /// 앱 시작 시 기본 가로로 맞춤.
    func applyDefaultLandscapeIfPhone() {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        prefersPortrait = false
        applyNow()
    }

    func applyNow() {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        for scene in scenes {
            let orient: UIInterfaceOrientationMask = prefersPortrait ? .portrait : .landscape
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: orient)) { _ in }
            scene.windows.forEach { $0.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations() }
        }
    }
}

/// Camera·Control용. Cam Remote(RoninControl)의 LandscapeAppDelegate와 별개.
final class PhoneCamOrientationAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        if UIDevice.current.userInterfaceIdiom == .phone {
            return PhoneCamOrientationLock.shared.maskForPhone
        }
        // iPad: 타깃에 선언된 방향 허용(세로·가로).
        return .all
    }

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        PhoneCamOrientationLock.shared.applyDefaultLandscapeIfPhone()
        return true
    }
}

/// iPhone만 보이는 「세로로/가로로」 버튼.
struct PhoneCamOrientationToggleButton: View {
    @ObservedObject private var lock = PhoneCamOrientationLock.shared

    var body: some View {
        if UIDevice.current.userInterfaceIdiom == .phone {
            Button(lock.buttonTitle) {
                lock.togglePhoneOrientation()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }
}
#endif
