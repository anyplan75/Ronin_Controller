// 추적 따라가는 속도 3단 검사. `python3 test/test_ios_track_speed.py`가 앱 소스와 함께 컴파일해 실행한다.
// 짐벌은 계산 모형이다(출력 1.0 = 가정한 °/s, 반응 지연 포함). 실제 OM4 속도를 잰 값이 아니다.
import CoreGraphics
import Foundation

var failures = 0
func check(_ ok: Bool, _ name: String) {
    if !ok { failures += 1 }
    print("\(ok ? "OK  " : "FAIL") \(name)")
}

struct Random {
    var state: UInt64 = 42
    mutating func unit() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Double(state >> 33) / Double(UInt64(1) << 31)
    }
}

struct Rig { var speed, fov: Double; var period, delay: Int }

/// 수정 전 OM4 추적(한 축). 비교용으로만 남긴다.
struct Before {
    var out = 0.0, prev: Double?
    mutating func step(_ x: Double?, _ dt: Double) -> Double {
        guard let x else { out = 0; prev = nil; return 0 }
        let raw = x - 0.5
        let e = abs(raw) < 0.05 ? 0 : raw - (raw > 0 ? 0.05 : -0.05)
        let d = prev.map { (e - $0) / dt } ?? 0
        prev = e
        let goal = 0.3 * out + 0.7 * max(-1, min(1, 11 * e + d))
        out += max(-0.18, min(0.18, goal - out))
        return out
    }
}

struct Trace { var error: [Double] = [], speed: [Double] = [] } // 10ms 간격

func run(
    _ seconds: Double, _ rig: Rig, tier: Int?, shake: Double = 0,
    lost: Range<Double>? = nil, target: (Double) -> Double
) -> Trace {
    let ctl = SubjectTrackingController(settings: SubjectTrackingSettings())
    ctl.start(hunting: false)
    ctl.speedTier = tier ?? 1
    var before = Before(), smooth = SubjectTrackBoxSmooth(), random = Random(), trace = Trace()
    var camera = 0.0, velocity = 0.0, sent = 0.0, next = 0, last = -rig.period
    var queue: [(at: Int, value: Double)] = []
    let start = Date(timeIntervalSince1970: 0)
    for ms in 0..<Int(seconds * 1000) {
        let t = Double(ms) / 1000
        if ms >= next {
            let dt = Double(ms - last) / 1000
            last = ms
            next = ms + rig.period + Int(random.unit() * 17) - 8
            let now = start.addingTimeInterval(t)
            if lost?.contains(t) == true {
                let held = ctl.hold(rect: smooth.rect ?? .zero, now: now, modelKind: .om4)
                queue.append((ms + rig.delay, tier == nil ? before.step(nil, dt) : Double(-held.yaw)))
            } else {
                let x = 0.5 + (target(t) - camera) / rig.fov + shake * (random.unit() * 2 - 1)
                let box = smooth.apply(CGRect(x: x - 0.08, y: 0.3, width: 0.16, height: 0.4))
                let out = ctl.update(targetCenter: CGPoint(x: box.midX, y: 0.5), targetRect: box, locked: true,
                                     now: now, dtSeconds: dt, modelKind: .om4)
                queue.append((ms + rig.delay, tier == nil ? before.step(Double(box.midX), dt) : Double(-out.yaw)))
            }
        }
        while let first = queue.first, first.at <= ms { sent = first.value; queue.removeFirst() }
        velocity += (sent * rig.speed - velocity) * 0.001 / 0.12
        camera += velocity * 0.001
        if ms % 10 == 0 {
            trace.error.append((target(t) - camera) / rig.fov)
            trace.speed.append(velocity)
        }
    }
    return trace
}

/// 0.1초 동안 가장 크게 바뀐 회전 속도(°/s).
func jump(_ v: [Double]) -> Double { (10..<v.count).map { abs(v[$0] - v[$0 - 10]) }.max()! }
func spread(_ v: ArraySlice<Double>) -> Double {
    let mean = v.reduce(0, +) / Double(v.count)
    return (v.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(v.count)).squareRoot()
}

struct Score { var move = 0.0, stop = 0.0, reverse = 0.0, lost = 0.0, shake = 0.0, jump = 0.0, reach = 0.0, top = 0.0 }

func score(_ rig: Rig, _ tier: Int?) -> Score {
    let walk = 10.0
    let move = run(8, rig, tier: tier) { _ in 0.35 * rig.fov }
    let stop = run(9, rig, tier: tier, shake: 0.003) { walk * min(4, max(0, $0 - 0.5)) }
    let reverse = run(12, rig, tier: tier, shake: 0.003) { t in t < 4 ? walk * t : max(0, walk * (8 - t)) }
    let shake = run(12, rig, tier: tier, shake: 0.010) { _ in 0.2 * rig.fov }
    let lost = run(8, rig, tier: tier, lost: 0.5..<1.3) { _ in 0.35 * rig.fov }
    var s = Score()
    s.move = max(0, -move.error.min()!)
    s.stop = max(0, -stop.error[450...].min()!)
    s.reverse = max(0, reverse.error[800...].max()!)
    s.lost = max(0, -lost.error.min()!)
    s.shake = spread(shake.speed[600...])
    s.jump = [move, stop, reverse, lost].map { jump($0.speed) }.max()!
    s.reach = Double((move.error.lastIndex { abs($0) > 0.08 } ?? -1) + 1) / 100
    s.top = move.speed.max()!
    return s
}

let names = ["느림", "보통", "빠름"]
print("가정 최고속도 · 단 | 이동 지나침 | 정지 지나침 | 반전 지나침 | 놓침 지나침 | 떨림 °/s | 0.1초 속도 변화 °/s | 도착 초 | 최고 °/s")
for speed in [30.0, 45, 60] {
    let rigs = [65.0, 40].flatMap { fov in [(67, 70), (67, 130), (100, 160)].map { Rig(speed: speed, fov: fov, period: $0.0, delay: $0.1) } }
    func worst(_ tier: Int?) -> Score {
        let all = rigs.map { score($0, tier) }
        func top(_ key: KeyPath<Score, Double>) -> Double { all.map { $0[keyPath: key] }.max()! }
        let s = Score(move: top(\.move), stop: top(\.stop), reverse: top(\.reverse), lost: top(\.lost),
                      shake: top(\.shake), jump: top(\.jump), reach: top(\.reach), top: top(\.top))
        print(String(format: "%.0f %@ | %.3f | %.3f | %.3f | %.3f | %.2f | %.1f | %.2f | %.1f", speed,
                     tier.map { names[$0] } ?? "수정 전", s.move, s.stop, s.reverse, s.lost, s.shake, s.jump, s.reach, s.top))
        return s
    }
    let before = worst(nil), tiers = (0...2).map(worst)
    for (i, s) in tiers.enumerated() {
        // 데드존(0.05) 안의 지나침은 되돌아오는 움직임을 만들지 않는다.
        check(max(s.move, s.stop, s.reverse, s.lost) < 0.05, "\(names[i]) 지나쳐 되돌아오지 않음")
        check(s.shake < 0.3, "\(names[i]) 작은 떨림에 짐벌이 떨지 않음")
        check(s.jump < before.jump * 0.75, "\(names[i]) 속도 변화가 수정 전보다 작음")
    }
    check(tiers[0].reach > tiers[1].reach && tiers[1].reach > tiers[2].reach, "느림 < 보통 < 빠름 도착 순서")
    check(tiers[0].top < tiers[1].top && tiers[1].top < tiers[2].top && tiers[2].top < before.top, "느림 < 보통 < 빠름 < 수정 전 최고속도")
}

// MARK: 추적 중 단 변경
let ctl = SubjectTrackingController(settings: SubjectTrackingSettings())
ctl.start(hunting: false)
var clock = Date(timeIntervalSince1970: 0)
func pushed() -> Float {
    clock += 0.07
    return abs(ctl.update(targetCenter: CGPoint(x: 0.95, y: 0.5), targetRect: nil, locked: true, now: clock,
                          dtSeconds: 0.07, modelKind: .om4).yaw)
}
func settled() -> Float { for _ in 0..<40 { _ = pushed() }; return pushed() }
let normalOut = settled()
ctl.speedTier = 2
let faster = pushed(), fastOut = settled()
ctl.speedTier = 0
let slower = pushed(), slowOut = settled()
check(abs(normalOut - 0.60) < 0.01 && abs(fastOut - 0.90) < 0.01 && abs(slowOut - 0.35) < 0.01, "단별 최대 출력")
check(faster > normalOut && faster < fastOut && slower < fastOut && slower > slowOut, "단을 바꾸면 바로, 튀지 않게 바뀜")

// MARK: 다른 기종
for kind in [OsmoMobileKind.om5, .om6, .om7] {
    let out = (0...2).map { tier -> Float in
        let c = SubjectTrackingController(settings: SubjectTrackingSettings())
        c.start(hunting: false)
        c.speedTier = tier
        var v: Float = 0
        for i in 0..<80 {
            v = abs(c.update(targetCenter: CGPoint(x: 0.9, y: 0.5), targetRect: nil, locked: true,
                             now: Date(timeIntervalSince1970: Double(i) * 0.07), dtSeconds: 0.07, modelKind: kind).yaw)
        }
        return v
    }
    let was = min(0.55, 1.55 * OsmoModelGain.trackMultiplier(for: kind) * 0.4)
    check(out[0] < out[1] && out[1] < out[2] && abs(out[1] - was) < 1e-3, "\(kind) 느림 < 보통(이전 그대로) < 빠름")
}

// MARK: 단 전달
func received(_ line: String) -> Int {
    SubjectTrackSpeed.tier((PhoneCamMessage.decode(line)?.fields["tier"] as? NSNumber)?.intValue)
}
check((0...2).allSatisfy { received(PhoneCamMessage.subjectTrackSpeed($0).encodeLine()!) == $0 }, "Control이 보낸 단을 Camera가 읽음")
check([#"{"op":"subjectTrackSpeed"}"#, #"{"op":"subjectTrackSpeed","tier":7}"#, #"{"op":"subjectTrackSpeed","tier":"x"}"#]
    .allSatisfy { received($0) == 1 } && SubjectTrackingController().speedTier == 1, "빠지거나 모르는 단·단독 실행은 보통")

// MARK: 손 조작 속도(바뀌면 안 되는 값)
func hand(_ kind: OsmoMobileKind) -> [[Float]] {
    OsmoStickSpeed.tiers(for: kind).map { [$0.ceiling, $0.gain, $0.expo] }
}
check(hand(.om4) == [[0.56, 2.2, 1], [0.84, 2.2, 1], [1, 2.6, 1]], "아이폰 OM4 손 조작 그대로")
check(hand(.om5) == [[0.033333, 1, 1], [0.20, 1, 1], [0.35, 1, 1]], "아이폰 OM5 손 조작 그대로")
check(hand(.om6) == [[0.083333, 1, 1], [0.50, 1, 1], [1, 1, 1]] && hand(.om7) == hand(.om6), "아이폰 OM6/7 손 조작 그대로")

print(failures == 0 ? "추적 속도 3단 검사 통과" : "실패 \(failures)개")
exit(failures == 0 ? 0 : 1)
