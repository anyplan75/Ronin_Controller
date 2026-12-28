import SwiftUI

/// Smart Control - RONIN, GOPRO 와 같은 색입니다. 빨강은 녹화의 색이라 여기서는 쓰지 않습니다.
enum LightTheme {
    static let ink = Color(red: 0.93, green: 0.94, blue: 0.95)
    static let panel = Color(red: 0.06, green: 0.07, blue: 0.08)
    static let card = Color(red: 0.12, green: 0.13, blue: 0.15)
    static let accent = Color(red: 0.22, green: 0.48, blue: 0.95)
    static let online = Color(red: 0.35, green: 0.82, blue: 0.45)
    static let waiting = Color(red: 0.95, green: 0.78, blue: 0.28)
    static let idle = Color.white.opacity(0.35)
}

/// 네모 버튼 모양(여백·테두리)입니다.
struct LightBox: ViewModifier {
    var selected = false

    func body(content: Content) -> some View {
        content
            .background(selected ? LightTheme.accent : Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.12), lineWidth: 1))
            .contentShape(Rectangle())
    }
}

/// 켜기·끄기. 파란 칸은 보드가 받았다고 답한 상태입니다.
struct LightSwitch: View {
    let on: Bool?
    let waiting: Bool?
    let height: CGFloat
    let label: String
    let action: (Bool) -> Void

    var body: some View {
        HStack(spacing: 6) {
            part(true)
            part(false)
        }
    }

    private func part(_ value: Bool) -> some View {
        Button { action(value) } label: {
            HStack(spacing: 6) {
                if waiting == value { ProgressView().controlSize(.small).tint(.white) }
                Text(value ? "켜기" : "끄기").font(.subheadline.weight(.bold)).lineLimit(1).fixedSize()
            }
            .foregroundStyle(on == value ? Color.white : LightTheme.ink.opacity(0.85))
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .modifier(LightBox(selected: on == value))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(label) \(value ? "켜기" : "끄기")")
        .accessibilityAddTraits(on == value ? .isSelected : [])
    }
}

/// 손을 따라 끊김 없이 움직이는 막대입니다. 밖으로는 `step` 단위로 맞춘 값만 알립니다.
struct LightSlider: View {
    let title: String
    let unit: String
    let range: ClosedRange<Int>
    let step: Int
    /// 비어 있으면 두 조명의 값이 서로 다릅니다.
    let value: Int?
    let rest: Int
    let label: String
    let action: (Int) -> Void
    @State private var finger: Double?

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.footnote).foregroundStyle(.secondary)
                .lineLimit(1).minimumScaleFactor(0.6).frame(width: 44, alignment: .leading)
            Slider(
                value: Binding(
                    get: { finger ?? Double(value ?? rest) },
                    set: { finger = $0; action(rounded($0)) }
                ),
                in: Double(range.lowerBound)...Double(range.upperBound)
            ) { editing in
                if !editing { finger = nil }
            }
            .accessibilityLabel(label)
            .accessibilityValue(shown)
            Text(shown).font(.subheadline.monospacedDigit().weight(.bold)).foregroundStyle(LightTheme.ink)
                .lineLimit(1).minimumScaleFactor(0.8).frame(width: 58, alignment: .trailing)
        }
        .frame(height: 40)
    }

    private var shown: String {
        guard let now = finger.map(rounded) ?? value else { return "다름" }
        return "\(now)\(unit)"
    }

    private func rounded(_ value: Double) -> Int { Int((value / Double(step)).rounded()) * step }
}

/// 화면에 쓰는 글과 색입니다. 안드로이드의 `Labels.kt` 와 같은 글을 씁니다.
enum LightLabel {
    static func board(_ board: LightState.Board) -> (text: String, color: Color) {
        switch board {
        case .offline: return ("보드 연결 안 됨", LightTheme.idle)
        case .connecting: return ("보드에 붙는 중", LightTheme.waiting)
        case .checking: return ("보드 확인 중", LightTheme.waiting)
        case .online: return ("보드 연결됨", LightTheme.online)
        case .busy: return ("조명 찾는 중", LightTheme.waiting)
        case .silent: return ("보드 응답 대기", LightTheme.waiting)
        case .wrong: return ("조명 보드가 아님", LightTheme.waiting)
        }
    }

    static func link(_ link: LightState.Link) -> (text: String, color: Color) {
        switch link {
        case .unknown: return ("조명 확인 안 됨", LightTheme.idle)
        case .linked: return ("조명 연결됨", LightTheme.online)
        case .lost: return ("조명 끊김", LightTheme.waiting)
        }
    }

    /// 고른 값이 어디까지 갔는지입니다. 조명이 답한 것이 아니므로 「켜짐」이라고 쓰지 않습니다.
    static func sent(_ light: LightState.Light, _ phase: LightState.Phase) -> (text: String, color: Color) {
        let told = light.told?.text ?? ""
        switch phase {
        case .none: return ("아직 보낸 값 없음", LightTheme.idle)
        case .sending: return ("보내는 중", LightTheme.waiting)
        case .held: return ("아직 못 보냄 · 다시 붙으면 보냅니다", LightTheme.waiting)
        case .failed: return ("보내지 못함", LightTheme.waiting)
        case .taken: return ("보드가 받음 · \(told)", LightTheme.accent)
        case .passed: return ("보드가 조명에 보냄 · \(told)", LightTheme.online)
        case .stale: return ("끊기기 전 보낸 값 · \(told)", LightTheme.idle)
        }
    }
}
