import Foundation
import Network
#if canImport(UIKit)
import UIKit
#endif

/// 한 LAN에 Control 여러 대일 때 NDI·PTZ·TCP exclusive claim.
/// UDP 9093 브로드캐스트. 기기 본체 프리셋과 무관 · 앱 세션만.
@MainActor
final class NdiClaimBus: ObservableObject {
    struct Claim: Codable, Equatable, Hashable {
        var kind: String // ndi | ptz | tcp
        var key: String
        var slot: Int
    }

    struct Peer: Identifiable, Equatable {
        var id: String { sessionId }
        var sessionId: String
        var displayName: String
        var placeName: String
        var claims: [Claim]
        var lastSeen: Date
    }

    struct Envelope: Codable {
        var v: Int
        var sessionId: String
        var displayName: String
        var placeId: String
        var placeName: String
        var claims: [Claim]
        var ts: Double
        /// take=인계(상대가 같은 키를 풀어야 함)
        var op: String
    }

    static let port: UInt16 = 9093

    let sessionId: String
    @Published var displayName: String
    @Published private(set) var peers: [Peer] = []
    @Published var note: String = ""
    @Published private(set) var myClaims: [Claim] = []

    private var placeId: String = ""
    private var placeName: String = ""
    private var listener: NWListener?
    private var heartbeat: Task<Void, Never>?
    private let sessionKey = "[로닌컨트롤]_ndi_ctrl_session_id"
    private let nameKey = "[로닌컨트롤]_ndi_ctrl_session_name"

    init() {
        if let saved = UserDefaults.standard.string(forKey: sessionKey), !saved.isEmpty {
            sessionId = saved
        } else {
            let id = UUID().uuidString
            UserDefaults.standard.set(id, forKey: sessionKey)
            sessionId = id
        }
        if let n = UserDefaults.standard.string(forKey: nameKey), !n.isEmpty {
            displayName = n
        } else {
            #if canImport(UIKit)
            displayName = UIDevice.current.name
            #else
            displayName = Host.current().localizedName ?? "Control"
            #endif
            UserDefaults.standard.set(displayName, forKey: nameKey)
        }
    }

    func setDisplayName(_ name: String) {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        displayName = String(t.prefix(32))
        UserDefaults.standard.set(displayName, forKey: nameKey)
        broadcast(op: "heartbeat")
    }

    func setPlace(id: String, name: String) {
        placeId = id
        placeName = name
        broadcast(op: "heartbeat")
    }

    func start() {
        stop()
        do {
            let params = NWParameters.udp
            params.allowLocalEndpointReuse = true
            let lis = try NWListener(using: params, on: NWEndpoint.Port(rawValue: Self.port)!)
            lis.newConnectionHandler = { [weak self] conn in
                conn.start(queue: .main)
                Task { @MainActor in
                    self?.receive(on: conn)
                }
            }
            lis.stateUpdateHandler = { [weak self] state in
                if case .failed(let err) = state {
                    Task { @MainActor in self?.note = "claim UDP 실패 · \(err.localizedDescription)" }
                }
            }
            lis.start(queue: .main)
            listener = lis
        } catch {
            note = "claim 포트 \(Self.port) 열기 실패 · \(error.localizedDescription)"
        }
        heartbeat = Task { [weak self] in
            while let self, !Task.isCancelled {
                self.prunePeers()
                self.broadcast(op: "heartbeat")
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
        note = "세션 \(String(sessionId.prefix(8))) · UDP \(Self.port)"
    }

    func stop() {
        heartbeat?.cancel()
        heartbeat = nil
        listener?.cancel()
        listener = nil
        broadcast(op: "bye")
        myClaims = []
    }

    /// 슬롯 스냅샷에서 내 claim 목록 갱신 후 방송.
    func publishClaims(from slots: [NdiControlSlotModel], forceTake: Bool = false) {
        var next: [Claim] = []
        for slot in slots {
            let ndi = slot.session.ndiName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !ndi.isEmpty {
                next.append(Claim(kind: "ndi", key: ndi, slot: slot.index))
            }
            switch slot.driveKind {
            case .viscaPtz:
                let h = slot.ptzHostDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                if !h.isEmpty {
                    next.append(Claim(kind: "ptz", key: h, slot: slot.index))
                }
            case .cameraTcp:
                let h = slot.session.ipDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                if !h.isEmpty, !h.lowercased().contains("127.0.0.1") {
                    next.append(Claim(kind: "tcp", key: h, slot: slot.index))
                }
            default:
                break
            }
        }
        myClaims = next
        broadcast(op: forceTake ? "take" : "heartbeat")
    }

    /// 다른 Control이 이미 잡았으면 Peer 반환.
    func holder(kind: String, key: String) -> Peer? {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { return nil }
        return peers.first { peer in
            peer.claims.contains { $0.kind == kind && $0.key.caseInsensitiveCompare(k) == .orderedSame }
        }
    }

    func labelIfHeld(kind: String, key: String) -> String? {
        guard let p = holder(kind: kind, key: key) else { return nil }
        return "\(p.displayName)·\(kind.uppercased())"
    }

    // MARK: - wire

    private func broadcast(op: String) {
        let env = Envelope(
            v: 1,
            sessionId: sessionId,
            displayName: displayName,
            placeId: placeId,
            placeName: placeName,
            claims: myClaims,
            ts: Date().timeIntervalSince1970,
            op: op
        )
        guard let data = try? JSONEncoder().encode(env) else { return }
        let conn = NWConnection(
            host: NWEndpoint.Host("255.255.255.255"),
            port: NWEndpoint.Port(rawValue: Self.port)!,
            using: .udp
        )
        conn.start(queue: .main)
        conn.send(content: data, completion: .contentProcessed { _ in
            conn.cancel()
        })
    }

    private func receive(on conn: NWConnection) {
        conn.receiveMessage { [weak self] content, _, _, _ in
            defer { conn.cancel() }
            guard let self, let content, !content.isEmpty else { return }
            Task { @MainActor in
                self.handle(data: content)
            }
        }
    }

    private func handle(data: Data) {
        guard let env = try? JSONDecoder().decode(Envelope.self, from: data) else { return }
        guard env.sessionId != sessionId else { return }
        if env.op == "bye" {
            peers.removeAll { $0.sessionId == env.sessionId }
            return
        }
        let peer = Peer(
            sessionId: env.sessionId,
            displayName: env.displayName,
            placeName: env.placeName,
            claims: env.claims,
            lastSeen: Date()
        )
        if let i = peers.firstIndex(where: { $0.sessionId == env.sessionId }) {
            peers[i] = peer
        } else {
            peers.append(peer)
        }
        if env.op == "take" {
            note = "인계 · \(env.displayName) 이(가) 자원 가져감"
        }
        peers.sort { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    private func prunePeers() {
        let cutoff = Date().addingTimeInterval(-6)
        peers.removeAll { $0.lastSeen < cutoff }
    }
}
