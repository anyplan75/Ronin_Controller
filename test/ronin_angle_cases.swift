import Foundation

/// `test_ronin_angle.py` 가 `RoninAngleKeeper.swift` 와 함께 빌드해서 돌립니다. 장비에는 연결하지 않습니다.
@main
enum RoninAngleCases {
    static var failures = 0

    static func check(_ ok: Bool, _ what: String) {
        if !ok { failures += 1 }
        print("\(ok ? "ok  " : "FAIL") \(what)")
    }

    static func main() {
        let start = Date(timeIntervalSince1970: 1_000)
        func later(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }
        func report(_ pan: Double, _ tilt: Double, _ roll: Double = 0, at: Date) -> RoninReportedAngle {
            RoninReportedAngle(angle: RoninAngle(pan: pan, tilt: tilt, roll: roll), at: at)
        }

        var fresh = RoninAngleKeeper()
        check(!fresh.aimKnown, "앱을 막 켰으면 각도를 모른다")
        fresh.confirm(with: report(30, 5, at: later(1)))
        check(!fresh.aimKnown, "보드가 30/5 라고 하면 0/0 으로 확정하지 않는다")
        fresh.confirm(with: report(0.4, -0.6, at: later(2)))
        check(fresh.aimKnown && fresh.estimate == RoninAngle(), "보드도 0/0 근처면 진짜 0/0 으로 안다")

        var moved = RoninAngleKeeper()
        moved.commanded(pan: 32, tilt: -8, roll: 0, at: start)
        check(moved.aimKnown && moved.estimate.pan == 32 && moved.estimate.tilt == -8, "절대각을 보냈으면 그 각도를 안다")
        check(moved.difference(from: report(20, -8, at: later(0.3))) == nil, "움직이는 중에 받은 보드 각도는 비교하지 않는다")
        check(moved.difference(from: report(27, -8, at: later(1)))?.contains("팬 27°") == true, "멈춘 뒤 보드 각도가 다르면 알려 준다")
        moved.confirm(with: report(27, -8, at: later(1)))
        check(moved.estimate.pan == 32, "보드 값으로 추정값을 몰래 바꾸지 않는다")

        var home = RoninAngleKeeper()
        home.commanded(pan: 32, tilt: -8, at: start)
        home.returnedHome(at: later(1))
        check(home.aimKnown && home.estimate == RoninAngle(), "홈이나 한계 자동 홈 뒤의 0/0 은 저장할 수 있다")

        var ride = RoninAngleKeeper()
        ride.drifted(pan: 12, tilt: 3, at: start)
        check(!ride.aimKnown, "모르는 자리에서 속도로 움직이면 계속 모른다")
        ride.returnedHome(at: later(1))
        ride.drifted(pan: 12, tilt: 3, at: later(2))
        check(ride.aimKnown && ride.estimate.pan == 12, "아는 자리에서 속도로 움직이면 이어서 센다")

        var oneAxis = RoninAngleKeeper()
        oneAxis.commanded(pan: 20, tilt: 0, at: start)
        check(oneAxis.panKnown && !oneAxis.tiltKnown, "0 을 보낸 축은 움직이지 않으므로 모르는 채로 둔다")
        oneAxis.confirm(with: report(20, 0.5, at: later(1)))
        check(oneAxis.aimKnown, "보드가 0 이라고 확인해 주면 안다")

        var recalled = RoninAngleKeeper()
        recalled.commanded(pan: 5, tilt: 10, at: start)
        recalled.commanded(pan: 30, tilt: 0, at: later(1))
        check(!recalled.tiltKnown, "틸트 10° 에서 0 을 보냈으면 갔는지 모른다")

        var crossing = RoninAngleKeeper()
        crossing.commanded(pan: 5, tilt: 0.8, at: start)
        crossing.commanded(pan: 6, tilt: 0, at: later(0.04))
        check(crossing.aimKnown, "0 을 지나가는 중이면 그대로 안다")

        var roll = RoninAngleKeeper()
        roll.commanded(pan: 30, tilt: 5, roll: 10, at: start)
        roll.commandedRoll(12, at: later(1))
        check(roll.estimate == RoninAngle(pan: 30, tilt: 5, roll: 12), "요만 보내면 팬·틸트는 그대로다")
        roll.commandedRoll(0, at: later(2))
        check(roll.estimate == RoninAngle() && roll.aimKnown, "요 0 은 펌웨어에서 전체 제자리가 된다")

        var dropped = RoninAngleKeeper()
        dropped.commanded(pan: 30, tilt: 5, at: start)
        dropped.noticeLoss(at: later(-5))
        check(dropped.aimKnown, "명령 전에 끊겼던 것은 상관없다")
        dropped.noticeLoss(at: later(3))
        check(!dropped.aimKnown && dropped.estimate.pan == 30, "끊긴 뒤에는 모르지만 마지막 각도는 남긴다")
        dropped.confirm(with: report(30.5, 5, at: later(5)))
        dropped.noticeLoss(at: later(3))
        check(dropped.aimKnown, "다시 붙어 보드가 확인해 주면 안다")

        var locked = RoninAngleKeeper()
        locked.commanded(pan: 30, tilt: 5, at: start)
        locked.rebasedOnScreen()
        check(!locked.aimKnown && locked.estimate.pan == 0, "시선고정으로 화면만 0 이 되면 0/0 을 저장하지 않는다")

        check(RoninReportedAngle(status: ["telemOk": 1, "telemYaw": 305, "telemPitch": -42, "telemRoll": 7])?.angle
            == RoninAngle(pan: 30.5, tilt: -4.2, roll: 0.7), "보드 각도는 0.1° 단위로 읽는다")
        check(RoninReportedAngle(status: ["telemOk": 0, "telemYaw": 0, "telemPitch": 0, "telemRoll": 0]) == nil,
              "보드가 각도를 못 받았으면 0 으로 읽지 않는다")

        if failures > 0 { exit(1) }
    }
}
