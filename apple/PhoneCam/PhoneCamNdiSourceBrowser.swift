import Foundation
import Network

/// Control용 NDI 소스 목록. SDK Find + Bonjour `_ndi._tcp` 병행.
/// Multicast 미승인이면 SDK Find가 비어 있을 수 있음 → Bonjour만 표시·한계 문구.
@MainActor
final class PhoneCamNdiSourceBrowser: ObservableObject {
    struct Item: Identifiable, Equatable {
        var id: String
        var name: String
        /// SDK URL 또는 Bonjour 타입
        var detail: String
        var via: Via
        var status: String

        enum Via: String {
            case sdk = "NDI Find"
            case bonjour = "Bonjour"
        }
    }

    @Published private(set) var items: [Item] = []
    @Published private(set) var note = "NDI 목록 대기"
    @Published private(set) var scanning = false
    /// Multicast Y22WH76D9S 미승인 시 한 줄.
    let multicastLimitLine =
        "Multicast(Y22WH76D9S) 미승인이면 NDI Find/UDP가 비고 Bonjour(_ndi._tcp)만 보일 수 있음."

    private var browser: NWBrowser?
    private var bonjourScratch: [String: Item] = [:]
    private var lastSdk: [Item] = []
    private var pollTask: Task<Void, Never>?

    func start() {
        // 목록을 비우지 않고 재시작(잠깐 0건으로 보이는 현상 방지).
        pollTask?.cancel()
        pollTask = nil
        browser?.cancel()
        browser = nil
        scanning = true
        note = items.isEmpty ? "NDI 소스 찾는 중…" : "NDI \(items.count) · 갱신 중…"
        startBonjour()
        pollTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                let sdk = await Self.fetchSdkSources()
                guard !Task.isCancelled else { return }
                self.applySdk(sdk)
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    func stop() {
        pollTask?.cancel()
        pollTask = nil
        browser?.cancel()
        browser = nil
        scanning = false
        note = items.isEmpty ? "NDI 목록 중지" : "NDI \(items.count) · 일시정지"
    }

    private func startBonjour() {
        let b = NWBrowser(for: .bonjour(type: "_ndi._tcp", domain: nil), using: .tcp)
        b.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                guard let self else { return }
                switch state {
                case .ready:
                    break
                case .waiting:
                    self.note = "로컬 네트워크 허용 필요 · \(self.multicastLimitLine)"
                case .failed(let err):
                    self.note = "Bonjour 실패 · \(err.localizedDescription)"
                default:
                    break
                }
            }
        }
        b.browseResultsChangedHandler = { [weak self] results, _ in
            Task { @MainActor in
                self?.applyBonjour(results)
            }
        }
        b.start(queue: .main)
        browser = b
    }

    private func applyBonjour(_ results: Set<NWBrowser.Result>) {
        var next: [String: Item] = [:]
        for result in results {
            guard case .service(let name, _, _, _) = result.endpoint else { continue }
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            next[trimmed] = Item(
                id: "b-\(trimmed)",
                name: trimmed,
                detail: "_ndi._tcp",
                via: .bonjour,
                status: "광고"
            )
        }
        bonjourScratch = next
        publishMerged()
    }

    private func applySdk(_ sdk: [Item]) {
        lastSdk = sdk
        if sdk.isEmpty {
            note = "NDI Find 0건 · Bonjour \(bonjourScratch.count) · \(multicastLimitLine)"
        } else {
            note = "NDI Find \(sdk.count) · Bonjour \(bonjourScratch.count)"
        }
        publishMerged()
    }

    private func publishMerged() {
        var byName: [String: Item] = [:]
        for (_, item) in bonjourScratch {
            byName[item.name] = item
        }
        for item in lastSdk {
            byName[item.name] = item
        }
        items = byName.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// 백그라운드에서 NDI Find 스냅샷.
    nonisolated private static func fetchSdkSources() async -> [Item] {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .utility).async {
                guard PhoneCamNdi_isAvailable() else {
                    cont.resume(returning: [])
                    return
                }
                let maxCount = 32
                let cap = 256
                var nameBuf = [CChar](repeating: 0, count: maxCount * cap)
                var urlBuf = [CChar](repeating: 0, count: maxCount * cap)
                let filled = nameBuf.withUnsafeMutableBufferPointer { np in
                    urlBuf.withUnsafeMutableBufferPointer { up in
                        PhoneCamNdi_findListSources(
                            np.baseAddress,
                            up.baseAddress,
                            Int32(maxCount),
                            Int32(cap),
                            1800
                        )
                    }
                }
                var out: [Item] = []
                if filled > 0 {
                    nameBuf.withUnsafeBufferPointer { nbuf in
                        urlBuf.withUnsafeBufferPointer { ubuf in
                            guard let nBase = nbuf.baseAddress, let uBase = ubuf.baseAddress else { return }
                            for i in 0..<Int(filled) {
                                let name = String(cString: nBase.advanced(by: i * cap))
                                let url = String(cString: uBase.advanced(by: i * cap))
                                guard !name.isEmpty else { continue }
                                out.append(
                                    Item(
                                        id: "s-\(name)",
                                        name: name,
                                        detail: url.isEmpty ? "NDI" : url,
                                        via: .sdk,
                                        status: "발견"
                                    )
                                )
                            }
                        }
                    }
                }
                cont.resume(returning: out)
            }
        }
    }
}
