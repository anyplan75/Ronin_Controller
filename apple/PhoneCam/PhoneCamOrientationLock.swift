#if canImport(UIKit)
import Combine
import SwiftUI
import UIKit

/// Camera(iPhone): 기본 가로, 버튼으로 세로 전환.
/// Control: iPhone=세로(1칸+탭) · iPad=가로(3칸).
final class PhoneCamOrientationLock: ObservableObject {
    static let shared = PhoneCamOrientationLock()

    /// true면 세로, false면 가로(기본). Control iPhone은 항상 세로.
    @Published private(set) var prefersPortrait = false

    private var isControlApp: Bool {
        Bundle.main.bundleIdentifier == "com.anyplan75.NDIMobileControl"
    }

    private var isPhone: Bool {
        UIDevice.current.userInterfaceIdiom == .phone
    }

    var buttonTitle: String {
        prefersPortrait ? "가로로" : "세로로"
    }

    /// Control iPhone=세로만 · Control iPad=가로만 · Camera iPhone=토글.
    var maskForPhone: UIInterfaceOrientationMask {
        if isControlApp {
            return isPhone ? .portrait : .landscape
        }
        return prefersPortrait ? .portrait : .landscape
    }

    func togglePhoneOrientation() {
        guard !isControlApp else { return }
        guard isPhone else { return }
        prefersPortrait.toggle()
        applyNow()
    }

    /// Camera iPhone 기본 가로. Control iPhone 세로 · iPad 가로.
    func applyDefaultLandscapeIfPhone() {
        if isControlApp {
            prefersPortrait = isPhone
            applyNow(force: true)
            return
        }
        guard isPhone else { return }
        prefersPortrait = false
        applyNow()
    }

    func applyNow(force: Bool = false) {
        if !isControlApp && !force {
            guard isPhone else { return }
        }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        for scene in scenes {
            let orient: UIInterfaceOrientationMask
            if isControlApp {
                orient = isPhone ? .portrait : .landscape
            } else {
                orient = prefersPortrait ? .portrait : .landscape
            }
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
        if Bundle.main.bundleIdentifier == "com.anyplan75.NDIMobileControl" {
            return UIDevice.current.userInterfaceIdiom == .phone ? .portrait : .landscape
        }
        if UIDevice.current.userInterfaceIdiom == .phone {
            return PhoneCamOrientationLock.shared.maskForPhone
        }
        // Camera iPad: 타깃에 선언된 방향 허용(세로·가로).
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
        // Control iPhone은 세로 고정 — 전환 버튼 숨김.
        if Bundle.main.bundleIdentifier != "com.anyplan75.NDIMobileControl",
           UIDevice.current.userInterfaceIdiom == .phone {
            Button(lock.buttonTitle) {
                lock.togglePhoneOrientation()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }
}
#endif
