import Foundation
import Network

/// 같은 LAN에서 `_ronin-phonecam._tcp` 를 듣습니다. 클라우드 없음.
@MainActor
final class PhoneCamDiscovery: ObservableObject {
    struct Found: Identifiable, Equatable {
        var id: String
        var name: String
        var host: String
        var port: Int
    }

    @Published private(set) var found: [Found] = []
    @Published private(set) var phase = "대기"

    private var browser: NWBrowser?
    private var resolvers: [String: PhoneCamResolver] = [:]

    func start() {
        stop()
        phase = "폰카메라를 찾는 중입니다."
        let browser = NWBrowser(for: .bonjour(type: PhoneCamProto.bonjourType, domain: nil), using: .tcp)
        browser.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                self?.apply(state)
            }
        }
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            Task { @MainActor in
                self?.apply(results)
            }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    func stop() {
        browser?.cancel()
        browser = nil
        resolvers.values.forEach { $0.cancel() }
        resolvers.removeAll()
        found = []
        phase = "대기"
    }

    private func apply(_ state: NWBrowser.State) {
        switch state {
        case .ready:
            phase = "폰카메라를 찾는 중입니다."
        case .waiting:
            phase = "로컬 네트워크를 허용하면 폰을 바로 찾습니다."
        case .failed:
            phase = "찾기를 시작하지 못했습니다."
        case .cancelled, .setup:
            break
        @unknown default:
            break
        }
    }

    private func apply(_ results: Set<NWBrowser.Result>) {
        var live = Set<String>()
        for result in results {
            guard case .service(let name, let type, let domain, _) = result.endpoint else { continue }
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            live.insert(trimmed)
            guard resolvers[trimmed] == nil else { continue }
            let resolver = PhoneCamResolver(name: trimmed, type: type, domain: domain)
            resolvers[trimmed] = resolver
            resolver.onAddress = { [weak self] host, port in
                Task { @MainActor in
                    self?.resolvers[trimmed] = nil
                    guard !host.isEmpty, port > 0 else { return }
                    let item = Found(id: trimmed, name: trimmed, host: host, port: port)
                    if let idx = self?.found.firstIndex(where: { $0.id == trimmed }) {
                        self?.found[idx] = item
                    } else {
                        self?.found.append(item)
                        self?.found.sort { $0.name < $1.name }
                    }
                    let n = self?.found.count ?? 0
                    self?.phase = n == 0 ? "아직 보이는 폰카메라가 없습니다." : "\(n)대 발견"
                }
            }
            resolver.onFail = { [weak self] in
                Task { @MainActor in
                    self?.resolvers[trimmed] = nil
                }
            }
            resolver.start()
        }
        found.removeAll { !live.contains($0.id) }
        if found.isEmpty, resolvers.isEmpty {
            phase = "아직 보이는 폰카메라가 없습니다."
        }
    }
}

/// Bonjour 서비스 이름 → IPv4·포트.
private final class PhoneCamResolver: NSObject, NetServiceDelegate {
    let service: NetService
    var onAddress: ((String, Int) -> Void)?
    var onFail: (() -> Void)?
    private var done = false

    init(name: String, type: String, domain: String) {
        service = NetService(domain: domain, type: type, name: name)
        super.init()
        service.delegate = self
    }

    func start() {
        service.resolve(withTimeout: 5)
    }

    func cancel() {
        service.stop()
        onAddress = nil
        onFail = nil
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        guard !done else { return }
        done = true
        let host = Self.ipv4(sender) ?? sender.hostName ?? ""
        let port = sender.port
        onAddress?(host, port)
        service.stop()
    }

    func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        guard !done else { return }
        done = true
        onFail?()
        service.stop()
    }

    private static func ipv4(_ sender: NetService) -> String? {
        guard let addrs = sender.addresses else { return nil }
        for data in addrs {
            var storage = sockaddr_storage()
            let size = min(MemoryLayout<sockaddr_storage>.size, data.count)
            data.withUnsafeBytes { src in
                guard let base = src.baseAddress else { return }
                withUnsafeMutableBytes(of: &storage) { dest in
                    memcpy(dest.baseAddress, base, size)
                }
            }
            if storage.ss_family == sa_family_t(AF_INET) {
                var addr = sockaddr_in()
                withUnsafeBytes(of: storage) { raw in
                    withUnsafeMutableBytes(of: &addr) { dest in
                        memcpy(dest.baseAddress, raw.baseAddress, MemoryLayout<sockaddr_in>.size)
                    }
                }
                var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                var sin = addr.sin_addr
                inet_ntop(AF_INET, &sin, &buf, socklen_t(INET_ADDRSTRLEN))
                return String(cString: buf)
            }
        }
        return nil
    }
}
