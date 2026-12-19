import Foundation

/// Osmo(TCP·BLE) 패드 속도 3단. OM4·BASE는 공통, OM6/7은 iPhone 표.
///
/// 준 2026-12-17: 패드를 조금만 밀면 느린 것은 정상. 3단은 그 아날로그의 **기준 배율**이다.
/// 느림이면 같은 패드 위치의 기준이 느려지고, 빠름이면 빨라져야 한다.
/// gain·expo는 1 — 일찍 천장에 붙거나 곡선을 접지 않음. 출력 = raw × 단 천장.
enum OsmoStickSpeed {
    struct Tier: Equatable {
        let ceiling: Float
        let gain: Float
        let expo: Float
    }

    static let peakDelta: Float = 660

    /// 미확인. 아날로그 유지, 단은 기준 배율만.
    static let baseTiers: [Tier] = [
        Tier(ceiling: 0.60, gain: 1.0, expo: 1.0),
        Tier(ceiling: 0.80, gain: 1.0, expo: 1.0),
        Tier(ceiling: 1.0, gain: 1.0, expo: 1.0),
    ]

    /// **OM5 iPhone** v33. 준 2026-12-19: 전체 단이 너무 빠름 → BASE의 **약 70%(−30%)**.
    /// 0.60/0.80/1.0 → 0.42/0.56/0.70. Android Control 표는 별도·미변경.
    static let om5Tiers: [Tier] = [
        Tier(ceiling: 0.42, gain: 1.0, expo: 1.0),
        Tier(ceiling: 0.56, gain: 1.0, expo: 1.0),
        Tier(ceiling: 0.70, gain: 1.0, expo: 1.0),
    ]

    /// **OM4** v32. 느림·보통은 0.60/0.80·gain 1 그대로.
    /// 빠름만 gain 7.5 — 직전 gain 3의 2.5배. raw 0.14부터 천장 1.0.
    /// 천장 1.0은 04/01 최대(축 1684)라 그 이상은 패킷이 커지지 않음.
    static let om4Tiers: [Tier] = [
        Tier(ceiling: 0.60, gain: 1.0, expo: 1.0),
        Tier(ceiling: 0.80, gain: 1.0, expo: 1.0),
        Tier(ceiling: 1.0, gain: 7.5, expo: 1.0),
    ]

    /// **OM6=OM7 iPhone** v30.
    /// v29 느림 0.04·보통 0.10은 Camera SPEED_EPS 0.02에 잘려
    /// 느림은 반 스틱 전, 보통은 1/5 스틱 전이 패킷 0. 아날로그 기준이 단마다 안 남음.
    /// 풀스틱 0.25/0.50/1.0 → 04/0C 30/60/120°/s. raw 0.20에서도 느림 0.05가 eps를 넘음.
    static let wideTiers: [Tier] = [
        Tier(ceiling: 0.25, gain: 1.0, expo: 1.0),
        Tier(ceiling: 0.50, gain: 1.0, expo: 1.0),
        Tier(ceiling: 1.0, gain: 1.0, expo: 1.0),
    ]

    /// OM7 = OM6와 동일 표.
    static let om7Tiers: [Tier] = wideTiers

    static func tiers(for kind: OsmoMobileKind) -> [Tier] {
        switch kind {
        case .om7: return om7Tiers
        case .om6: return wideTiers
        case .om4: return om4Tiers
        case .om5: return om5Tiers
        case .osmoOther, .unknown: return baseTiers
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
    /// v33: 아이폰 OM5 패드 천장 ×0.7(−30%). OM4/6/7·BASE 그대로.
    static let scaleVersion = 33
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
