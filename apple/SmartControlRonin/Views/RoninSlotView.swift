import SwiftUI

/// 연결·움직임 상태를 글과 점 색으로 바꿉니다.
@MainActor
struct RoninLinkStatus {
    let text: String
    let color: Color

    init(flags: RoninLinkFlags, model: RoninMotionModel) {
        if !flags.commandsAllowed && !RoninLinkStore.offlineCheck {
            (text, color) = ("USB 점검", .gray.opacity(0.55))
        } else if !flags.wrongBoard.isEmpty {
            (text, color) = ("주소 확인 · \(flags.wrongBoard) 보드가 붙음", RoninTheme.waiting)
        } else if flags.online && (flags.limitHome || flags.limitHomeCool) {
            (text, color) = (flags.limitHomeKind == 2 ? "한계 → 홈 (hard)" : "한계 → 홈 (soft)", RoninTheme.waiting)
        } else if flags.online && (model.padMoving || model.running != nil) {
            (text, color) = ("이동 중", RoninTheme.waiting)
        } else if flags.online && flags.bleLinked {
            (text, color) = (flags.gimbalName.isEmpty ? "연결됨" : flags.gimbalName, RoninTheme.online)
        } else if flags.online {
            (text, color) = ("보드만 연결 · 짐벌 없음", RoninTheme.waiting)
        } else if flags.connecting {
            (text, color) = ("연결 중", RoninTheme.waiting)
        } else {
            (text, color) = ("오프라인", .gray.opacity(0.55))
        }
    }
}

/// 짐벌 한 대의 칸입니다. NDI Mobile Control 의 미리보기 자리에 프리셋이 들어갑니다.
struct RoninSlotView: View {
    @ObservedObject var model: RoninMotionModel
    @ObservedObject var link: RoninLinkStore
    /// 한 대만 볼 때는 프리셋을 왼쪽, 패드를 오른쪽에 크게 둡니다.
    let wide: Bool

    private var isPhone: Bool { RoninTheme.isPhone }

    var body: some View {
        VStack(spacing: 0) {
            slotBar
            Divider().overlay(Color.white.opacity(0.12))
            if wide {
                HStack(spacing: 0) {
                    RoninPresetBoard(model: model, wide: wide)
                    Divider().overlay(Color.white.opacity(0.12))
                    RoninStickPad(model: model, link: link)
                }
            } else {
                GeometryReader { geo in
                    VStack(spacing: 0) {
                        RoninPresetBoard(model: model, wide: wide)
                            .frame(height: geo.size.height * (isPhone ? 0.44 : 0.48))
                        Divider().overlay(Color.white.opacity(0.12))
                        RoninStickPad(model: model, link: link)
                            .frame(maxHeight: .infinity)
                    }
                }
            }
        }
        .background(RoninTheme.card)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.10), lineWidth: 1))
    }

    private var slotBar: some View {
        let status = RoninLinkStatus(flags: link.linkFlags(model.slot), model: model)
        return HStack(spacing: 8) {
            if !isPhone {
                Circle().fill(status.color).frame(width: 8, height: 8)
                Text(model.slot.roleTitle)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(RoninTheme.ink)
                    .fixedSize()
            }
            Text(model.notice.isEmpty ? status.text : model.notice)
                .font(.caption.weight(.semibold))
                .foregroundStyle(model.notice.isEmpty ? Color.secondary : RoninTheme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Spacer(minLength: 4)
            Text("팬 \(degree(model.pose.yaw))  틸트 \(degree(model.pose.pitch))  요 \(degree(model.pose.roll))")
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(RoninTheme.ink.opacity(0.85))
                .fixedSize()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, isPhone ? 5 : 8)
        .background(Color.black.opacity(0.35))
    }

    private func degree(_ value: Double) -> String { "\(Int(value.rounded()))°" }
}
