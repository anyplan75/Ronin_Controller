import Combine
import Foundation

/// 스마트인터컴 입장: POST /api/login → POST /api/join-token → room:join(loginToken).
/// 지시(자막·상용구)와 내 탈리만 받습니다. 음성 WebRTC는 넣지 않습니다.
@MainActor
final class PhoneCamIntercomSession: ObservableObject {
    @Published var settings = PhoneCamIntercomStore.load()
    @Published var status = ""
    @Published var joined = false
    @Published var tally = "none"
    @Published var floatText: String?
    /// 이 앱이 카메라인지 컨트롤인지. 표시 위치 설정과 맞춰 입장·플로팅을 가릅니다.
    var surface: PhoneCamIntercomSurface = .camera

    private let socket = PhoneCamIntercomSocket()
    private var selfPeerId: String?
    private var hideWork: DispatchWorkItem?
    private var reconnectWork: DispatchWorkItem?
    /// 저장 직후 다시 입장하므로, 입장 성공 뒤에 표시 위치를 방에 알립니다.
    private var pendingDisplayPublish = false

    func applySettings(_ next: PhoneCamIntercomSettings) {
        let displayChanged = next.display != settings.display
        // 표시만 바꿀 때 방을 나갔다 들어오면, 다른 앱이 아직 옛 값을 다시 알려 선택이 되돌아갈 수 있습니다.
        let rejoinNeeded = !joined
            || next.enabled != settings.enabled
            || next.nickname != settings.nickname
            || next.phone != settings.phone
            || next.password != settings.password
            || next.inviteSecret != settings.inviteSecret
            || next.role != settings.role
            || next.channel != settings.channel
            || next.signalingUrl != settings.signalingUrl
        settings = next
        PhoneCamIntercomStore.save(next)
        if rejoinNeeded || !next.enabled || !next.canJoin {
            if displayChanged { pendingDisplayPublish = true }
            startIfNeeded()
        } else if displayChanged {
            publishDisplay()
        }
    }

    func startIfNeeded() {
        reconnectWork?.cancel()
        socket.disconnect()
        joined = false
        tally = "none"
        floatText = nil
        guard settings.enabled else {
            status = ""
            return
        }
        // 컨트롤만이어도 방에는 남아 표시 위치 맞춤을 받습니다. 플로팅만 숨깁니다.
        guard settings.canJoin else {
            status = "인터컴: 이름·전화번호·비밀번호·초대 비밀번호·서버를 설정에서 확인하세요"
            return
        }
        status = "인터컴 입장 중…"
        Task { await join() }
    }

    /// 컨트롤만이면 카메라 화면에는 안 띄움. 카메라에도면 둘 다.
    var showsOnThisSurface: Bool {
        if surface == .control { return true }
        return settings.display == PhoneCamIntercomStore.displayAlsoCamera
    }

    func stop() {
        reconnectWork?.cancel()
        hideWork?.cancel()
        socket.emit("room:leave")
        socket.disconnect()
        joined = false
    }

    private func join() async {
        let base = settings.resolvedSignalingUrl()
        do {
            let login = try await loginAccount(base: base)
            let minted = try await mintJoinToken(base: base, secret: settings.inviteSecret)
            let peerId = PhoneCamIntercomStore.peerId()
            selfPeerId = peerId
            socket.onEvent = { [weak self] name, payload in
                Task { @MainActor in self?.handleEvent(name, payload) }
            }
            socket.onDisconnect = { [weak self] in
                Task { @MainActor in self?.handleDrop() }
            }
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                var resumed = false
                socket.onConnect = {
                    if !resumed {
                        resumed = true
                        cont.resume()
                    }
                }
                socket.connect(serverURL: base)
                DispatchQueue.main.asyncAfter(deadline: .now() + 30) {
                    if !resumed {
                        resumed = true
                        cont.resume(throwing: PhoneCamIntercomError.message("서버 연결 시간 초과"))
                    }
                }
            }
            let ack = try await joinRoom(
                roomId: minted.roomId,
                peerId: peerId,
                token: minted.token,
                loginToken: login.token,
                nickname: login.name
            )
            joined = true
            status = "인터컴 연결 · \(login.name)"
            applySelf(from: ack)
            if pendingDisplayPublish {
                pendingDisplayPublish = false
                publishDisplay()
            }
        } catch {
            if let urlError = error as? URLError, urlError.code == .timedOut {
                status = "인터컴 입장 시간 초과"
            } else {
                status = (error as? PhoneCamIntercomError)?.text ?? "인터컴 연결 실패"
            }
            joined = false
            socket.disconnect()
        }
    }

    private func handleDrop() {
        joined = false
        if settings.enabled {
            status = "인터컴 연결 끊김"
            reconnectWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.startIfNeeded()
            }
            reconnectWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
        }
    }

    private func handleEvent(_ name: String, _ payload: Any?) {
        let dict = payload as? [String: Any]
        switch name {
        case "caption:text":
            guard let dict else { return }
            let interim = dict["interim"] as? Bool ?? false
            let text = (dict["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let from = dict["fromPeerId"] as? String
            if text.isEmpty { return }
            // 표시 위치 맞춤. 지시 플로팅에는 안 띄움.
            if let remote = PhoneCamIntercomStore.displayFromMarker(text) {
                if from != selfPeerId { applyRemoteDisplay(remote) }
                return
            }
            if from == selfPeerId { return }
            let nick = (dict["nickname"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "인터컴"
            showFloat("\(nick): \(text)", hold: interim ? 12 : 8)
        case "macro:event":
            guard let dict else { return }
            let from = dict["fromPeerId"] as? String
            if from == selfPeerId { return }
            let label = (dict["label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if label.isEmpty { return }
            let nick = (dict["nickname"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "인터컴"
            showFloat("\(nick): [\(label)]", hold: 8)
        case "peer:updated":
            if let peer = dict?["peer"] as? [String: Any] {
                applyPeer(peer)
            } else if let dict {
                applyPeer(dict)
            }
        case "room:state":
            applySelf(from: dict)
        case "peer:joined":
            // 늦게 들어온 Camera·Control에 지금 표시 위치를 다시 알림.
            if joined { publishDisplay() }
        default:
            break
        }
    }

    /// 같은 방의 다른 NDI 앱에 표시 위치를 알립니다. 방 데이터에는 이 칸이 없어 자막 통로를 씁니다.
    private func publishDisplay() {
        guard joined else { return }
        socket.emit("caption:text", [
            "text": PhoneCamIntercomStore.displayMarker(settings.display),
            "interim": true,
        ])
    }

    private func applyRemoteDisplay(_ display: String) {
        guard settings.display != display else { return }
        settings.display = display
        PhoneCamIntercomStore.save(settings)
    }

    private func applySelf(from ack: [String: Any]?) {
        guard let ack else { return }
        if let selfPeer = ack["self"] as? [String: Any] {
            applyPeer(selfPeer)
            return
        }
        let room = (ack["room"] as? [String: Any]) ?? ack
        guard let parts = room["participants"] as? [[String: Any]] else { return }
        if let me = parts.first(where: { ($0["peerId"] as? String) == selfPeerId }) {
            applyPeer(me)
        }
    }

    private func applyPeer(_ peer: [String: Any]) {
        guard (peer["peerId"] as? String) == selfPeerId else { return }
        tally = (peer["tally"] as? String) ?? "none"
    }

    private func showFloat(_ text: String, hold: TimeInterval) {
        floatText = text
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            if self?.floatText == text { self?.floatText = nil }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + hold, execute: work)
    }

    private func loginAccount(base: String) async throws -> (token: String, name: String) {
        let name = settings.nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        let phone = settings.resolvedPhone
        let password = settings.password.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            throw PhoneCamIntercomError.message("이름을 입력하세요")
        }
        guard !phone.isEmpty else {
            throw PhoneCamIntercomError.message("전화번호는 숫자 10~11자리여야 합니다")
        }
        guard password.count >= 4 else {
            throw PhoneCamIntercomError.message("비밀번호는 4자 이상이어야 합니다")
        }
        guard let url = URL(string: "\(base)/api/login") else {
            throw PhoneCamIntercomError.message("로그인 URL 오류")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 30
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "name": name,
            "phone": phone,
            "password": password,
        ])
        let (data, response) = try await URLSession.shared.data(for: req)
        let http = response as? HTTPURLResponse
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let token = (obj?["token"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let loginName = (obj?["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? name
        if http?.statusCode == 404 {
            throw PhoneCamIntercomError.message("인터컴 서버가 이름·전화번호·비밀번호 로그인을 아직 받지 않습니다")
        }
        guard http?.statusCode == 200, !token.isEmpty else {
            throw PhoneCamIntercomError.message((obj?["message"] as? String) ?? "이름·전화번호·비밀번호를 확인하세요")
        }
        return (token, loginName.isEmpty ? name : loginName)
    }

    private func mintJoinToken(base: String, secret: String) async throws -> (token: String, roomId: String) {
        let trimmed = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 4 else {
            throw PhoneCamIntercomError.message("초대 비밀번호는 4자 이상이어야 합니다")
        }
        guard let url = URL(string: "\(base)/api/join-token") else {
            throw PhoneCamIntercomError.message("입장 티켓 URL 오류")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 30
        req.httpBody = try JSONSerialization.data(withJSONObject: ["inviteSecret": trimmed])
        let (data, response) = try await URLSession.shared.data(for: req)
        let http = response as? HTTPURLResponse
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let token = (obj?["token"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let roomId = (obj?["roomId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() ?? ""
        guard http?.statusCode == 200, !token.isEmpty, !roomId.isEmpty else {
            throw PhoneCamIntercomError.message((obj?["message"] as? String) ?? "초대 비밀번호를 확인하세요")
        }
        return (token, roomId)
    }

    private func joinRoom(
        roomId: String,
        peerId: String,
        token: String,
        loginToken: String,
        nickname: String
    ) async throws -> [String: Any] {
        let role = settings.role == "mid" ? "mid" : "crew"
        let channel = ["ALL", "VIDEO", "AUDIO", "LIGHT", "FLOOR"].contains(settings.channel) ? settings.channel : "VIDEO"
        let payload: [String: Any] = [
            "roomId": roomId,
            "nickname": nickname,
            "role": role,
            "channel": channel,
            "peerId": peerId,
            "joinToken": token,
            "loginToken": loginToken,
        ]
        return try await withCheckedThrowingContinuation { cont in
            socket.emitWithAck("room:join", payload, timeout: 30) { ack in
                guard let dict = ack as? [String: Any] else {
                    cont.resume(throwing: PhoneCamIntercomError.message("입장 응답 없음"))
                    return
                }
                if dict["ok"] as? Bool == true {
                    cont.resume(returning: dict)
                } else {
                    cont.resume(throwing: PhoneCamIntercomError.message((dict["message"] as? String) ?? "입장에 실패했습니다"))
                }
            }
        }
    }
}

enum PhoneCamIntercomSurface {
    case camera
    case control
}

private enum PhoneCamIntercomError: Error {
    case message(String)
    var text: String {
        switch self {
        case .message(let s): return s
        }
    }
}
