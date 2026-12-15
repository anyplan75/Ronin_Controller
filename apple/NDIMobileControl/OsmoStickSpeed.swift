import Foundation

/// Osmo(TCP·BLE) 패드 속도 3단. iOS·Android 동일 수치.
///
/// 곡선: raw(-1…1) → gain으로 진입 가속 → expo(중앙 미세) → 단 천장. 축 부호 유지.
enum OsmoStickSpeed {
    struct Tier: Equatable {
        let ceiling: Float
        let gain: Float
        let expo: Float
    }

    static let peakDelta: Float = 660

    /// OM5·미확인 — 구 OM4 golden 유지.
    static let baseTiers: [Tier] = [
        Tier(ceiling: 0.60, gain: 1.3, expo: 1.0),
        Tier(ceiling: 0.72, gain: 1.6, expo: 1.0),
        Tier(ceiling: 1.0, gain: 4.0, expo: 1.0),
    ]

    /// **OM4** v27: v25(g16/28/84) 전체 ×2 — 준 TF89 「전체 속도 ×2」.
    static let om4Tiers: [Tier] = [
        Tier(ceiling: 1.0, gain: 32.0, expo: 1.0),
        Tier(ceiling: 1.0, gain: 56.0, expo: 1.0),
        Tier(ceiling: 1.0, gain: 168.0, expo: 1.0),
    ]

    /// **OM6=OM7** v25: DB v22 느림 0.012÷5 · 빠름 gain 5×1.3 · 보통 0.15 유지.
    static let wideTiers: [Tier] = [
        Tier(ceiling: 0.0024, gain: 1.0, expo: 1.0),
        Tier(ceiling: 0.15, gain: 1.0, expo: 1.0),
        Tier(ceiling: 1.0, gain: 6.5, expo: 1.0),
    ]

    /// OM7 = OM6와 동일 표(v25).
    static let om7Tiers: [Tier] = wideTiers

    static func tiers(for kind: OsmoMobileKind) -> [Tier] {
        switch kind {
        case .om7: return om7Tiers
        case .om6: return wideTiers
        case .om4: return om4Tiers
        case .om5, .osmoOther, .unknown: return baseTiers
        }
    }

    static let zoomTiers: [Tier] = [
        Tier(ceiling: 0.03, gain: 1.0, expo: 1.5),
        Tier(ceiling: 0.15, gain: 1.0, expo: 1.2),
        Tier(ceiling: 1.0, gain: 1.5, expo: 1.0),
    ]

    static func scaleZoom(tier: Int, raw: Float) -> Float {
        apply(zoomTiers[max(0, min(2, tier))], raw)
    }

    static let startTier: Int = 1
    /// v27: OM4 전체 ×2 prefs 리셋.
    static let scaleVersion = 27
    static let scaleVersionKey = "[로닌컨트롤]_osmo_stick_speed_v"

    static func scale(tier: Int, raw: Float, kind: OsmoMobileKind = .unknown) -> Float {
        apply(tiers(for: kind)[max(0, min(2, tier))], raw)
    }

    private static func apply(_ t: Tier, _ raw: Float) -> Float {
        let a = abs(raw)
        if a < 0.0001 { return 0 }
        let entered = min(1, a * t.gain)
        let curved = Foundation.pow(entered, t.expo)
        return (raw < 0 ? -curved : curved) * t.ceiling
    }
}
