import Combine
import Foundation

/// S3 보드 한 대와 그 보드에 붙은 울란지 조명들입니다. 폰은 조명에 직접 붙지 않습니다.
@MainActor
final class LightDesk: ObservableObject {
    enum Key {
        static let lane = "[스마트조명]_연결방식"
        static let host = "[스마트조명]_보드주소"
        static let lights = "[스마트조명]_조명목록"
        static let names = "[스마트조명]_이름"
    }

    static let nameLimit = 20

    @Published private(set) var hub: LightState
    @Published private(set) var names: [String: String]
    @Published private(set) var lane: BoardLane
    @Published private(set) var lanHost: String
    @Published private(set) var log: [String] = []

    private let link = BoardLink()
    private let store: UserDefaults
    private let fake: (host: String, port: Int)?
    private let clock: () -> TimeInterval
    private var watches: Set<AnyCancellable> = []
    private var active = false
    private var macs: [String: String] = [:]

    private static let stamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    /// 디버그 빌드에서 가짜 보드 주소(`127.0.0.1:8282`)를 줄 때만 씁니다. 이 값이 있으면 실제 보드에 붙지 않습니다.
    nonisolated static let launchFake: (host: String, port: Int)? = {
        #if DEBUG
        let parts = (ProcessInfo.processInfo.environment["SMART_LIGHT_BOARD"] ?? "").split(separator: ":")
        guard parts.count == 2, let port = Int(parts[1]) else { return nil }
        return (String(parts[0]), port)
        #else
        return nil
        #endif
    }()

    init(
        store: UserDefaults = .standard,
        fake: (host: String, port: Int)? = LightDesk.launchFake,
        clock: @escaping () -> TimeInterval = { Date().timeIntervalSince1970 }
    ) {
        self.store = store
        self.fake = fake
        self.clock = clock
        hub = LightState(remembered: Self.loadLights(store))
        names = store.dictionary(forKey: Key.names) as? [String: String] ?? [:]
        lane = BoardLane(rawValue: store.string(forKey: Key.lane) ?? "") ?? .lan
        lanHost = store.string(forKey: Key.host) ?? ""
        link.onState = { [weak self] in self?.follow($0) }
        link.onMessage = { [weak self] in self?.receive($0) }
        Timer.publish(every: 0.5, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }.store(in: &watches)
    }

    // MARK: - 연결

    var address: String {
        if let fake { return fake.host }
        return lane == .lan && !lanHost.isEmpty ? lanHost : lane.host
    }

    private var port: Int { fake?.port ?? BoardLane.port }

    /// 보드 펌웨어는 192.168.10.1 부터 254 사이의 고정 주소만 받습니다.
    static func usableHost(_ text: String) -> Bool {
        if text.isEmpty { return true }
        guard text.hasPrefix("192.168.10."), let last = Int(text.dropFirst(11)) else { return false }
        return (1...254).contains(last) && text == "192.168.10.\(last)"
    }

    /// 설정 화면의 「보드 정보」 줄. 보드가 알려 준 것만 넣습니다.
    var boardInfo: [(title: String, value: String)] {
        [("주소", "\(address):\(port)"),
         ("펌웨어", hub.firmware),
         ("와이파이 MAC", macs["wifiMac"] ?? ""),
         ("핫스팟 MAC", macs["apMac"] ?? "")].filter { !$0.1.isEmpty }
    }

    func setActive(_ on: Bool) {
        guard on != active else { return }
        active = on
        if on {
            link.connect(host: address, port: port)
        } else {
            var last: [[String: Any]] = []
            change { last = $0.leave() }
            link.finish(last)
            saveLights()
        }
    }

    func setLink(_ next: BoardLane, host: String) {
        guard Self.usableHost(host) else { return }
        lane = next
        lanHost = host
        store.set(next.rawValue, forKey: Key.lane)
        store.set(host, forKey: Key.host)
        note("연결 방식: \(next.title) · \(address)")
        if active { reopen() }
    }

    func reopen() {
        link.disconnect()
        link.connect(host: address, port: port)
    }

    private func follow(_ state: LightState.Connection) {
        let before = hub.connection
        change { $0.connect(state, now: clock()) }
        if before == .online, state != .online { note("보드 연결이 끊겼습니다.") }
        if before != .online, state == .online { note("보드에 붙었습니다. \(address)") }
    }

    private func receive(_ message: [String: Any]) {
        for key in ["wifiMac", "apMac"] {
            if let mac = message[key] as? String, !mac.isEmpty { macs[key] = mac }
        }
        var said: LightState.Note?
        change { said = $0.receive(message, now: clock()) }
        if let said {
            note(said.id.isEmpty ? said.text : "\(name(said.id)): \(said.text)")
            saveLights()
        }
        pump()
    }

    private func tick() {
        guard active else { return }
        change { $0.tick(now: clock()) }
        if hub.stuck(now: clock()) {
            note("보드가 답하지 않아 다시 붙습니다.")
            reopen()
        }
        pump()
    }

    /// 보낼 수 있는 글을 모두 내보냅니다.
    private func pump() {
        while true {
            var message: [String: Any]?
            change { message = $0.next(now: clock()) }
            guard let message else { return }
            link.send(message)
        }
    }

    private func change(_ edit: (inout LightState) -> Void) {
        var next = hub
        edit(&next)
        guard next != hub else { return }
        let moved = next.lights.map(\.id) != hub.lights.map(\.id)
        hub = next
        if moved { saveLights() }
    }

    private func note(_ text: String) {
        log.insert("\(Self.stamp.string(from: Date()))  \(text)", at: 0)
        if log.count > 40 { log.removeLast(log.count - 40) }
    }

    // MARK: - 폰에 남기는 것

    /// 막대가 지난번 자리에서 시작하도록 값도 남깁니다. 켜졌는지는 알 수 없으므로 남기지 않습니다.
    private func saveLights() {
        store.set(hub.lights.map { [String($0.index), $0.id, $0.name, String($0.brightness), String($0.kelvin)] },
                  forKey: Key.lights)
    }

    private static func loadLights(_ store: UserDefaults) -> [LightState.Light] {
        (store.array(forKey: Key.lights) as? [[String]] ?? []).compactMap { row in
            guard row.count == 5, let index = Int(row[0]), let brightness = Int(row[3]), let kelvin = Int(row[4]) else { return nil }
            var light = LightState.Light(index: index, id: row[1], name: row[2])
            light.brightness = brightness
            light.kelvin = kelvin
            return light
        }
    }

    /// 사용자가 붙인 이름입니다. 없으면 보드가 아는 블루투스 이름을 씁니다.
    func name(_ id: String) -> String { names[id] ?? hub.light(id)?.name ?? id }

    /// 폰에만 저장합니다. 보드는 블루투스 이름으로 조명을 찾으므로 보드의 이름은 바꾸지 않습니다.
    func rename(_ id: String, to text: String) {
        let clean = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.nameLimit))
        names[id] = clean.isEmpty ? nil : clean
        store.set(names, forKey: Key.names)
    }

    // MARK: - 명령

    func choose(_ ids: [String], brightness: Int? = nil, kelvin: Int? = nil, on: Bool? = nil) {
        change { hub in
            for id in ids { hub.choose(id, brightness: brightness, kelvin: kelvin, on: on, now: clock()) }
        }
        pump()
    }

    func search(_ kind: LightState.Kind, id: String = "", name: String = "") {
        change { $0.search(kind, id: id, name: name, now: clock()) }
        pump()
    }
}
