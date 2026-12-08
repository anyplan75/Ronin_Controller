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
    /// 목표 목업형: 큰 썸네일·배지 없이 상태점 카드.
    var compact: Bool = false
    var batteryText: String? = nil
    var action: () -> Void

    private let recordRed = StudioPalette.record
    private let moveAmber = StudioPalette.warn
    private let okGreen = StudioPalette.ok
    private let failOrange = StudioPalette.fail

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: compact ? 8 : 10) {
                if !compact {
                    ZStack {
                        RoundedRectangle(cornerRadius: StudioPalette.buttonRadius)
                            .fill(Color.black.opacity(0.5))
                            .frame(width: 58, height: 58)
                        Image(systemName: symbol)
                            .font(.title2)
                            .foregroundStyle(Color.white.opacity(0.92))
                    }
                    .overlay(
                        RoundedRectangle(cornerRadius: StudioPalette.buttonRadius)
                            .stroke(
                                recording || failed ? borderColor : Color.clear,
                                lineWidth: recording || failed ? 2.5 : 0
                            )
                    )
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(StudioPalette.ink)
                            .lineLimit(1)
                        if !compact, let role {
                            RoleBadge(text: role, tone: roleTone)
                        }
                        Spacer(minLength: 0)
                        if let batteryText {
                            Label(batteryText, systemImage: "battery.75")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(StudioPalette.muted)
                                .labelStyle(.titleAndIcon)
                        }
                    }
                    Text(detail)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(StudioPalette.muted)
                        .lineLimit(2)
                    HStack(spacing: 6) {
                        if let online {
                            statusDot(online ? okGreen : Color.white.opacity(0.45))
                            Text(online ? "연결됨" : (subtitle.isEmpty ? "대기 중" : (online == false && (subtitle == "오프라인" || subtitle == "온라인") ? "대기 중" : subtitle)))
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
            .padding(compact ? 10 : 8)
            .frame(maxWidth: .infinity, minHeight: compact ? StudioPalette.buttonMinHeight + 8 : nil, alignment: .leading)
            .overlay(
                RoundedRectangle(cornerRadius: StudioPalette.cardRadius)
                    .stroke(recording ? recordRed : (selected ? StudioPalette.accent : Color.clear), lineWidth: selected || recording ? 1.5 : 0)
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

/// 애플 프로 / 블랙매직 플랫 다크. 그라데이션·드롭섀도우 금지.
/// 배경 #0D0F12 · 패널 #15181E · 테두리 #262B35 · 활성 #2F80ED · 녹화 #E5484D · 연결 #22C55E
/// 텍스트 #F1F5F9 / #94A3B8 / #475569 · 카드 r8 · 버튼 r6 · 버튼 높이 ≥44.
enum StudioPalette {
    static let canvas = Color(red: 0x0D / 255, green: 0x0F / 255, blue: 0x12 / 255)
    static let header = Color(red: 0x0D / 255, green: 0x0F / 255, blue: 0x12 / 255)
    static let panel = Color(red: 0x15 / 255, green: 0x18 / 255, blue: 0x1E / 255)
    static let card = Color(red: 0x15 / 255, green: 0x18 / 255, blue: 0x1E / 255)
    static let board = Color(red: 0x15 / 255, green: 0x18 / 255, blue: 0x1E / 255)
    static let accent = Color(red: 0x2F / 255, green: 0x80 / 255, blue: 0xED / 255)
    static let accentPressed = Color(red: 0x28 / 255, green: 0x6F / 255, blue: 0xD4 / 255)
    static let ok = Color(red: 0x22 / 255, green: 0xC5 / 255, blue: 0x5E / 255)
    static let record = Color(red: 0xE5 / 255, green: 0x48 / 255, blue: 0x4D / 255)
    static let ink = Color(red: 0xF1 / 255, green: 0xF5 / 255, blue: 0xF9 / 255)
    static let muted = Color(red: 0x94 / 255, green: 0xA3 / 255, blue: 0xB8 / 255)
    static let dim = Color(red: 0x47 / 255, green: 0x55 / 255, blue: 0x69 / 255)
    static let slate = Color(red: 0x26 / 255, green: 0x2B / 255, blue: 0x35 / 255)
    static let line = Color(red: 0x26 / 255, green: 0x2B / 255, blue: 0x35 / 255)
    static let warn = Color(red: 0xF5 / 255, green: 0xB8 / 255, blue: 0x47 / 255)
    static let fail = Color(red: 0xE5 / 255, green: 0x48 / 255, blue: 0x4D / 255)
    static let cardRadius: CGFloat = 8
    static let buttonRadius: CGFloat = 6
    static let buttonMinHeight: CGFloat = 44
}

/// 탭·판 크롬. 플랫 패널과 동일 계열.

/// 목표 JPG(1024×682)에서 잰 픽셀 비율. 재배치는 이 숫자만 쓴다.
enum TargetLayoutMetrics {
    static let leftColumn: CGFloat = 0.2051
    static let centerColumn: CGFloat = 0.5605
    static let rightColumn: CGFloat = 0.2344
    static let topBarOfH: CGFloat = 0.0762
    static let statusBarOfH: CGFloat = 0.0411
    static let stageOfBody: CGFloat = 0.5797
    static let padOfBody: CGFloat = 0.4203
    static let panSliderOfPad: CGFloat = 0.1739
    /// 중열 안에서 조작 줄(속도~3×3) 비율.
    static let speedOfCenter: CGFloat = 0.1132
    static let tiltOfCenter: CGFloat = 0.0854
    static let padOfCenter: CGFloat = 0.4495
    static let zoomOfCenter: CGFloat = 0.0836
    static let gridOfCenter: CGFloat = 0.2683
    /// StageFanControl 폭 = 중열 − 3×3. 그 안에서의 속도·틸트·패드·줌 비율.
    static var fanOfCenter: CGFloat { 1 - gridOfCenter }
    static var speedOfFan: CGFloat { speedOfCenter / fanOfCenter }
    static var tiltOfFan: CGFloat { tiltOfCenter / fanOfCenter }
    static var padOfFan: CGFloat { padOfCenter / fanOfCenter }
    static var zoomOfFan: CGFloat { zoomOfCenter / fanOfCenter }
}

enum StudioFolderChrome {
    static let board = StudioPalette.panel
    static let idleTab = StudioPalette.canvas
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
    /// 헤더 한 줄용 컴팩트 세그먼트(서류철 혀 모양 없음).
    var compact = false

    var body: some View {
        if compact { compactBar } else { folderBar }
    }

    private var compactBar: some View {
        HStack(spacing: 4) {
            ForEach(StudioSideTab.allCases) { item in
                let on = tab == item
                Button { tab = item } label: {
                    Text(item.title)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(on ? Color.white : StudioPalette.muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(minWidth: 52, minHeight: StudioPalette.buttonMinHeight)
                        .padding(.horizontal, 10)
                        .background(
                            RoundedRectangle(cornerRadius: StudioPalette.buttonRadius)
                                .fill(on ? StudioPalette.accent : StudioPalette.panel)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: StudioPalette.buttonRadius)
                                .stroke(on ? StudioPalette.accent : StudioPalette.slate, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(item.title) 탭")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("장치 탭")
    }

    private var folderBar: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(StudioSideTab.allCases) { item in
                let on = tab == item
                Button { tab = item } label: {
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
