import XCTest

/// 진짜 웹소켓으로 이 컴퓨터 안의 가짜 보드(`test/fake_s3_light.py`)에 붙어 봅니다. 실제 보드에는 닿지 않습니다.
@MainActor
final class LightDeskTests: XCTestCase {
    private let a = "a4:c1:38:cc:67:55"
    private let b = "a4:c1:38:cc:dd:de"
    private let c = "a4:c1:38:cc:12:34"
    private var store: UserDefaults!
    private var suite = ""

    override func setUp() async throws {
        suite = "[스마트조명]_시험_\(UUID().uuidString)"
        store = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws { store.removePersistentDomain(forName: suite) }

    /// 새 펌웨어(예약하고 바로 답함)와 예전 펌웨어(쓴 뒤 답함) 둘 다에서 끝 값이 조명까지 가야 합니다.
    func testDragSendsLastValueOnBothFirmwares() async throws {
        for firmware in ["1.0.93", "1.0.89"] {
            let (desk, board) = try await start(["--fw", firmware])
            for step in 1...50 {
                desk.choose([a], brightness: 40 + step)
                desk.choose([b], kelvin: 4500 + step * 20)
                try await Task.sleep(nanoseconds: 8_000_000)
            }
            XCTAssertEqual(desk.hub.light(a)?.brightness, 90, "막대 값은 보드 답을 기다리지 않습니다")
            try await wait("끝 값") { self.settled(desk) }
            XCTAssertEqual(desk.hub.light(a)?.told?.text, "밝기 90% · 4500K")
            XCTAssertEqual(desk.hub.light(b)?.told?.text, "밝기 40% · 5500K")
            XCTAssertEqual(LightDesk(store: store, fake: ("127.0.0.1", 9)).hub.light(a)?.brightness, 90, "앱이 갑자기 꺼져도 남습니다")
            let count = board.commands().count
            XCTAssertEqual(board.writes(a).last, "밝기 90% · 4500K", firmware)
            XCTAssertEqual(board.writes(b).last, "밝기 40% · 5500K", firmware)
            XCTAssertLessThan(count, 100, "답을 기다리는 동안의 값은 합쳐집니다")
            desk.setActive(false)
            board.stop()
        }
    }

    func testTogetherThenLostLightComesBack() async throws {
        let (desk, board) = try await start([])
        defer { desk.setActive(false); board.stop() }
        desk.choose([a, b], on: true)
        XCTAssertNil(desk.hub.light(a)?.shownOn, "보내기만 해서는 켜짐이 아닙니다")
        try await wait("둘 다") { self.settled(desk) }
        XCTAssertEqual(desk.hub.lights.map(\.shownOn), [true, true])

        board.order(["lose": [b]])
        try await wait("끊김") { desk.hub.light(self.b)?.link == .lost }
        XCTAssertNil(desk.hub.light(b)?.shownOn)
        desk.choose([a, b], brightness: 70)
        try await wait("한 대만") { desk.hub.light(self.a)?.told?.brightness == 70 }
        XCTAssertEqual(desk.hub.phase(desk.hub.light(b)!), .held)
        board.order(["back": [b]])
        try await wait("다시 붙은 뒤") { self.settled(desk) && desk.hub.light(self.b)?.told?.brightness == 70 }
        _ = board.commands()
        XCTAssertEqual(board.writes(b), ["밝기 40% · 4500K", "밝기 70% · 4500K"])
    }

    func testDroppedBoardKeepsLastValueAndReconnects() async throws {
        let (desk, board) = try await start([])
        defer { desk.setActive(false); board.stop() }
        board.order(["drop": true])
        try await wait("끊김") { desk.hub.board == .connecting }
        desk.choose([a], brightness: 33)
        try await wait("다시 붙어 보냄", 8) { self.settled(desk) && desk.hub.light(self.a)?.told?.brightness == 33 }
        _ = board.commands()
        XCTAssertEqual(board.writes(a), ["밝기 33% · 4500K"])
    }

    func testLeavingAppFlushesLastValueAndRemembersIt() async throws {
        let (desk, board) = try await start(["--fw", "1.0.89"])
        defer { board.stop() }
        desk.choose([a], brightness: 50)
        desk.choose([a], brightness: 64)
        desk.rename(a, to: "  정면 조명  ")
        desk.rename(b, to: String(repeating: "가", count: 30))
        desk.setActive(false)
        XCTAssertEqual(desk.hub.board, .offline)
        try await Task.sleep(nanoseconds: 1_200_000_000)
        _ = board.commands()
        XCTAssertEqual(board.writes(a), ["밝기 50% · 4500K", "밝기 64% · 4500K"])

        let next = LightDesk(store: store, fake: ("127.0.0.1", 9))
        XCTAssertEqual(next.hub.light(a)?.brightness, 64)
        XCTAssertNil(next.hub.light(a)?.shownOn, "켜졌는지는 다시 확인하기 전까지 모릅니다")
        XCTAssertEqual(next.name(a), "정면 조명")
        XCTAssertEqual(next.name(b).count, 20)
        next.rename(a, to: " ")
        XCTAssertEqual(next.name(a), "Ulanzi light(6755)")
    }

    func testScanPairAndAuto() async throws {
        let (desk, board) = try await start(["--lights", "1", "--scan-time", "0.3"])
        defer { desk.setActive(false); board.stop() }
        desk.search(.scan)
        XCTAssertEqual(desk.hub.board, .busy)
        try await wait("찾기") { desk.hub.found.map(\.id) == [self.b, self.c] }
        desk.search(.pair, id: c, name: "Ulanzi light(1234)")
        try await wait("붙이기") { desk.hub.lights.map(\.id) == [self.a, self.c] && !desk.hub.searching }
        desk.choose([c], on: false)
        try await wait("새 조명 끄기") { self.settled(desk) && desk.hub.light(self.c)?.shownOn == false }
        desk.search(.auto)
        try await wait("자동") { desk.hub.lights.map(\.id) == [self.b] && !desk.hub.searching }
        XCTAssertEqual(board.commands().map { $0["action"] as? String }, ["scan", "pair", "set", "auto"])
    }

    func testOtherBoardGetsNoLightCommand() async throws {
        let board = try FakeBoard(["--job", "ronin"])
        let desk = LightDesk(store: store, fake: ("127.0.0.1", board.port))
        defer { desk.setActive(false); board.stop() }
        desk.setActive(true)
        try await wait("다른 보드") { desk.hub.board == .wrong }
        desk.search(.scan)
        board.order(["drop": true])
        XCTAssertEqual(board.commands().count, 0)
    }

    func testBoardAddressFollowsFirmwareRange() {
        let desk = LightDesk(store: store, fake: nil)
        XCTAssertEqual(desk.address, "192.168.10.153")
        for host in ["", "192.168.10.1", "192.168.10.254"] { XCTAssertTrue(LightDesk.usableHost(host), host) }
        for host in ["192.168.10.0", "192.168.10.255", "192.168.10.07", "192.168.10.", "10.0.0.1", "192.168.10.5/x"] {
            XCTAssertFalse(LightDesk.usableHost(host), host)
        }
        desk.setLink(.ap, host: "")
        XCTAssertEqual(desk.address, "192.168.4.1")
        desk.setLink(.lan, host: "192.168.10.77")
        XCTAssertEqual(LightDesk(store: store, fake: nil).address, "192.168.10.77")
    }

    private func start(_ options: [String]) async throws -> (LightDesk, FakeBoard) {
        let board = try FakeBoard(options)
        let desk = LightDesk(store: store, fake: ("127.0.0.1", board.port))
        desk.setActive(true)
        try await wait("목록") { desk.hub.board == .online && desk.hub.count(.linked) > 0 }
        return (desk, board)
    }

    private func settled(_ desk: LightDesk) -> Bool {
        desk.hub.lights.allSatisfy { [.passed, .none].contains(desk.hub.phase($0)) }
    }

    private func wait(_ what: String, _ seconds: TimeInterval = 6, _ done: () -> Bool) async throws {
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
        process.arguments = ["python3", LightStateTests.root.appendingPathComponent("test/fake_s3_light.py").path] + arguments
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        var line = Data()
        while !line.contains(10) { line.append(output.fileHandleForReading.readData(ofLength: 1)) }
        port = try XCTUnwrap((try JSONSerialization.jsonObject(with: line) as? [String: Int])?["port"])
        let file = output.fileHandleForReading.fileDescriptor
        _ = fcntl(file, F_SETFL, fcntl(file, F_GETFL) | O_NONBLOCK)
    }

    func order(_ message: [String: Any]) {
        input.fileHandleForWriting.write(try! JSONSerialization.data(withJSONObject: message) + Data([10]))
    }

    /// 지금까지 받은 조명 명령입니다. 상태만 묻는 글은 적지 않습니다.
    func commands() -> [[String: Any]] {
        var bytes = [UInt8](repeating: 0, count: 65_536)
        while case let size = read(output.fileHandleForReading.fileDescriptor, &bytes, bytes.count), size > 0 {
            text += String(decoding: bytes[..<size], as: UTF8.self)
        }
        return rows().filter { $0["op"] != nil }
    }

    /// `commands()` 로 읽어 둔 것 가운데, 보드가 이 조명에 쓴 값을 쓴 순서대로 봅니다.
    func writes(_ id: String) -> [String] {
        rows().compactMap { $0["wrote"] as? String }.filter { $0.hasPrefix(id + " ") }.map { String($0.dropFirst(id.count + 1)) }
    }

    private func rows() -> [[String: Any]] {
        text.split(separator: "\n").compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
    }

    func stop() {
        process.terminate()
        process.waitUntilExit()
    }
}
