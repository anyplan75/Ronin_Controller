import Foundation

/// Socket.IO(EIO=4) 웹소켓만. 스마트인터컴 iOS와 같이 이벤트 이름을 맞춥니다.
final class PhoneCamIntercomSocket: NSObject, URLSessionWebSocketDelegate {
    var onConnect: (() -> Void)?
    var onDisconnect: (() -> Void)?
    var onEvent: ((String, Any?) -> Void)?

    private var session: URLSession?
    private var task: URLSessionWebSocketTask?
    private var ackSeq = 0
    private var pendingAcks: [Int: (Any?) -> Void] = [:]
    private var connected = false
    private let lock = NSLock()

    func connect(serverURL: String) {
        disconnect()
        guard var comps = URLComponents(string: serverURL) else { return }
        if comps.scheme == "https" { comps.scheme = "wss" }
        else if comps.scheme == "http" { comps.scheme = "ws" }
        var path = comps.path
        if path.hasSuffix("/") { path.removeLast() }
        comps.path = path + "/socket.io/"
        comps.queryItems = [
            URLQueryItem(name: "EIO", value: "4"),
            URLQueryItem(name: "transport", value: "websocket"),
        ]
        guard let url = comps.url else { return }
        let session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
        self.session = session
        let task = session.webSocketTask(with: url)
        self.task = task
        task.resume()
        listen()
    }

    func disconnect() {
        lock.lock()
        connected = false
        let pending = pendingAcks
        pendingAcks.removeAll()
        lock.unlock()
        pending.values.forEach { $0(nil) }
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        session?.invalidateAndCancel()
        session = nil
    }

    func emit(_ event: String, _ payload: Any? = nil) {
        var arr: [Any] = [event]
        if let payload { arr.append(payload) }
        sendPacket(typePrefix: "42", json: arr)
    }

    func emitWithAck(_ event: String, _ payload: Any, timeout: TimeInterval, completion: @escaping (Any?) -> Void) {
        lock.lock()
        ackSeq += 1
        let id = ackSeq
        pendingAcks[id] = completion
        lock.unlock()
        sendPacket(typePrefix: "42\(id)", json: [event, payload])
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let cb = self.pendingAcks.removeValue(forKey: id)
            self.lock.unlock()
            cb?(nil)
        }
    }

    private func listen() {
        task?.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure:
                self.handleDisconnect()
            case .success(let message):
                switch message {
                case .string(let text):
                    self.handleEngine(text)
                case .data(let data):
                    if let text = String(data: data, encoding: .utf8) {
                        self.handleEngine(text)
                    }
                @unknown default:
                    break
                }
                self.listen()
            }
        }
    }

    private func handleEngine(_ text: String) {
        guard let first = text.first else { return }
        let rest = String(text.dropFirst())
        switch first {
        case "0":
            // Engine.IO open → 기본 네임스페이스 연결
            sendRaw("40")
        case "2":
            sendRaw("3" + rest)
        case "4":
            handleSocketIO(rest)
        case "1":
            handleDisconnect()
        default:
            break
        }
    }

    private func handleSocketIO(_ rest: String) {
        guard let first = rest.first else { return }
        let body = String(rest.dropFirst())
        switch first {
        case "0":
            lock.lock()
            connected = true
            lock.unlock()
            DispatchQueue.main.async { self.onConnect?() }
        case "1":
            handleDisconnect()
        case "2":
            let (ackId, jsonText) = splitAck(body)
            _ = ackId
            guard let data = jsonText.data(using: .utf8),
                  let arr = try? JSONSerialization.jsonObject(with: data) as? [Any],
                  let name = arr.first as? String else { return }
            let payload = arr.count > 1 ? arr[1] : nil
            DispatchQueue.main.async { self.onEvent?(name, payload) }
        case "3":
            let (ackId, jsonText) = splitAck(body)
            guard let ackId else { return }
            var payload: Any?
            if let data = jsonText.data(using: .utf8),
               let arr = try? JSONSerialization.jsonObject(with: data) as? [Any] {
                payload = arr.first
            }
            lock.lock()
            let cb = pendingAcks.removeValue(forKey: ackId)
            lock.unlock()
            DispatchQueue.main.async { cb?(payload) }
        default:
            break
        }
    }

    private func splitAck(_ body: String) -> (Int?, String) {
        var idx = body.startIndex
        var digits = ""
        while idx < body.endIndex, body[idx].isNumber {
            digits.append(body[idx])
            idx = body.index(after: idx)
        }
        return (Int(digits), String(body[idx...]))
    }

    private func sendPacket(typePrefix: String, json: [Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: json),
              let text = String(data: data, encoding: .utf8) else { return }
        sendRaw(typePrefix + text)
    }

    private func sendRaw(_ text: String) {
        task?.send(.string(text)) { _ in }
    }

    private func handleDisconnect() {
        lock.lock()
        let was = connected
        connected = false
        lock.unlock()
        if was {
            DispatchQueue.main.async { self.onDisconnect?() }
        }
    }

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didOpenWithProtocol protocol: String?
    ) {}

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didCloseWith closeCode: URLSessionWebSocketTask.CloseCode,
        reason: Data?
    ) {
        handleDisconnect()
    }
}
