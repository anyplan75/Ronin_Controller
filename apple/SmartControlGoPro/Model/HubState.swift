import Foundation

/// 올리맥스 보드가 알려 준 것만으로 만든 화면 상태입니다. 통신도 화면도 모르는 순수한 계산입니다.
/// 안드로이드의 `HubState.kt` 와 같은 규칙이고, 두 쪽 모두 `test/smart_gopro_cases.json` 으로 시험합니다.
///
/// 보드가 주는 녹화 값에는 빈틈이 있습니다.
/// - 보드는 카메라에 녹화 여부를 묻지 않습니다. 보드를 거친 녹화 명령만 기억합니다.
/// - 카메라가 스캔에서 한 번 빠지면 그 기억도 지워져, 녹화 중이어도 `false` 로 돌아옵니다.
/// 그래서 `false` 를 곧바로 「정지」로 읽지 않고, 확인한 적이 없으면 「모름」으로 둡니다.
struct HubState: Equatable {
    enum Connection: Equatable { case offline, connecting, online }

    enum Board: String { case offline, connecting, checking, online }

    enum Link: String {
        /// 보드에 붙지 않아 알 수 없음.
        case unknown
        /// 보드의 최신 목록에 있음. 카메라가 명령에 답했다는 뜻은 아닙니다.
        case found
        /// 최근 명령에 카메라가 상태 0으로 답함.
        case answered
        /// 보드의 최신 목록에 없음.
        case missing
    }

    enum Record: String { case recording, stopped, unknown }

    enum JobKind: String { case record, setting, tally }

    struct Job: Equatable {
        var kind: JobKind
        var start = false
        var setting = 0
        var value = 0
        var deadline: TimeInterval = 0
        /// 답이 오기 전에 반대 명령을 또 보냈는지. 그러면 먼저 온 답 하나는 앞 명령의 것일 수 있습니다.
        var overlapped = false
        /// 녹화·정지에 딸려 앱이 스스로 보낸 LED 명령. 실패해도 카메라 오류로 보이지 않고 기록에만 남습니다.
        var quiet = false
    }

    struct Camera: Equatable, Identifiable {
        var id: String
        var name: String
        var kind: String
        var ble: String
        var listed = false
        var seenAt: TimeInterval?
        var record = Record.unknown
        /// 마지막으로 확인한 녹화 명령과 시각. 「모름」일 때 참고로만 보여 줍니다.
        var lastStart: Bool?
        var lastAt: TimeInterval?
        var answeredAt: TimeInterval?
        var error = ""
        var jobs: [Job] = []
        /// 이 앱이 보내고 카메라가 받은 설정 값. 카메라에서 읽어 온 값이 아닙니다.
        var settings: [Int: Int] = [:]
        var tally: Bool?
        /// 이 앱이 보낸 녹화·정지를 카메라가 받아, 차례를 기다리는 LED 켜기(true)·끄기(false).
        var lamp: Bool?

        var isAction: Bool { ble == "FFF0" }
        /// 인스타360은 보드가 이름만 알려 주고 명령은 거절합니다.
        var controllable: Bool { ble != "CE80" }
        var busy: Bool { !jobs.isEmpty }
        func pending(_ kind: JobKind) -> Job? { jobs.first { $0.kind == kind } }
    }

    /// 보드는 마지막 명령 뒤 60초가 지나면 카메라와의 블루투스를 끊습니다.
    static let answeredFor: TimeInterval = 60
    /// 보드의 1초 스캔은 켜져 있는 카메라도 가끔 놓칩니다. 이 시간까지는 「모두」에 넣습니다.
    static let recentFor: TimeInterval = 30
    /// 보드가 한 대에 붙어 보려고 쓰는 가장 긴 시간에 여유를 더한 값입니다.
    static let jobWait: TimeInterval = 40
    /// 녹화·정지가 오간 뒤 이만큼 조용해야 LED 명령을 보냅니다. 카메라를 잇달아 누를 때 끼어들지 않으려는 틈입니다.
    static let lampAfter: TimeInterval = 1
    /// 고프로 LED 설정 번호와 값(공식 SDK 의 모두 켬 3 · 모두 끔 4). 보드의 `tally` 명령은 켜기에 4, 끄기에 0 을 보내
    /// 실기에서 켜지지 않았습니다. 그래서 `tally` 를 쓰지 않고 값을 그대로 넘기는 `camera` 명령으로 보냅니다.
    static let ledSetting = 91
    static let ledOn = 3
    static let ledOff = 4

    private(set) var connection = Connection.offline
    private(set) var hasList = false
    private(set) var cameras: [Camera] = []
    private(set) var firmware = ""
    private var recordAt: TimeInterval = 0

    init(remembered: [Camera] = []) {
        cameras = remembered
    }

    var board: Board {
        switch connection {
        case .offline: return .offline
        case .connecting: return .connecting
        case .online: return hasList ? .online : .checking
        }
    }

    func camera(_ id: String) -> Camera? { cameras.first { $0.id == id } }

    func link(_ camera: Camera) -> Link {
        guard board == .online else { return .unknown }
        if camera.answeredAt != nil { return .answered }
        return camera.listed ? .found : .missing
    }

    func count(_ record: Record) -> Int {
        cameras.filter { $0.controllable && $0.record == record }.count
    }

    // MARK: - 보드 소식

    mutating func connect(_ next: Connection) {
        guard next != connection else { return }
        if connection == .online || next == .online { forgetLive() }
        connection = next
    }

    private mutating func forgetLive() {
        hasList = false
        for index in cameras.indices {
            if cameras[index].jobs.contains(where: { !$0.quiet }) {
                cameras[index].error = "보드 연결이 끊겨 결과를 확인하지 못했습니다."
            }
            cameras[index].jobs = []
            cameras[index].lamp = nil
            cameras[index].listed = false
            cameras[index].seenAt = nil
            cameras[index].answeredAt = nil
            cameras[index].record = .unknown
        }
    }

    mutating func receive(_ message: [String: Any], now: TimeInterval) {
        guard connection == .online else { return }
        if let fw = message["fw"] as? String { firmware = fw }
        if let rows = message["cameras"] as? [[String: Any]] {
            readList(rows, now: now)
        } else if let ok = message["ack"] as? Bool, let id = message["id"] as? String {
            let tally = message["tally"] as? [String: Any]
            let reason = (message["reason"] as? String) ?? (tally?["note"] as? String) ?? ""
            readAnswer(id, ok: ok, reason: reason, recording: message["recording"] as? Bool ?? false, now: now)
        }
    }

    private mutating func readList(_ rows: [[String: Any]], now: TimeInterval) {
        hasList = true
        var seen: Set<String> = []
        for row in rows {
            guard let id = row["id"] as? String, !id.isEmpty,
                  let name = (row["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty,
                  !BoardSocket.looksLikeRoninGimbal(name) else { continue }
            let kind = row["kind"] as? String ?? ""
            let ble = row["ble"] as? String ?? BoardSocket.ble(for: kind)
            seen.insert(id)
            let index: Int
            if let known = cameras.firstIndex(where: { $0.id == id }) {
                index = known
                cameras[index].name = name
                cameras[index].kind = kind
                cameras[index].ble = ble
            } else {
                index = cameras.count
                cameras.append(Camera(id: id, name: name, kind: kind, ble: ble))
            }
            let wasListed = cameras[index].listed
            cameras[index].listed = true
            cameras[index].seenAt = now
            if row["recording"] as? Bool == true {
                if cameras[index].record != .recording { confirm(index, start: true, now: now) }
            } else if cameras[index].record == .recording {
                // 목록에 계속 있던 카메라가 꺼졌으면 누군가 보드로 정지한 것입니다.
                // 빠졌다 돌아온 것이면 보드가 잊은 것일 수 있어 「모름」입니다.
                if wasListed { confirm(index, start: false, now: now) } else { cameras[index].record = .unknown }
            }
        }
        for index in cameras.indices where !seen.contains(cameras[index].id) {
            // 보이던 카메라가 빠지면 앞서 받은 응답도 지금 상태로 보지 않습니다.
            if cameras[index].listed { cameras[index].answeredAt = nil }
            if cameras[index].answeredAt == nil { cameras[index].record = .unknown }
            cameras[index].listed = false
        }
    }

    private mutating func confirm(_ index: Int, start: Bool, now: TimeInterval) {
        cameras[index].record = start ? .recording : .stopped
        cameras[index].lastStart = start
        cameras[index].lastAt = now
        if cameras[index].lamp != start { cameras[index].lamp = nil }
    }

    /// 보드의 답에는 어떤 명령의 답인지가 없어, 글과 보낸 순서로 가립니다.
    private static func answerKind(_ reason: String) -> JobKind? {
        if reason.contains("고프로 설정 \(ledSetting) ") { return .tally }
        if reason.contains("고프로 설정") { return .setting }
        if reason.contains("셔터") || reason.contains("고프로가 상태 0으로") { return .record }
        return nil
    }

    private mutating func readAnswer(_ id: String, ok: Bool, reason: String, recording: Bool, now: TimeInterval) {
        guard let index = cameras.firstIndex(where: { $0.id == id }) else { return }
        let kind = Self.answerKind(reason)
        // 이 앱은 보드의 `tally` 명령을 쓰지 않으니, 그 답은 다른 기기의 것입니다.
        let others = reason.contains("LED를") || reason.contains("LED 91이")
        let found = others ? nil : cameras[index].jobs.firstIndex { kind == nil || $0.kind == kind }
        if ok {
            cameras[index].answeredAt = now
            if found.map({ cameras[index].jobs[$0].quiet }) != true { cameras[index].error = "" }
        }
        guard let at = found else {
            // 다른 기기가 보낸 명령이거나 늦게 온 답입니다.
            if ok, recording { confirm(index, start: true, now: now) }
            return
        }
        let job = cameras[index].jobs[at]
        if job.kind == .record { recordAt = now }
        if ok {
            switch job.kind {
            case .setting: cameras[index].settings[job.setting] = job.value
            case .tally: cameras[index].tally = job.start
            case .record where job.overlapped && !cameras[index].listed:
                // 목록에 없는 카메라는 보드의 녹화 값도 늘 false 라, 겹친 두 명령 중 무엇의 답인지 알 수 없습니다.
                cameras[index].record = .unknown
                cameras[index].error = "명령이 겹쳐 결과를 확인하지 못했습니다."
            case .record:
                let started = job.overlapped ? recording : job.start
                confirm(index, start: started, now: now)
                if !cameras[index].isAction { cameras[index].lamp = started }
                if started != job.start {
                    cameras[index].jobs[at].overlapped = false
                    return
                }
            }
        } else {
            if job.kind == .record, job.overlapped {
                cameras[index].jobs[at].overlapped = false
                return
            }
            fail(index, job, reason.isEmpty ? "카메라가 명령을 받지 않았습니다." : reason)
        }
        cameras[index].jobs.remove(at: at)
    }

    /// 실패한 녹화 명령은 카메라가 실제로 어떤지 알 수 없습니다. 보드가 녹화로 알고 있을 때만 그대로 둡니다.
    private mutating func fail(_ index: Int, _ job: Job, _ reason: String) {
        if job.quiet { return }
        cameras[index].error = reason
        if job.kind == .record, cameras[index].record != .recording { cameras[index].record = .unknown }
    }

    mutating func tick(now: TimeInterval) {
        for index in cameras.indices {
            if let at = cameras[index].answeredAt, now - at >= Self.answeredFor { cameras[index].answeredAt = nil }
            for job in cameras[index].jobs where now >= job.deadline {
                fail(index, job, "보드 답이 오지 않았습니다. 카메라를 확인하세요.")
            }
            cameras[index].jobs.removeAll { now >= $0.deadline }
        }
    }

    // MARK: - 명령

    /// 지금 이 명령을 보내도 되는지. 보드는 같은 카메라의 설정을 하나만 기억해, 겹치면 앞의 것이 사라집니다.
    /// LED 도 설정으로 보내므로 촬영 설정과 함께 보내지 않습니다.
    func canSend(_ id: String, _ kind: JobKind, start: Bool = false) -> Bool {
        guard board == .online, let camera = camera(id), camera.controllable else { return false }
        if kind != .record { return camera.pending(.setting) == nil && camera.pending(.tally) == nil }
        guard let job = camera.pending(.record) else { return true }
        return job.start != start
    }

    /// 보내기 직전에 부릅니다. 답이 먼저 와도 놓치지 않습니다.
    mutating func begin(_ id: String, _ job: Job, now: TimeInterval) {
        guard let index = cameras.firstIndex(where: { $0.id == id }) else { return }
        let ahead = cameras.reduce(0) { $0 + $1.jobs.count }
        var next = job
        next.deadline = now + Self.jobWait * Double(ahead + 1)
        if !job.quiet { cameras[index].error = "" }
        if job.kind == .record { recordAt = now }
        // 반대로 녹화·정지하거나 LED를 손으로 고르면, 남아 있던 LED 명령은 보내지 않습니다.
        if job.kind == .tally || (job.kind == .record && cameras[index].lamp != job.start) { cameras[index].lamp = nil }
        if let at = cameras[index].jobs.firstIndex(where: { $0.kind == job.kind }) {
            next.overlapped = true
            cameras[index].jobs[at] = next
        } else {
            cameras[index].jobs.append(next)
        }
    }

    /// 웹소켓에 쓰지 못했을 때. 카메라에는 아무것도 가지 않았습니다.
    mutating func cancel(_ id: String, _ kind: JobKind) {
        guard let index = cameras.firstIndex(where: { $0.id == id }) else { return }
        let quiet = cameras[index].pending(kind)?.quiet == true
        cameras[index].jobs.removeAll { $0.kind == kind }
        if !quiet { cameras[index].error = "보드에 보내지 못했습니다." }
    }

    /// 지금 LED 명령(`lamp`)을 보낼 카메라 한 대. 보드는 명령을 한 번에 하나만 하므로, 기다리는 녹화·정지가
    /// 하나라도 있으면 보내지 않고 한 대씩만 보냅니다. 보드가 아직 붙어 있을 마지막 카메라부터 보냅니다.
    func nextLamp(now: TimeInterval) -> Camera? {
        guard now - recordAt >= Self.lampAfter,
              !cameras.contains(where: { $0.pending(.record) != nil || $0.pending(.tally)?.quiet == true }) else { return nil }
        return cameras.filter { $0.lamp != nil && canSend($0.id, .tally) }
            .max { ($0.lastAt ?? 0) < ($1.lastAt ?? 0) }
    }

    mutating func reject(_ id: String, _ reason: String) {
        guard let index = cameras.firstIndex(where: { $0.id == id }) else { return }
        cameras[index].error = reason
    }

    /// 「모두」가 가리키는 카메라. 정지는 녹화 중이었던 카메라를 안 보여도 넣습니다.
    func everyone(start: Bool, now: TimeInterval) -> [String] {
        let usable = cameras.filter(\.controllable)
        let listed = usable.filter(\.listed)
        let away = usable.filter { camera in
            guard !camera.listed else { return false }
            if let seen = camera.seenAt, now - seen <= Self.recentFor { return true }
            return !start && camera.lastStart == true
        }
        return (listed + away).map(\.id)
    }

    /// 목록에 없는 카메라만 지웁니다. 보드가 보고 있는 카메라는 지워도 곧 돌아옵니다.
    mutating func forget(_ id: String) {
        cameras.removeAll { $0.id == id && !$0.listed && !$0.busy }
    }

    // MARK: - 보드로 보내는 글

    /// `tally` 를 켜면 보드가 셔터 뒤에 LED 값 4 를 스스로 보냅니다. 늘 꺼서 셔터만 보내고, LED 는 확인된 뒤 따로 보냅니다.
    static func recordMessage(_ camera: Camera, start: Bool) -> [String: Any] {
        ["op": "record-one", "id": camera.id, "name": camera.name, "kind": camera.kind, "ble": camera.ble,
         "start": start, "tally": false]
    }

    static func recordMessage(group: String, ids: [String], start: Bool) -> [String: Any] {
        ["op": "record", "group": group, "start": start, "ids": ids, "tally": false]
    }

    static func tallyMessage(_ camera: Camera, on: Bool) -> [String: Any] {
        settingMessage(camera, setting: ledSetting, value: on ? ledOn : ledOff)
    }

    /// 액션 5 프로는 `mode` 하나만 받습니다. 고프로는 Open GoPro 설정 번호입니다.
    static func settingMessage(_ camera: Camera, setting: Int, value: Int) -> [String: Any] {
        ["op": "camera", "id": camera.id, "name": camera.name, "kind": camera.kind, "ble": camera.ble,
         "setting": camera.isAction ? "mode" : String(setting), "value": String(value)]
    }
}
