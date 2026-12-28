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
        } else if flags.online && flags.identifying {
            (text, color) = ("보드 확인 중", RoninTheme.waiting)
        } else if flags.online && (flags.limitHome || flags.limitHomeCool) {
            (text, color) = (flags.limitHomeKind == 2 ? "한계 → 홈 (hard)" : "한계 → 홈 (soft)", RoninTheme.waiting)
        } else if flags.online && (model.padMoving || model.running != nil) {
            (text, color) = ("이동 중", RoninTheme.waiting)
        } else if flags.online && flags.bleLinked, let reason = model.angle.waitReason {
            (text, color) = (reason, RoninTheme.waiting)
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
        GeometryReader { geo in
            // 크게 볼 때 프리셋은 화면의 왼쪽 절반만 씁니다.
            columns(RoninCellSize(width: isPhone ? 0 : geo.size.width))
        }
        .background(RoninTheme.card)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.10), lineWidth: 1))
    }

    private func columns(_ cell: RoninCellSize) -> some View {
        VStack(spacing: 0) {
            if cell == .narrow && !isPhone { narrowBar } else { slotBar }
            Divider().overlay(Color.white.opacity(0.12))
            if wide {
                HStack(spacing: 0) {
                    RoninPresetBoard(model: model, cell: cell)
                    Divider().overlay(Color.white.opacity(0.12))
                    RoninStickPad(model: model, link: link)
                }
            } else {
                GeometryReader { geo in
                    VStack(spacing: 0) {
                        RoninPresetBoard(model: model, cell: cell)
                            .frame(height: geo.size.height * (cell == .narrow ? 0.44 : 0.48))
                        Divider().overlay(Color.white.opacity(0.12))
                        RoninStickPad(model: model, link: link)
                            .frame(maxHeight: .infinity)
                    }
                }
            }
        }
    }

    private var status: RoninLinkStatus { RoninLinkStatus(flags: link.linkFlags(model.bay), model: model) }

    /// 좁은 칸은 이름·각도와 상태를 두 줄로 나눕니다. 긴 안내 글도 각도에 밀려 잘리지 않습니다.
    private var narrowBar: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 7) {
                nameTag
                Spacer(minLength: 4)
                angles
            }
            statusText
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.35))
    }

    @ViewBuilder
    private var nameTag: some View {
        Circle().fill(status.color).frame(width: 8, height: 8)
        Text(model.title)
            .font(.subheadline.weight(.bold))
            .foregroundStyle(RoninTheme.ink)
            .fixedSize()
    }

    private var statusText: some View {
        Text(model.notice.isEmpty ? status.text : model.notice)
            .font(.caption.weight(.semibold))
            .foregroundStyle(model.notice.isEmpty ? Color.secondary : RoninTheme.ink)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
    }

    private var angles: some View {
        Text(model.poseKnown || model.padMoving
            ? "팬 \(degree(model.pose.yaw))  틸트 \(degree(model.pose.pitch))  요 \(degree(model.pose.roll))"
            : "각도 확인 전")
            .font(.caption.weight(.semibold).monospacedDigit())
            .foregroundStyle(RoninTheme.ink.opacity(0.85))
            .fixedSize()
    }

    private var slotBar: some View {
        HStack(spacing: 8) {
            if !isPhone { nameTag }
            statusText
            Spacer(minLength: 4)
            angles
        }
        .padding(.horizontal, 10)
        .padding(.vertical, isPhone ? 5 : 8)
        .background(Color.black.opacity(0.35))
    }

    private func degree(_ value: Double) -> String { "\(Int(value.rounded()))°" }
}
