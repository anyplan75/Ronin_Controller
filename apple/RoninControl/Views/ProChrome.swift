import SwiftUI

/// 로닌 컨트롤 프로 UI 색·치수. 통신·프로토콜과 무관 — 레이아웃·톤만.
enum ProChrome {
    /// 맨 뒤 바탕
    static let canvas = Color(red: 0x0E / 255, green: 0x11 / 255, blue: 0x17 / 255)
    /// 패널·카드·사이드바
    static let panel = Color(red: 0x15 / 255, green: 0x19 / 255, blue: 0x22 / 255)
    /// 카드보다 한 단계 밝은 면
    static let raised = Color(red: 0x1A / 255, green: 0x1F / 255, blue: 0x2A / 255)
    /// 1px 구분선
    static let hairline = Color(red: 0x23 / 255, green: 0x29 / 255, blue: 0x36 / 255)
    /// 본문 글자
    static let ink = Color(red: 0xE8 / 255, green: 0xEA / 255, blue: 0xEF / 255)
    /// 약한 글자
    static let muted = Color(red: 0x6B / 255, green: 0x72 / 255, blue: 0x80 / 255)

    /// 선택·포커스
    static let select = Color(red: 0x3B / 255, green: 0x82 / 255, blue: 0xF6 / 255)
    /// 녹화
    static let rec = Color(red: 0xEF / 255, green: 0x44 / 255, blue: 0x44 / 255)
    /// 온라인
    static let online = Color(red: 0x10 / 255, green: 0xB9 / 255, blue: 0x81 / 255)
    /// 오프라인
    static let offline = Color(red: 0x6B / 255, green: 0x72 / 255, blue: 0x80 / 255)
    /// 이동·경고
    static let warn = Color(red: 0xF5 / 255, green: 0x9E / 255, blue: 0x0B / 255)

    static let sidebarWidth: CGFloat = 240
    static let inspectorWidth: CGFloat = 250
    static let phoneBarHeight: CGFloat = 44
    static let macBarHeight: CGFloat = 44

    /// 수치·각도 표시용(tabular-nums).
    static func mono(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

/// 짧은 상태 배지(개발자용 장문 설명 대신).
struct ProStatusBadge: View {
    var text: String
    var tone: Tone

    enum Tone {
        case select, rec, online, offline, warn, neutral
        var color: Color {
            switch self {
            case .select: return ProChrome.select
            case .rec: return ProChrome.rec
            case .online: return ProChrome.online
            case .offline: return ProChrome.offline
            case .warn: return ProChrome.warn
            case .neutral: return ProChrome.muted
            }
        }
    }

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(tone.color)
                .frame(width: 6, height: 6)
            Text(text)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(tone.color)
                .lineLimit(1)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(tone.color.opacity(0.14), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .stroke(ProChrome.hairline, lineWidth: 1)
        )
    }
}

/// 프로 카드(사이드바 기기 줄).
struct ProCardBackground: ViewModifier {
    var selected: Bool
    var recording: Bool = false

    func body(content: Content) -> some View {
        content
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected ? ProChrome.select.opacity(0.12) : ProChrome.raised)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(
                        recording ? ProChrome.rec : (selected ? ProChrome.select : ProChrome.hairline),
                        lineWidth: recording || selected ? 1.5 : 1
                    )
            )
    }
}

extension View {
    func proCard(selected: Bool, recording: Bool = false) -> some View {
        modifier(ProCardBackground(selected: selected, recording: recording))
    }
}
