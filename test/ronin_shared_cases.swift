import Foundation

// `test_ronin_shared.py` 가 두 앱이 함께 쓰는 규칙 파일과 같이 빌드해서 돌립니다.
// 가짜 보드와 캡처 재생만 쓰고 장비에는 연결하지 않습니다.

/// 앱의 `C3Slot` 을 대신합니다. 규칙 파일이 쓰는 이름만 있으면 됩니다.
enum C3Slot { case oled, rmsid, s3 }

let start = Date(timeIntervalSince1970: 1_000)
func later(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }
let wide = RoninAngleRange(pan: 180, tiltUp: 180, tiltDown: 180, roll: 180)
let stage = RoninAngleRange(pan: 80, tiltUp: 30, tiltDown: 30, roll: 40)

/// 명령을 받아 움직이고 1초에 한 번 각도를 재는 짐벌과 보드입니다. 시간은 직접 돌립니다.
struct FakeBoard {
    var firmware = "1.0.112"
    /// 정지가 가던 절대각 이동을 멈추는지. 실제로 어느 쪽인지 몰라 둘 다 시험합니다.
    var stopCutsMove = true
    var actual = RoninAngle()
    var measured: RoninAngle?
    var measuredAt = 0.0
    var count = 0
    var losing = false
    var phase = 0.37
    /// 보드가 잰 0 이 명령의 0 과 다른 만큼.
    var zero = RoninAngle()
    private var target = RoninAngle()
    private var arriveAt = 0.0
    private var time = 0.0

    init(firmware: String = "1.0.112", stopCutsMove: Bool = true, phase: Double = 0.37) {
        self.firmware = firmware
        self.stopCutsMove = stopCutsMove
        self.phase = phase
    }

    mutating func aim(_ angle: RoninAngle) {
        target = angle
        arriveAt = time + BoardFirmware.moveSeconds(firmware)
    }
    mutating func stop() { if stopCutsMove { target = actual; arriveAt = time } }

    mutating func run(to end: Double) {
        while time < end - 1e-9 {
            let step = 0.01
            let left = arriveAt - time
            if left <= step { actual = target } else {
                actual.pan += (target.pan - actual.pan) * step / left
                actual.tilt += (target.tilt - actual.tilt) * step / left
                actual.roll += (target.roll - actual.roll) * step / left
            }
            let before = ((time - phase)).rounded(.down)
            time += step
            if ((time - phase)).rounded(.down) > before, !losing {
                measured = RoninAngle(pan: actual.pan + zero.pan, tilt: actual.tilt + zero.tilt, roll: actual.roll + zero.roll)
                measuredAt = time
                count += 1
            }
        }
    }

    /// 앱이 실제로 읽는 상태 답과 같은 이름과 단위로 만듭니다.
    func report() -> RoninReportedAngle? {
        guard let measured else { return nil }
        func tenth(_ value: Double) -> Int { Int((value.remainder(dividingBy: 360) * 10).rounded()) }
        var status: [String: Any] = ["telemOk": 1, "telemYaw": tenth(measured.pan), "telemPitch": tenth(measured.tilt), "telemRoll": tenth(measured.roll)]
        if BoardFirmware.countsAngles(firmware) {
            status["telemSeq"] = count
            status["telemAgeMs"] = Int((time - measuredAt) * 1000)
        }
        return RoninReportedAngle(status: status, at: later(time))
    }
}

struct Clip {
    var name = ""
    var release = 0.0
    var samples: [(at: Double, angle: RoninAngle)] = []
}

@main
enum RoninSharedCases {
    static var failures = 0

    static func check(_ ok: Bool, _ what: String) {
        if !ok { failures += 1 }
        print("\(ok ? "ok  " : "FAIL") \(what)")
    }

    static func main() throws {
        firmwareRules()
        rollSign()
        fastStop()
        slowStop()
        homeDuringSettling()
        zeroMismatch()
        linkLossAndReboot()
        longPause()
        limitsAndAutoHome()
        wrapAround()
        oldFirmware()
        switchedOff()
        gazeLock()
        try captureReplay(CommandLine.arguments[1])
        if failures > 0 { exit(1) }
        print("로닌 각도 공통 규칙 통과")
    }

    // MARK: - 펌웨어 버전

    static func firmwareRules() {
        check(BoardFirmware.canRaise(from: "1.0.109", to: "1.0.112") && BoardFirmware.canRaise(from: "1.0.99", to: "1.0.112"), "더 옛 보드만 올릴 수 있다")
        check(!BoardFirmware.canRaise(from: "1.0.112", to: "1.0.112") && !BoardFirmware.canRaise(from: "1.0.113", to: "1.0.112")
              && !BoardFirmware.canRaise(from: "1.1.0", to: "1.0.112"), "같거나 새 보드는 되돌리지 않는다")
        check(!BoardFirmware.canRaise(from: "", to: "1.0.112") && !BoardFirmware.canRaise(from: "dev", to: "1.0.112")
              && !BoardFirmware.canRaise(from: "1.0", to: "1.0.112"), "버전을 모르면 올리지 않는다")
        check(BoardFirmware.moveSeconds("1.0.110") == 0.8 && BoardFirmware.moveSeconds("1.0.111") == 0.2 && BoardFirmware.moveSeconds("") == 0.8, "이동 시간은 버전에 따라 다르고, 모르면 긴 쪽으로 본다")
    }

    static func rollSign() {
        for (version, boardFlips) in [("1.0.109", true), ("1.0.110", true), ("1.0.111", false), ("1.0.112", false)] {
            let wire = RoninRollSign.wire(10, slot: .rmsid, firmware: version) ?? 0
            let gimbal = boardFlips ? -wire : wire
            check(gimbal == -10, "SC \(version): 앱과 보드를 거쳐 한 번만 뒤집힌다")
            check(RoninRollSign.measured(gimbal, slot: .rmsid) == 10, "SC \(version): 짐벌이 잰 요는 앱이 보낸 방향으로 돌아온다")
            check(RoninRollSign.wire(10, slot: .oled, firmware: version) == 10, "RS2 \(version): 뒤집지 않는다")
        }
        check(RoninRollSign.wire(10, slot: .rmsid, firmware: "") == nil && RoninRollSign.wire(0, slot: .rmsid, firmware: "") == 0, "SC 버전을 모르면 요를 보내지 않는다")
        check(RoninRollSign.wire(10, slot: .oled, firmware: "") == 10, "RS2 는 버전을 몰라도 요를 보낸다")
    }

    // MARK: - 가짜 보드

    /// 패드를 `seconds` 동안 밀다가 놓습니다. 40ms 마다 절대각을 보냅니다.
    static func push(_ keeper: inout RoninAngleKeeper, _ board: inout FakeBoard, from time: Double, seconds: Double, dps: Double) -> Double {
        var now = time
        var pan = keeper.estimate.pan
        let tilt = keeper.estimate.tilt
        while now < time + seconds {
            pan += dps * 0.04
            keeper.commanded(pan: pan, tilt: tilt, roll: 0, at: later(now))
            board.aim(RoninAngle(pan: pan, tilt: tilt))
            now += 0.04
            board.run(to: now)
        }
        board.stop()
        keeper.stopped(moveSeconds: BoardFirmware.moveSeconds(board.firmware), at: later(now))
        return now
    }

    /// 0.3초마다 상태를 물어봅니다. `until` 이 참이 되면 그때의 시간을 돌려줍니다.
    static func poll(_ keeper: inout RoninAngleKeeper, _ board: inout FakeBoard, from time: Double, seconds: Double,
                     range: RoninAngleRange = stage, until: (RoninAngleKeeper) -> Bool) -> Double? {
        var now = time
        while now < time + seconds {
            now += 0.3
            board.run(to: now)
            keeper.observe(board.report(), range: range, now: later(now))
            if until(keeper) { return now }
        }
        return nil
    }

    static func home(_ keeper: inout RoninAngleKeeper, _ board: inout FakeBoard, at time: Double) {
        keeper.returnedHome(at: later(time))
        board.aim(RoninAngle())
    }

    static func fastStop() {
        var worstSave = 0.0, worstJump = 0.0, slowest = 0.0, lag = 0.0, missed = 0
        for cuts in [true, false] {
            for step in 0..<20 {
                var board = FakeBoard(stopCutsMove: cuts, phase: Double(step) * 0.05)
                var keeper = RoninAngleKeeper()
                home(&keeper, &board, at: 0)
                board.run(to: 1)
                let stop = push(&keeper, &board, from: 1, seconds: 0.5, dps: 120)
                lag = max(lag, abs(keeper.estimate.pan - board.actual.pan))
                if keeper.canSave || keeper.canSteer() || keeper.waitReason != "각도 확인 중" { missed += 1 }
                guard let steer = poll(&keeper, &board, from: stop, seconds: 8, until: { $0.canSteer() }) else { missed += 1; continue }
                worstJump = max(worstJump, keeper.estimate.gap(to: board.actual))
                guard keeper.canSave || poll(&keeper, &board, from: steer, seconds: 8, until: { $0.canSave }) != nil else { missed += 1; continue }
                slowest = max(slowest, steer - stop)
                worstSave = max(worstSave, keeper.estimate.gap(to: board.actual))
            }
        }
        check(lag > 10, "빠른 이동 중 정지하면 셈한 각도가 \(Int(lag))° 앞선다(문제 재현)")
        check(missed == 0, "정지 직후에는 저장과 패드를 막고, 새 값이 오면 다시 연다")
        check(worstJump <= RoninAngleKeeper.agreement, "정지 직후 다시 밀어도 튀는 각도는 2° 안이다(\(worstJump))")
        check(worstSave <= RoninAngleKeeper.stillness + 0.1, "저장하는 각도는 실제와 0.6° 안이다(\(worstSave))")
        check(slowest <= 2.6, "패드는 늦어도 \(String(format: "%.1f", slowest))초 안에 다시 열린다")
    }

    static func slowStop() {
        var board = FakeBoard()
        var keeper = RoninAngleKeeper()
        home(&keeper, &board, at: 0)
        board.run(to: 1)
        let stop = push(&keeper, &board, from: 1, seconds: 0.08, dps: 14)
        check(keeper.canSteer() && !keeper.canSave, "살짝 민 뒤에는 바로 이어서 밀 수 있고, 저장은 새 값을 기다린다")
        keeper.commanded(pan: 1.8, tilt: 0, roll: 0, at: later(stop + 0.1))
        check(!keeper.isSettling, "다시 움직이면 앞의 확인은 그만둔다")

        var recalled = RoninAngleKeeper()
        recalled.commanded(pan: 30, tilt: 5, roll: 0, at: start)
        recalled.stopped(moveSeconds: 0.2, at: later(2))
        check(recalled.canSave && recalled.canSteer(), "이미 다 간 뒤의 정지는 각도를 모르게 하지 않는다")

        var ride = RoninAngleKeeper()
        ride.returnedHome(at: start)
        ride.drifted(pan: 12, tilt: 3, at: later(2))
        ride.stopped(moveSeconds: 0.2, at: later(9))
        check(!ride.canSteer() && !ride.canSave, "속도로 움직인 거리는 어림이라, 멈춘 뒤 꼭 확인한다")
    }

    static func homeDuringSettling() {
        var board = FakeBoard()
        var keeper = RoninAngleKeeper()
        home(&keeper, &board, at: 0)
        let stop = push(&keeper, &board, from: 0, seconds: 0.5, dps: 120)
        home(&keeper, &board, at: stop + 0.05)
        check(keeper.canSave && keeper.canSteer() && keeper.estimate == RoninAngle(), "확인 중에 홈을 누르면 기다리지 않고 0 에서 다시 시작한다")
        _ = poll(&keeper, &board, from: stop + 0.05, seconds: 4) { _ in false }
        check(keeper.canSave && keeper.homeGap == nil, "홈에서 잰 값이 0 이면 그대로다")

        keeper.stopped(moveSeconds: 0.2, at: later(20))
        keeper.stopped(moveSeconds: 0.2, at: later(21))
        check(keeper.canSave, "가만히 있을 때 정지를 여러 번 눌러도 저장이 막히지 않는다")
    }

    static func zeroMismatch() {
        var board = FakeBoard()
        board.zero = RoninAngle(pan: 12, tilt: 0, roll: 0)
        var keeper = RoninAngleKeeper()
        home(&keeper, &board, at: 0)
        _ = poll(&keeper, &board, from: 0, seconds: 4) { $0.homeGap != nil }
        check(abs((keeper.homeGap?.pan ?? 0) - 12) < 0.2 && keeper.estimate == RoninAngle() && keeper.canSave, "홈에서 잰 값이 12° 면 0 점이 다르다고 보고, 앱 각도는 0 으로 둔다")
        let stop = push(&keeper, &board, from: 4, seconds: 0.4, dps: 120)
        let opened = poll(&keeper, &board, from: stop, seconds: 12) { $0.canSteer() || $0.canSave }
        check(opened == nil && keeper.waitReason == "보드 0점이 다름 · 홈을 누르세요", "0 점이 다르면 보드 값으로 맞추지 않고 홈을 누르게 한다")

        var trust = RoninAngleTrust()
        trust.absorb(keeper.homeGap ?? RoninAngle())
        keeper.recalibrated()
        home(&keeper, &board, at: stop + 13)
        var now = stop + 13.0
        for _ in 0..<12 {
            now += 0.3
            board.run(to: now)
            keeper.observe(board.report().map { trust.corrected($0, slot: .oled) }, range: stage, now: later(now))
        }
        check(keeper.homeGap == nil && keeper.canSave, "차이만큼 보정하면 홈에서 잰 값이 0 이 된다")
        let store = UserDefaults(suiteName: "ronin-shared-cases")!
        let id = UUID()
        trust.enabled = false
        trust.save(id, to: store)
        check(RoninAngleTrust.load(id, from: store) == trust && RoninAngleTrust.load(UUID(), from: store) == RoninAngleTrust(), "보정값과 끄기는 보드마다 따로 기억한다")
        store.removePersistentDomain(forName: "ronin-shared-cases")
        let turned = trust.corrected(RoninReportedAngle(angle: RoninAngle(pan: -175, tilt: 0, roll: 8), at: start), slot: .rmsid)
        check(abs(turned.angle.pan - 173) < 0.2 && turned.angle.roll == -8, "보정해서 180° 를 넘어도 이어지고, SC 요는 앱 방향으로 바꾼다")
    }

    /// 정지하자마자 앱이 뒤로 갔다가 한참 뒤에 돌아온 경우입니다.
    static func longPause() {
        var keeper = RoninAngleKeeper()
        keeper.returnedHome(at: later(0))
        keeper.commanded(pan: 20, tilt: 5, at: later(1))
        keeper.stopped(moveSeconds: 0.2, at: later(1.1))
        keeper.observe(nil, range: RoninAngleRange(pan: 60, tiltUp: 30, tiltDown: 30, roll: 40), now: later(1.3))
        for step in 0..<3 {
            let at = later(60 + Double(step))
            keeper.observe(RoninReportedAngle(angle: RoninAngle(pan: 12, tilt: 3), at: at, count: 90 + step, measuredAt: at), range: RoninAngleRange(pan: 60, tiltUp: 30, tiltDown: 30, roll: 40), now: at)
        }
        check(keeper.canSave && keeper.estimate.pan == 12, "앱이 뒤에 있던 시간은 찾은 시간으로 치지 않는다")
    }

    static func linkLossAndReboot() {
        var board = FakeBoard()
        board.count = 500
        var keeper = RoninAngleKeeper()
        home(&keeper, &board, at: 0)
        let stop = push(&keeper, &board, from: 0, seconds: 0.4, dps: 100)
        board.losing = true
        board.measured = nil
        keeper.noticeLoss(at: later(stop + 0.2))
        check(!keeper.canSave && !keeper.canSteer(), "정지 뒤 짐벌이 끊기면 각도를 모른다")
        let blind = poll(&keeper, &board, from: stop, seconds: 12) { $0.canSave }
        check(blind == nil && keeper.waitReason == "각도 모름 · 홈을 누르세요", "새 값이 끝내 안 오면 홈을 누르게 한다")
        board.losing = false
        board.aim(RoninAngle(pan: 20, tilt: 3))
        let back = poll(&keeper, &board, from: stop + 12, seconds: 5) { $0.canSave }
        check(back != nil && abs(keeper.estimate.pan - 20) < 0.6, "다시 붙어 새 값이 오면 실제 각도로 맞춘다")

        board.count = 0
        board.measured = nil
        board.aim(RoninAngle(pan: -15, tilt: 3))
        board.run(to: stop + 18.4)
        keeper.observe(board.report(), range: stage, now: later(stop + 18.4))
        check(!keeper.canSave, "횟수가 줄면 보드가 다시 켜진 것으로 보고 각도를 모른다고 한다")
        _ = poll(&keeper, &board, from: stop + 18.4, seconds: 5) { $0.canSave }
        check(abs(keeper.estimate.pan + 15) < 0.6, "다시 켜진 뒤에도 새 값 두 개로 맞춘다")

        var stale = RoninAngleKeeper()
        stale.commanded(pan: 40, tilt: 5, roll: 0, at: later(9.95))
        stale.stopped(moveSeconds: 0.2, at: later(10))
        let old = RoninReportedAngle(angle: RoninAngle(pan: 10, tilt: 5), at: later(11), count: 7, measuredAt: later(9.9))
        for i in 0..<10 { stale.observe(old, range: stage, now: later(11 + Double(i) * 0.3)) }
        check(!stale.canSteer() && stale.estimate.pan == 40, "정지 전에 잰 옛 값은 여러 번 와도 쓰지 않는다")
        check(RoninReportedAngle(status: ["telemOk": 0, "telemSeq": 9, "telemAgeMs": -1, "telemYaw": 100, "telemPitch": 0, "telemRoll": 0]) == nil, "보드가 유효하지 않다고 한 값은 읽지 않는다")
    }

    static func limitsAndAutoHome() {
        var board = FakeBoard()
        var keeper = RoninAngleKeeper()
        board.aim(RoninAngle(pan: 95, tilt: 0))
        let opened = poll(&keeper, &board, from: 0, seconds: 12) { $0.canSteer() || $0.canSave }
        check(opened == nil && keeper.waitReason == "한계 밖 · 홈을 누르세요", "한계 밖에서 잰 값은 받지 않는다")
        home(&keeper, &board, at: 12)
        check(keeper.canSteer(), "그래도 홈은 바로 된다")

        var edge = RoninAngleKeeper()
        board.aim(RoninAngle(pan: 81, tilt: 0))
        _ = poll(&edge, &board, from: 12, seconds: 5) { $0.canSave }
        check(edge.canSave && abs(edge.estimate.pan - 81) < 0.2, "한계를 1° 넘어 멈춘 것은 받는다")

        edge.autoReturnedHome(at: later(17))
        board.aim(RoninAngle(pan: 6, tilt: 0))
        check(edge.estimate == RoninAngle() && edge.canSave, "한계 자동 홈 동안은 지금처럼 0 으로 적는다")
        _ = poll(&edge, &board, from: 17.3, seconds: 5) { _ in false }
        check(edge.homeGap == nil && abs(edge.estimate.pan - 6) < 0.2, "자동 홈이 끝난 뒤에는 새 값으로 맞추고, 0 점이 다르다고 보지 않는다")
    }

    static func wrapAround() {
        check(RoninAngle(pan: 179.8).gap(to: RoninAngle(pan: -179.9)) < 0.31, "179.8° 와 -179.9° 는 0.3° 차이다")
        var keeper = RoninAngleKeeper()
        for i in 0..<4 {
            let pan = i % 2 == 0 ? 179.9 : -179.9
            keeper.observe(RoninReportedAngle(angle: RoninAngle(pan: pan), at: later(Double(i + 1)), count: i + 1, measuredAt: later(Double(i + 1))), range: wide, now: later(Double(i + 1)))
        }
        check(keeper.canSave && abs(abs(keeper.estimate.pan) - 179.9) < 0.01, "±180° 를 오가도 멈춘 것으로 본다")
        var blocked = RoninAngleKeeper()
        for i in 0..<4 {
            blocked.observe(RoninReportedAngle(angle: RoninAngle(pan: -179.9), at: later(Double(i + 1)), count: i + 1, measuredAt: later(Double(i + 1))), range: stage, now: later(Double(i + 1)))
        }
        check(!blocked.canSteer(), "무대 한계에서는 180° 근처를 받지 않아, 반대로 한 바퀴 돌지 않는다")
        var alternating = RoninAngleKeeper()
        for i in 0..<8 {
            let at = later(Double(i + 1) * 0.25)
            alternating.observe(RoninReportedAngle(angle: RoninAngle(pan: 20), at: at, count: i + 1, measuredAt: at), range: stage, now: at)
        }
        check(alternating.canSave, "새 값이 1초보다 자주 와도 맞춘다")
    }

    static func oldFirmware() {
        for cuts in [true, false] {
            var board = FakeBoard(firmware: "1.0.110", stopCutsMove: cuts)
            var keeper = RoninAngleKeeper()
            home(&keeper, &board, at: 0)
            board.run(to: 1)
            let stop = push(&keeper, &board, from: 1, seconds: 0.6, dps: 70)
            let guess = keeper.estimate.pan
            check(!keeper.canSteer() && !keeper.canSave, "옛 펌웨어: 정지 직후에는 막는다")
            let opened = poll(&keeper, &board, from: stop, seconds: 8) { $0.canSteer() }
            if cuts {
                check(opened == nil && keeper.estimate.pan == guess && keeper.waitReason == "각도 모름 · 홈을 누르세요", "옛 펌웨어: 다른 값이 오면 맞추지 않고 홈을 누르게 한다")
                home(&keeper, &board, at: stop + 8)
                check(keeper.canSteer() && keeper.canSave, "옛 펌웨어: 홈 뒤에는 다시 쓴다")
            } else {
                check(opened != nil && keeper.canSave && keeper.estimate.pan == guess, "옛 펌웨어: 셈한 값과 맞으면 그 값 그대로 쓴다")
            }
        }
    }

    static func switchedOff() {
        var board = FakeBoard()
        var keeper = RoninAngleKeeper()
        keeper.follows = false
        check(keeper.canSteer(), "끄면 고치기 전처럼 각도를 몰라도 패드를 막지 않는다")
        home(&keeper, &board, at: 0)
        let stop = push(&keeper, &board, from: 0, seconds: 0.4, dps: 100)
        let guess = keeper.estimate
        _ = poll(&keeper, &board, from: stop, seconds: 6) { _ in false }
        check(keeper.canSteer() && keeper.canSave && keeper.estimate == guess && keeper.waitReason == nil, "끄면 보드 값을 쓰지 않고, 막지도 않는다")
    }

    static func gazeLock() {
        var board = FakeBoard()
        var keeper = RoninAngleKeeper()
        keeper.commanded(pan: 30, tilt: 5, roll: 0, at: start)
        board.aim(RoninAngle(pan: 30, tilt: 5))
        keeper.rebasedOnScreen()
        _ = poll(&keeper, &board, from: 0, seconds: 10) { _ in false }
        check(keeper.estimate.pan == 0 && !keeper.canSteer() && !keeper.canSave && keeper.waitReason == "시선고정함 · 홈을 누르세요", "시선고정으로 화면 0 만 옮기면 보드 값을 섞지 않는다")
        home(&keeper, &board, at: 10)
        check(keeper.canSteer() && keeper.canSave, "시선고정 뒤 홈을 누르면 다시 쓴다")
    }

    // MARK: - 캡처 재생

    static func load(_ path: String) throws -> [Clip] {
        var clips: [Clip] = []
        for line in try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n") {
            let parts = line.split(separator: " ")
            switch parts[0] {
            case "clip": clips.append(Clip(name: String(parts[1])))
            case "release": clips[clips.count - 1].release = Double(parts[1])! / 1000
            case "a":
                let v = parts.dropFirst().map { Double($0)! }
                clips[clips.count - 1].samples.append((v[0] / 1000, RoninAngle(pan: v[1] / 10, tilt: v[2] / 10, roll: v[3] / 10)))
            default: break
            }
        }
        return clips
    }

    /// 실제 짐벌 각도 기록에 「손을 놓은 때 앱은 30° 앞서 있었다」를 겹쳐, 언제 어떤 값을 받는지 봅니다.
    static func captureReplay(_ path: String) throws {
        let clips = try load(path)
        check(clips.count == 8, "캡처 구간 8개")
        for clip in clips {
            for step in 0..<6 {
                var keeper = RoninAngleKeeper()
                let ahead = (clip.samples.last { $0.at <= clip.release }?.angle.pan ?? 0) + 30
                keeper.commanded(pan: ahead, tilt: 5, roll: 0, at: later(clip.release - 0.04))
                keeper.stopped(moveSeconds: 0.2, at: later(clip.release))
                var now = clip.release + Double(step) * 0.05
                var saved: Double?
                let range = clip.name == "sc-wrap" ? stage : wide
                while now < clip.samples.last!.at, saved == nil {
                    now += 0.3
                    guard let index = clip.samples.lastIndex(where: { $0.at <= now }) else { continue }
                    keeper.observe(RoninReportedAngle(angle: clip.samples[index].angle, at: later(now), count: index + 1, measuredAt: later(clip.samples[index].at)), range: range, now: later(now))
                    if keeper.canSave { saved = now }
                }
                if clip.name == "rs2-pan" {
                    if saved != nil || step == 0 { check(saved == nil, "\(clip.name): 놓자마자 폰에서 다시 움직인 동안에는 지나가는 값을 받지 않는다") }
                } else if clip.name == "sc-wrap" {
                    if saved != nil || step == 0 { check(saved == nil && !keeper.canSteer(), "\(clip.name): 180° 를 넘어 한계 밖에서 천천히 도는 동안은 받지 않는다") }
                } else if clip.name == "sc-late" || step == 0 || saved == nil {
                    // 받은 뒤 2초 동안의 실제 값과 견줍니다. 그 뒤에는 폰에서 다시 움직였을 수 있습니다.
                    let after = saved.map { t in clip.samples.filter { $0.at > t - 0.1 && $0.at < t + 1.1 } } ?? []
                    let error = after.map { $0.angle.gap(to: keeper.estimate) }.max() ?? 0
                    if saved == nil || error > 1 || step == 0 {
                        check(saved != nil && error <= 1, "\(clip.name): 놓은 뒤 \(String(format: "%.1f", (saved ?? 99) - clip.release))초에 실제 각도(오차 \(String(format: "%.1f", error))°)로 맞춘다")
                    }
                }
            }
        }
    }
}
