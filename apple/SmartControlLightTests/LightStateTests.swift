import XCTest

/// 안드로이드 `LightStateTest.kt` 와 같은 `test/smart_light_cases.json` 을 읽어 두 앱의 판단이 같은지 봅니다.
final class LightStateTests: XCTestCase {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    func testSharedCases() throws {
        let data = try Data(contentsOf: Self.root.appendingPathComponent("test/smart_light_cases.json"))
        let cases = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        XCTAssertGreaterThan(cases.count, 20)
        for item in cases { try run(item) }
    }

    private func run(_ item: [String: Any]) throws {
        var hub = LightState(remembered: (item["remembered"] as? [[String: Any]] ?? []).map {
            var light = LightState.Light(index: $0["index"] as! Int, id: $0["id"] as! String, name: $0["name"] as! String)
            light.brightness = $0["brightness"] as! Int
            light.kelvin = $0["kelvin"] as! Int
            return light
        })
        var note: LightState.Note?
        for (number, step) in (item["steps"] as? [[String: Any]] ?? []).enumerated() {
            let now = try XCTUnwrap(step["at"] as? Double)
            let id = step["id"] as? String ?? ""
            let at = "\(item["name"] ?? "") · \(number)"
            switch step["do"] as? String {
            case "connect":
                let states: [String: LightState.Connection] = ["online": .online, "connecting": .connecting, "offline": .offline]
                hub.connect(try XCTUnwrap(states[step["state"] as? String ?? ""]), now: now)
            case "message":
                note = hub.receive(try XCTUnwrap(step["message"] as? [String: Any]), now: now)
            case "choose":
                hub.choose(id, brightness: step["brightness"] as? Int, kelvin: step["kelvin"] as? Int, on: step["on"] as? Bool, now: now)
            case "search":
                let kind = try XCTUnwrap(LightState.Kind(rawValue: step["kind"] as? String ?? ""))
                hub.search(kind, id: id, name: step["name"] as? String ?? "", now: now)
            case "next":
                XCTAssertEqual(hub.next(now: now) as NSDictionary?, step["want"] as? NSDictionary, at)
            case "leave":
                XCTAssertEqual(hub.leave() as NSArray, step["want"] as? NSArray, at)
            case "tick": hub.tick(now: now)
            case "expect": try check(hub, step, note, now, at)
            default: XCTFail("모르는 단계 \(at)")
            }
        }
    }

    private func check(_ hub: LightState, _ want: [String: Any], _ note: LightState.Note?, _ now: TimeInterval, _ at: String) throws {
        if let board = want["board"] as? String { XCTAssertEqual(hub.board.rawValue, board, at) }
        if want.keys.contains("note") { XCTAssertEqual(note?.text, want["note"] as? String, at) }
        for link in [LightState.Link.linked, .lost, .unknown] {
            if let count = want[link.rawValue] as? Int { XCTAssertEqual(hub.count(link), count, "\(at) \(link)") }
        }
        if let can = want["canChoose"] as? Bool { XCTAssertEqual(hub.canChoose, can, at) }
        if let stuck = want["stuck"] as? Bool { XCTAssertEqual(hub.stuck(now: now), stuck, at) }
        if let text = want["choreNote"] as? String { XCTAssertEqual(hub.choreNote, text, at) }
        if let ids = want["found"] as? [String] { XCTAssertEqual(hub.found.map(\.id), ids, at) }
        if let ids = want["ids"] as? [String] { XCTAssertEqual(hub.lights.map(\.id), ids, at) }
        for row in want["lights"] as? [[String: Any]] ?? [] {
            let light = try XCTUnwrap(hub.light(row["id"] as? String ?? ""), at)
            let spot = "\(at) \(light.id)"
            if let phase = row["phase"] as? String { XCTAssertEqual(hub.phase(light).rawValue, phase, spot) }
            if let link = row["link"] as? String { XCTAssertEqual(light.link.rawValue, link, spot) }
            if let brightness = row["brightness"] as? Int { XCTAssertEqual(light.brightness, brightness, spot) }
            if let kelvin = row["kelvin"] as? Int { XCTAssertEqual(light.kelvin, kelvin, spot) }
            if let told = row["told"] as? String { XCTAssertEqual(light.told?.text, told, spot) }
            if let error = row["error"] as? String { XCTAssertEqual(light.error, error, spot) }
            if row.keys.contains("shownOn") { XCTAssertEqual(light.shownOn, row["shownOn"] as? Bool, spot) }
        }
    }
}
