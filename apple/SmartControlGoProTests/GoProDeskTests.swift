import XCTest

/// 진짜 `BoardSocket` 으로 이 컴퓨터 안의 가짜 보드(`test/fake_olimex_hub.py`)에 붙어 봅니다. 실제 보드에는 닿지 않습니다.
@MainActor
final class GoProDeskTests: XCTestCase {
    private let g1 = "d4:32:60:aa:00:01"
    private let g2 = "d4:32:60:aa:00:02"
    private let a5 = "e0:7a:34:bb:00:03"
    private var store: UserDefaults!
    private var suite = ""

    override func setUp() async throws {
        suite = "[스마트고프로]_시험_\(UUID().uuidString)"
        store = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        store.removePersistentDomain(forName: suite)
    }

    func testRecordStopSettingAndGroupsAgainstFakeBoard() async throws {
        let board = try FakeBoard(["--cameras", "3"])
        defer { board.stop() }
        let desk = GoProDesk(store: store, fake: ("127.0.0.1", board.port))
        defer { desk.setActive(false) }
        XCTAssertEqual(desk.hub.board, .offline)
        desk.setActive(true)
        try await wait("목록") { desk.hub.board == .online && desk.hub.cameras.count == 3 }
        XCTAssertEqual(desk.hub.count(.recording), 0)
        XCTAssertEqual(desk.hub.count(.unknown), 3)

        desk.recordTarget(start: true)
        XCTAssertEqual(desk.hub.count(.recording), 0, "보내기만 해서는 녹화 중이 아닙니다")
        try await wait("모두 녹화") { desk.hub.count(.recording) == 3 && !desk.hub.cameras.contains(where: \.busy) }
        try await wait("녹화 뒤 LED 켜기", 8) { desk.hub.camera(self.g1)?.tally == true && desk.hub.camera(self.g2)?.tally == true }

        desk.toggle(g1, in: "A")
        desk.toggle(a5, in: "A")
        desk.target = "A"
        desk.recordTarget(start: false)
        try await wait("묶음 A 정지") { desk.hub.count(.stopped) == 2 && desk.hub.count(.recording) == 1 }
        XCTAssertEqual(desk.hub.camera(g2)?.record, .recording)
        try await wait("정지 뒤 LED 끄기") { desk.hub.camera(self.g1)?.tally == false && desk.hub.camera(self.g1)?.busy == false }
        XCTAssertEqual(desk.hub.camera(g2)?.tally, true, "정지하지 않은 카메라의 LED는 그대로입니다")

        desk.setSetting(g1, setting: 2, value: 9)
        desk.setSetting(g1, setting: 3, value: 8)
        desk.setTally(g1, on: true)
        desk.setSetting(a5, setting: 0, value: 1)
        try await wait("설정") { desk.hub.camera(self.g1)?.settings == [2: 9] && desk.hub.camera(self.a5)?.settings == [0: 1] }
        desk.setTally(g1, on: true)
        desk.setTally(a5, on: true)
        try await wait("LED") { desk.hub.camera(self.g1)?.tally == true && desk.hub.camera(self.g1)?.busy == false }

        let sent = board.commands()
        XCTAssertEqual(sent.map { $0["op"] as? String }, ["record", "camera", "camera", "record", "camera", "camera", "camera", "camera"])
        XCTAssertEqual(sent[0]["group"] as? String, "all")
        XCTAssertEqual(sent[0]["tally"] as? Bool, false, "켜면 보드가 LED 값 4 를 스스로 보냅니다")
        XCTAssertEqual(sent[3]["ids"] as? [String], [g1, a5])
        XCTAssertEqual(sent[3]["tally"] as? Bool, false)
        XCTAssertEqual(sent[6]["setting"] as? String, "mode")
        XCTAssertEqual(board.writes(g1), ["셔터 1", "91=3", "셔터 0", "91=4", "2=9", "91=3"])
        XCTAssertEqual(board.writes(g2), ["셔터 1", "91=3"])
        XCTAssertEqual(board.writes(a5), ["셔터 1", "셔터 0", "0=1"], "액션 5에는 LED를 보내지 않습니다")
    }

    func testLedFailureNeitherDelaysNorSpoilsRecordOrStop() async throws {
        let board = try FakeBoard(["--cameras", "3", "--fail-time", "1.5", "--led-fail", g1])
        defer { board.stop() }
        let desk = GoProDesk(store: store, fake: ("127.0.0.1", board.port))
        defer { desk.setActive(false) }
        desk.setActive(true)
        try await wait("목록") { desk.hub.cameras.count == 3 && desk.hub.board == .online }

        for start in [true, false] {
            let want = start ? HubState.Record.recording : .stopped
            desk.recordTarget(start: start)
            try await wait("모두 \(want)", 1.2) { desk.hub.count(want) == 3 }
            try await wait("LED 두 번", 10) {
                desk.hub.camera(self.g2)?.tally == start && desk.hub.nextLamp(now: .infinity) == nil
                    && !desk.hub.cameras.contains(where: \.busy)
            }
            XCTAssertEqual(desk.hub.count(want), 3)
            XCTAssertEqual(desk.hub.cameras.map(\.error), ["", "", ""])
            XCTAssertNil(desk.hub.camera(g1)?.tally)
        }

        desk.record(g2, start: false)
        try await wait("한 대 정지 뒤 LED") { desk.hub.camera(self.g2)?.lamp == nil && !desk.hub.camera(self.g2)!.busy }
        let sent = board.commands()
        XCTAssertEqual(sent.map { $0["op"] as? String }, ["record", "camera", "camera", "record", "camera", "camera", "record-one", "camera"])
        XCTAssertEqual(sent.map { $0["id"] as? String }, [nil, g2, g1, nil, g2, g1, g2, g2])
        XCTAssertEqual(board.writes(g2), ["셔터 1", "91=3", "셔터 0", "91=4", "셔터 0", "91=4"])
    }

    func testFailureMissingAndDroppedBoardNeverLookRecording() async throws {
        let board = try FakeBoard(["--cameras", "2", "--scan", "0.3", "--fail-time", "0.3", "--fail", g2])
        defer { board.stop() }
        let desk = GoProDesk(store: store, fake: ("127.0.0.1", board.port))
        defer { desk.setActive(false) }
        desk.setActive(true)
        try await wait("목록") { desk.hub.cameras.count == 2 && desk.hub.board == .online }
        desk.recordTarget(start: true)
        try await wait("한 대만 녹화") { !desk.hub.cameras.contains(where: \.busy) }
        XCTAssertEqual(desk.hub.camera(g1)?.record, .recording)
        XCTAssertEqual(desk.hub.camera(g2)?.record, .unknown)
        XCTAssertTrue(desk.hub.camera(g2)!.error.contains("붙지 못했습니다"))

        board.order(["hide": [g1]])
        try await wait("안 보임") { desk.hub.camera(self.g1)?.listed == false }
        XCTAssertEqual(desk.hub.camera(g1)?.record, .unknown)
        board.order(["show": [g1]])
        try await wait("다시 보임") { desk.hub.camera(self.g1)?.listed == true }
        XCTAssertEqual(desk.hub.camera(g1)?.record, .unknown, "보드가 녹화 기억을 잃었으므로 정지로 단정하지 않습니다")
        XCTAssertEqual(desk.hub.camera(g1)?.lastStart, true)

        desk.record(g1, start: true)
        try await wait("다시 녹화") { desk.hub.count(.recording) == 1 }
        board.order(["drop": true])
        try await wait("끊김") { desk.hub.board != .online }
        XCTAssertEqual(desk.hub.count(.recording), 0)
        try await wait("저절로 다시 붙음", 8) { desk.hub.board == .online }
    }

    func testMissingCameraIsSentOneByOneAndRememberedNextLaunch() async throws {
        let board = try FakeBoard(["--cameras", "2", "--scan", "0.3", "--fail-time", "0.2"])
        defer { board.stop() }
        let desk = GoProDesk(store: store, fake: ("127.0.0.1", board.port))
        desk.setActive(true)
        try await wait("목록") { desk.hub.cameras.count == 2 && desk.hub.board == .online }
        board.order(["hide": [g2]])
        try await wait("안 보임") { desk.hub.camera(self.g2)?.listed == false }
        desk.recordTarget(start: true)
        try await wait("끝") { !desk.hub.cameras.contains(where: \.busy) }
        let sent = board.commands()
        XCTAssertEqual(sent.map { $0["op"] as? String }, ["record", "record-one"])
        XCTAssertEqual(sent[0]["ids"] as? [String], [g1])
        XCTAssertEqual(sent[1]["name"] as? String, "GoPro 7730")
        desk.setActive(false)
        XCTAssertEqual(desk.hub.board, .offline)

        let next = GoProDesk(store: store, fake: ("127.0.0.1", 9))
        XCTAssertEqual(next.hub.cameras.map(\.name), ["GoPro 4821", "GoPro 7730"])
        XCTAssertEqual(next.hub.count(.unknown), 2)
        next.forget(g2)
        XCTAssertEqual(next.hub.cameras.count, 1)
    }

    func testStopPressedRightAfterRecordArrivesLast() async throws {
        let board = try FakeBoard(["--cameras", "2"])
        defer { board.stop() }
        let desk = GoProDesk(store: store, fake: ("127.0.0.1", board.port))
        defer { desk.setActive(false) }
        desk.setActive(true)
        try await wait("목록") { desk.hub.cameras.count == 2 && desk.hub.board == .online }
        desk.recordTarget(start: true)
        desk.recordTarget(start: false)
        try await wait("끝") { !desk.hub.cameras.contains(where: \.busy) }
        XCTAssertEqual(desk.hub.count(.stopped), 2)
        XCTAssertEqual(board.commands().map { $0["start"] as? Bool }, [true, false])
    }

    func testBoardAddressFollowsFirmwareRange() {
        let desk = GoProDesk(store: store, fake: nil)
        XCTAssertEqual(desk.address, "192.168.10.151")
        for host in ["", "192.168.10.1", "192.168.10.254"] { XCTAssertTrue(GoProDesk.usableHost(host), host) }
        for host in ["192.168.10.0", "192.168.10.255", "192.168.10.07", "192.168.10.", "10.0.0.1", "192.168.10.5/x"] {
            XCTAssertFalse(GoProDesk.usableHost(host), host)
        }
        desk.setLink(.poe, host: "")
        XCTAssertEqual(desk.address, "192.168.10.150")
        desk.setLink(.ap, host: "")
        XCTAssertEqual(desk.address, "192.168.4.1")
        desk.setLink(.usb, host: "")
        XCTAssertEqual(desk.lane, .ap, "USB 점검은 촬영 길이 아니라 고를 수 없습니다")
        desk.setLink(.lan, host: "192.168.10.77")
        XCTAssertEqual(GoProDesk(store: store, fake: nil).address, "192.168.10.77")
    }

    private func wait(_ what: String, _ seconds: TimeInterval = 5, _ done: () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !done() {
            if Date() > end { throw WaitError.timeout(what) }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    private enum WaitError: Error { case timeout(String) }
}

/// 가짜 보드를 자식 프로그램으로 띄웁니다. 빈 포트를 스스로 고릅니다.
private final class FakeBoard {
    let port: Int
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private var text = ""

    init(_ arguments: [String]) throws {
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", HubStateTests.root.appendingPathComponent("test/fake_olimex_hub.py").path,
                             "--job-time", "0.1"] + arguments
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        var line = Data()
        while !line.contains(10) { line.append(output.fileHandleForReading.readData(ofLength: 1)) }
        let hello = try JSONSerialization.jsonObject(with: line) as? [String: Int]
        port = try XCTUnwrap(hello?["port"])
    }

    func order(_ message: [String: Any]) {
        input.fileHandleForWriting.write(try! JSONSerialization.data(withJSONObject: message) + Data([10]))
    }

    /// 지금까지 받은 명령. 가짜 보드는 명령을 받는 즉시 적습니다.
    func commands() -> [[String: Any]] {
        text += String(decoding: output.fileHandleForReading.availableData, as: UTF8.self)
        return text.split(separator: "\n").compactMap {
            try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]
        }.filter { $0["op"] != nil }
    }

    /// `commands()` 로 읽어 둔 것 가운데, 보드가 이 카메라에 쓴 값을 쓴 순서대로 봅니다.
    func writes(_ id: String) -> [String] {
        text.split(separator: "\n").compactMap {
            (try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])?["wrote"] as? String
        }.filter { $0.hasPrefix(id + " ") }.map { String($0.dropFirst(id.count + 1)) }
    }

    func stop() {
        process.terminate()
        process.waitUntilExit()
    }
}
