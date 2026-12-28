// 아이폰 추적·OM4 요 규칙 검사. `python3 test/test_ios_subject_lock.py`가 앱 소스와 함께 컴파일해 실행한다.
// 사람 감지는 합성 그림으로 확인할 수 없어, 「누구를 고를지」는 후보 박스를 직접 넣어 검사한다.
import CoreVideo
import Foundation

var failures = 0
func check(_ ok: Bool, _ name: String) {
    if !ok { failures += 1 }
    print("\(ok ? "OK  " : "FAIL") \(name)")
}

// MARK: OM4 요
let om4 = OM4Adapter()
check(om4.stickCommand == .joystick && om4.stopFrame(seq: 7) == nil, "OM4 기본은 04/01")
check(DumlFrame.stickAxes(om4.stickFrame(seq: 7, pan: 1, tilt: 1, roll: 0)).map { $0 == (364, 1024, 1684) } ?? false,
      "OM4 팬·틸트는 04/01 축값 그대로")
func speed(_ p: Float, _ t: Float, _ r: Float) -> (pan: Int, tilt: Int, roll: Int)? {
    DumlFrame.speedValues(om4.stickFrame(seq: 7, pan: p, tilt: t, roll: r))
}
check(speed(0, 0, 1).map { $0 == (0, 0, 300) } ?? false, "OM4 요는 04/0C roll 칸 30°/s")
check(speed(1, -1, -0.5).map { $0 == (180, -180, -150) } ?? false, "OM4 요+팬·틸트 동시")
check(speed(1, 1, 0) == nil, "OM4 추적(요 0)은 04/0C를 쓰지 않음")
check(OM5Adapter().command(forRoll: 0) == .speed && OsmoOtherAdapter().command(forRoll: 1) == .joystick, "다른 기종 명령 그대로")

// MARK: 탭
let orange = CGRect(x: 0.1, y: 0.2, width: 0.2, height: 0.4)
check(SubjectTrackLock.tapSeed(tap: CGPoint(x: 0.8, y: 0.5), orange: orange) == CGPoint(x: 0.8, y: 0.5), "박스 밖 탭 = 찍은 자리")
check(abs(SubjectTrackLock.tapSeed(tap: CGPoint(x: 0.12, y: 0.25), orange: orange).x - 0.2) < 1e-6, "박스 안 탭 = 박스 중심")
check(abs(SubjectTrackLock.tapSeed(tap: SubjectTrackLock.togglePoint, orange: orange).x - 0.2) < 1e-6, "잠금 버튼 = 박스 중심")
let people = [CGRect(x: 0.1, y: 0.2, width: 0.2, height: 0.5), CGRect(x: 0.4, y: 0.2, width: 0.2, height: 0.5)]
check(SubjectTrackLock.tapped(CGPoint(x: 0.42, y: 0.6), regionRects: people) == 1, "탭이 들어간 사람을 고름")
check(SubjectTrackLock.tapped(CGPoint(x: 0.9, y: 0.5), regionRects: people) == nil, "먼 사람으로 옮기지 않음")

// MARK: 다시 잡기
typealias C = SubjectReacquire.Candidate
func box(_ x: CGFloat, _ h: CGFloat = 0.4) -> CGRect { CGRect(x: x, y: 0.3, width: 0.15, height: h) }
let lock = box(0.4)
func pick(_ c: [C], _ t: TimeInterval = 0.2) -> Int? { SubjectReacquire.pick(lock: lock, candidates: c, lostFor: t) }
check(pick([C(rect: box(0.45), similarity: 0.95)]) == 0, "가까운 같은 색 = 다시 잡음")
check(pick([C(rect: box(0.42), similarity: 0.5)]) == nil, "가까워도 색이 다르면 기다림")
check(pick([C(rect: box(0.41), similarity: 0.55), C(rect: box(0.5), similarity: 0.93)]) == 1, "더 가까운 다른 사람 대신 같은 사람")
check(pick([C(rect: box(0.65), similarity: 0.95)]) == nil, "막 놓쳤을 때 먼 사람은 안 잡음")
check(pick([C(rect: box(0.65), similarity: 0.95)], 2) == 0, "오래 놓치면 넓게 찾음")
check(pick([C(rect: box(0.65), similarity: 0.80)], 2) == nil, "멀수록 더 비슷해야 함")
check(pick([C(rect: box(0.31), similarity: 0.93), C(rect: box(0.50), similarity: 0.95)]) == nil, "옷이 비슷한 둘 사이면 기다림")
check(pick([C(rect: box(0.42), similarity: 0.93), C(rect: box(0.55), similarity: 0.95)]) == 0, "비슷하면 뚜렷하게 가까운 쪽")
check(pick([C(rect: box(0.40, 0.9), similarity: 0.95)]) == nil, "크기가 크게 다르면 안 잡음")
check(pick([C(rect: box(0.41), similarity: nil)]) == 0 && pick([C(rect: box(0.52), similarity: nil)]) == nil, "색을 못 재면 겹칠 때만")

// MARK: 멈춰서 기다림
let ctl = SubjectTrackingController(settings: SubjectTrackingSettings())
ctl.start(hunting: false)
let t0 = Date()
let moving = ctl.update(targetCenter: CGPoint(x: 0.8, y: 0.5), targetRect: lock, locked: true, now: t0, modelKind: .om4)
check(abs(moving.yaw) > 0.05, "보이면 움직임")
var still = true, slowing = abs(moving.yaw)
for i in 1...100 {
    let o = ctl.hold(rect: lock, now: t0.addingTimeInterval(Double(i) * 0.05), modelKind: .om4)
    if abs(o.yaw) > slowing || o.phase != .searching || (i > 10 && (o.yaw != 0 || o.pitch != 0)) { still = false }
    slowing = abs(o.yaw)
}
check(still, "놓치면 0.5초 안에 줄어들며 정지·5초 동안 추적 유지")
let again = ctl.update(targetCenter: CGPoint(x: 0.8, y: 0.5), targetRect: lock, locked: true,
                       now: t0.addingTimeInterval(5.1), modelKind: .om4)
check(again.phase == .locked && abs(again.yaw) <= SubjectTrackSpeed.om4[1].accel * SubjectTrackingController.om4MaxStepSeconds + 1e-5, "다시 잡으면 부드럽게 출발")

// MARK: 실제 Vision 추적기(물건 잠금)
struct Obj { var x: Int; var color: (Int, Int, Int) }
func frame(_ objs: [Obj], light: Int = 0) -> CVPixelBuffer {
    let w = 640, h = 360
    var out: CVPixelBuffer?
    CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA,
                        [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &out)
    let b = out!
    CVPixelBufferLockBaseAddress(b, [])
    let p = CVPixelBufferGetBaseAddress(b)!.assumingMemoryBound(to: UInt8.self), s = CVPixelBufferGetBytesPerRow(b)
    for y in 0..<h { for x in 0..<w {
        let n = ((x / 9) * 37 + (y / 7) * 61) % 50
        var c = (90 + n, 95 + n, 100 + n)
        for o in objs where x >= o.x && x < o.x + 80 && y >= 100 && y < 240 {
            let k = ((y - 100) / 14) % 2 == 0 ? 40 : 0
            c = (o.color.0 + k, o.color.1 + k, o.color.2 + k)
        }
        let i = y * s + x * 4
        p[i] = UInt8(min(255, c.0)); p[i + 1] = UInt8(min(255, c.1)); p[i + 2] = UInt8(min(255, c.2)); p[i + 3] = 255
    } }
    CVPixelBufferUnlockBaseAddress(b, [])
    return b
}
let red = (40, 40, 190), blue = (190, 90, 30)
func center(_ x: Int) -> CGFloat { CGFloat(x + 40) / 640 }
func locked(at x: Int) -> SubjectVisionTracker {
    let v = SubjectVisionTracker()
    v.region = .upperBody
    // 시드 박스 중심이 물건 중심에 오게 탭.
    v.tapToTrack(at: CGPoint(x: center(x), y: 0.44))
    _ = v.process(pixelBuffer: frame([Obj(x: x, color: red)]))
    return v
}

var v = locked(at: 120)
var worst: CGFloat = 0
for i in 1...60 {
    let x = 120 + i * 5
    if let d = v.process(pixelBuffer: frame([Obj(x: x, color: red)])) { worst = max(worst, abs(d.rect.midX - center(x))) } else { worst = 1 }
}
print(String(format: "     이동 60장 최대 오차 %.3f", worst))
check(worst < 0.08, "움직이는 대상을 처음 자리로 되돌아가지 않고 따라감")

v = locked(at: 280)
var recovered = 0, moved = false, clock = Date()
for _ in 1...40 {
    for _ in 0..<6 {
        clock += 0.05
        if let d = v.process(pixelBuffer: frame([Obj(x: 420, color: blue)]), now: clock), abs(d.rect.midX - center(280)) > 0.08 { moved = true }
    }
    var ok = false
    for _ in 0..<5 {
        clock += 0.05
        if let d = v.process(pixelBuffer: frame([Obj(x: 280, color: red), Obj(x: 420, color: blue)]), now: clock) { ok = !d.waiting }
    }
    if ok { recovered += 1 }
}
print("     가림→재등장 \(recovered)/40")
check(recovered == 40, "40번 놓쳐도 계속 다시 잡음(추적기 누적 없음)")
check(!moved, "가린 동안 옆 물건으로 옮기지 않음")

v = locked(at: 280)
var last: SubjectVisionTracker.Detection?
for i in 0..<60 { last = v.process(pixelBuffer: frame([Obj(x: 280, color: red), Obj(x: 600 - i * 9, color: blue)])) }
check(last.map { !$0.waiting && abs($0.rect.midX - center(280)) < 0.06 } ?? false, "앞을 지나간 물건을 따라가지 않음")

print(failures == 0 ? "test_ios_subject_lock: OK" : "test_ios_subject_lock: FAIL \(failures)")
exit(failures == 0 ? 0 : 1)
