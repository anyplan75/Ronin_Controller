import Foundation

/// Osmo(TCP·BLE) 패드 절대 속도단. iOS·Android 동일 수치.
/// peakΔ·축·364…1684와 무관 — 정규화 stick에만 곱함.
enum OsmoStickSpeed {
    /// 느림 · 보통 · 빠름. 간격 크게(0.25→0.55→1.0).
    static let slow: Float = 0.25
    static let normal: Float = 0.55
    static let fast: Float = 1.0
    /// 시작단=보통. 기기별 저장 잔여로 iPhone≠Wide 나던 차이 제거용.
    static let startTier: Int = 1
    /// 배율 스케일 판. 바뀌면 저장 속도를 보통으로 리셋.
    static let scaleVersion = 4
    static let scaleVersionKey = "[로닌컨트롤]_osmo_stick_speed_v"

    static func amount(tier: Int) -> Float {
        switch tier {
        case 0: return slow
        case 2: return fast
        default: return normal
        }
    }
}
