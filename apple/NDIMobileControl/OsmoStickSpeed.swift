import Foundation

/// Osmo(TCP·BLE) 패드 속도 3단. OM4·BASE는 공통, OM6/7은 iPhone 표.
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

    /// **OM4** v28: v27(g32/56/168) 유지 · OM4↑ 기준표.
    static let om4Tiers: [Tier] = [
        Tier(ceiling: 1.0, gain: 32.0, expo: 1.0),
        Tier(ceiling: 1.0, gain: 56.0, expo: 1.0),
        Tier(ceiling: 1.0, gain: 168.0, expo: 1.0),
    ]

    /// **OM6=OM7 iPhone** v29.
    /// v28 표가 체감에 안 먹힌 이유: iPhone Camera가 연결 뒤 이름을 다시 안 읽어
    /// 기종이 Osmo(미확인)로 남고, Control은 BASE(느림 0.60·보통 0.72·빠름 1.0)를 씀.
    /// 기종을 OM7로 맞춘 뒤에도 3단이 전부 느리게: 풀스틱 0.04 / 0.10 / 0.25.
    static let wideTiers: [Tier] = [
        Tier(ceiling: 0.04, gain: 1.0, expo: 1.0),
        Tier(ceiling: 0.10, gain: 1.0, expo: 1.0),
        Tier(ceiling: 0.25, gain: 1.2, expo: 1.0),
    ]

    /// OM7 = OM6와 동일 표.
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
    /// v29: OM6/7 3단 재조정(패킷이 eps에 안 잘리게) prefs 리셋.
    static let scaleVersion = 29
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
