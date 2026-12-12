import Foundation

/// Osmo(TCP·BLE) 패드 속도 3단. iOS·Android 동일 수치.
///
/// 곡선: raw(-1…1) → gain으로 진입 가속 → expo(중앙 미세) → 단 천장. 축 부호 유지.
/// 기종별 표:
/// - 기본(v8) = **OM4 기준(golden)** · OM5·미확인. 천장 Δ480/520/660 · gain 1.0/1.8/4.0.
/// - 넓힘 = OM6·OM7. 짐벌 조이스틱 속도를 Mimo에서 「빠름」(천장 120°/s)으로 둔 전제.
///   그 상태에서 v8은 세 단 모두 천장 근처라 전부 빠름처럼 보였음(준 2026-12-12 실기).
enum OsmoStickSpeed {
    struct Tier: Equatable {
        /// 풀스틱일 때 보낼 값(1 = 기종 최대).
        let ceiling: Float
        let gain: Float
        let expo: Float
    }

    static let peakDelta: Float = 660

    /// v8 그대로(OM4 실사용 기준). 느림 Δ480 · 보통 Δ520 · 빠름 Δ660.
    static let baseTiers: [Tier] = [
        Tier(ceiling: 480 / 660, gain: 1.0, expo: 1.2),
        Tier(ceiling: 520 / 660, gain: 1.8, expo: 1.0),
        Tier(ceiling: 1.0, gain: 4.0, expo: 1.0),
    ]

    /// 짐벌 조이스틱 「빠름」 전제. 풀스틱 ≈ 14 · 48 · 120°/s(OM6 04/0C 기준), 반 스틱 ≈ 6 · 22 · 90°/s.
    /// 0.22/0.50(TF72)도 준 체감으로 구분이 약해 더 벌림(2026-12-12).
    static let wideTiers: [Tier] = [
        Tier(ceiling: 0.12, gain: 1.0, expo: 1.3),
        Tier(ceiling: 0.40, gain: 1.0, expo: 1.1),
        Tier(ceiling: 1.0, gain: 1.5, expo: 1.0),
    ]

    static func tiers(for kind: OsmoMobileKind) -> [Tier] {
        switch kind {
        case .om6, .om7: return wideTiers
        case .om4, .om5, .osmoOther, .unknown: return baseTiers
        }
    }

    static let startTier: Int = 1
    static let scaleVersion = 10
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
