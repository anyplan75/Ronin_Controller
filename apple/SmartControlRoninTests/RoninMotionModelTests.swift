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

    var flags = RoninLinkFlags(online: true, bleLinked: true, firmware: BoardFirmware.c3)
    /// 칸마다 다른 상태를 흉내 낼 때 씁니다. 없으면 `flags` 를 씁니다.
    var flagsByBay: [RoninBay: RoninLinkFlags] = [:]
    var stored: RoninRuntimeConfig?
    private(set) var sent: [(board: UUID?, command: Command)] = []
    private(set) var reconnects = 0
    private(set) var statusAsks = 0

    func commands(_ bay: RoninBay) -> [Command] {
        sent.filter { $0.board == bay.boardId }.map(\.command)
    }
    func aims(_ bay: RoninBay) -> [(pan: Double, tilt: Double, roll: Double)] {
        commands(bay).compactMap {
            if case .aim(let pan, let tilt, let roll, _) = $0 { return (pan, tilt, roll) }
            return nil
        }
    }
    func rates(_ bay: RoninBay) -> [(pan: Double, tilt: Double)] {
        commands(bay).compactMap {
            if case .rate(let pan, let tilt) = $0 { return (pan, tilt) }
            return nil
        }
    }
    func clear() { sent = [] }

    /// 짐벌이 스스로 잰 각도를 약 0.25초마다 새로 보내는 것처럼 흉내 냅니다. 마지막 명령보다 `behind` 만큼 덜 간 자리에서 멈춥니다.
    var measures = false
    var behind = 0.0
    private var measured: [UUID: RoninReportedAngle] = [:]
    private func measure(_ board: UUID?) {
        guard measures, let board else { return }
        var place = RoninAngle()
        for case let (id, .aim(pan, tilt, roll, _)) in sent where id == board {
            place = RoninAngle(pan: pan, tilt: tilt, roll: roll)
        }
        if place != RoninAngle() { place.pan -= behind }
        if let last = measured[board], Date().timeIntervalSince(last.at) < 0.25 { return }
        let now = Date()
        measured[board] = RoninReportedAngle(angle: place, at: now, count: (measured[board]?.count ?? 0) + 1, measuredAt: now)
    }

    func linkFlags(_ bay: RoninBay) -> RoninLinkFlags {
        var now = flagsByBay[bay] ?? flags
        if measures { now.reported = measured[bay.boardId] }
        return now
    }
    func reconnect(_ bay: RoninBay) { reconnects += 1 }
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
    func refreshRoninBleStatus(boardId: UUID?) async {
        statusAsks += 1
        measure(boardId)
    }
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
    /// 시험이 끝난 뒤에도 마지막 상태 확인이 가짜 보드를 부르므로 함께 살려 둡니다.
    private var extraBoards: [FakeBoards] = []

    override func setUp() async throws {
        boards = FakeBoards()
        rs2 = RoninMotionModel(bay: .first, kind: .oled, out: boards)
        sc = RoninMotionModel(bay: .second, kind: .rmsid, out: boards)
        setLimits(pan: 60, tilt: 30, roll: 40)
        // 홈에 있는 것을 아는 상태에서 시작합니다. 각도를 모르면 패드가 움직이지 않습니다.
        rs2.home()
        sc.home()
        try await wait(0.05)
        boards.clear()
    }

    override func tearDown() async throws {
        rs2.stop()
        sc.stop()
        try await wait(0.05)
    }

    private func setLimits(pan: Double, tilt: Double, roll: Double) {
        for model in [rs2!, sc!] { Self.set(model.limits, pan: pan, tilt: tilt, roll: roll) }
    }

    fileprivate static func set(_ limits: StageAxisLimitsStore, pan: Double, tilt: Double, roll: Double) {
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

    /// 짐벌이 멈춘 각도를 보드가 새로 재어 앱이 맞출 때까지 기다립니다.
    private func waitUntilKnown(_ model: RoninMotionModel) async throws {
        for _ in 0..<60 where !model.poseKnown { try await wait(0.05) }
        XCTAssertTrue(model.poseKnown)
    }

    // MARK: - 패드

    func testPadStaysInsideLimitsAndStopsOnRelease() async throws {
        setLimits(pan: 10, tilt: 8, roll: 8)
        rs2.setSpeed(.fast)
        rs2.setStick(.circle(pan: 1, tilt: 1))
        try await wait(0.8)
        rs2.setStick(nil)
        try await wait(0.05)
        let aims = boards.aims(.first)
        XCTAssertGreaterThan(aims.count, 5)
        XCTAssertTrue(aims.allSatisfy { abs($0.pan) <= 10 && abs($0.tilt) <= 8 })
        XCTAssertEqual(try XCTUnwrap(aims.last).pan, 10, accuracy: 1.5)
        XCTAssertEqual(boards.commands(.first).last, .stop)
        XCTAssertFalse(rs2.padMoving)
    }

    func testSecondPushContinuesFromTheMeasuredAngle() async throws {
        boards.measures = true
        boards.behind = 4
        rs2.setStick(.panOnly(1))
        try await wait(0.4)
        rs2.setStick(nil)
        let guessed = rs2.pose.yaw
        XCTAssertGreaterThan(guessed, 5)
        XCTAssertFalse(rs2.poseKnown)
        try await waitUntilKnown(rs2)
        let measured = rs2.pose.yaw
        XCTAssertEqual(measured, guessed - 4, accuracy: 0.2)
        boards.clear()
        rs2.setStick(.panOnly(1))
        try await wait(0.05)
        XCTAssertEqual(try XCTUnwrap(boards.aims(.first).first).pan, measured, accuracy: 3)
        XCTAssertGreaterThan(try XCTUnwrap(boards.aims(.first).first).pan, measured)
    }

    // MARK: - 정지 직후 다시 조작

    func testPushRightAfterAStopWaitsThenStartsWithoutAJump() async throws {
        boards.measures = true
        boards.behind = 4
        rs2.setStick(.panOnly(1))
        try await wait(0.4)
        rs2.stop()
        let guessed = rs2.pose.yaw
        try await wait(0.03)
        let before = boards.aims(.first).count
        rs2.setStick(.panOnly(-1))
        try await wait(0.15)
        XCTAssertEqual(boards.aims(.first).count, before, "각도를 확인하기 전에는 움직이지 않습니다")
        XCTAssertEqual(rs2.notice, "각도 확인 중")
        for _ in 0..<60 where boards.aims(.first).count == before { try await wait(0.05) }
        let first = try XCTUnwrap(boards.aims(.first).dropFirst(before).first).pan
        XCTAssertEqual(first, guessed - 4, accuracy: 3, "손을 대고 있으면 실제 각도에서 이어집니다")
    }

    func testStopAndHomeWorkWhileTheAngleIsBeingChecked() async throws {
        rs2.setStick(.panOnly(1))
        try await wait(0.4)
        rs2.stop()
        XCTAssertTrue(rs2.angle.isSettling)
        boards.clear()
        rs2.stop()
        try await wait(0.03)
        XCTAssertTrue(boards.commands(.first).contains(.stop))
        boards.clear()
        rs2.home()
        try await wait(0.05)
        XCTAssertEqual(boards.commands(.first), [.stop, .aim(pan: 0, tilt: 0, roll: 0, home: false)])
        XCTAssertTrue(rs2.poseKnown)
        boards.clear()
        rs2.stop()
        rs2.home()
        try await wait(0.05)
        XCTAssertEqual(boards.aims(.first).count, 1, "홈 뒤에 정지했으면 홈을 바로 다시 누를 수 있습니다")
    }

    func testStopDuringHomeCancelsTheHomeCommand() async throws {
        rs2.stop()
        try await wait(0.03)
        boards.clear()
        rs2.home()
        rs2.stop()
        try await wait(0.05)
        XCTAssertTrue(boards.aims(.first).isEmpty)
        XCTAssertTrue(boards.commands(.first).contains(.stop))
    }

    func testPresetsWaitAndNothingIsSavedWhileTheAngleIsBeingChecked() async throws {
        rs2.load(presets: [saved(1, pan: -30, tilt: 5)], speedTier: .normal)
        rs2.twoStep = false
        rs2.setStick(.panOnly(1))
        try await wait(0.4)
        rs2.setStick(nil)
        try await wait(0.03)
        boards.clear()
        rs2.tap(.fixed(1))
        rs2.tap(.move(.leftRightSlow))
        rs2.savePose(to: 2)
        try await wait(0.1)
        XCTAssertTrue(boards.sent.isEmpty)
        XCTAssertNil(rs2.running)
        XCTAssertFalse(rs2.preset(2).saved)
        XCTAssertEqual(rs2.notice, RoninAngleKeeper.settlingReason)
    }

    func testBoardAngleIsIgnoredDuringTheAutomaticHome() async throws {
        boards.measures = true
        rs2.load(presets: [saved(1, pan: 30, tilt: 5)], speedTier: .normal)
        rs2.twoStep = false
        rs2.tap(.fixed(1))
        boards.flags.limitHome = true
        try await wait(1.2)
        XCTAssertEqual(rs2.pose.yaw, 0)
        boards.flags.limitHome = false
        for _ in 0..<40 where rs2.pose.yaw == 0 { try await wait(0.05) }
        XCTAssertEqual(rs2.pose.yaw, 30, accuracy: 0.2, "끝난 뒤에는 보드가 잰 각도로 맞춥니다")
    }

    func testTurningTheBoardAngleOffKeepsTheOldBehaviour() async throws {
        var trust = RoninAngleTrust()
        trust.enabled = false
        rs2.setTrust(trust)
        rs2.setStick(.panOnly(1))
        try await wait(0.4)
        rs2.setStick(nil)
        try await wait(0.03)
        XCTAssertTrue(rs2.poseKnown)
        let count = boards.aims(.first).count
        rs2.setStick(.panOnly(1))
        try await wait(0.05)
        XCTAssertGreaterThan(boards.aims(.first).count, count)
    }

    func testDifferentZeroCanBeCorrected() async throws {
        boards.measures = true
        rs2.home()
        boards.measures = false
        func measured(_ count: Int) -> RoninReportedAngle {
            let now = Date()
            return RoninReportedAngle(angle: RoninAngle(pan: 6, tilt: 0, roll: 0), at: now, count: count, measuredAt: now)
        }
        var count = 0
        for _ in 0..<40 where rs2.angle.homeGap == nil {
            count += 1
            boards.flags.reported = measured(count)
            try await wait(0.3)
        }
        let gap = try XCTUnwrap(rs2.angle.homeGap)
        XCTAssertEqual(gap.pan, 6, accuracy: 0.1)
        XCTAssertEqual(rs2.pose.yaw, 0, "0 점이 다르면 보드 값을 받지 않습니다")
        var trust = rs2.trust
        trust.absorb(gap)
        rs2.setTrust(trust)
        for _ in 0..<5 {
            count += 1
            boards.flags.reported = measured(count)
            try await wait(0.3)
        }
        XCTAssertNil(rs2.angle.homeGap)
        XCTAssertEqual(rs2.pose.yaw, 0)
    }

    func testBoardsKeepSeparatePoses() async throws {
        rs2.setStick(.panOnly(1))
        try await wait(0.2)
        rs2.setStick(nil)
        try await wait(0.05)
        XCTAssertGreaterThan(rs2.pose.yaw, 1)
        XCTAssertEqual(sc.pose.yaw, 0)
        XCTAssertTrue(boards.commands(.second).isEmpty)
    }

    func testOfflinePushDoesNotMoveTheEstimate() async throws {
        boards.flags.online = false
        rs2.setStick(.panOnly(1))
        try await wait(0.2)
        XCTAssertEqual(rs2.pose.yaw, 0)
        XCTAssertTrue(boards.aims(.first).isEmpty)
        XCTAssertEqual(boards.reconnects, 1)
    }

    func testWrongBoardOnAddressBlocksCommands() async throws {
        boards.flags.wrongBoard = "C3-SC"
        rs2.setStick(.panOnly(1))
        rs2.home()
        rs2.stop()
        try await wait(0.1)
        XCTAssertTrue(boards.sent.isEmpty)
    }

    func testNothingIsOrderedUntilTheBoardIsIdentified() async throws {
        boards.flags.identifying = true
        rs2.activate()
        rs2.setStick(.panOnly(1))
        try await wait(0.5)
        XCTAssertTrue(boards.sent.isEmpty)
        XCTAssertGreaterThan(boards.statusAsks, 0)
        rs2.setStick(nil)
        boards.flags.identifying = false
        try await wait(0.5)
        XCTAssertEqual(boards.commands(.first), [.prepare])
        await rs2.halt()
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
        XCTAssertTrue(boards.aims(.first).isEmpty)
        XCTAssertEqual(boards.commands(.first).first, .zoom(120))
        XCTAssertEqual(boards.commands(.first).last, .zoom(0))
        sc.setZoom(1)
        try await wait(0.05)
        XCTAssertTrue(boards.commands(.second).isEmpty)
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
        XCTAssertEqual(boards.commands(.first), [.stop, .aim(pan: 0, tilt: 0, roll: 0, home: false)])
        XCTAssertEqual(rs2.pose.yaw, 0)
    }

    // MARK: - 고정 프리셋

    func testSavedPoseSurvivesReleaseAndIsRecalled() async throws {
        boards.measures = true
        rs2.setStick(.panOnly(1))
        try await wait(0.4)
        rs2.setStick(nil)
        try await waitUntilKnown(rs2)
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
        XCTAssertEqual(try XCTUnwrap(boards.aims(.first).last).pan, pan, accuracy: 0.001)
        XCTAssertEqual(rs2.currentFixed, 1)
    }

    func testRecallIsClampedToCurrentLimits() async throws {
        setLimits(pan: 20, tilt: 10, roll: 10)
        rs2.load(presets: [saved(3, pan: 90, tilt: -40, roll: 35)], speedTier: .normal)
        rs2.twoStep = false
        rs2.tap(.fixed(3))
        try await wait(0.05)
        let aim = try XCTUnwrap(boards.aims(.first).last)
        XCTAssertEqual(aim.pan, 20)
        XCTAssertEqual(aim.tilt, -10)
        XCTAssertEqual(aim.roll, 10)
    }

    func testEmptyCellNeedsTwoTapsEvenInOneTapMode() {
        rs2.home()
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

    // MARK: - 각도를 아는지

    private func report(pan: Double, tilt: Double, roll: Double = 0) -> RoninReportedAngle {
        RoninReportedAngle(angle: RoninAngle(pan: pan, tilt: tilt, roll: roll), at: Date())
    }

    func testUnknownPoseIsNotSavedAsZero() async throws {
        rs2.forgetPose()
        boards.flags.reported = report(pan: 25, tilt: -6)
        rs2.savePose(to: 1)
        try await wait(0.3)
        XCTAssertFalse(rs2.preset(1).saved)
        XCTAssertEqual(rs2.notice, RoninAngleKeeper.settlingReason)
        XCTAssertGreaterThan(boards.statusAsks, 0, "막기 전에 보드에 각도를 물어봅니다")
    }

    func testRealZeroIsSavedAfterHomeOrWhenTheBoardAgrees() async throws {
        rs2.home()
        rs2.savePose(to: 1)
        XCTAssertTrue(rs2.preset(1).saved)
        sc.forgetPose()
        boards.flags.reported = report(pan: 0.5, tilt: -0.4)
        sc.savePose(to: 1)
        XCTAssertTrue(sc.preset(1).saved)
    }

    func testStopKeepsThePoseThatIsSaved() async throws {
        boards.measures = true
        rs2.setStick(.circle(pan: 1, tilt: 1))
        try await wait(0.4)
        rs2.stop()
        try await waitUntilKnown(rs2)
        rs2.savePose(to: 2)
        XCTAssertGreaterThan(rs2.preset(2).pan, 5)
        XCTAssertGreaterThan(rs2.preset(2).tilt, 5)
    }

    func testLosingTheGimbalMakesThePoseUnknown() async throws {
        boards.measures = true
        rs2.setStick(.circle(pan: 1, tilt: 1))
        try await wait(0.2)
        rs2.setStick(nil)
        try await waitUntilKnown(rs2)
        boards.measures = false
        boards.flags.reported = nil
        boards.flags.bleLostAt = Date()
        rs2.savePose(to: 3)
        try await wait(0.3)
        XCTAssertFalse(rs2.preset(3).saved)
        XCTAssertGreaterThan(rs2.pose.yaw, 1, "마지막 각도는 지우지 않습니다")
    }

    // MARK: - 이동 · 뮤뱅

    func testMoveStopsAtLimit() async throws {
        setLimits(pan: 9, tilt: 8, roll: 8)
        rs2.twoStep = false
        rs2.tap(.move(.leftRightNormal))
        try await wait(1.2)
        XCTAssertNil(rs2.running)
        XCTAssertLessThanOrEqual(rs2.pose.yaw, 9)
        XCTAssertTrue(boards.rates(.first).allSatisfy { $0.pan >= 0 && $0.pan <= 22 })
        XCTAssertTrue(boards.commands(.first).suffix(2).contains(.stop))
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
            let model = RoninMotionModel(bay: .first, kind: .oled, out: fake)
            Self.set(model.limits, pan: 12, tilt: 9, roll: 8)
            model.twoStep = false
            model.tap(.skill(skill))
            return (fake, model)
        }
        extraBoards = group.map(\.0)
        try await wait(2.2)
        for (fake, model) in group {
            XCTAssertNil(model.running)
            XCTAssertLessThanOrEqual(abs(model.pose.yaw), 12)
            XCTAssertLessThanOrEqual(abs(model.pose.pitch), 9)
            XCTAssertTrue(fake.commands(.first).suffix(2).contains(.stop))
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
        XCTAssertTrue(boards.rates(.first).isEmpty)
        XCTAssertFalse(boards.commands(.first).contains(.stop))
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
        XCTAssertTrue(boards.commands(.first).suffix(2).contains(.stop))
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
        var setup = store.current.setup(.second)
        setup.presets[4].saved = true
        setup.presets[4].pan = 33
        setup.speedTier = SpeedTier.fast.rawValue
        store.update(.second, setup)

        let again = RoninPlaceStore(defaults: defaults)
        XCTAssertEqual(again.current.name, "본당")
        XCTAssertEqual(again.current.setup(.second).presets[4].pan, 33)
        XCTAssertFalse(again.current.setup(.first).presets[4].saved)
        again.choose(first)
        XCTAssertFalse(again.current.setup(.second).presets[4].saved)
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

/// 가짜 보드 세 대로, 칸끼리 명령과 저장값이 섞이지 않는지 봅니다.
@MainActor
final class ThreeRoninTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!
    private var boards: FakeBoards!
    private var desk: RoninDesk!

    override func setUp() async throws {
        suite = "SmartControlRoninTests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        boards = FakeBoards()
        desk = RoninDesk(defaults: defaults, out: boards)
        desk.homeAll()
        try await wait(0.05)
        boards.clear()
    }

    override func tearDown() async throws {
        desk.stopAll()
        try await wait(0.05)
        desk = nil
        defaults.removePersistentDomain(forName: suite)
    }

    private func wait(_ seconds: Double) async throws {
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    @discardableResult
    private func addThird(_ kind: C3Slot = .oled) async throws -> RoninMotionModel {
        XCTAssertNil(desk.addThird(kind: kind, host: "192.168.10.155", linkMode: BoardLane.lan.rawValue))
        let third = try XCTUnwrap(desk.model(.third))
        third.home()
        try await wait(0.05)
        boards.clear()
        return third
    }

    private func model(_ bay: RoninBay) throws -> RoninMotionModel { try XCTUnwrap(desk.model(bay)) }

    func testEachRoninGetsOnlyItsOwnCommands() async throws {
        try await addThird()
        for bay in RoninBay.allCases {
            boards.clear()
            try model(bay).setStick(.panOnly(1))
            try await wait(0.2)
            try model(bay).setStick(nil)
            try await wait(0.05)
            XCTAssertFalse(boards.aims(bay).isEmpty)
            XCTAssertTrue(boards.sent.allSatisfy { $0.board == bay.boardId })
        }
    }

    func testThreeRoninsMoveAtTheSameTimeInDifferentWays() async throws {
        try await addThird()
        try model(.first).setStick(.panOnly(1))
        try model(.second).setStick(.panOnly(-1))
        try model(.third).setStick(.rollOnly(1))
        try await wait(0.3)
        for bay in RoninBay.allCases { try model(bay).setStick(nil) }
        try await wait(0.05)
        XCTAssertTrue(boards.aims(.first).allSatisfy { $0.pan > 0 && $0.roll == 0 })
        XCTAssertTrue(boards.aims(.second).allSatisfy { $0.pan < 0 && $0.roll == 0 })
        XCTAssertTrue(boards.aims(.third).allSatisfy { $0.pan == 0 && $0.roll > 0 })
        XCTAssertTrue(RoninBay.allCases.allSatisfy { boards.aims($0).count > 3 })
    }

    func testStopAllAndHomeAllReachEveryRegisteredRonin() async throws {
        desk.stopAll()
        try await wait(0.05)
        XCTAssertTrue(boards.commands(.third).isEmpty, "등록하지 않은 칸에는 보내지 않습니다")
        try await addThird()
        boards.clear()
        desk.stopAll()
        try await wait(0.05)
        XCTAssertTrue(RoninBay.allCases.allSatisfy { boards.commands($0).contains(.stop) })
        boards.clear()
        desk.homeAll()
        try await wait(0.1)
        for bay in RoninBay.allCases {
            XCTAssertTrue(boards.commands(bay).contains(.aim(pan: 0, tilt: 0, roll: 0, home: false)))
        }
    }

    func testBlockedRoninStaysQuietWhileOthersWork() async throws {
        try await addThird()
        boards.flagsByBay[.third] = RoninLinkFlags(online: true, wrongBoard: "로닌 RS2 칸의")
        desk.homeAll()
        desk.stopAll()
        try model(.third).setStick(.panOnly(1))
        try await wait(0.2)
        XCTAssertTrue(boards.commands(.third).isEmpty)
        XCTAssertFalse(boards.commands(.first).isEmpty)
        XCTAssertFalse(boards.commands(.second).isEmpty)
    }

    func testPresetsLimitsAndSpeedAreSavedPerRonin() async throws {
        let third = try await addThird(.rmsid)
        XCTAssertFalse(third.canZoom)
        third.setSpeed(.slow)
        third.renamePreset(1, to: "셋째")
        third.limits.setPanHardHalfFromStage(40)
        try model(.first).setSpeed(.fast)
        try model(.first).limits.setPanHardHalfFromStage(90)

        let again = RoninDesk(defaults: defaults, out: boards)
        let saved = try XCTUnwrap(again.model(.third))
        XCTAssertEqual(saved.kind, .rmsid)
        XCTAssertEqual(saved.speedTier, .slow)
        XCTAssertEqual(saved.preset(1).name, "셋째")
        XCTAssertEqual(saved.limits.hardPanHalf, 40)
        XCTAssertEqual(again.model(.first)?.speedTier, .fast)
        XCTAssertEqual(again.model(.first)?.preset(1).name, "고정 1")
        XCTAssertEqual(again.model(.first)?.limits.hardPanHalf, 90)
        XCTAssertEqual(again.model(.second)?.speedTier, .normal)
        XCTAssertEqual(again.model(.second)?.limits.hasSavedLimits, false)
    }

    func testRemovingTheThirdLeavesTheOthersAlone() async throws {
        try model(.first).renamePreset(2, to: "강단")
        try await addThird()
        await desk.removeThird()
        XCTAssertNil(desk.model(.third))
        XCTAssertNil(desk.link.board(.third))
        XCTAssertEqual(try model(.first).preset(2).name, "강단")
        XCTAssertNil(RoninPlaceStore(defaults: defaults).current.kind(.third))
    }

    func testPlacesCanHaveTwoOrThreeRonins() async throws {
        let two = desk.places.currentId
        desk.places.saveAsNew("본당")
        try await addThird()
        await desk.choosePlace(two)
        XCTAssertNil(desk.model(.third))
        await desk.choosePlace(try XCTUnwrap(desk.places.places.last).id)
        XCTAssertNotNil(desk.model(.third))
    }

    func testRemovingAMovingRoninStopsItFirst() async throws {
        let third = try await addThird()
        third.setStick(.panOnly(1))
        try await wait(0.1)
        await desk.removeThird()
        XCTAssertTrue(boards.commands(.third).contains(.stop))
    }

    // MARK: - 같은 보드 막기

    func testSameAddressCannotBeRegisteredTwice() async throws {
        let lan = BoardLane.lan.rawValue
        XCTAssertNotNil(desk.addThird(kind: .oled, host: "192.168.10.152", linkMode: lan))
        XCTAssertNotNil(desk.addThird(kind: .oled, host: "192.168.10.154", linkMode: lan))
        XCTAssertNil(desk.model(.third))
        try await addThird()
        let refusal = await desk.setLink(.first, host: "192.168.10.155", linkMode: lan)
        XCTAssertNotNil(refusal)
        XCTAssertEqual(desk.places.current.setup(.first).host, "")
        XCTAssertEqual(
            RoninBay.allCases.compactMap { desk.link.roninBoard($0.boardId)?.socketHost },
            ["192.168.10.152", "192.168.10.154", "192.168.10.155"]
        )
    }

    func testBoardCheckTellsSameModelBoardsApart() {
        let one = "14:63:93:90:49:01", two = "14:63:93:90:49:02"
        func check(saved: String = "", slot: String = "oled", mac: String, others: [RoninBoardCheck.Other]) -> RoninBoardCheck {
            .run(kind: .oled, savedMac: saved, reportedSlot: slot, reportedMac: mac, others: others)
        }
        let rs2 = RoninBoardCheck.Other(title: "로닌 RS2", kind: .oled, mac: one)
        let sc = RoninBoardCheck.Other(title: "로닌 SC", kind: .rmsid, mac: "")

        XCTAssertEqual(check(mac: two, others: [rs2, sc]), RoninBoardCheck())
        XCTAssertEqual(check(mac: one, others: [rs2, sc]).wrongBoard, "로닌 RS2 칸의")
        XCTAssertFalse(check(mac: one, others: [rs2, sc]).canReplace)
        XCTAssertEqual(check(slot: "rmsid", mac: "", others: [rs2]).wrongBoard, "C3-SC")
        XCTAssertTrue(check(mac: "", others: [rs2]).identifying)
        XCTAssertFalse(check(mac: "", others: [sc]).identifying)
        XCTAssertTrue(check(saved: two, mac: one, others: [sc]).canReplace)
        XCTAssertEqual(check(saved: two, mac: two.lowercased(), others: [rs2]), RoninBoardCheck())
        XCTAssertEqual(check(mac: "00:00:00:00:00:00", others: [rs2]), RoninBoardCheck())
    }

    // MARK: - 예전 저장값

    func testOldTwoRoninDataIsKept() throws {
        let id = UUID().uuidString
        func slot(_ name: String, tier: Int) -> String {
            """
            {"host":"","linkMode":"lan","gimbalName":"","speedTier":\(tier),\
            "presets":[{"number":1,"name":"\(name)","pan":10,"tilt":0,"roll":0,"saved":true}]}
            """
        }
        let old = """
        {"places":[{"id":"\(id)","name":"본당","slots":{"oled":\(slot("강단", tier: 2)),"rmsid":\(slot("전체", tier: 0))}}],"currentId":"\(id)"}
        """
        defaults.set(Data(old.utf8), forKey: RoninPlaceStore.storageKey)
        defaults.set(["hardPan": 70.0, "softPan": 62.0], forKey: StageAxisLimitsStore.sharedKey)

        let desk = RoninDesk(defaults: defaults, out: boards)
        XCTAssertEqual(desk.places.current.name, "본당")
        XCTAssertEqual(desk.model(.first)?.preset(1).name, "강단")
        XCTAssertEqual(desk.model(.first)?.speedTier, .fast)
        XCTAssertEqual(desk.model(.second)?.preset(1).name, "전체")
        XCTAssertEqual(desk.model(.second)?.speedTier, .slow)
        XCTAssertNil(desk.model(.third))
        for bay in [RoninBay.first, .second] {
            XCTAssertEqual(desk.model(bay)?.limits.hardPanHalf, 70)
            XCTAssertEqual(desk.model(bay)?.limits.softPanHalf, 62)
        }
    }
}
