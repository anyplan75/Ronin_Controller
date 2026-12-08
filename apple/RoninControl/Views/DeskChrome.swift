import SwiftUI

/// 플랫 다크 버튼. 높이 ≥44 · 모서리 r6 · 그림자/그라데이션 없음.
/// slim=true 이면 H12/V8 칩(무대 배치설정 등). 기본은 높이 ≥44.
struct DeskButtonStyle: ButtonStyle {
    var selected = false
    var tone: DeskTone = .normal
    var expand = false
    var fillHeader = false
    var slim = false
    @Environment(\.isEnabled) private var enabled

    enum DeskTone { case normal, record, stop }

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        let r = StudioPalette.buttonRadius
        configuration.label
            .font((slim ? Font.caption2 : Font.caption).weight(selected || pressed ? .bold : .semibold))
            .multilineTextAlignment(.center)
            .foregroundStyle(ink(pressed))
            .padding(.horizontal, slim || !fillHeader ? 12 : 10)
            .padding(.vertical, slim ? 8 : (fillHeader ? 0 : 10))
            .frame(
                maxWidth: expand ? .infinity : nil,
                minHeight: (slim || fillHeader) ? nil : StudioPalette.buttonMinHeight,
                maxHeight: fillHeader ? .infinity : nil,
                alignment: .center
            )
            .fixedSize(horizontal: slim, vertical: slim)
            .background(fill(pressed), in: RoundedRectangle(cornerRadius: r))
            .overlay(RoundedRectangle(cornerRadius: r).stroke(line(pressed), lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: r))
            .opacity(enabled ? (pressed ? 0.92 : 1) : 0.35)
            .animation(.easeOut(duration: 0.06), value: pressed)
    }

    private func fill(_ pressed: Bool) -> Color {
        if pressed {
            switch tone {
            case .record: return StudioPalette.record
            case .stop: return Color.white.opacity(0.12)
            case .normal: return StudioPalette.accentPressed
            }
        }
        if selected { return StudioPalette.accent }
        return StudioPalette.panel
    }

    private func line(_ pressed: Bool) -> Color {
        if selected || (pressed && tone == .normal) { return StudioPalette.accent }
        switch tone {
        case .record: return StudioPalette.record
        case .stop, .normal: return StudioPalette.slate
        }
    }

    private func ink(_ pressed: Bool) -> Color {
        if selected || pressed { return .white }
        return StudioPalette.ink
    }
}

