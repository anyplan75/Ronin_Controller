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

    /// OM4·OM5·미확인 Control 패드 3단. BLE 바이트(OM4 golden)와 별개 — 여기만 바꿈.
    /// 느림 Δ396: TF36 풀스틱 Δ400으로 OM4가 움직인 실기 기준(그 아래는 실기 근거 없음).
    /// 빠름은 Δ660(04/01 축값 상한)이 끝 — 앱으로 더 못 올림(gain 4로 ¼ 스틱부터 천장).
    /// 보통만 살짝 낮춰(0.80→0.72) 빠름과 차이를 키움. 그 이상은 Mimo 짐벌 조이스틱 속도 설정. 준 2026-12-13.
    static let baseTiers: [Tier] = [
        Tier(ceiling: 0.60, gain: 1.3, expo: 1.0),
        Tier(ceiling: 0.72, gain: 1.6, expo: 1.0),
        Tier(ceiling: 1.0, gain: 4.0, expo: 1.0),
    ]

    /// **OM6**(04/0C 속도, 1.0 = 120°/s). OM7과 같은 벌림: 0.035 · 0.25 · 1.0(빠름 gain 2), 셋 다 직선.
    /// 느림은 Camera OM6 2% 데드존(0.02 미만 = 0) 위로 — 풀스틱 4.2°/s · 보통 30°/s · 빠름 반 스틱부터 120°/s.
    /// v16(0.03 expo1.5 · 0.15 · gain1.5)은 단 차이가 작다는 실기(준 2026-12-13 TF78).
    static let wideTiers: [Tier] = [
        Tier(ceiling: 0.035, gain: 1.0, expo: 1.0),
        Tier(ceiling: 0.25, gain: 1.0, expo: 1.0),
        Tier(ceiling: 1.0, gain: 2.0, expo: 1.0),
    ]

    /// OM7(04/01 축값): 느림 0.06(TF78 체감의 ⅓) · 보통 0.45(정상, 유지) · 빠름 gain 2(반 스틱 이하 2배).
    /// 빠름 풀스틱은 Δ660 = 04/01 상한이라 그 이상은 Mimo 짐벌 조이스틱 속도. 준 2026-12-13 TF78.
    static let om7Tiers: [Tier] = [
        Tier(ceiling: 0.06, gain: 1.0, expo: 1.0),
        Tier(ceiling: 0.45, gain: 1.0, expo: 1.0),
        Tier(ceiling: 1.0, gain: 2.0, expo: 1.0),
    ]

    static func tiers(for kind: OsmoMobileKind) -> [Tier] {
        switch kind {
        case .om7: return om7Tiers
        case .om6: return wideTiers
        case .om4, .om5, .osmoOther, .unknown: return baseTiers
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
    static let scaleVersion = 17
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
