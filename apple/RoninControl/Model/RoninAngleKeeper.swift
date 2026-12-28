import Foundation

/// 로닌 한 대의 팬 · 틸트 · 요 각도(도). 0 은 보드가 아는 제자리입니다.
struct RoninAngle: Equatable {
    var pan = 0.0
    var tilt = 0.0
    var roll = 0.0
}

/// 보드가 상태 답에 실어 보낸 각도입니다. 짐벌이 스스로 잰 값이라 앱이 셈한 값과 따로 둡니다.
struct RoninReportedAngle: Equatable {
    var angle: RoninAngle
    var at: Date

    /// `telemOk` 가 1 일 때만 값이 있습니다. 보드 단위는 0.1° 입니다.
    init?(status: [String: Any], at: Date = Date()) {
        func number(_ key: String) -> Double? { (status[key] as? NSNumber)?.doubleValue }
        guard number("telemOk") == 1,
              let pan = number("telemYaw"), let tilt = number("telemPitch"), let roll = number("telemRoll")
        else { return nil }
        self.init(angle: RoninAngle(pan: pan / 10, tilt: tilt / 10, roll: roll / 10), at: at)
    }

    init(angle: RoninAngle, at: Date) {
        self.angle = angle
        self.at = at
    }
}

/// 로닌 한 대의 각도를 기억합니다. 정지해도 지우지 않고, 근거가 없는 축은 「모름」으로 둡니다.
///
/// RoninControl 과 Smart Control - RONIN 이 같은 규칙을 쓰도록 이 파일을 함께 씁니다.
struct RoninAngleKeeper: Equatable {
    /// 앱이 셈한 각도입니다. 보낸 명령에서 나온 추정값이지 잰 값이 아닙니다.
    private(set) var estimate = RoninAngle()
    private(set) var panKnown = false
    private(set) var tiltKnown = false
    private(set) var rollKnown = false
    private var movedAt = Date.distantPast
    private var seenLossAt: Date?

    /// 보드 각도와 이만큼 안에서 맞으면 같은 자리로 봅니다.
    static let agreement = 2.0
    /// 절대각 명령은 보드에서 0.8초에 걸쳐 끝납니다. 그 전에 받은 보드 각도는 아직 움직이는 중의 값입니다.
    static let settleSeconds = 0.8

    /// 고정 프리셋에 저장하는 두 축을 모두 아는지.
    var aimKnown: Bool { panKnown && tiltKnown }

    // MARK: - 움직임

    /// 절대각 명령을 보냈습니다. `roll` 이 nil 이면 요는 명령에 없습니다.
    ///
    /// 펌웨어는 세 축이 모두 0 이면 제자리로 보내고, 일부만 0 이면 그 축을 「움직이지 않음」으로 보냅니다.
    /// 그래서 멀리 있던 축에 0 을 보냈을 때는 실제로 0 에 갔는지 알 수 없습니다.
    mutating func commanded(pan: Double, tilt: Double, roll: Double? = nil, at: Date = Date()) {
        movedAt = at
        func isZero(_ value: Double) -> Bool { abs(value) < 0.05 }
        if isZero(pan), isZero(tilt), isZero(roll ?? 0) {
            arriveHome()
            return
        }
        panKnown = !isZero(pan) || (panKnown && abs(estimate.pan) <= Self.agreement)
        tiltKnown = !isZero(tilt) || (tiltKnown && abs(estimate.tilt) <= Self.agreement)
        estimate.pan = pan
        estimate.tilt = tilt
        if let roll {
            rollKnown = !isZero(roll) || (rollKnown && abs(estimate.roll) <= Self.agreement)
            estimate.roll = roll
        }
    }

    /// 요만 따로 보냈습니다. 0 을 보내면 팬·틸트까지 0 인 명령이 되어 전체가 제자리로 갑니다.
    mutating func commandedRoll(_ roll: Double, at: Date = Date()) {
        movedAt = at
        if abs(roll) < 0.05 {
            arriveHome()
        } else {
            estimate.roll = roll
            rollKnown = true
        }
    }

    /// 속도 명령으로 움직인 만큼 더했습니다. 출발한 각도를 몰랐으면 도착한 각도도 모릅니다.
    mutating func drifted(pan: Double, tilt: Double, at: Date = Date()) {
        movedAt = at
        estimate.pan = pan
        estimate.tilt = tilt
    }

    /// 제자리로 보냈거나, 보드가 한계에서 스스로 제자리로 돌아갔습니다. 이때의 0/0 은 진짜 각도입니다.
    mutating func returnedHome(at: Date = Date()) {
        movedAt = at
        arriveHome()
    }

    private mutating func arriveHome() {
        estimate = RoninAngle()
        panKnown = true
        tiltKnown = true
        rollKnown = true
    }

    // MARK: - 모르게 되는 때

    /// 짐벌 블루투스가 끊긴 때를 받습니다. 마지막 명령 뒤에 끊겼으면, 그동안 손이나 다른 앱이 움직였을 수 있습니다.
    mutating func noticeLoss(at lostAt: Date?) {
        guard let lostAt, lostAt != seenLossAt else { return }
        seenLossAt = lostAt
        if lostAt > movedAt { forget() }
    }

    mutating func forget() {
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
    }

    // MARK: - 보드가 알려 준 각도

    /// 보드 각도가 추정과 맞으면 그 축을 안다고 표시합니다. 추정값을 보드 값으로 바꾸지는 않습니다.
    mutating func confirm(with report: RoninReportedAngle?) {
        guard let report, isSettled(report) else { return }
        func agrees(_ a: Double, _ b: Double) -> Bool { abs(a - b) <= Self.agreement }
        if agrees(report.angle.pan, estimate.pan) { panKnown = true }
        if agrees(report.angle.tilt, estimate.tilt) { tiltKnown = true }
        if agrees(report.angle.roll, estimate.roll) { rollKnown = true }
    }

    private func isSettled(_ report: RoninReportedAngle) -> Bool {
        report.at.timeIntervalSince(movedAt) >= Self.settleSeconds
    }

    /// 저장할 때 덧붙일 말입니다. 보드 각도가 추정과 다를 때만 있습니다.
    func difference(from report: RoninReportedAngle?) -> String? {
        guard let report, isSettled(report) else { return nil }
        let pan = report.angle.pan, tilt = report.angle.tilt
        guard abs(pan - estimate.pan) > Self.agreement || abs(tilt - estimate.tilt) > Self.agreement else { return nil }
        return "보드가 잰 각은 팬 \(Int(pan.rounded()))° 틸트 \(Int(tilt.rounded()))°"
    }

    static let unknownReason = "지금 각도를 몰라 저장하지 않았습니다. 홈을 누르거나 팬·틸트를 움직인 뒤 저장하세요."
}
