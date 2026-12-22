import SwiftUI

/// 미리보기 위 플로팅. 탈리 칩과 지시 메시지를 한 줄에 같이 보여 줍니다.
struct PhoneCamIntercomOverlay: View {
    @ObservedObject var intercom: PhoneCamIntercomSession
    var topPad: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            if intercom.settings.enabled && intercom.showsOnThisSurface {
                HStack(alignment: .center, spacing: 8) {
                    tallyChip
                    if let text = intercom.floatText, !text.isEmpty {
                        Text(text)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(3)
                            .multilineTextAlignment(.leading)
                    } else if !intercom.status.isEmpty, !intercom.joined {
                        Text(intercom.status)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.8))
                            .lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.horizontal, 12)
                .padding(.top, topPad)
            }
            Spacer(minLength: 0)
        }
        .allowsHitTesting(false)
    }

    private var tallyChip: some View {
        Text(tallyLabel)
            .font(.caption2.weight(.bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(tallyColor, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private var tallyLabel: String {
        switch intercom.tally {
        case "preview": return "PVW"
        case "program": return "PGM"
        default: return intercom.joined ? "탈리" : "인터컴"
        }
    }

    private var tallyColor: Color {
        switch intercom.tally {
        case "preview": return Color(red: 0.13, green: 0.77, blue: 0.37)
        case "program": return Color(red: 0.94, green: 0.27, blue: 0.27)
        default: return Color.white.opacity(0.22)
        }
    }
}

extension View {
    /// 프로그램=빨강, 프리뷰=초록 테두리. 미리보기를 자르지 않고 위에만 그립니다.
    func phoneCamIntercomTallyBorder(_ tally: String, enabled: Bool) -> some View {
        overlay {
            if enabled {
                let color: Color = {
                    switch tally {
                    case "preview": return Color(red: 0.13, green: 0.77, blue: 0.37)
                    case "program": return Color(red: 0.94, green: 0.27, blue: 0.27)
                    default: return Color.clear
                    }
                }()
                RoundedRectangle(cornerRadius: 0)
                    .stroke(color, lineWidth: tally == "none" ? 0 : 6)
                    .allowsHitTesting(false)
            }
        }
    }
}
