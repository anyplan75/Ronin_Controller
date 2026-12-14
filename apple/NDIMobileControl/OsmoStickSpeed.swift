import Foundation

/// Osmo(TCP·BLE) 패드 속도 3단. iOS·Android 동일 수치.
///
/// 곡선: raw(-1…1) → gain으로 진입 가속 → expo(중앙 미세) → 단 천장. 축 부호 유지.
/// 기종별 표:
/// - 기본 = **OM4 기준(golden)** · OM5 · 이름 미확인(Osmo·DJI-xxxx). Camera도 미확인을 OM4와 같은 04/01 어댑터로 보냄.
/// - 넓힘 = OM6(04/0C 속도). OM7은 느림만 별도 상향.
///   v12~14는 미확인을 넓힘(느림 0.03·보통 0.15)으로 보내 Camera가 「Osmo」로 알린 OM4가 빠름에서만 움직였음(준 2026-12-13).
enum OsmoStickSpeed {
    struct Tier: Equatable {
        /// 풀스틱일 때 보낼 값(1 = 기종 최대).
        let ceiling: Float
        let gain: Float
        let expo: Float
    }

    static let peakDelta: Float = 660

    /// OM5·미확인 Control 패드 3단(구 OM4 golden 유지).
    static let baseTiers: [Tier] = [
        Tier(ceiling: 0.60, gain: 1.3, expo: 1.0),
        Tier(ceiling: 0.72, gain: 1.6, expo: 1.0),
        Tier(ceiling: 1.0, gain: 4.0, expo: 1.0),
    ]

    /// **OM4만** v20: 전 단 한 단계↑(준: 보통=느림·빠름=보통 체감).
    static let om4Tiers: [Tier] = [
        Tier(ceiling: 0.72, gain: 1.6, expo: 1.0),
        Tier(ceiling: 1.0, gain: 4.0, expo: 1.0),
        Tier(ceiling: 1.0, gain: 6.0, expo: 1.0),
    ]

    /// **OM6** v20: OM7과 같게 느림=구 보통(0.25) · 보통 0.50 · 빠름 gain 5.
    static let wideTiers: [Tier] = [
        Tier(ceiling: 0.25, gain: 1.0, expo: 1.0),
        Tier(ceiling: 0.50, gain: 1.0, expo: 1.0),
        Tier(ceiling: 1.0, gain: 5.0, expo: 1.0),
    ]

    /// OM7 v20: 느림=구 보통(0.15) · 보통 0.40 · 빠름 gain 5. 준: OM6·OM7 같이.
    static let om7Tiers: [Tier] = [
        Tier(ceiling: 0.15, gain: 1.0, expo: 1.0),
        Tier(ceiling: 0.40, gain: 1.0, expo: 1.0),
        Tier(ceiling: 1.0, gain: 5.0, expo: 1.0),
    ]

    static func tiers(for kind: OsmoMobileKind) -> [Tier] {
        switch kind {
        case .om7: return om7Tiers
        case .om6: return wideTiers
        case .om4: return om4Tiers
        case .om5, .osmoOther, .unknown: return baseTiers
        }
    }

    /// Camera 디지털 줌 표. v12부터 실기에서 쓰던 값 그대로 — 기종 표 바꿔도 줌 속도는 안 바뀜.
    static let zoomTiers: [Tier] = [
        Tier(ceiling: 0.03, gain: 1.0, expo: 1.5),
        Tier(ceiling: 0.15, gain: 1.0, expo: 1.2),
        Tier(ceiling: 1.0, gain: 1.5, expo: 1.0),
    ]

    static func scaleZoom(tier: Int, raw: Float) -> Float {
        apply(zoomTiers[max(0, min(2, tier))], raw)
    }

    static let startTier: Int = 1
    static let scaleVersion = 20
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
