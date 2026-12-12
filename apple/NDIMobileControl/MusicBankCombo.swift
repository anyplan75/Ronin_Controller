import Foundation

/// 뮤직뱅크 프리셋 9개(Android `MusicBankCombo.kt`와 같은 수치).
///
/// 지금 화각에서 시작해 같은 화각으로 끝남. 홈(recenter)은 앞뒤 모두 보내지 않음(준 2026-12-12).
/// - 각 단계: 팬·틸트·요(p·t·r, -1…1 속도)를 d초 동안 보내고, 줌은 시작 배율 × z까지 d초에 걸쳐 바꿈.
/// - 모든 콤보는 p·t·r × 초의 합이 0(제자리로 돌아오는 모양)이고 마지막 줌 배수는 1.
/// - 끝나면 완전 정지(Camera가 04/0C 기종엔 정지 프레임을 여러 장 보냄)하고 줌을 시작 배율로.
/// 속도단(느림·보통·빠름)과 무관한 고정 값 — 짧고 화려한 MV 동작 기준.
enum MusicBankCombo {
    struct Step: Equatable {
        let p: Float
        let t: Float
        let r: Float
        let z: Float
        let d: Double
    }

    struct Combo: Identifiable, Equatable {
        let id: String
        let title: String
        let steps: [Step]
    }

    private static let whip: Float = 0.9
    private static let kick: Float = 0.8

    private static func move(p: Float = 0, t: Float = 0, r: Float = 0, z: Float = 1, d: Double) -> Step {
        Step(p: p, t: t, r: r, z: z, d: d)
    }

    /// 원을 n방향으로 나눠 한 바퀴(합 0). 앞 반 바퀴에 줌인, 뒤 반 바퀴에 줌아웃.
    private static func circle(_ a: Float, n: Int, d: Double, zPeak: Float) -> [Step] {
        (0..<n).map { k in
            let ang = 2 * Double.pi * Double(k) / Double(n)
            return move(p: a * Float(cos(ang)), t: a * Float(sin(ang)), z: k < n / 2 ? zPeak : 1, d: d)
        }
    }

    static let all: [Combo] = [
        Combo(id: "mb1", title: "줌펌프", steps: Array(repeating: [move(z: 2.0, d: 0.30), move(z: 1, d: 0.30)], count: 3).flatMap { $0 }),
        Combo(id: "mb2", title: "좌우휩", steps: [
            move(p: whip, d: 0.22),
            move(p: -whip, d: 0.44),
            move(p: whip, d: 0.44),
            move(p: -whip, d: 0.44),
            move(p: whip, d: 0.22),
        ]),
        Combo(id: "mb3", title: "고저킥", steps: [
            move(t: kick, d: 0.22),
            move(t: -kick, d: 0.44),
            move(t: kick, d: 0.44),
            move(t: -kick, d: 0.44),
            move(t: kick, d: 0.22),
        ]),
        Combo(id: "mb4", title: "크래시줌", steps: [
            move(z: 3.0, d: 0.15),
            move(z: 3.0, d: 0.50),
            move(z: 1, d: 0.15),
            move(z: 1, d: 0.30),
            move(z: 3.0, d: 0.15),
            move(z: 3.0, d: 0.50),
            move(z: 1, d: 0.15),
        ]),
        Combo(id: "mb5", title: "줌휩", steps: [
            move(p: whip, z: 1.8, d: 0.25),
            move(z: 1.8, d: 0.20),
            move(p: -whip, z: 1, d: 0.25),
            move(p: -whip, z: 1.8, d: 0.25),
            move(z: 1.8, d: 0.20),
            move(p: whip, z: 1, d: 0.25),
        ]),
        Combo(id: "mb6", title: "푸시인아웃", steps: [
            move(t: 0.15, z: 2.2, d: 1.2),
            move(z: 2.2, d: 0.4),
            move(t: -0.15, z: 1, d: 1.2),
        ]),
        Combo(id: "mb7", title: "오빗왕복", steps: [
            move(p: 0.5, r: 0.25, z: 1.3, d: 0.7),
            move(p: -0.5, r: -0.25, z: 1.3, d: 1.4),
            move(p: 0.5, r: 0.25, z: 1, d: 0.7),
        ]),
        Combo(id: "mb8", title: "대각X휩", steps: [
            move(p: whip, t: kick, d: 0.22),
            move(p: -whip, t: -kick, d: 0.44),
            move(p: whip, t: kick, d: 0.22),
            move(d: 0.10),
            move(p: whip, t: -kick, d: 0.22),
            move(p: -whip, t: kick, d: 0.44),
            move(p: whip, t: -kick, d: 0.22),
        ]),
        Combo(id: "mb9", title: "회오리줌", steps: circle(0.8, n: 8, d: 0.18, zPeak: 1.6)),
    ]

    static func byId(_ id: String?) -> Combo? { all.first { $0.id == id } }
}
