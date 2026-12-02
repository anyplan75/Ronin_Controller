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

/// 왼쪽 큰 탭. 고른 탭 아래 기기·조종판이 이어집니다.
struct StudioTabBar: View {
    @Binding var tab: StudioSideTab

    var body: some View {
        HStack(spacing: 6) {
            ForEach(StudioSideTab.allCases) { item in
                Button(item.title) { tab = item }
                    .font(.subheadline.weight(.bold))
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .buttonStyle(DeskButtonStyle(selected: tab == item, expand: true))
            }
        }
    }
}
