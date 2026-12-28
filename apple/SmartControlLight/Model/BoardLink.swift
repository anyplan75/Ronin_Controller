import Foundation

/// 보드에 붙는 길. 안드로이드의 `BoardLane` 과 같은 이름과 주소입니다. S3 보드에는 PoE가 없습니다.
enum BoardLane: String, CaseIterable, Identifiable {
    case lan, ap

    static let port = 82
    var id: String { rawValue }
    var title: String { self == .lan ? "같은 와이파이" : "기판 핫스팟" }
    var host: String { self == .lan ? "192.168.10.153" : "192.168.4.1" }
    var detail: String { self == .lan ? "192.168.10.153:82" : "S3-Ulanzi · 192.168.4.1:82" }
}

/// S3 보드 웹소켓. 안드로이드의 `BoardLink` 와 같은 규칙으로 붙고 다시 붙습니다.
/// RoninControl 의 `C3JobSocket` 은 붙자마자 펌웨어를 올릴 수 있어 쓰지 않습니다.
@MainActor
final class BoardLink: NSObject {
    var onState: (LightState.Connection) -> Void = { _ in }
    var onMessage: ([String: Any]) -> Void = { _ in }

    private static let firstDelay = 1.0, lastDelay = 8.0, offlineAfter = 4.0
    private lazy var session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.allowsCellularAccess = false
        return URLSession(configuration: settings, delegate: Relay(self), delegateQueue: .main)
    }()
    private var socket: URLSessionWebSocketTask?
    private var opened = false
    private var url: URL?
    private var delay = BoardLink.firstDelay
    private var retry: Task<Void, Never>?
    private var offline: Task<Void, Never>?
    private var giveUp: Task<Void, Never>?

    func connect(host: String, port: Int) {
        close()
        url = URL(string: "ws://\(host):\(port)/")
        delay = Self.firstDelay
        onState(.connecting)
        waitOffline()
        open()
    }

    func disconnect() {
        close()
        onState(.offline)
    }

    /// 남은 글을 다 내보낸 뒤 닫습니다. 앱이 뒤로 갈 때 마지막 값을 잃지 않게 합니다.
    func finish(_ last: [[String: Any]]) {
        guard opened, let socket, !last.isEmpty else { return disconnect() }
        self.socket = nil
        for (at, message) in last.enumerated() {
            socket.send(.string(Self.text(message))) { _ in
                if at == last.count - 1 { socket.cancel(with: .goingAway, reason: nil) }
            }
        }
        disconnect()
    }

    /// 부른 순서대로 나갑니다. 실패하면 소켓이 닫히고 다시 붙습니다.
    func send(_ message: [String: Any]) {
        guard opened, let socket else { return }
        socket.send(.string(Self.text(message))) { [weak self] error in
            guard error != nil else { return }
            Task { @MainActor in self?.drop(socket) }
        }
    }

    private static func text(_ message: [String: Any]) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: message), as: UTF8.self)
    }

    private func close() {
        for task in [retry, offline, giveUp] { task?.cancel() }
        opened = false
        socket?.cancel()
        socket = nil
    }

    private func open() {
        guard let url else { return }
        let next = session.webSocketTask(with: url)
        socket = next
        next.resume()
        giveUp = after(6) { [weak self] in
            guard let self, !self.opened else { return }
            self.drop(next)
        }
    }

    fileprivate func didOpen(_ from: URLSessionTask) {
        guard from === socket, let socket else { return }
        offline?.cancel()
        giveUp?.cancel()
        delay = Self.firstDelay
        opened = true
        onState(.online)
        listen(socket)
    }

    private func listen(_ from: URLSessionWebSocketTask) {
        from.receive { [weak self] result in
            Task { @MainActor in
                // 이미 버린 소켓의 늦은 소식은 듣지 않습니다.
                guard let self, from === self.socket else { return }
                guard case .success(let message) = result else { return self.drop(from) }
                if case .string(let text) = message,
                   let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] {
                    self.onMessage(object)
                }
                self.listen(from)
            }
        }
    }

    fileprivate func drop(_ from: URLSessionTask) {
        guard from === socket else { return }
        giveUp?.cancel()
        socket?.cancel()
        socket = nil
        if opened {
            opened = false
            onState(.connecting)
            waitOffline()
        }
        retry?.cancel()
        retry = after(delay) { [weak self] in self?.open() }
        delay = min(delay * 1.6, Self.lastDelay)
    }

    /// 4초 넘게 못 붙으면 「연결 안 됨」으로 보여 주고, 뒤에서는 계속 다시 붙습니다.
    private func waitOffline() {
        offline?.cancel()
        offline = after(Self.offlineAfter) { [weak self] in
            guard let self, !self.opened else { return }
            self.onState(.offline)
        }
    }

    private func after(_ seconds: Double, _ work: @escaping @MainActor () -> Void) -> Task<Void, Never> {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if !Task.isCancelled { work() }
        }
    }

    /// `URLSession` 은 대리인을 놓아주지 않으므로, 이 클래스 대신 가벼운 것을 맡깁니다.
    private final class Relay: NSObject, URLSessionWebSocketDelegate {
        /// 주 스레드에서만 만집니다. 대리인 줄이 `.main` 입니다.
        nonisolated(unsafe) weak var link: BoardLink?
        init(_ link: BoardLink) { self.link = link }

        func urlSession(_: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol _: String?) {
            MainActor.assumeIsolated { link?.didOpen(webSocketTask) }
        }

        func urlSession(_: URLSession, webSocketTask: URLSessionWebSocketTask,
                        didCloseWith _: URLSessionWebSocketTask.CloseCode, reason _: Data?) {
            MainActor.assumeIsolated { link?.drop(webSocketTask) }
        }

        func urlSession(_: URLSession, task: URLSessionTask, didCompleteWithError _: Error?) {
            MainActor.assumeIsolated { link?.drop(task) }
        }
    }
}
