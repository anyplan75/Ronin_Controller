import Foundation

/// 보드가 보낸 글과 사용자가 고른 값으로 조명 상태를 판단합니다. 안드로이드의 `LightState.kt` 와 같은 규칙입니다.
///
/// 조명은 받은 값을 답해 주지 않습니다. 보드도 그 답을 앱에 넘기지 않습니다. 그래서 「고른 값」과
/// 「보드가 받았거나 조명에 보냈다고 답한 값」을 따로 두고, 조명이 실제로 그 밝기라고는 말하지 않습니다.
struct LightState: Equatable {
    enum Connection { case offline, connecting, online }
    enum Board: String { case offline, connecting, checking, online, busy, silent, wrong }
    enum Link: String { case unknown, linked, lost }
    enum Phase: String { case none, sending, held, failed, taken, passed, stale }
    enum Kind: String {
        case state, set, scan, pair, auto
        /// 보드가 몇 초씩 다른 일을 못 하는 명령입니다. 혼자 보냅니다.
        var alone: Bool { self == .scan || self == .pair || self == .auto }
    }

    struct Value: Equatable {
        var brightness: Int
        var kelvin: Int
        var on: Bool
        var text: String { on ? "밝기 \(brightness)% · \(kelvin)K" : "끄기" }
    }

    struct Light: Equatable, Identifiable {
        var index: Int
        let id: String
        /// 보드가 아는 블루투스 이름입니다. 사용자가 붙인 이름은 `LightDesk` 에 있습니다.
        var name: String
        var linked: Bool?
        var rssi: Int?
        /// 고른 값입니다. 앱을 막 켰을 때는 켜졌는지 모르므로 `on` 이 비어 있습니다.
        var brightness = 40
        var kelvin = 4500
        var on: Bool?
        /// 아직 보내지 못한 값이 있으면 마지막으로 만진 때입니다.
        var owedAt: TimeInterval?
        /// 보드가 받았다고 답한 마지막 값입니다.
        var told: Value?
        var toldAt: TimeInterval = 0
        /// 보드가 조명에 보내기까지 마쳤는지입니다. 예약만 했으면 다음 상태 답에서 정해집니다.
        var settled = false
        /// 값을 보낸 뒤 조명이 끊긴 적이 있습니다.
        var stale = false
        var error = ""

        var shownOn: Bool? { stale ? nil : told?.on }
        var link: Link { linked.map { $0 ? .linked : .lost } ?? .unknown }
    }

    struct Found: Equatable, Identifiable {
        let id: String
        let name: String
    }

    struct Request: Equatable {
        var kind: Kind
        var id = ""
        var name = ""
        var value: Value?
        var at: TimeInterval = 0
        /// 사용자가 이 값을 만진 때입니다.
        var since: TimeInterval = 0
    }

    struct Note: Equatable {
        var id: String
        var text: String
    }

    static let brightnessRange = 0...100
    static let kelvinRange = 2700...6500
    /// 이만큼 답이 없으면 연결됨으로 보이지 않습니다.
    static let quiet: TimeInterval = 5
    /// 이보다 오래된 값은 조명이 다시 붙어도 보내지 않습니다. 잊을 때쯤 갑자기 켜지면 안 됩니다.
    static let keep: TimeInterval = 60

    private(set) var connection = Connection.offline
    private(set) var lights: [Light]
    private(set) var found: [Found] = []
    private(set) var choreNote = ""
    private(set) var firmware = ""
    /// 보드는 받은 순서대로 답하고 답에 번호가 없습니다. 맨 앞이 다음 답의 주인입니다.
    private(set) var flights: [Request] = []
    private(set) var chore: Request?
    private var job = ""
    private var greeted = false
    private var hasList = false
    private var silent = false
    private var onlineAt: TimeInterval = 0
    private var listAt: TimeInterval = 0

    init(remembered: [Light] = []) { lights = remembered }

    // MARK: - 보기

    var board: Board {
        switch connection {
        case .offline: return .offline
        case .connecting: return .connecting
        case .online: break
        }
        if !job.isEmpty && job != "light" { return .wrong }
        if searching { return .busy }
        if silent { return .silent }
        return hasList ? .online : .checking
    }

    /// 찾기나 붙이기가 끝나지 않았습니다.
    var searching: Bool { chore != nil || flights.contains { $0.kind.alone } }

    /// 잠깐 끊긴 동안에도 손을 따라가게 하고, 마지막 값은 다시 붙은 뒤 보냅니다.
    var canChoose: Bool { board != .offline && board != .wrong }

    func light(_ id: String) -> Light? { lights.first { $0.id == id } }
    func count(_ link: Link) -> Int { lights.filter { $0.link == link }.count }

    func phase(_ light: Light) -> Phase {
        if flights.contains(where: { $0.kind == .set && $0.id == light.id }) { return .sending }
        if light.owedAt != nil { return connection == .online && light.linked == true ? .sending : .held }
        if !light.error.isEmpty { return .failed }
        if light.told == nil { return .none }
        if light.stale { return .stale }
        return light.settled ? .passed : .taken
    }

    // MARK: - 사용자가 고름

    /// 막대를 움직이면 값이 달라졌을 때만, 켜기·끄기를 누르면 언제나 보냅니다.
    /// 꺼 둔 조명의 막대는 값만 기억했다가 켤 때 함께 보냅니다.
    mutating func choose(_ id: String, brightness: Int? = nil, kelvin: Int? = nil, on: Bool? = nil, now: TimeInterval) {
        guard canChoose, let at = lights.firstIndex(where: { $0.id == id }) else { return }
        let before = lights[at]
        if let brightness { lights[at].brightness = Self.clamp(brightness, Self.brightnessRange) }
        if let kelvin { lights[at].kelvin = Self.clamp(kelvin, Self.kelvinRange) }
        if let on {
            lights[at].on = on
        } else {
            guard before.brightness != lights[at].brightness || before.kelvin != lights[at].kelvin else { return }
            guard before.on != false else { return }
            lights[at].on = true
        }
        lights[at].owedAt = now
        lights[at].error = ""
    }

    mutating func search(_ kind: Kind, id: String = "", name: String = "", now: TimeInterval) {
        guard kind.alone, board == .online else { return }
        chore = Request(kind: kind, id: id, name: name, since: now)
        choreNote = ""
    }

    private static func clamp(_ value: Int, _ range: ClosedRange<Int>) -> Int {
        min(range.upperBound, max(range.lowerBound, value))
    }

    // MARK: - 보내기

    /// 지금 보낼 글 하나를 꺼냅니다. 조명마다 답을 기다리는 명령은 하나뿐이고, 그동안 고른 값은 마지막 것만 남습니다.
    mutating func next(now: TimeInterval) -> [String: Any]? {
        guard connection == .online, greeted, board != .wrong, !flights.contains(where: { $0.kind.alone }) else { return nil }
        if let chore {
            guard flights.isEmpty else { return nil }
            self.chore = nil
            return launch(chore, now)
        }
        if hasList, let light = ready.first(where: { light in
            !flights.contains { $0.kind == .set && $0.id == light.id }
        }) {
            return launch(take(light), now)
        }
        guard flights.isEmpty, now >= pollAt else { return nil }
        return launch(Request(kind: .state, since: now), now)
    }

    /// 앱이 뒤로 갈 때 답을 기다리지 않고 내보낼 마지막 값들입니다. 끊긴 조명의 값은 버립니다.
    mutating func leave() -> [[String: Any]] {
        let last = ready.map { message(take($0)) }
        for at in lights.indices { lights[at].owedAt = nil }
        chore = nil
        return last
    }

    /// 오래 기다린 조명부터 보냅니다. 끊긴 조명에 보내면 보드가 붙느라 다른 조명까지 몇 초씩 멈추므로 기다립니다.
    private var ready: [Light] {
        lights.filter { $0.owedAt != nil && $0.linked == true }.sorted { $0.owedAt! < $1.owedAt! }
    }

    private var pollAt: TimeInterval {
        guard hasList else { return onlineAt }
        let unsettled = lights.filter { $0.told != nil && !$0.settled && !$0.stale }.map(\.toldAt).max()
        let gap: TimeInterval = lights.contains { $0.owedAt != nil } ? 1 : 3
        return min(listAt + gap, unsettled.map { max($0, listAt) + 0.5 } ?? .infinity)
    }

    private mutating func take(_ light: Light) -> Request {
        let at = lights.firstIndex { $0.id == light.id }!
        lights[at].owedAt = nil
        return Request(kind: .set, id: light.id, name: light.name,
                       value: Value(brightness: light.brightness, kelvin: light.kelvin, on: light.on ?? true),
                       since: light.owedAt!)
    }

    private mutating func launch(_ request: Request, _ now: TimeInterval) -> [String: Any] {
        var request = request
        request.at = now
        flights.append(request)
        return message(request)
    }

    private func message(_ request: Request) -> [String: Any] {
        // 보드가 모르는 op 입니다. 조명은 건드리지 않고 「받지 않는 명령」이라는 답에 저장된 조명 목록을 붙여 줍니다.
        guard request.kind != .state else { return ["op": "state"] }
        var message: [String: Any] = ["op": "light", "action": request.kind.rawValue]
        if request.id.contains(":") { message["id"] = request.id }
        if !request.name.isEmpty { message["name"] = request.name }
        if let value = request.value {
            message["index"] = light(request.id)?.index ?? 0
            message["brightness"] = value.brightness
            message["kelvin"] = value.kelvin
            message["on"] = value.on
        }
        return message
    }

    // MARK: - 소식

    mutating func connect(_ next: Connection, now: TimeInterval) {
        connection = next
        guard next != .online else {
            onlineAt = now
            return
        }
        // 답을 못 받은 값은 닿았는지 모르므로 다시 보낼 것으로 돌려놓습니다.
        for request in flights where request.kind == .set { owe(request.id, request.since) }
        if searching { choreNote = "보드 연결이 끊겨 끝내지 못했습니다." }
        flights = []
        chore = nil
        job = ""
        greeted = false
        hasList = false
        silent = false
        for at in lights.indices { lights[at].linked = nil; lights[at].rssi = nil }
    }

    /// 돌려주는 글은 기록에 남길 만한 것뿐입니다. 막대를 움직이는 동안의 답은 남기지 않습니다.
    mutating func receive(_ message: [String: Any], now: TimeInterval) -> Note? {
        guard connection == .online else { return nil }
        if let job = message["job"] as? String { self.job = job }
        if let fw = message["fw"] as? String { firmware = fw }
        if message["hello"] as? Bool == true { greeted = true }
        let list = message["savedLightsList"] as? [[String: Any]]
        guard message["hello"] == nil, let ack = message["ack"] as? Bool, !flights.isEmpty else {
            if let list { merge(list, asked: now, now) }
            return nil
        }
        silent = false
        let request = flights.removeFirst()
        if let list { merge(list, asked: request.at, now) }
        let said = message["reason"] as? String ?? ""
        let reason = said.isEmpty ? (ack ? "보드가 받았습니다." : "보드가 받지 않았습니다.") : said
        switch request.kind {
        case .state:
            return nil
        case .set:
            return finish(request, ack, reason, now)
        case .scan:
            found = rows(message["lights"]).compactMap { row in
                let id = row["id"] as? String ?? "", name = row["name"] as? String ?? ""
                return id.isEmpty || name.isEmpty ? nil : Found(id: id, name: name)
            }
        case .pair, .auto:
            break
        }
        choreNote = reason
        return Note(id: "", text: reason)
    }

    private mutating func finish(_ request: Request, _ ack: Bool, _ reason: String, _ now: TimeInterval) -> Note? {
        guard let at = lights.firstIndex(where: { $0.id == request.id }), let value = request.value else { return nil }
        if ack {
            lights[at].told = value
            lights[at].toldAt = now
            lights[at].settled = !reason.contains("예약")
            lights[at].stale = false
            lights[at].error = ""
            return lights[at].owedAt == nil ? Note(id: request.id, text: "\(value.text) 보드가 받음") : nil
        }
        if lights[at].owedAt == nil { lights[at].error = reason }
        if lights[at].linked != true { owe(request.id, request.since) }
        return Note(id: request.id, text: reason)
    }

    private mutating func owe(_ id: String, _ since: TimeInterval) {
        guard let at = lights.firstIndex(where: { $0.id == id }), lights[at].owedAt == nil else { return }
        lights[at].owedAt = since
    }

    private func rows(_ value: Any?) -> [[String: Any]] { value as? [[String: Any]] ?? [] }

    private mutating func merge(_ list: [[String: Any]], asked: TimeInterval, _ now: TimeInterval) {
        lights = list.compactMap { row in
            let name = row["name"] as? String ?? ""
            guard !name.isEmpty else { return nil }
            let index = row["index"] as? Int ?? 0
            let mac = row["id"] as? String ?? ""
            let id = mac.isEmpty ? "칸 \(index)" : mac
            var light = self.light(id) ?? Light(index: index, id: id, name: name)
            let linked = row["linked"] as? Bool
            light.index = index
            light.name = name
            light.rssi = row["rssi"] as? Int
            if linked == true, light.told != nil, asked >= light.toldAt { light.settled = true }
            if linked == false, light.linked != false {
                // 예약만 하고 끊겼으면 조명에 닿지 않았을 수 있습니다.
                if light.told != nil, !light.settled, light.owedAt == nil { light.owedAt = light.toldAt }
                light.stale = light.told != nil
                if light.owedAt == nil { light.on = nil }
            }
            light.linked = linked
            return light
        }
        hasList = true
        listAt = now
    }

    mutating func tick(now: TimeInterval) {
        silent = flights.first.map { !$0.kind.alone && now - $0.at > Self.quiet } ?? false
        for at in lights.indices {
            guard let since = lights[at].owedAt, now - since > Self.keep else { continue }
            lights[at].owedAt = nil
            lights[at].on = nil
            lights[at].error = "1분 안에 다시 붙지 않아 보내지 않았습니다."
        }
    }

    /// 보드가 너무 오래 답하지 않습니다. 끊고 다시 붙어야 합니다.
    /// 끊긴 조명에 붙는 동안 보드는 몇 초씩 답하지 못하므로 넉넉히 기다립니다.
    func stuck(now: TimeInterval) -> Bool {
        guard connection == .online, board != .wrong else { return false }
        guard greeted else { return now - onlineAt > 8 }
        guard let first = flights.first else { return false }
        return now - first.at > (first.kind == .auto ? 45 : first.kind.alone ? 30 : 25)
    }
}
