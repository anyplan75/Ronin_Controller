import XCTest

/// 실제 보드 대신 받은 명령을 적어 두기만 하는 가짜입니다. 네트워크를 쓰지 않습니다.
@MainActor
private final class FakeBoards: RoninMotionOutput {
    enum Command: Equatable {
        case aim(pan: Double, tilt: Double, roll: Double, home: Bool)
        case rate(pan: Double, tilt: Double)
        case stop
        case zoom(Int)
        case prepare
        case config(persist: Bool)
    }

    var flags = RoninLinkFlags(online: true, bleLinked: true)
    var stored: RoninRuntimeConfig?
    private(set) var sent: [(board: UUID?, command: Command)] = []
    private(set) var reconnects = 0

    func commands(_ slot: C3Slot) -> [Command] {
        sent.filter { $0.board == RoninLinkStore.boardId(slot) }.map(\.command)
    }
    func aims(_ slot: C3Slot) -> [(pan: Double, tilt: Double, roll: Double)] {
        commands(slot).compactMap {
            if case .aim(let pan, let tilt, let roll, _) = $0 { return (pan, tilt, roll) }
            return nil
        }
    }
    func rates(_ slot: C3Slot) -> [(pan: Double, tilt: Double)] {
        commands(slot).compactMap {
            if case .rate(let pan, let tilt) = $0 { return (pan, tilt) }
            return nil
        }
    }
    func clear() { sent = [] }

    func linkFlags(_ slot: C3Slot) -> RoninLinkFlags { flags }
    func reconnect(_ slot: C3Slot) { reconnects += 1 }
    func note(_ text: String) {}
    func nudgeRonin(yaw: Double, pitch: Double, quiet: Bool, home: Bool, boardId: UUID?, roll: Double) async {
        sent.append((boardId, .aim(pan: yaw, tilt: pitch, roll: roll, home: home)))
    }
    func holdRoninRate(panDps: Double, pitchDps: Double, rollDps: Double, boardId: UUID?) async {
        sent.append((boardId, .rate(pan: panDps, tilt: pitchDps)))
    }
    func stopRonin(boardId: UUID?, quiet: Bool) async { sent.append((boardId, .stop)) }
    func zoomRonin(speed: Int, boardId: UUID?, quiet: Bool) async { sent.append((boardId, .zoom(speed))) }
    func prepareRonin(boardId: UUID?, quiet: Bool, force: Bool) async { sent.append((boardId, .prepare)) }
    func refreshRoninBleStatus(boardId: UUID?) async {}
    func fetchRoninRuntimeConfig(boardId: UUID?) async -> RoninRuntimeConfig? { stored }
    func applyRoninRuntimeConfig(_ cfg: RoninRuntimeConfig, boardId: UUID?, persist: Bool) async -> String {
        sent.append((boardId, .config(persist: persist)))
        return "ok"
    }
}

@MainActor
final class RoninMotionModelTests: XCTestCase {
    private var boards: FakeBoards!
    private var rs2: RoninMotionModel!
    private var sc: RoninMotionModel!
    private let limits = StageAxisLimitsStore.shared

    override func setUp() async throws {
        boards = FakeBoards()
        rs2 = RoninMotionModel(slot: .oled, out: boards)
        sc = RoninMotionModel(slot: .rmsid, out: boards)
        setLimits(pan: 60, tilt: 30, roll: 40)
    }

    override func tearDown() async throws {
        rs2.stop()
        sc.stop()
        try await wait(0.05)
    }

    private func setLimits(pan: Double, tilt: Double, roll: Double) {
        limits.hardPanHalf = pan + 5
        limits.softPanHalf = pan
        limits.hardTiltUp = tilt + 5
        limits.softTiltUp = tilt
        limits.hardTiltDown = tilt + 5
        limits.softTiltDown = tilt
        limits.hardYawHalf = roll + 5
        limits.softYawHalf = roll
    }

    private func wait(_ seconds: Double) async throws {
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    private func saved(_ number: Int, pan: Double, tilt: Double, roll: Double = 0) -> RoninFixedPreset {
        RoninFixedPreset(number: number, name: "시험 \(number)", pan: pan, tilt: tilt, roll: roll, saved: true)
    }

    // MARK: - 패드

    func testPadStaysInsideLimitsAndStopsOnRelease() async throws {
        setLimits(pan: 10, tilt: 8, roll: 8)
        rs2.setSpeed(.fast)
        rs2.setStick(.circle(pan: 1, tilt: 1))
        try await wait(0.8)
        rs2.setStick(nil)
        try await wait(0.05)
        let aims = boards.aims(.oled)
        XCTAssertGreaterThan(aims.count, 5)
        XCTAssertTrue(aims.allSatisfy { abs($0.pan) <= 10 && abs($0.tilt) <= 8 })
        XCTAssertEqual(try XCTUnwrap(aims.last).pan, 10, accuracy: 1.5)
        XCTAssertEqual(boards.commands(.oled).last, .stop)
        XCTAssertFalse(rs2.padMoving)
    }

    func testSecondPushContinuesFromWhereItStopped() async throws {
        rs2.setStick(.panOnly(1))
        try await wait(0.4)
        rs2.setStick(nil)
        try await wait(0.05)
        let stopped = rs2.pose.yaw
        XCTAssertGreaterThan(stopped, 5)
        boards.clear()
        rs2.setStick(.panOnly(1))
        try await wait(0.05)
        XCTAssertGreaterThan(try XCTUnwrap(boards.aims(.oled).first).pan, stopped)
    }

    func testBoardsKeepSeparatePoses() async throws {
        rs2.setStick(.panOnly(1))
        try await wait(0.2)
        rs2.setStick(nil)
        try await wait(0.05)
        XCTAssertGreaterThan(rs2.pose.yaw, 1)
        XCTAssertEqual(sc.pose.yaw, 0)
        XCTAssertTrue(boards.commands(.rmsid).isEmpty)
    }

    func testOfflinePushDoesNotMoveTheEstimate() async throws {
        boards.flags.online = false
        rs2.setStick(.panOnly(1))
        try await wait(0.2)
        XCTAssertEqual(rs2.pose.yaw, 0)
        XCTAssertTrue(boards.aims(.oled).isEmpty)
        XCTAssertEqual(boards.reconnects, 1)
    }

    func testWrongBoardOnAddressBlocksCommands() async throws {
        boards.flags.wrongBoard = "C3-SC"
        rs2.setStick(.panOnly(1))
        rs2.home()
        try await wait(0.1)
        XCTAssertTrue(boards.sent.isEmpty)
    }

    func testBoardLimitReturnResetsPoseAndBlocksOutwardPush() async throws {
        rs2.setStick(.panOnly(1))
        try await wait(0.2)
        boards.flags.limitHome = true
        try await wait(0.1)
        XCTAssertEqual(rs2.pose.yaw, 0)
        rs2.setStick(nil)
        try await wait(0.05)
    }

    func testZoomOnlyNeverSendsAim() async throws {
        rs2.setZoom(1)
        try await wait(0.15)
        rs2.setZoom(0)
        try await wait(0.05)
        XCTAssertTrue(boards.aims(.oled).isEmpty)
        XCTAssertEqual(boards.commands(.oled).first, .zoom(120))
        XCTAssertEqual(boards.commands(.oled).last, .zoom(0))
        sc.setZoom(1)
        try await wait(0.05)
        XCTAssertTrue(boards.commands(.rmsid).isEmpty)
    }

    func testOnlyScRollIsFlippedOnTheWire() {
        XCTAssertEqual(RoninRollSign.wire(12, slot: .rmsid), -12)
        XCTAssertEqual(RoninRollSign.wire(12, slot: .oled), 12)
    }

    // MARK: - 홈 · 정지

    func testStopKeepsPoseAndHomeReturnsToZero() async throws {
        rs2.setStick(.panOnly(1))
        try await wait(0.3)
        rs2.stop()
        try await wait(0.05)
        XCTAssertGreaterThan(rs2.pose.yaw, 1)
        boards.clear()
        rs2.home()
        try await wait(0.1)
        XCTAssertEqual(boards.commands(.oled), [.stop, .aim(pan: 0, tilt: 0, roll: 0, home: false)])
        XCTAssertEqual(rs2.pose.yaw, 0)
    }

    // MARK: - 고정 프리셋

    func testSavedPoseSurvivesReleaseAndIsRecalled() async throws {
        rs2.setStick(.panOnly(1))
        try await wait(0.4)
        rs2.setStick(nil)
        try await wait(0.05)
        let pan = rs2.pose.yaw
        rs2.savePoseToSuggestedCell()
        XCTAssertEqual(rs2.preset(1).pan, pan, accuracy: 0.001)
        XCTAssertGreaterThan(pan, 5)
        rs2.home()
        try await wait(0.1)
        boards.clear()
        rs2.tap(.fixed(1))
        try await wait(0.05)
        XCTAssertTrue(boards.sent.isEmpty, "첫 번째 누름은 고르기만 합니다")
        rs2.tap(.fixed(1))
        try await wait(0.05)
        XCTAssertEqual(try XCTUnwrap(boards.aims(.oled).last).pan, pan, accuracy: 0.001)
        XCTAssertEqual(rs2.currentFixed, 1)
    }

    func testRecallIsClampedToCurrentLimits() async throws {
        setLimits(pan: 20, tilt: 10, roll: 10)
        rs2.load(presets: [saved(3, pan: 90, tilt: -40, roll: 35)], speedTier: .normal)
        rs2.twoStep = false
        rs2.tap(.fixed(3))
        try await wait(0.05)
        let aim = try XCTUnwrap(boards.aims(.oled).last)
        XCTAssertEqual(aim.pan, 20)
        XCTAssertEqual(aim.tilt, -10)
        XCTAssertEqual(aim.roll, 10)
    }

    func testEmptyCellNeedsTwoTapsEvenInOneTapMode() {
        rs2.twoStep = false
        rs2.tap(.fixed(2))
        XCTAssertFalse(rs2.preset(2).saved)
        XCTAssertEqual(rs2.armed, .fixed(2))
        rs2.tap(.fixed(2))
        XCTAssertTrue(rs2.preset(2).saved)
    }

    func testPoseIsNotSavedWhileOffline() {
        boards.flags.online = false
        rs2.savePoseToSuggestedCell()
        XCTAssertTrue(rs2.presets.allSatisfy { !$0.saved })
    }

    // MARK: - 이동 · 뮤뱅

    func testMoveStopsAtLimit() async throws {
        setLimits(pan: 9, tilt: 8, roll: 8)
        rs2.twoStep = false
        rs2.tap(.move(.leftRightNormal))
        try await wait(1.2)
        XCTAssertNil(rs2.running)
        XCTAssertLessThanOrEqual(rs2.pose.yaw, 9)
        XCTAssertTrue(boards.rates(.oled).allSatisfy { $0.pan >= 0 && $0.pan <= 22 })
        XCTAssertTrue(boards.commands(.oled).suffix(2).contains(.stop))
    }

    func testMoveCanComeBackFromTheLimit() async throws {
        setLimits(pan: 20, tilt: 10, roll: 10)
        rs2.load(presets: [saved(1, pan: 20, tilt: 0)], speedTier: .normal)
        rs2.twoStep = false
        rs2.tap(.fixed(1))
        try await wait(0.05)
        rs2.tap(.move(.rightLeftNormal))
        try await wait(0.4)
        XCTAssertLessThan(rs2.pose.yaw, 19)
    }

    func testEverySkillStaysInsideLimits() async throws {
        setLimits(pan: 12, tilt: 9, roll: 8)
        let group = RoninWalkSkill.allCases.map { skill -> (FakeBoards, RoninMotionModel) in
            let fake = FakeBoards()
            let model = RoninMotionModel(slot: .oled, out: fake)
            model.twoStep = false
            model.tap(.skill(skill))
            return (fake, model)
        }
        try await wait(2.2)
        for (fake, model) in group {
            XCTAssertNil(model.running)
            XCTAssertLessThanOrEqual(abs(model.pose.yaw), 12)
            XCTAssertLessThanOrEqual(abs(model.pose.pitch), 9)
            XCTAssertTrue(fake.commands(.oled).suffix(2).contains(.stop))
        }
    }

    func testPadTakesOverARunningMoveAndTheOldRunStaysQuiet() async throws {
        rs2.twoStep = false
        rs2.tap(.move(.leftRightSlow))
        try await wait(0.2)
        XCTAssertEqual(rs2.running, .move(.leftRightSlow))
        rs2.setStick(.panOnly(-1))
        XCTAssertNil(rs2.running)
        try await wait(0.05)
        boards.clear()
        try await wait(0.3)
        XCTAssertTrue(boards.rates(.oled).isEmpty)
        XCTAssertFalse(boards.commands(.oled).contains(.stop))
    }

    func testNewRunIsNotClearedByTheCancelledOne() async throws {
        rs2.twoStep = false
        rs2.tap(.move(.leftRightSlow))
        try await wait(0.1)
        rs2.tap(.move(.rightLeftSlow))
        try await wait(0.2)
        XCTAssertEqual(rs2.running, .move(.rightLeftSlow))
        rs2.tap(.move(.rightLeftSlow))
        XCTAssertNil(rs2.running)
        try await wait(0.05)
        XCTAssertTrue(boards.commands(.oled).suffix(2).contains(.stop))
    }

    func testZoomOnlySkillsAreOffForSc() {
        XCTAssertFalse(sc.isAvailable(.skill(.yoyoZoom)))
        XCTAssertFalse(sc.isAvailable(.skill(.snapClose)))
        XCTAssertTrue(sc.isAvailable(.skill(.whipPanLR)))
        XCTAssertTrue(rs2.isAvailable(.skill(.yoyoZoom)))
        XCTAssertEqual(RoninWalkSkill.allCases.count, 39)
        XCTAssertEqual(StageMovePreset.allCases.count, 9)
    }
}

@MainActor
final class RoninPlaceStoreTests: XCTestCase {
    func testPlacesKeepTheirOwnPresetsAfterReload() throws {
        let suite = "SmartControlRoninTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = RoninPlaceStore(defaults: defaults)
        let first = store.currentId
        store.saveAsNew("  본당 ")
        var setup = store.current.setup(.rmsid)
        setup.presets[4].saved = true
        setup.presets[4].pan = 33
        setup.speedTier = SpeedTier.fast.rawValue
        store.update(.rmsid, setup)

        let again = RoninPlaceStore(defaults: defaults)
        XCTAssertEqual(again.current.name, "본당")
        XCTAssertEqual(again.current.setup(.rmsid).presets[4].pan, 33)
        XCTAssertFalse(again.current.setup(.oled).presets[4].saved)
        again.choose(first)
        XCTAssertFalse(again.current.setup(.rmsid).presets[4].saved)
        again.deleteCurrent()
        again.deleteCurrent()
        XCTAssertEqual(again.places.count, 1)
    }

    func testMissingCellsAreFilled() {
        let filled = RoninFixedPreset.filled([RoninFixedPreset(number: 7, name: "합창단", saved: true)])
        XCTAssertEqual(filled.map(\.number), Array(1...9))
        XCTAssertEqual(filled[6].name, "합창단")
    }
}
