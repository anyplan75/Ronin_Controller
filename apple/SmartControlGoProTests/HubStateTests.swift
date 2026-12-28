import XCTest

/// 안드로이드 `HubStateTest.kt` 와 같은 `test/smart_gopro_cases.json` 을 읽어 두 앱의 판단이 같은지 봅니다.
final class HubStateTests: XCTestCase {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    func testSharedCases() throws {
        let data = try Data(contentsOf: Self.root.appendingPathComponent("test/smart_gopro_cases.json"))
        let cases = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        XCTAssertGreaterThan(cases.count, 20)
        for item in cases { try run(item) }
    }

    private func run(_ item: [String: Any]) throws {
        let title = item["name"] as? String ?? ""
        let rows = item["remembered"] as? [[String: String]] ?? []
        var hub = HubState(remembered: rows.map {
            HubState.Camera(id: $0["id"]!, name: $0["name"]!, kind: $0["kind"]!, ble: $0["ble"]!)
        })
        for (number, step) in (item["steps"] as? [[String: Any]] ?? []).enumerated() {
            let now = try XCTUnwrap(step["at"] as? Double)
            let id = step["id"] as? String ?? ""
            let at = "\(title) · \(number)"
            switch step["do"] as? String {
            case "connect":
                switch step["state"] as? String {
                case "online": hub.connect(.online)
                case "connecting": hub.connect(.connecting)
                default: hub.connect(.offline)
                }
            case "message": hub.receive(try XCTUnwrap(step["message"] as? [String: Any]), now: now)
            case "begin":
                let kind = try XCTUnwrap(HubState.JobKind(rawValue: step["kind"] as? String ?? ""))
                hub.begin(id, HubState.Job(kind: kind, start: step["start"] as? Bool ?? false,
                                           setting: step["setting"] as? Int ?? 0, value: step["value"] as? Int ?? 0,
                                           quiet: step["quiet"] as? Bool ?? false), now: now)
            case "cancel": hub.cancel(id, try XCTUnwrap(HubState.JobKind(rawValue: step["kind"] as? String ?? "")))
            case "tick": hub.tick(now: now)
            case "forget": hub.forget(id)
            case "expect": try check(hub, step, now, at)
            default: XCTFail("모르는 단계 \(at)")
            }
        }
    }

    private func check(_ hub: HubState, _ want: [String: Any], _ now: TimeInterval, _ at: String) throws {
        if let board = want["board"] as? String { XCTAssertEqual(hub.board.rawValue, board, at) }
        for record in [HubState.Record.recording, .stopped, .unknown] {
            if let count = want[record.rawValue] as? Int { XCTAssertEqual(hub.count(record), count, "\(at) \(record)") }
        }
        if let ids = want["ids"] as? [String] { XCTAssertEqual(hub.cameras.map(\.id), ids, at) }
        if let ids = want["everyoneStart"] as? [String] { XCTAssertEqual(Set(hub.everyone(start: true, now: now)), Set(ids), at) }
        if let ids = want["everyoneStop"] as? [String] { XCTAssertEqual(Set(hub.everyone(start: false, now: now)), Set(ids), at) }
        if want.keys.contains("lamp") {
            XCTAssertEqual(hub.nextLamp(now: now)?.id, want["lamp"] as? String, at)
            XCTAssertEqual(hub.nextLamp(now: now)?.lamp, want["lampOn"] as? Bool, at)
        }
        for row in want["cameras"] as? [[String: Any]] ?? [] {
            let id = row["id"] as? String ?? ""
            let camera = try XCTUnwrap(hub.camera(id), at)
            let spot = "\(at) \(id)"
            if let link = row["link"] as? String { XCTAssertEqual(hub.link(camera).rawValue, link, spot) }
            if let record = row["record"] as? String { XCTAssertEqual(camera.record.rawValue, record, spot) }
            if let busy = row["busy"] as? Bool { XCTAssertEqual(camera.busy, busy, spot) }
            if let error = row["error"] as? String { XCTAssertTrue(camera.error.contains(error), "\(spot) \(camera.error)") }
            if row["noError"] as? Bool == true { XCTAssertEqual(camera.error, "", spot) }
            if let last = row["last"] as? Bool { XCTAssertEqual(camera.lastStart, last, spot) }
            if row.keys.contains("tally") { XCTAssertEqual(camera.tally, row["tally"] as? Bool, spot) }
            if let settings = row["settings"] as? [String: Int] {
                XCTAssertEqual(Dictionary(uniqueKeysWithValues: camera.settings.map { (String($0.key), $0.value) }), settings, spot)
            }
            if let can = row["sendRecord"] as? Bool { XCTAssertEqual(hub.canSend(id, .record, start: true), can, spot) }
            if let can = row["sendStop"] as? Bool { XCTAssertEqual(hub.canSend(id, .record, start: false), can, spot) }
            if let can = row["sendSetting"] as? Bool { XCTAssertEqual(hub.canSend(id, .setting), can, spot) }
            if let can = row["sendLed"] as? Bool { XCTAssertEqual(hub.canSend(id, .tally), can, spot) }
        }
    }
}
