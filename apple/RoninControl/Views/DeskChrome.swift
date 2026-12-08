import SwiftUI

/// 눌림과 선택이 바로 보이게 하는 버튼입니다. 목업 파란 액센트(#2C7FE9) 기준.
struct DeskButtonStyle: ButtonStyle {
    var selected = false
    var tone: DeskTone = .normal
    var expand = false
    /// 낮은 헤더 안에서만 조금 더 키운 모두·그룹 녹화/정지용(헤더 자체는 높이지 않음).
    var fillHeader = false
    @Environment(\.isEnabled) private var enabled

    enum DeskTone {
        case normal
        case record
        case stop
    }

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        configuration.label
            .font(.caption.weight(selected || pressed ? .bold : .semibold))
            .multilineTextAlignment(.center)
            .foregroundStyle(ink(pressed))
            .padding(.horizontal, fillHeader ? 12 : 10)
            .padding(.vertical, fillHeader ? 0 : 8)
            .frame(
                maxWidth: expand ? .infinity : nil,
                maxHeight: fillHeader ? .infinity : nil,
                alignment: .center
            )
            .background(fill(pressed), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(line(pressed), lineWidth: pressed || selected ? 2 : 1))
            .contentShape(RoundedRectangle(cornerRadius: 8))
            .scaleEffect(pressed ? 0.96 : 1)
            .opacity(enabled ? 1 : 0.35)
            .animation(.easeOut(duration: 0.08), value: pressed)
    }

    private func fill(_ pressed: Bool) -> Color {
        if pressed {
            switch tone {
            case .record: return StudioPalette.record
            case .stop: return Color.white.opacity(0.22)
            case .normal: return StudioPalette.accentPressed
            }
        }
        if selected { return StudioPalette.accent.opacity(0.55) }
        return Color.white.opacity(0.06)
    }

    private func line(_ pressed: Bool) -> Color {
        if pressed || selected { return StudioPalette.accent }
        switch tone {
        case .record: return StudioPalette.record
        case .stop, .normal: return StudioPalette.slate
        }
    }

    private func ink(_ pressed: Bool) -> Color {
        pressed ? .white : StudioPalette.ink
    }
}
