import SwiftUI

/// 로닌과 동일 플랫 다크 팔레트. 그라데이션·섀도우 금지.
enum NdiControlTheme {
    /// 페이지 배경 #0D0F12
    static let canvas = Color(red: 13 / 255, green: 15 / 255, blue: 18 / 255)
    /// 카드·헤더 #15181E
    static let panel = Color(red: 21 / 255, green: 24 / 255, blue: 30 / 255)
    /// 비활성 면 #262B35
    static let chip = Color(red: 38 / 255, green: 43 / 255, blue: 53 / 255)
    /// 선택 파랑 #2F80ED
    static let accent = Color(red: 47 / 255, green: 128 / 255, blue: 237 / 255)
    /// LIVE·추적 초록 #22C55E
    static let live = Color(red: 34 / 255, green: 197 / 255, blue: 94 / 255)
    /// 정지 빨강 #E5484D
    static let stop = Color(red: 229 / 255, green: 72 / 255, blue: 77 / 255)
    /// 본문 잉크
    static let ink = Color(red: 0.93, green: 0.94, blue: 0.95)
    static let inkDim = Color.white.opacity(0.55)

    static let radiusCard: CGFloat = 8
    static let radiusControl: CGFloat = 6
    /// 터치 버튼 높이 40–44pt
    static let buttonH: CGFloat = 42
    static let chipH: CGFloat = 40

    static func flatButton(
        title: String,
        system: String? = nil,
        fill: Color,
        ink: Color = ink,
        height: CGFloat = buttonH,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let system {
                    Image(systemName: system)
                        .font(.system(size: 13, weight: .bold))
                }
                Text(title)
                    .font(.system(size: 13, weight: .bold))
            }
            .foregroundStyle(ink)
            .frame(height: height)
            .padding(.horizontal, 12)
            .background(RoundedRectangle(cornerRadius: radiusControl).fill(fill))
        }
        .buttonStyle(.plain)
    }

    static func segmentFill(on: Bool) -> Color {
        on ? accent : chip
    }
}
