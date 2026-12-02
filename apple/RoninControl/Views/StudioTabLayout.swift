import SwiftUI

/// 왼쪽 큰 탭 네 칸입니다. 순서: PTZ · 로닌 · 고정 · 조명. 아래 기기 목록이 탭에 맞춰집니다.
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
    case ptz, actionCam, rs2, sc, light, neutral
    var fg: Color {
        switch self {
        case .ptz: return Color(red: 0.55, green: 0.78, blue: 1.0)
        case .actionCam: return Color(red: 0.95, green: 0.75, blue: 0.45)
        case .rs2: return Color(red: 0.55, green: 0.90, blue: 0.70)
        case .sc: return Color(red: 0.70, green: 0.85, blue: 0.55)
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

    private let recordRed = Color(red: 0.86, green: 0.28, blue: 0.28)
    private let moveAmber = Color(red: 0.95, green: 0.72, blue: 0.28)
    private let okGreen = Color(red: 0.55, green: 0.85, blue: 0.55)
    private let failOrange = Color(red: 0.95, green: 0.45, blue: 0.25)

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
                        .stroke(borderColor, lineWidth: recording || failed ? 2.5 : 1)
                )
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color(red: 0.93, green: 0.94, blue: 0.95))
                            .lineLimit(1)
                        if let role {
                            RoleBadge(text: role, tone: roleTone)
                        }
                    }
                    Text(subtitle)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.white.opacity(0.78))
                        .lineLimit(1)
                    Text(detail)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    HStack(spacing: 6) {
                        if let online {
                            statusDot(online ? okGreen : Color.white.opacity(0.45))
                            Text(online ? "연결됨" : "오프라인")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(online ? okGreen : Color.white.opacity(0.5))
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

/// 서류철 판·탭이 같은 색으로 이어지게 합니다.
enum StudioFolderChrome {
    /// 바깥 캔버스보다 밝게 — 왼·중·오가 한 서류철 판으로 보이게.
    static let board = Color(red: 0.20, green: 0.22, blue: 0.27)
    static let idleTab = Color(red: 0.13, green: 0.14, blue: 0.17)
    static let stroke = Color(red: 0.86, green: 0.89, blue: 0.95)
    static let idleStroke = Color.white.opacity(0.28)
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

/// 고른 직사각 탭의 위·좌·우만 그립니다(아래는 판에 붙음).
private struct RectFolderTabTopStroke: Shape {
    var corner: CGFloat = 8

    func path(in rect: CGRect) -> Path {
        let r = min(corner, rect.height * 0.35, rect.width * 0.2)
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        p.addQuadCurve(
            to: CGPoint(x: rect.minX + r, y: rect.minY),
            control: CGPoint(x: rect.minX, y: rect.minY)
        )
        p.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        p.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY + r),
            control: CGPoint(x: rect.maxX, y: rect.minY)
        )
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        return p
    }
}

/// 직사각 서류철 탭. 떠 있지 않고 아래 판에 붙습니다.
struct StudioTabBar: View {
    @Binding var tab: StudioSideTab

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            ForEach(StudioSideTab.allCases) { item in
                let on = tab == item
                Button {
                    tab = item
                } label: {
                    Text(item.title)
                        .font(.system(size: on ? 16 : 14, weight: .bold))
                        .foregroundStyle(Color.white.opacity(on ? 1.0 : 0.7))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.horizontal, 4)
                        .background(
                            RectFolderTabShape(selected: on)
                                .fill(on ? StudioFolderChrome.board : StudioFolderChrome.idleTab)
                        )
                        .overlay {
                            // 고른 탭은 아래 선 없음(판과 한 몸). 안 고른 탭만 테두리.
                            if on {
                                RectFolderTabTopStroke()
                                    .stroke(StudioFolderChrome.stroke, lineWidth: 2)
                            } else {
                                RectFolderTabShape(selected: false)
                                    .stroke(StudioFolderChrome.idleStroke, lineWidth: 1)
                            }
                        }
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .frame(height: on ? 40 : 34)
                .zIndex(on ? 2 : 0)
                .accessibilityLabel("\(item.title) 탭")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .frame(height: 40, alignment: .bottom)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("장치 서류철 탭")
    }
}
