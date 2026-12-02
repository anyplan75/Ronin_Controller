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

/// 서류철 탭 한 장. 왼쪽 위에 짧은 귀(이어)가 있는 폴더 모양입니다.
private struct FolderTabShape: Shape {
    var selected: Bool

    func path(in rect: CGRect) -> Path {
        let lift: CGFloat = selected ? 0 : 10
        let top = rect.minY + lift
        let earH: CGFloat = selected ? 14 : 11
        let earW = min(rect.width * 0.42, selected ? 36 : 30)
        let r: CGFloat = 7
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: top + earH + r))
        p.addQuadCurve(
            to: CGPoint(x: rect.minX + r, y: top + earH),
            control: CGPoint(x: rect.minX, y: top + earH)
        )
        p.addLine(to: CGPoint(x: rect.minX + earW - 4, y: top + earH))
        p.addQuadCurve(
            to: CGPoint(x: rect.minX + earW + 2, y: top + 4),
            control: CGPoint(x: rect.minX + earW, y: top + earH)
        )
        p.addQuadCurve(
            to: CGPoint(x: rect.minX + earW + 10, y: top),
            control: CGPoint(x: rect.minX + earW + 4, y: top)
        )
        p.addLine(to: CGPoint(x: rect.maxX - r, y: top))
        p.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: top + r),
            control: CGPoint(x: rect.maxX, y: top)
        )
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

/// 왼쪽 서류철 탭. 패널 바로 위 여백에 크게 두고, 고른 탭이 본문과 이어집니다.
struct StudioTabBar: View {
    @Binding var tab: StudioSideTab

    private let selectedFill = Color(red: 0.22, green: 0.24, blue: 0.29)
    private let idleFill = Color(red: 0.10, green: 0.11, blue: 0.13)
    private let selectedStroke = Color(red: 0.82, green: 0.86, blue: 0.94)
    private let idleStroke = Color.white.opacity(0.22)

    var body: some View {
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(StudioSideTab.allCases) { item in
                let on = tab == item
                Button {
                    tab = item
                } label: {
                    Text(item.title)
                        .font(.system(size: on ? 18 : 15, weight: .bold))
                        .foregroundStyle(Color.white.opacity(on ? 1.0 : 0.68))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 2)
                        .padding(.top, on ? 22 : 16)
                        .padding(.bottom, on ? 14 : 10)
                        .background(
                            FolderTabShape(selected: on)
                                .fill(on ? selectedFill : idleFill)
                                .shadow(color: on ? Color.black.opacity(0.35) : .clear, radius: 3, y: 1)
                        )
                        .overlay(
                            FolderTabShape(selected: on)
                                .stroke(on ? selectedStroke : idleStroke, lineWidth: on ? 2.2 : 1)
                        )
                }
                .buttonStyle(.plain)
                .zIndex(on ? 3 : Double(StudioSideTab.allCases.firstIndex(of: item) ?? 0))
                .accessibilityLabel("\(item.title) 탭")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .frame(height: 72)
        .padding(.horizontal, 2)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("장치 서류철 탭")
    }
}
