import Foundation

/// Osmo(TCP·BLE) 패드 속도 3단. iOS·Android 동일 수치.
///
/// 곡선: raw(-1…1) → gain으로 진입 가속 → expo(중앙 미세) → 단 천장. 축 부호 유지.
/// 기종별 표:
/// - 기본(v8) = **OM4 기준(golden)** · OM5·미확인. 천장 Δ480/520/660 · gain 1.0/1.8/4.0.
/// - 넓힘 = OM6(·미확정). OM7은 느림만 별도 상향(0.07).
///   그 상태에서 v8은 세 단 모두 천장 근처라 전부 빠름처럼 보였음(준 2026-12-12 실기).
enum OsmoStickSpeed {
    struct Tier: Equatable {
        /// 풀스틱일 때 보낼 값(1 = 기종 최대).
        let ceiling: Float
        let gain: Float
        let expo: Float
    }

    static let peakDelta: Float = 660

    /// OM4·OM5 Control 패드 3단. BLE 바이트(OM4 golden)와 별개 — 여기만 바꿈.
    /// TF68: 0.20/0.50 느림·보통 무반응 → 0.40/0.70/1.0(≈Δ264/462/660). 준 2026-12-13.
    static let baseTiers: [Tier] = [
        Tier(ceiling: 0.40, gain: 1.0, expo: 1.2),
        Tier(ceiling: 0.70, gain: 1.2, expo: 1.05),
        Tier(ceiling: 1.0, gain: 2.0, expo: 1.0),
    ]

    /// 짐벌 조이스틱 「빠름」 전제. **OM6**(·미확정). 풀스틱 ≈ 3.6 · 18 · 120°/s.
    /// 기기 상한 120°/s — 빠름은 이미 천장.
    static let wideTiers: [Tier] = [
        Tier(ceiling: 0.03, gain: 1.0, expo: 1.5),
        Tier(ceiling: 0.15, gain: 1.0, expo: 1.2),
        Tier(ceiling: 1.0, gain: 1.5, expo: 1.0),
    ]

    /// OM7: 느림만 상향(0.03→0.07 ≈ 8.4°/s). 보통·빠름은 wide와 동일해 단 차이 유지. 준 2026-12-13.
    static let om7Tiers: [Tier] = [
        Tier(ceiling: 0.07, gain: 1.0, expo: 1.4),
        Tier(ceiling: 0.15, gain: 1.0, expo: 1.2),
        Tier(ceiling: 1.0, gain: 1.5, expo: 1.0),
    ]

    static func tiers(for kind: OsmoMobileKind) -> [Tier] {
        switch kind {
        case .om7: return om7Tiers
        case .om6, .osmoOther, .unknown: return wideTiers
        case .om4, .om5: return baseTiers
        }
    }

    static let startTier: Int = 1
    static let scaleVersion = 14
    static let scaleVersionKey = "[로닌컨트롤]_osmo_stick_speed_v"

    static func scale(tier: Int, raw: Float, kind: OsmoMobileKind = .unknown) -> Float {
        let a = abs(raw)
        if a < 0.0001 { return 0 }
        let t = tiers(for: kind)[max(0, min(2, tier))]
        let entered = min(1, a * t.gain)
        let curved = Foundation.pow(entered, t.expo)
        return (raw < 0 ? -curved : curved) * t.ceiling
    }
}
