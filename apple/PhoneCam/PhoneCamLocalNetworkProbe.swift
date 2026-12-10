import Foundation
import Network

/// 로컬 네트워크 권한 알림을 띄우고 상태를 적습니다. Multicast entitlement와 별개.
/// Bonjour `_ndi._tcp` / `_ronin-phonecam._tcp` 선언 서비스만 browse.
@MainActor
final class PhoneCamLocalNetworkProbe: ObservableObject {
    @Published private(set) var note = "로컬 네트워크 미확인"
    @Published private(set) var lastBrowseCount = 0

    private var browsers: [NWBrowser] = []

    func probe() {
        stop()
        note = "로컬 네트워크·Bonjour 확인 중…"
        lastBrowseCount = 0
        startBrowser(type: "_ndi._tcp")
        startBrowser(type: PhoneCamProto.bonjourType)
    }

    func stop() {
        for b in browsers { b.cancel() }
        browsers.removeAll()
    }

    private func startBrowser(type: String) {
        let desc = NWBrowser.Descriptor.bonjour(type: type, domain: nil)
        let browser = NWBrowser(for: desc, using: .tcp)
        browser.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                guard let self else { return }
                switch state {
                case .ready:
                    self.note = "로컬 네트워크 허용됨 · Bonjour \(type) 준비"
                case .failed(let err):
                    self.note = "Bonjour 실패 \(type) · \(err.localizedDescription) · 설정→앱→로컬 네트워크 허용"
                case .waiting(let err):
                    // PolicyDenied 등
                    self.note = "로컬 네트워크 대기/거부 가능 · \(err.localizedDescription)"
                default:
                    break
                }
            }
        }
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            Task { @MainActor in
                guard let self else { return }
                self.lastBrowseCount = results.count
                self.note = "로컬 네트워크 OK · \(type) \(results.count)건"
            }
        }
        browser.start(queue: .main)
        browsers.append(browser)
    }
}
