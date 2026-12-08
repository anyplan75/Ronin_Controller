import SwiftUI

/// 목표 이미지·로닌 동일 플랫 다크. 그라데이션·섀도우 금지.
enum NdiControlTheme {
    /// #0D0F12
    static let canvas = Color(red: 13 / 255, green: 15 / 255, blue: 18 / 255)
    /// #15181E
    static let panel = Color(red: 21 / 255, green: 24 / 255, blue: 30 / 255)
    /// #262B35
    static let chip = Color(red: 38 / 255, green: 43 / 255, blue: 53 / 255)
    /// #2F80ED
    static let accent = Color(red: 47 / 255, green: 128 / 255, blue: 237 / 255)
    /// #22C55E
    static let live = Color(red: 34 / 255, green: 197 / 255, blue: 94 / 255)
    /// #E5484D
    static let stop = Color(red: 229 / 255, green: 72 / 255, blue: 77 / 255)
    static let ink = Color(red: 237 / 255, green: 239 / 255, blue: 242 / 255)
    static let inkDim = Color(red: 138 / 255, green: 144 / 255, blue: 153 / 255)

    static let radiusCard: CGFloat = 8
    static let radiusControl: CGFloat = 6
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

/// 목업형 플랫 토글(시스템 Switch 대신).
struct NdiFlatToggle: View {
    @Binding var isOn: Bool
    var onColor: Color = NdiControlTheme.accent

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(isOn ? onColor : NdiControlTheme.chip)
                    .frame(width: 46, height: 28)
                Circle()
                    .fill(NdiControlTheme.ink)
                    .frame(width: 22, height: 22)
                    .padding(3)
            }
        }
        .buttonStyle(.plain)
    }
}
