import SwiftUI

/// 왼쪽 큰 탭. 순서: PTZ · 로닌 · 고정 · 조명. Osmo/폰캠은 NDI Mobile Control 앱으로 분리.
enum StudioSideTab: String, CaseIterable, Identifiable {
    case ptz
    case ronin
    case fixedCam
    case light

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ptz: return "PTZ"
        case .ronin: return "로닌"
        case .fixedCam: return "고정"
        case .light: return "조명"
        }
    }
}

/// 보드·장치 역할 배지(액션캠 / RS2 / SC / 울란지 / PTZ).
struct RoleBadge: View {
    var text: String
    var tone: RoleBadgeTone = .neutral

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(tone.fg)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tone.bg, in: Capsule())
    }
}

enum RoleBadgeTone {
    case ptz, actionCam, rs2, sc, osmo, light, neutral
    var fg: Color {
        switch self {
        case .ptz: return Color(red: 0.55, green: 0.78, blue: 1.0)
        case .actionCam: return Color(red: 0.95, green: 0.75, blue: 0.45)
        case .rs2: return Color(red: 0.55, green: 0.90, blue: 0.70)
        case .sc: return Color(red: 0.70, green: 0.85, blue: 0.55)
        case .osmo: return Color(red: 0.55, green: 0.82, blue: 0.95)
        case .light: return Color(red: 1.0, green: 0.88, blue: 0.45)
        case .neutral: return Color.white.opacity(0.85)
        }
    }
    var bg: Color { fg.opacity(0.18) }
}

/// 기기 줄: 썸네일 + 역할 배지 + 이름 + 상태 점·라벨. 녹화 중이면 빨간 테두리.
struct DeviceThumbCard: View {
    var title: String
    var subtitle: String
    var detail: String
    var symbol: String
    /// nil 이면 온라인 줄을 숨깁니다(등록 전 안내 등).
    var online: Bool?
    var selected: Bool
    var recording: Bool = false
    var moving: Bool = false
    var failed: Bool = false
    var role: String? = nil
    var roleTone: RoleBadgeTone = .neutral
    var action: () -> Void

    private let recordRed = StudioPalette.record
    private let moveAmber = StudioPalette.warn
    private let okGreen = StudioPalette.ok
    private let failOrange = StudioPalette.fail

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color.black.opacity(0.5))
                        .frame(width: 58, height: 58)
                    Image(systemName: symbol)
                        .font(.title2)
                        .foregroundStyle(Color.white.opacity(0.92))
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(
                            recording || failed ? borderColor : Color.clear,
                            lineWidth: recording || failed ? 2.5 : 0
                        )
                )
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(StudioPalette.ink)
                            .lineLimit(1)
                        if let role {
                            RoleBadge(text: role, tone: roleTone)
                        }
                    }
                    Text(detail)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    HStack(spacing: 6) {
                        if let online {
                            statusDot(online ? okGreen : Color.white.opacity(0.45))
                            Text(online ? "연결됨" : (subtitle.isEmpty ? "대기 중" : subtitle))
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(online ? okGreen : Color.white.opacity(0.55))
                        } else if !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Color.white.opacity(0.7))
                        }
                        if moving {
                            statusDot(moveAmber)
                            Text("이동 중")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(moveAmber)
                        }
                        if recording {
                            statusDot(recordRed)
                            Text("녹화 중")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(recordRed)
                        }
                        if failed {
                            statusDot(failOrange)
                            Text("실패")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(failOrange)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(recording ? recordRed : Color.clear, lineWidth: 2)
            )
        }
        .buttonStyle(DeskButtonStyle(selected: selected, expand: true))
    }

    private var borderColor: Color {
        if recording { return recordRed }
        if failed { return failOrange }
        return Color.white.opacity(0.22)
    }

    private func statusDot(_ color: Color) -> some View {
        Circle().fill(color).frame(width: 7, height: 7)
    }
}

/// 목표 목업(`ronin-main-ui-target-2026-12-08.jpg`)에서 뽑은 공통 색.
/// canvas #13161B · panel #181C24 · card #202428 · accent #2C7FE9 · green #37A26A · red #E85254 · muted #91949B · slate #343844.
enum StudioPalette {
    static let canvas = Color(red: 19 / 255, green: 22 / 255, blue: 27 / 255)
    static let header = Color(red: 16 / 255, green: 20 / 255, blue: 24 / 255)
    static let panel = Color(red: 24 / 255, green: 28 / 255, blue: 36 / 255)
    static let card = Color(red: 32 / 255, green: 36 / 255, blue: 40 / 255)
    static let board = Color(red: 40 / 255, green: 44 / 255, blue: 52 / 255)
    static let accent = Color(red: 44 / 255, green: 127 / 255, blue: 233 / 255)
    static let accentPressed = Color(red: 36 / 255, green: 108 / 255, blue: 210 / 255)
    static let ok = Color(red: 55 / 255, green: 162 / 255, blue: 106 / 255)
    static let record = Color(red: 232 / 255, green: 82 / 255, blue: 84 / 255)
    static let ink = Color(red: 240 / 255, green: 242 / 255, blue: 245 / 255)
    static let muted = Color(red: 145 / 255, green: 148 / 255, blue: 155 / 255)
    static let slate = Color(red: 52 / 255, green: 56 / 255, blue: 68 / 255)
    static let line = Color.white.opacity(0.12)
    static let warn = Color(red: 0.95, green: 0.72, blue: 0.28)
    static let fail = Color(red: 0.95, green: 0.45, blue: 0.25)
}

/// 서류철 판·탭. 색은 StudioPalette(목업 추출)를 씁니다.
enum StudioFolderChrome {
    static let board = StudioPalette.board
    static let idleTab = StudioPalette.header
    static let selectedTab = StudioPalette.accent
    static let selectedInk = Color.white
    static let idleInk = StudioPalette.muted
    static let stroke = StudioPalette.slate
}

/// 직사각 탭. 고른 탭은 아래가 열려 판과 붙고, 안 고른 탭만 떠 보이지 않게 판에 붙입니다.
private struct RectFolderTabShape: Shape {
    var selected: Bool
    var corner: CGFloat = 8

    func path(in rect: CGRect) -> Path {
        // 고른 탭: 위·좌·우만 둥글고 아래는 판에 붙은 직선.
        // 안 고른 탭: 조금 낮은 직사각(위만 둥글게).
        let topInset: CGFloat = selected ? 0 : 6
        var p = Path()
        let r = min(corner, (rect.height - topInset) * 0.35, rect.width * 0.2)
        let minY = rect.minY + topInset
        p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: minY + r))
        p.addQuadCurve(
            to: CGPoint(x: rect.minX + r, y: minY),
            control: CGPoint(x: rect.minX, y: minY)
        )
        p.addLine(to: CGPoint(x: rect.maxX - r, y: minY))
        p.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: minY + r),
            control: CGPoint(x: rect.maxX, y: minY)
        )
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        if !selected {
            p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        }
        // selected: 아래를 닫지 않아 스트로크가 판과 끊기지 않게 함(채우기는 닫힌 것처럼 동작).
        if selected {
            p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        }
        p.closeSubpath()
        return p
    }
}

/// 직사각 서류철 탭. 떠 있지 않고 아래 판에 붙습니다. 흰 테두리 없음.
/// 4칸 균등 분배·글자 축소로 잘림 방지.
struct StudioTabBar: View {
    @Binding var tab: StudioSideTab

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(StudioSideTab.allCases) { item in
                let on = tab == item
                Button {
                    tab = item
                } label: {
                    Text(item.title)
                        .font(.system(size: on ? 14 : 11, weight: .bold))
                        .foregroundStyle(on ? StudioFolderChrome.selectedInk : StudioFolderChrome.idleInk)
                        .lineLimit(1)
                        .minimumScaleFactor(0.55)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.horizontal, 2)
                        .background(
                            RectFolderTabShape(selected: on)
                                .fill(on ? StudioFolderChrome.selectedTab : StudioFolderChrome.idleTab)
                        )
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .frame(height: on ? 36 : 26)
                .zIndex(on ? 2 : 0)
                .accessibilityLabel("\(item.title) 탭")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .frame(height: 36, alignment: .bottom)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("장치 서류철 탭")
    }
}
