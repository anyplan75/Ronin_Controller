import Foundation

/// 로닌 한 대의 팬 · 틸트 · 요 각도(도). 0 은 보드가 아는 제자리입니다.
struct RoninAngle: Equatable {
    var pan = 0.0
    var tilt = 0.0
    var roll = 0.0

    /// 두 각도가 가장 많이 다른 축의 차이입니다. 179° 와 -179° 는 2° 차이로 봅니다.
    func gap(to other: RoninAngle) -> Double {
        max(Self.turn(pan - other.pan), Self.turn(tilt - other.tilt), Self.turn(roll - other.roll))
    }

    static func turn(_ difference: Double) -> Double {
        abs(difference.remainder(dividingBy: 360))
    }
}

/// 보드가 상태 답에 실어 보낸 각도입니다. 짐벌이 스스로 잰 값이라 앱이 셈한 값과 따로 둡니다.
struct RoninReportedAngle: Equatable {
    var angle: RoninAngle
    /// 상태 답을 받은 때.
    var at: Date
    /// 짐벌이 새 각도를 보낸 횟수(펌웨어 1.0.112 부터). 없으면 새 값인지 옛 값인지 알 수 없습니다.
    var count: Int?
    /// 짐벌이 이 각도를 보낸 때. 횟수를 주는 펌웨어에서만 압니다.
    var measuredAt: Date?

    /// `telemOk` 가 1 일 때만 값이 있습니다. 보드 단위는 0.1° 입니다.
    init?(status: [String: Any], at: Date = Date()) {
        func number(_ key: String) -> Double? { (status[key] as? NSNumber)?.doubleValue }
        guard number("telemOk") == 1,
              let pan = number("telemYaw"), let tilt = number("telemPitch"), let roll = number("telemRoll")
        else { return nil }
        self.init(angle: RoninAngle(pan: pan / 10, tilt: tilt / 10, roll: roll / 10), at: at)
        if let count = number("telemSeq"), let age = number("telemAgeMs"), age >= 0 {
            self.count = Int(count)
            measuredAt = at.addingTimeInterval(-age / 1000)
        }
    }

    init(angle: RoninAngle, at: Date, count: Int? = nil, measuredAt: Date? = nil) {
        self.angle = angle
        self.at = at
        self.count = count
        self.measuredAt = measuredAt
    }
}

/// 보드가 잰 각도를 받아들일 수 있는 범위(한계)입니다.
struct RoninAngleRange: Equatable {
    var pan: Double
    var tiltUp: Double
    var tiltDown: Double
    var roll: Double

    /// 한계에서 살짝 넘어가 멈춘 것은 받아 줍니다.
    static let slack = 2.0

    func holds(_ angle: RoninAngle) -> Bool {
        abs(angle.pan) <= pan + Self.slack
            && angle.tilt <= tiltUp + Self.slack && angle.tilt >= -(tiltDown + Self.slack)
            && abs(angle.roll) <= roll + Self.slack
    }
}

/// 로닌 한 대의 각도를 기억합니다. 정지해도 지우지 않고, 근거가 없는 축은 「모름」으로 둡니다.
///
/// 움직이다 멈추면 앱이 셈한 각도는 실제보다 앞서 있을 수 있습니다. 그래서 멈춘 뒤 보드가 새로 잰 값
/// 두 개가 서로 맞을 때 그 값으로 맞추고, 그 전에는 저장과 패드를 막습니다.
///
/// RoninControl 과 Smart Control - RONIN 이 같은 규칙을 쓰도록 이 파일을 함께 씁니다.
struct RoninAngleKeeper: Equatable {
    /// 앱이 아는 각도입니다. 움직이는 동안은 보낸 명령에서 셈한 값, 멈춘 뒤에는 보드가 잰 값으로 맞춘 값입니다.
    private(set) var estimate = RoninAngle()
    private(set) var panKnown = false
    private(set) var tiltKnown = false
    private(set) var rollKnown = false
    /// 보드가 잰 각도로 앱 각도를 맞출지. 끄면 셈한 값만 쓰고, 정지 뒤 패드와 저장도 막지 않습니다.
    var follows = true
    /// 홈에 간 뒤 보드가 잰 각도가 0 이 아니면 그 값입니다. 0 점이 서로 다를 수 있어 보드 값을 쓰지 않습니다.
    private(set) var homeGap: RoninAngle?

    private var movedAt = Date.distantPast
    private var seenLossAt: Date?
    /// 멈춘 뒤 실제 각도를 찾는 중이면 시작한 때.
    private var searchingSince: Date?
    private var searchFailed = false
    /// 마지막으로 보드 답을 살펴본 때. 앱이 뒤에 있던 시간은 찾은 시간으로 치지 않습니다.
    private var lookedAt: Date?
    private var outsideLimits = false
    /// 화면의 0 만 옮긴 뒤라, 홈이나 새 절대각을 보내기 전에는 보드 값을 화면 각도로 쓸 수 없는지.
    private var rebased = false
    /// 홈으로 보낸 뒤 아직 다른 곳으로 움직이지 않았는지. 이때 잰 값은 0 이어야 합니다.
    private var atHome = false
    /// 속도로 움직여 거리를 어림한 상태인지.
    private var guessed = false
    private var lastCount: Int?
    private var candidate: RoninReportedAngle?
    private var trail: [Step] = []

    private struct Step: Equatable {
        var at: Date
        /// nil 이면 그때 각도를 몰랐습니다.
        var angle: RoninAngle?
    }

    /// 보드 각도와 이만큼 안에서 맞으면 같은 자리로 봅니다.
    static let agreement = 2.0
    /// 새로 잰 두 값이 이만큼 안에서 맞으면 멈춘 것으로 봅니다.
    static let stillness = 0.5
    /// 횟수를 주지 않는 옛 펌웨어에서, 멈춘 뒤 이만큼 지난 답만 봅니다.
    static let settleSeconds = 0.8
    /// 정지 명령이 닿고 짐벌이 서기 시작할 때까지의 여유.
    static let stopMargin = 0.3
    /// 명령이 보드까지 가는 데 걸리는 여유.
    static let sendDelay = 0.15
    /// 이 시간 안에 못 맞추면 홈을 누르라고 합니다. 캡처에서는 길어도 6.5초였습니다.
    static let searchSeconds = 8.0
    static let oldBoardSearchSeconds = 5.0
    /// 이보다 오래 살펴보지 않았으면 처음부터 다시 찾습니다.
    static let lookGap = 3.0

    /// 고정 프리셋에 저장하는 두 축을 모두 아는지.
    var aimKnown: Bool { panKnown && tiltKnown }

    // MARK: - 해도 되는 일

    /// 멈춘 뒤 각도를 맞추는 중인지. 홈과 정지는 이때도 바로 됩니다.
    var isSettling: Bool { follows && searchingSince != nil && !searchFailed }

    /// 프리셋을 저장해도 되는지.
    var canSave: Bool { aimKnown && (!follows || searchingSince == nil) }

    /// 보드가 잰 각도가 더 필요한지. 그동안은 상태를 자주 물어봅니다.
    var needsReport: Bool { !(aimKnown && rollKnown) || (follows && searchingSince != nil) }

    /// 패드로 움직이기 시작해도 갑자기 튀지 않는지. 요 0 은 「움직이지 않음」이라, 요를 밀 때만 요도 알아야 합니다.
    func canSteer(roll: Bool = false) -> Bool {
        guard follows else { return true }
        return aimKnown && (rollKnown || (!roll && abs(estimate.roll) < 0.05))
    }

    /// 저장이나 패드를 막고 있으면 그 까닭입니다.
    var waitReason: String? {
        guard follows, !(canSave && canSteer()) else { return nil }
        if isSettling { return "각도 확인 중" }
        if rebased { return "시선고정함 · 홈을 누르세요" }
        if outsideLimits { return "한계 밖 · 홈을 누르세요" }
        if homeGap != nil { return "보드 0점이 다름 · 홈을 누르세요" }
        return "각도 모름 · 홈을 누르세요"
    }

    // MARK: - 움직임

    /// 절대각 명령을 보냈습니다. `roll` 이 nil 이면 요는 명령에 없습니다.
    ///
    /// 펌웨어는 세 축이 모두 0 이면 제자리로 보내고, 일부만 0 이면 그 축을 「움직이지 않음」으로 보냅니다.
    /// 그래서 멀리 있던 축에 0 을 보냈을 때는 실제로 0 에 갔는지 알 수 없습니다.
    mutating func commanded(pan: Double, tilt: Double, roll: Double? = nil, at: Date = Date()) {
        func isZero(_ value: Double) -> Bool { abs(value) < 0.05 }
        beginMove(at: at)
        guard !(isZero(pan) && isZero(tilt) && isZero(roll ?? 0)) else {
            arriveHome()
            endMove(at: at)
            return
        }
        guessed = false
        panKnown = !isZero(pan) || (panKnown && abs(estimate.pan) <= Self.agreement)
        tiltKnown = !isZero(tilt) || (tiltKnown && abs(estimate.tilt) <= Self.agreement)
        estimate.pan = pan
        estimate.tilt = tilt
        if let roll {
            rollKnown = !isZero(roll) || (rollKnown && abs(estimate.roll) <= Self.agreement)
            estimate.roll = roll
        }
        endMove(at: at)
    }

    /// 요만 따로 보냈습니다. 0 을 보내면 팬·틸트까지 0 인 명령이 되어 전체가 제자리로 갑니다.
    mutating func commandedRoll(_ roll: Double, at: Date = Date()) {
        beginMove(at: at)
        if abs(roll) < 0.05 {
            arriveHome()
        } else {
            estimate.roll = roll
            rollKnown = true
        }
        endMove(at: at)
    }

    /// 속도 명령으로 움직인 만큼 더했습니다. 출발한 각도를 몰랐으면 도착한 각도도 모릅니다.
    mutating func drifted(pan: Double, tilt: Double, at: Date = Date()) {
        beginMove(at: at)
        guessed = true
        estimate.pan = pan
        estimate.tilt = tilt
        endMove(at: at)
    }

    /// 제자리로 보냈습니다. 이때의 0/0 은 진짜 각도입니다.
    mutating func returnedHome(at: Date = Date()) {
        beginMove(at: at)
        arriveHome()
        endMove(at: at)
    }

    /// 보드가 한계에서 스스로 제자리로 돌아가는 중입니다. 앱은 0 으로 적고, 끝날 때까지 보드 값을 받지 않습니다.
    /// 이때의 제자리는 보드가 준비할 때의 각도라 0 이 아닐 수 있어, 0 점 비교에는 쓰지 않습니다.
    mutating func autoReturnedHome(at: Date = Date()) {
        returnedHome(at: at)
        atHome = false
    }

    private mutating func arriveHome() {
        estimate = RoninAngle()
        panKnown = true
        tiltKnown = true
        rollKnown = true
        guessed = false
        atHome = true
    }

    private mutating func beginMove(at: Date) {
        if trail.isEmpty { trail = [Step(at: .distantPast, angle: aimKnown ? estimate : nil)] }
        movedAt = at
        atHome = false
        candidate = nil
        rebased = false
        clearSearch()
    }

    private mutating func endMove(at: Date) {
        trail.append(Step(at: at, angle: aimKnown ? estimate : nil))
        // 한 번의 절대각 이동(길면 0.8초)보다 오래된 기록은 마지막 하나만 있으면 됩니다.
        while trail.count > 1, trail[1].at < at.addingTimeInterval(-1.2) { trail.removeFirst() }
    }

    private mutating func clearSearch() {
        lookedAt = nil
        searchingSince = nil
        searchFailed = false
        outsideLimits = false
    }

    // MARK: - 정지

    /// 정지를 보냈습니다. 마지막 이동이 끝나지 않았을 수 있으면, 실제로 멈춘 각도를 찾기 시작합니다.
    /// `moveSeconds` 는 보드가 절대각 한 번을 옮기는 데 쓰는 시간입니다.
    mutating func stopped(moveSeconds: Double, at: Date = Date()) {
        guard follows, !rebased else { return }
        let lag = unfinishedMove(within: moveSeconds + Self.sendDelay, at: at)
        guard guessed || lag > 0.05 || !aimKnown else { return }
        if guessed || lag > Self.agreement { forgetAxes() }
        atHome = false
        candidate = nil
        guessed = false
        // 정지를 여러 번 눌러도 기다리는 시간이 처음부터 다시 늘지 않게, 이미 찾는 중이면 그대로 둡니다.
        if !isSettling {
            clearSearch()
            searchingSince = at
        }
        movedAt = at
        trail = []
    }

    /// 정지할 때 아직 가고 있었을 수 있는 거리입니다.
    private func unfinishedMove(within seconds: Double, at: Date) -> Double {
        let start = at.addingTimeInterval(-seconds)
        guard let first = trail.lastIndex(where: { $0.at <= start }) else { return 0 }
        return trail[first...].map { $0.angle?.gap(to: estimate) ?? 360 }.max() ?? 0
    }

    // MARK: - 모르게 되는 때

    /// 짐벌 블루투스가 끊긴 때를 받습니다. 마지막 명령 뒤에 끊겼으면, 그동안 손이나 다른 앱이 움직였을 수 있습니다.
    mutating func noticeLoss(at lostAt: Date?) {
        guard let lostAt, lostAt != seenLossAt else { return }
        seenLossAt = lostAt
        candidate = nil
        lastCount = nil
        if lostAt > movedAt { forget() }
    }

    mutating func forget() {
        forgetAxes()
        candidate = nil
        atHome = false
        trail = []
        clearSearch()
    }

    private mutating func forgetAxes() {
        panKnown = false
        tiltKnown = false
        rollKnown = false
    }

    /// 화면에서 지금 자리를 새 0 으로 부르기로 했습니다. 보드의 0 은 그대로라 옮긴 축은 모르게 됩니다.
    mutating func rebasedOnScreen() {
        panKnown = panKnown && abs(estimate.pan) <= Self.agreement
        tiltKnown = tiltKnown && abs(estimate.tilt) <= Self.agreement
        estimate.pan = 0
        estimate.tilt = 0
        candidate = nil
        trail = []
        atHome = false
        clearSearch()
        rebased = !aimKnown
    }

    /// 0 점 보정값을 바꿨습니다. 앞서 본 차이는 더 이상 맞지 않습니다.
    mutating func recalibrated() {
        homeGap = nil
        candidate = nil
    }

    // MARK: - 보드가 알려 준 각도

    /// 멈춰 있는 동안 상태 답을 받을 때마다 부릅니다. 움직이는 중이거나 한계 자동 홈 중에는 부르지 않습니다.
    mutating func observe(_ report: RoninReportedAngle?, range: RoninAngleRange, now: Date = Date()) {
        guard follows else {
            confirm(with: report)
            return
        }
        guard !rebased else { return }
        if let report {
            if let count = report.count, let measuredAt = report.measuredAt {
                follow(report, count: count, measuredAt: measuredAt, range: range)
            } else {
                // 옛 펌웨어는 새 값인지 알려 주지 않습니다. 셈한 값과 맞는지만 보고, 각도를 바꾸지는 않습니다.
                confirm(with: report)
                if aimKnown, rollKnown || abs(estimate.roll) < 0.05, isSettled(report), report.angle.gap(to: estimate) <= Self.agreement {
                    clearSearch()
                }
            }
        }
        guard searchingSince != nil || !aimKnown, !searchFailed else { return }
        var since = searchingSince ?? now
        if let lookedAt, now.timeIntervalSince(lookedAt) > Self.lookGap { since = now }
        lookedAt = now
        searchingSince = since
        let limit = report != nil && report?.count == nil ? Self.oldBoardSearchSeconds : Self.searchSeconds
        if now.timeIntervalSince(since) > limit {
            searchFailed = true
        }
    }

    private mutating func follow(_ report: RoninReportedAngle, count: Int, measuredAt: Date, range: RoninAngleRange) {
        if let last = lastCount, count < last {
            // 횟수가 줄었으면 보드가 다시 켜졌습니다. 그동안 짐벌이 움직였을 수 있습니다.
            forget()
        }
        let isNew = lastCount != count
        lastCount = count
        guard isNew, measuredAt.timeIntervalSince(movedAt) >= Self.stopMargin else { return }
        let previous = candidate
        let still = previous.map { $0.angle.gap(to: report.angle) <= Self.stillness } ?? false
        let waited = previous?.measuredAt.map { measuredAt.timeIntervalSince($0) >= 0.5 } ?? false
        if !still || waited { candidate = report }

        if searchingSince != nil, homeGap == nil, report.angle.gap(to: estimate) <= Self.agreement, range.holds(report.angle) {
            // 한 번만 맞아도 다시 움직일 때 튀지는 않습니다. 저장은 두 번째 값까지 기다립니다.
            knowAll()
        }
        guard still, waited else { return }

        if atHome {
            homeGap = report.angle.gap(to: RoninAngle()) > Self.agreement ? report.angle : nil
        }
        if homeGap != nil {
            // 0 점이 다르면 보드 값으로 맞출 수 없습니다. 움직이다 멈춘 뒤라면 홈을 다시 눌러야 합니다.
            if searchingSince != nil || !aimKnown {
                searchingSince = searchingSince ?? measuredAt
                searchFailed = true
            }
            return
        }
        guard range.holds(report.angle) else {
            forgetAxes()
            searchingSince = searchingSince ?? measuredAt
            searchFailed = true
            outsideLimits = true
            return
        }
        adopt(report.angle)
    }

    /// 거의 같은 축은 그대로 둡니다. 잰 값은 가만히 있어도 0.1° 씩 흔들립니다.
    private mutating func adopt(_ angle: RoninAngle) {
        if RoninAngle.turn(angle.pan - estimate.pan) > Self.stillness { estimate.pan = angle.pan }
        if RoninAngle.turn(angle.tilt - estimate.tilt) > Self.stillness { estimate.tilt = angle.tilt }
        if RoninAngle.turn(angle.roll - estimate.roll) > Self.stillness { estimate.roll = angle.roll }
        knowAll()
        guessed = false
        trail = []
        clearSearch()
    }

    private mutating func knowAll() {
        panKnown = true
        tiltKnown = true
        rollKnown = true
    }

    /// 보드 각도가 추정과 맞으면 그 축을 안다고 표시합니다. 추정값을 보드 값으로 바꾸지는 않습니다.
    mutating func confirm(with report: RoninReportedAngle?) {
        guard let report, isSettled(report) else { return }
        func agrees(_ a: Double, _ b: Double) -> Bool { RoninAngle.turn(a - b) <= Self.agreement }
        if agrees(report.angle.pan, estimate.pan) { panKnown = true }
        if agrees(report.angle.tilt, estimate.tilt) { tiltKnown = true }
        if agrees(report.angle.roll, estimate.roll) { rollKnown = true }
    }

    private func isSettled(_ report: RoninReportedAngle) -> Bool {
        report.at.timeIntervalSince(movedAt) >= Self.settleSeconds
    }

    /// 저장할 때 덧붙일 말입니다. 보드 각도가 앱 각도와 다를 때만 있습니다.
    func difference(from report: RoninReportedAngle?) -> String? {
        guard let report, isSettled(report) else { return nil }
        let pan = report.angle.pan, tilt = report.angle.tilt
        guard RoninAngle.turn(pan - estimate.pan) > Self.agreement || RoninAngle.turn(tilt - estimate.tilt) > Self.agreement
        else { return nil }
        return "보드가 잰 각은 팬 \(Int(pan.rounded()))° 틸트 \(Int(tilt.rounded()))°"
    }

    static let unknownReason = "저장 안 함 · 각도를 모릅니다. 홈을 먼저 누르세요."
    static let settlingReason = "저장 안 함 · 각도 확인 중입니다. 잠시 뒤 다시 누르세요."
    static let runWaitReason = "실행 안 함 · 각도 확인 중입니다. 잠시 뒤 다시 누르세요."
}
