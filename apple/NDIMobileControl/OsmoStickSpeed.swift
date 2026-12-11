import Foundation

/// Osmo(TCP·BLE) 패드 절대 속도단. iOS·Android 동일 수치.
/// peakΔ≤660 · 축 364…1684 고정 — 단은 Assist 편차(Δ) 절대값으로만 정함.
enum OsmoStickSpeed {
    /// Assist 풀편차(센터±). 축 상한과 동일 — 회귀 금지.
    static let peakDelta: Float = 660
    /// 느림 Δ480 · 보통 Δ600 · 빠름 Δ660 (0.25/0.55는 무반응·과소).
    static let slowDelta: Float = 480
    static let normalDelta: Float = 600
    static let fastDelta: Float = 660
    static var slow: Float { slowDelta / peakDelta }
    static var normal: Float { normalDelta / peakDelta }
    static var fast: Float { fastDelta / peakDelta }
    /// 시작단=보통. 기기별 저장 잔여로 iPhone≠Wide 나던 차이 제거용.
    static let startTier: Int = 1
    /// 배율 스케일 판. 바뀌면 저장 속도를 보통으로 리셋.
    static let scaleVersion = 5
    static let scaleVersionKey = "[로닌컨트롤]_osmo_stick_speed_v"

    static func amount(tier: Int) -> Float {
        switch tier {
        case 0: return slow
        case 2: return fast
        default: return normal
        }
    }
}
