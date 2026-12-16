import Foundation
#if canImport(NetworkExtension)
import NetworkExtension
#endif
#if canImport(SystemConfiguration)
import SystemConfiguration.CaptiveNetwork
#endif
#if canImport(CoreLocation)
import CoreLocation
#endif

/// 현재 연결 Wi‑Fi SSID(예: JMEDIA 5G). 다른Control 대수와 별개.
@MainActor
final class ControlWifiSsid: ObservableObject {
    @Published private(set) var ssid: String = ""
    @Published private(set) var note: String = ""

    private var timer: Timer?
    #if canImport(CoreLocation) && os(iOS) && !targetEnvironment(simulator)
    private let location = CLLocationManager()
    #endif

    func start() {
        #if targetEnvironment(simulator)
        // 시뮬: CLLocation/NEHotspot 가 위치 시트를 띄워 세로 UI 캡처를 가림 → SSID 생략.
        ssid = ""
        note = "시뮬"
        return
        #else
        #if canImport(CoreLocation) && os(iOS)
        // SSID 보조: Access Wi‑Fi Information만으로 안 되면 WhenInUse 위치.
        if location.authorizationStatus == .notDetermined {
            location.requestWhenInUseAuthorization()
        }
        #endif
        refresh()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        #endif
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func refresh() {
        #if os(iOS)
        if #available(iOS 14.0, *) {
            NEHotspotNetwork.fetchCurrent { [weak self] network in
                Task { @MainActor in
                    guard let self else { return }
                    if let name = network?.ssid, !name.isEmpty {
                        self.ssid = name
                        self.note = ""
                    } else {
                        self.applyLegacyOrEmpty()
                    }
                }
            }
            return
        }
        #endif
        applyLegacyOrEmpty()
    }

    private func applyLegacyOrEmpty() {
        #if canImport(SystemConfiguration) && os(iOS)
        if let ifs = CNCopySupportedInterfaces() as? [String] {
            for name in ifs {
                if let info = CNCopyCurrentNetworkInfo(name as CFString) as? [String: Any],
                   let ssid = info[kCNNetworkInfoKeySSID as String] as? String,
                   !ssid.isEmpty {
                    self.ssid = ssid
                    self.note = ""
                    return
                }
            }
        }
        #endif
        if ssid.isEmpty {
            note = "SSID 읽기 불가"
        }
    }
}
