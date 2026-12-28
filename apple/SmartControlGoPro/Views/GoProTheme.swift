import SwiftUI

/// Smart Control - RONIN 과 같은 색입니다. 빨강은 녹화에만 씁니다.
enum GoProTheme {
    static let ink = Color(red: 0.93, green: 0.94, blue: 0.95)
    static let panel = Color(red: 0.06, green: 0.07, blue: 0.08)
    static let card = Color(red: 0.12, green: 0.13, blue: 0.15)
    static let accent = Color(red: 0.22, green: 0.48, blue: 0.95)
    static let online = Color(red: 0.35, green: 0.82, blue: 0.45)
    static let waiting = Color(red: 0.95, green: 0.78, blue: 0.28)
    static let record = Color(red: 0.94, green: 0.27, blue: 0.27)
    static let idle = Color.white.opacity(0.35)
}

/// 헤더의 네모 버튼 모양(글자·여백·테두리)입니다.
struct GoProBox: ViewModifier {
    var selected = false

    func body(content: Content) -> some View {
        content
            .background(selected ? GoProTheme.accent : Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.12), lineWidth: 1))
            .contentShape(Rectangle())
    }
}

/// 녹화·정지 큰 버튼입니다. 보내고 답을 기다리는 동안에는 돌아가는 표시를 보여 줍니다.
struct GoProShutter: View {
    let start: Bool
    let height: CGFloat
    let waiting: Bool
    let enabled: Bool
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if waiting {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: start ? "circle.fill" : "stop.fill").font(.footnote.weight(.bold))
                }
                Text(start ? "녹화" : "정지").font(.title3.weight(.bold)).lineLimit(1)
            }
            .foregroundStyle(Color.white)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(start ? GoProTheme.record : Color.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
            .opacity(enabled || waiting ? 1 : 0.35)
        }
        .buttonStyle(GoProPress())
        .disabled(!enabled)
        .accessibilityLabel(label)
        .accessibilityValue(waiting ? "보내는 중" : "")
    }
}

/// 기본 모양(`.plain`)은 못 누를 때 한 번 더 흐려져 안드로이드와 달라 보입니다. 누를 때만 흐리게 합니다.
private struct GoProPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// 화면에 쓰는 글과 색입니다. 안드로이드의 `Labels.kt` 와 같은 글을 씁니다.
enum GoProLabel {
    static func board(_ board: HubState.Board) -> (text: String, color: Color) {
        switch board {
        case .offline: return ("보드 연결 안 됨", GoProTheme.idle)
        case .connecting: return ("보드에 붙는 중", GoProTheme.waiting)
        case .checking: return ("보드 확인 중", GoProTheme.waiting)
        case .online: return ("보드 연결됨", GoProTheme.online)
        }
    }

    static func link(_ link: HubState.Link) -> (text: String, color: Color) {
        switch link {
        case .unknown: return ("카메라 확인 안 됨", GoProTheme.idle)
        case .found: return ("보드가 찾음", GoProTheme.accent)
        case .answered: return ("카메라 응답 확인", GoProTheme.online)
        case .missing: return ("보드에 안 보임", GoProTheme.waiting)
        }
    }

    static func record(_ record: HubState.Record) -> String {
        switch record {
        case .recording: return "녹화 중"
        case .stopped: return "정지"
        case .unknown: return "녹화 모름"
        }
    }

    static func kind(_ camera: HubState.Camera) -> String {
        if camera.isAction { return "액션" }
        return camera.controllable ? "고프로" : "인스타360"
    }

    static func target(_ target: String) -> String { target == "all" ? "모두" : target }

    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    /// 지금은 모르지만 마지막으로 확인한 녹화 상태가 있으면 시각과 함께 보여 줍니다.
    static func last(_ camera: HubState.Camera) -> String? {
        guard camera.record == .unknown, let start = camera.lastStart, let at = camera.lastAt else { return nil }
        return "\(clock.string(from: Date(timeIntervalSince1970: at)))에는 \(start ? "녹화 중" : "정지")이었습니다."
    }
}
