import Combine
import Foundation

/// 보드로 글을 보내는 문입니다. 시험에서는 가짜로 바꿔 실제 장비에 닿지 않게 합니다.
@MainActor
protocol HubPort: AnyObject {
    func send(_ payload: [String: Any]) async -> Bool
}

extension BoardSocket: HubPort {}

/// 올리맥스 보드 한 대와 그 보드가 보는 카메라들입니다. 폰은 카메라에 직접 붙지 않습니다.
@MainActor
final class GoProDesk: ObservableObject {
    enum Key {
        static let lane = "[스마트고프로]_연결방식"
        static let host = "[스마트고프로]_보드주소"
        static let cameras = "[스마트고프로]_카메라목록"
        static let groups = "[스마트고프로]_묶음"
        static let target = "[스마트고프로]_대상"
    }

    static let lanes: [BoardLane] = [.lan, .poe, .ap]
    static let targets = ["all", "A", "B", "C"]
    static let groupNames = ["A", "B", "C"]
    /// 10초마다 보내는 ping 에 두 번 넘게 답이 없으면 끊긴 것으로 봅니다.
    private static let silence: TimeInterval = 25

    @Published private(set) var hub: HubState
    @Published private(set) var groups: [String: [String]]
    @Published var target: String { didSet { store.set(target, forKey: Key.target) } }
    @Published private(set) var lane: BoardLane
    @Published private(set) var lanHost: String
    @Published private(set) var log: [String] = []

    private let socket: BoardSocket
    private let port: HubPort
    private let store: UserDefaults
    private let fake: (host: String, port: Int)?
    private let clock: () -> TimeInterval
    private var watches: Set<AnyCancellable> = []
    private var active = false
    private var heardAt: TimeInterval = 0
    /// 누른 순서대로 한 줄로 보냅니다. 녹화 바로 뒤의 정지가 앞지르면 안 됩니다.
    private var outbox: Task<Void, Never>?
    /// 연결이 바뀔 때마다 올라갑니다.
    private var round = 0

    private static let stamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    /// 디버그 빌드에서 가짜 보드 주소(`127.0.0.1:8181`)를 줄 때만 씁니다. 이 값이 있으면 실제 보드에 붙지 않습니다.
    nonisolated static let launchFake: (host: String, port: Int)? = {
        #if DEBUG
        let parts = (ProcessInfo.processInfo.environment["SMART_GOPRO_BOARD"] ?? "").split(separator: ":")
        guard parts.count == 2, let port = Int(parts[1]) else { return nil }
        return (String(parts[0]), port)
        #else
        return nil
        #endif
    }()

    init(
        socket: BoardSocket = BoardSocket(),
        port: HubPort? = nil,
        store: UserDefaults = .standard,
        fake: (host: String, port: Int)? = GoProDesk.launchFake,
        clock: @escaping () -> TimeInterval = { Date().timeIntervalSince1970 }
    ) {
        self.socket = socket
        self.port = port ?? socket
        self.store = store
        self.fake = fake
        self.clock = clock
        hub = HubState(remembered: Self.loadCameras(store))
        groups = store.dictionary(forKey: Key.groups) as? [String: [String]] ?? [:]
        target = store.string(forKey: Key.target).flatMap { Self.targets.contains($0) ? $0 : nil } ?? "all"
        let saved = BoardLane(stored: store.string(forKey: Key.lane) ?? "")
        lane = Self.lanes.contains(saved) ? saved : .lan
        lanHost = store.string(forKey: Key.host) ?? ""
        socket.onMessage = { [weak self] message in
            MainActor.assumeIsolated { self?.receive(message) }
        }
        socket.onAlive = { [weak self] in
            MainActor.assumeIsolated { self?.heard() }
        }
        socket.$state.sink { [weak self] state in
            MainActor.assumeIsolated { self?.follow(state) }
        }.store(in: &watches)
        Timer.publish(every: 1, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }.store(in: &watches)
    }

    // MARK: - 연결

    var address: String {
        if let fake { return fake.host }
        return lane == .lan && !lanHost.isEmpty ? lanHost : lane.host
    }

    /// 보드 펌웨어는 192.168.10.1 부터 254 사이의 고정 주소만 받습니다.
    static func usableHost(_ text: String) -> Bool {
        if text.isEmpty { return true }
        guard text.hasPrefix("192.168.10."), let last = Int(text.dropFirst(11)) else { return false }
        return (1...254).contains(last) && text == "192.168.10.\(last)"
    }

    /// 설정 화면의 「보드 정보」 줄. 보드가 알려 준 것만 넣습니다.
    var boardInfo: [(title: String, value: String)] {
        [("주소", "\(address):\(fake?.port ?? lane.port)"),
         ("펌웨어", hub.firmware),
         ("와이파이 MAC", socket.wifiMac),
         ("이더넷 MAC", socket.ethMac),
         ("핫스팟 MAC", socket.apMac)].filter { !$0.1.isEmpty }
    }

    func setActive(_ on: Bool) {
        guard on != active else { return }
        active = on
        if on { open() } else { socket.disconnect() }
    }

    func setLink(_ next: BoardLane, host: String) {
        guard Self.lanes.contains(next), Self.usableHost(host) else { return }
        lane = next
        lanHost = host
        store.set(next.rawValue, forKey: Key.lane)
        store.set(host, forKey: Key.host)
        note("연결 방식: \(next.title) · \(address)")
        if active { reopen() }
    }

    func reopen() {
        socket.disconnect()
        open()
    }

    private func open() {
        socket.lane = lane
        socket.reportedHost = address
        socket.reportedPort = fake?.port ?? lane.port
        socket.connect()
    }

    private func follow(_ state: BoardLinkState) {
        heardAt = clock()
        let before = hub.connection
        if state != .online { round += 1 }
        switch state {
        case .offline: change { $0.connect(.offline) }
        case .connecting: change { $0.connect(.connecting) }
        case .online: change { $0.connect(.online) }
        }
        if before == .online, hub.connection != .online { note("보드 연결이 끊겼습니다.") }
        if before != .online, hub.connection == .online { note("보드에 붙었습니다. \(address)") }
    }

    private func heard() { heardAt = clock() }

    func receive(_ message: [String: Any]) {
        let now = clock()
        heardAt = now
        change { $0.receive(message, now: now) }
        if let ok = message["ack"] as? Bool {
            let reason = message["reason"] as? String ?? ""
            note(reason.isEmpty ? (ok ? "카메라가 받았습니다." : "카메라가 받지 않았습니다.") : reason)
        }
    }

    private func tick() {
        let now = clock()
        change { $0.tick(now: now) }
        darkenNext(now)
        guard active, hub.connection == .online, now - heardAt > Self.silence else { return }
        note("보드가 답하지 않아 다시 붙습니다.")
        reopen()
    }

    private func change(_ edit: (inout HubState) -> Void) {
        var next = hub
        edit(&next)
        guard next != hub else { return }
        let identity = { (list: [HubState.Camera]) in list.map { [$0.id, $0.name, $0.kind, $0.ble] } }
        let moved = identity(next.cameras) != identity(hub.cameras)
        hub = next
        if moved { store.set(identity(next.cameras), forKey: Key.cameras) }
    }

    private static func loadCameras(_ store: UserDefaults) -> [HubState.Camera] {
        (store.array(forKey: Key.cameras) as? [[String]] ?? []).compactMap { row in
            row.count == 4 ? HubState.Camera(id: row[0], name: row[1], kind: row[2], ble: row[3]) : nil
        }
    }

    func note(_ text: String) {
        log.insert("\(Self.stamp.string(from: Date()))  \(text)", at: 0)
        if log.count > 40 { log.removeLast(log.count - 40) }
    }

    // MARK: - 묶음

    func members(_ name: String) -> [String] {
        let ids = groups[name] ?? []
        return hub.cameras.filter { $0.controllable && ids.contains($0.id) }.map(\.id)
    }

    func toggle(_ id: String, in name: String) {
        var ids = groups[name] ?? []
        if let at = ids.firstIndex(of: id) { ids.remove(at: at) } else { ids.append(id) }
        groups[name] = ids
        store.set(groups, forKey: Key.groups)
    }

    func forget(_ id: String) {
        change { $0.forget(id) }
        guard hub.camera(id) == nil else { return }
        groups = groups.mapValues { $0.filter { $0 != id } }
        store.set(groups, forKey: Key.groups)
    }

    // MARK: - 명령

    func targetIds(start: Bool) -> [String] {
        target == "all" ? hub.everyone(start: start, now: clock()) : members(target)
    }

    func record(_ id: String, start: Bool) {
        guard hub.canSend(id, .record, start: start), let camera = hub.camera(id) else { return }
        send([id], HubState.Job(kind: .record, start: start), HubState.recordMessage(camera, start: start))
    }

    /// 고른 대상 전부에 보냅니다. 보드 목록에 있는 카메라는 한 번에, 목록에서 빠진 카메라는 이름까지 넣어 따로 보냅니다.
    func recordTarget(start: Bool) {
        let ids = targetIds(start: start).filter { hub.canSend($0, .record, start: start) }
        let listed = ids.filter { hub.camera($0)?.listed == true }
        if !listed.isEmpty {
            send(listed, HubState.Job(kind: .record, start: start),
                 HubState.recordMessage(group: target, ids: listed, start: start))
        }
        let near = Set(hub.everyone(start: start, now: clock()))
        for id in ids where !listed.contains(id) {
            if near.contains(id) {
                record(id, start: start)
            } else {
                change { $0.reject(id, "보드가 찾지 못해 보내지 않았습니다.") }
            }
        }
    }

    func setSetting(_ id: String, setting: Int, value: Int) {
        guard hub.canSend(id, .setting), let camera = hub.camera(id) else { return }
        send([id], HubState.Job(kind: .setting, setting: setting, value: value),
             HubState.settingMessage(camera, setting: setting, value: value))
    }

    func setTally(_ id: String, on: Bool) {
        guard hub.canSend(id, .tally), let camera = hub.camera(id), !camera.isAction else { return }
        send([id], HubState.Job(kind: .tally, start: on), HubState.tallyMessage(camera, on: on))
    }

    /// 정지를 마친 고프로의 LED를 한 대씩 끕니다. 정지와 따로 보내, LED가 실패해도 정지에는 영향이 없습니다.
    private func darkenNext(_ now: TimeInterval) {
        guard let id = hub.nextDarken(now: now), let camera = hub.camera(id) else { return }
        send([id], HubState.Job(kind: .tally, start: false, quiet: true), HubState.tallyMessage(camera, on: false))
    }

    private func send(_ ids: [String], _ job: HubState.Job, _ payload: [String: Any]) {
        let now = clock()
        change { hub in ids.forEach { hub.begin($0, job, now: now) } }
        let before = outbox
        let mine = round
        outbox = Task {
            await before?.value
            // 끊긴 사이 밀린 명령을 다시 붙은 뒤에 보내지 않습니다.
            guard mine == round else { return }
            guard await port.send(payload) == false, mine == round else { return }
            change { hub in ids.forEach { hub.cancel($0, job.kind) } }
        }
    }
}
