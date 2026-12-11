import Foundation

/// Osmo(TCP·BLE) 패드 절대 속도단. iOS·Android 동일 수치.
///
/// 곡선: 중앙에 가까울수록 느림, 멀어질수록 빠름(편향량).
/// 3단 = 배율·천장 + 감도(gain). peakΔ≤660 · 하드웨어 Max Control 120°/s 안 배분.
/// 느림 Δ·감도 유지. 보통/빠름은 천장 간격으로 구분 · 빠름=Assist 풀로 120에 빨리 도달.
enum OsmoStickSpeed {
    static let peakDelta: Float = 660
    /// 느림: 지금 값 그대로.
    static let slowDelta: Float = 480
    /// 보통: 빠름(660)과 풀스틱 간격 확보(구 600은 너무 근접).
    static let normalDelta: Float = 520
    /// 빠름: Assist 풀(=120°/s 목표 천장).
    static let fastDelta: Float = 660

    static var slow: Float { slowDelta / peakDelta }
    static var normal: Float { normalDelta / peakDelta }
    static var fast: Float { fastDelta / peakDelta }

    /// 감도. 1=선형 진입. >1이면 더 작은 밀기로 단 천장에 도달(중앙 0은 유지).
    static let slowGain: Float = 1.0
    static let normalGain: Float = 1.8
    static let fastGain: Float = 4.0

    /// 편향 지수. >1 중앙 미세. 보통·빠름은 gain이 주레버라 1.0.
    static let slowExpo: Float = 1.2
    static let normalExpo: Float = 1.0
    static let fastExpo: Float = 1.0

    static let startTier: Int = 1
    static let scaleVersion = 8
    static let scaleVersionKey = "[로닌컨트롤]_osmo_stick_speed_v"

    static func amount(tier: Int) -> Float {
        switch tier {
        case 0: return slow
        case 2: return fast
        default: return normal
        }
    }

    static func gain(tier: Int) -> Float {
        switch tier {
        case 0: return slowGain
        case 2: return fastGain
        default: return normalGain
        }
    }

    static func expo(tier: Int) -> Float {
        switch tier {
        case 0: return slowExpo
        case 2: return fastExpo
        default: return normalExpo
        }
    }

    /// raw(-1…1) → gain으로 진입 가속 → expo 곡선 → 단 천장. 축 부호 유지.
    static func scale(tier: Int, raw: Float) -> Float {
        let a = abs(raw)
        if a < 0.0001 { return 0 }
        // gain: 같은 편향으로 더 빨리 1에 도달(천장 앞에서 클립).
        let entered = min(1, a * gain(tier: tier))
        let curved = Foundation.pow(entered, expo(tier: tier))
        let signed = raw < 0 ? -curved : curved
        return signed * amount(tier: tier)
    }
}
