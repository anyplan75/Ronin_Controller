import Foundation

/// Osmo(TCP·BLE) 패드 절대 속도단. iOS·Android 동일 수치.
///
/// 곡선: 패드 **중앙에 가까울수록 느림, 멀어질수록 빠름**(스틱 편향량).
/// 3단(느림/보통/빠름)=그 곡선의 **배율·천장**. peakΔ≤660(Assist) 유지.
/// 느림 단 Δ는 기존 값 유지. 보통·빠름 체감은 천장·전송주기로 키움.
enum OsmoStickSpeed {
    /// Assist 풀편차(센터±). 넘기면 무시·무반응 — 회귀 금지.
    static let peakDelta: Float = 660
    /// 느림: 지금 값 그대로(미세조종).
    static let slowDelta: Float = 480
    /// 보통: 느림과 간격 유지 · 풀스틱 천장.
    static let normalDelta: Float = 600
    /// 빠름: Assist 풀 Δ660.
    static let fastDelta: Float = 660

    static var slow: Float { slowDelta / peakDelta }
    static var normal: Float { normalDelta / peakDelta }
    static var fast: Float { fastDelta / peakDelta }

    /// 편향 곡선 지수. 항상 중앙≈0·가장자리≈1(단조성 유지).
    /// >1=중앙 더 미세 · <1=중간 구간 체감↑(가장자리 천장은 amount).
    static let slowExpo: Float = 1.2
    static let normalExpo: Float = 0.85
    static let fastExpo: Float = 0.7

    /// Control→Camera stick 플러시(ms). 빠름만 더 촘촘(체감 반응).
    static let slowFlushMs: Int = 16
    static let normalFlushMs: Int = 12
    static let fastFlushMs: Int = 8

    static let startTier: Int = 1
    static let scaleVersion = 6
    static let scaleVersionKey = "[로닌컨트롤]_osmo_stick_speed_v"

    static func amount(tier: Int) -> Float {
        switch tier {
        case 0: return slow
        case 2: return fast
        default: return normal
        }
    }

    static func expo(tier: Int) -> Float {
        switch tier {
        case 0: return slowExpo
        case 2: return fastExpo
        default: return normalExpo
        }
    }

    static func flushMs(tier: Int) -> Int {
        switch tier {
        case 0: return slowFlushMs
        case 2: return fastFlushMs
        default: return normalFlushMs
        }
    }

    /// raw(-1…1) → 편향 곡선 × 단 천장. 축 부호는 호출 쪽 매핑 유지.
    static func scale(tier: Int, raw: Float) -> Float {
        let a = abs(raw)
        if a < 0.0001 { return 0 }
        let e = expo(tier: tier)
        let curved = Foundation.pow(a, e)
        let signed = raw < 0 ? -curved : curved
        return signed * amount(tier: tier)
    }
}
