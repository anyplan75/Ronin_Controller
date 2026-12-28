import SwiftUI

/// NDI Mobile Control 과 같은 원형 패드입니다.
/// 원 안 = 팬·틸트, 위쪽 띠와 위 모서리 = 요, 아래 모서리 = 팬만, 오른쪽 세로 = 포커스휠 줌(RS2).
struct RoninStickPad: View {
    private enum Zone { case yawLeft, yawRight, panLeft, panRight, yawStrip }

    @ObservedObject var model: RoninMotionModel
    @ObservedObject var link: RoninLinkStore
    @ObservedObject private var limits: StageAxisLimitsStore
    @State private var knob = CGSize.zero
    @State private var zone: Zone?
    @State private var zoomKnob: CGFloat = 0
    /// 정지를 누른 뒤에도 손가락이 패드에 남아 있으면, 뗄 때까지 다시 움직이지 않습니다.
    @State private var padBlocked = false
    @State private var zoomBlocked = false
    @State private var confirmSetup = false
    // 전화·알림 때문에 손짓이 끊겨도 값이 스스로 false 로 돌아와, 짐벌이 계속 도는 일이 없습니다.
    @GestureState private var padTouching = false
    @GestureState private var zoomTouching = false

    private var isPhone: Bool { RoninTheme.isPhone }
    private let ink = RoninTheme.ink

    init(model: RoninMotionModel, link: RoninLinkStore) {
        self.model = model
        self.link = link
        limits = model.limits
    }

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { geo in
                let zoomW = max(isPhone ? 40 : 44, min(geo.size.width * (isPhone ? 0.18 : 0.14), isPhone ? 72 : 64))
                HStack(spacing: 8) {
                    pad
                    zoomColumn.frame(width: zoomW)
                }
            }
            if model.limitSetup == .limits {
                limitBar
            } else if link.linkFlags(model.bay).online && !limits.hasSavedLimits {
                Text("처음 쓰는 기기입니다. 「기본 방향」에서 움직일 범위를 먼저 정하세요.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            bottomBar
        }
        .padding(8)
        .onChange(of: padTouching) { if !$0 { releasePad() } }
        .onChange(of: zoomTouching) { if !$0 { releaseZoom() } }
        .onChange(of: model.releaseEpoch) { _ in
            padBlocked = padTouching
            zoomBlocked = zoomTouching
            resetPadMarks()
            zoomKnob = 0
        }
        .onDisappear {
            releasePad()
            releaseZoom()
        }
        .alert("기본 방향 설정", isPresented: $confirmSetup) {
            Button("취소", role: .cancel) {}
            Button("시작") { model.beginLimitSetup() }
        } message: {
            Text("짐벌의 제자리를 다시 잡습니다. 이때 짐벌이 움직일 수 있으니 주변을 먼저 확인하세요.")
        }
    }

    // MARK: - 원형 패드

    private var pad: some View {
        GeometryReader { geo in
            let size = geo.size
            // 위쪽에 「요」 글자와 손가락이 들어갈 띠를 남깁니다.
            let radius = max(40, min(size.width * 0.46, size.height / 2 - 20))
            let reach = radius * 0.78
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.35))
                Text("요")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(zone == .yawStrip ? Color.cyan : Color.white.opacity(0.45))
                    .position(x: center.x, y: max(9, (center.y - radius) * 0.5))
                mark("arrow.counterclockwise", .yawLeft).position(x: size.width * 0.08, y: size.height * 0.10)
                mark("arrow.clockwise", .yawRight).position(x: size.width * 0.92, y: size.height * 0.10)
                mark("arrowtriangle.left.fill", .panLeft).position(x: size.width * 0.08, y: size.height * 0.90)
                mark("arrowtriangle.right.fill", .panRight).position(x: size.width * 0.92, y: size.height * 0.90)
                ForEach([0.33, 0.66, 1.0], id: \.self) { part in
                    Circle()
                        .stroke(Color.white.opacity(part == 1 ? 0.28 : 0.12), lineWidth: part == 1 ? 1.5 : 1)
                        .frame(width: radius * 2 * part, height: radius * 2 * part)
                }
                Path { path in
                    path.move(to: CGPoint(x: center.x - reach, y: center.y))
                    path.addLine(to: CGPoint(x: center.x + reach, y: center.y))
                    path.move(to: CGPoint(x: center.x, y: center.y - reach))
                    path.addLine(to: CGPoint(x: center.x, y: center.y + reach))
                }
                .stroke(Color.white.opacity(0.16), lineWidth: 1)
                Circle()
                    .fill(Color.white.opacity(link.linkFlags(model.bay).canSend ? 0.95 : 0.45))
                    .frame(width: 26, height: 26)
                    .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                    .offset(x: knob.width * reach, y: knob.height * reach)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($padTouching) { _, touching, _ in touching = true }
                    .onChanged { drive($0, size: size, center: center, radius: radius, reach: reach) }
                    .onEnded { _ in releasePad() }
            )
        }
        .accessibilityLabel("\(model.title) 팬 틸트 패드")
    }

    private func mark(_ symbol: String, _ target: Zone) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 19, weight: .bold))
            .foregroundStyle(zone == target ? Color.cyan : Color.white.opacity(0.55))
    }

    private func drive(_ value: DragGesture.Value, size: CGSize, center: CGPoint, radius: CGFloat, reach: CGFloat) {
        guard !padBlocked else { return }
        let start = CGVector(dx: value.startLocation.x - center.x, dy: value.startLocation.y - center.y)
        if hypot(start.dx, start.dy) <= radius {
            // 원 안에서 시작했으면 밖으로 나가도 끝까지 팬·틸트입니다.
            let dx = value.location.x - center.x
            let dy = value.location.y - center.y
            let shrink = min(1, reach / max(hypot(dx, dy), 1))
            knob = CGSize(width: dx * shrink / reach, height: dy * shrink / reach)
            zone = nil
            model.setStick(.circle(pan: Double(knob.width), tilt: Double(-knob.height)))
            return
        }
        guard let hit = outside(value.location, size: size, center: center, radius: radius)
            ?? outside(value.startLocation, size: size, center: center, radius: radius) else {
            zone = nil
            model.setStick(nil)
            return
        }
        zone = hit
        switch hit {
        case .yawLeft: model.setStick(.rollOnly(-1))
        case .yawRight: model.setStick(.rollOnly(1))
        case .panLeft: model.setStick(.panOnly(-1))
        case .panRight: model.setStick(.panOnly(1))
        case .yawStrip:
            let ratio = (value.location.x - center.x) / max(size.width / 2, 1)
            model.setStick(.rollOnly(Double(max(-1, min(1, ratio)))))
        }
    }

    private func outside(_ point: CGPoint, size: CGSize, center: CGPoint, radius: CGFloat) -> Zone? {
        if hypot(point.x - center.x, point.y - center.y) <= radius { return nil }
        let left = point.x <= size.width * 0.22
        let right = point.x >= size.width * 0.78
        if point.y >= size.height * 0.78 { return left ? .panLeft : (right ? .panRight : nil) }
        if point.y <= size.height * 0.22, left || right { return left ? .yawLeft : .yawRight }
        return point.y < center.y ? .yawStrip : nil
    }

    private func resetPadMarks() {
        knob = .zero
        zone = nil
    }

    private func releasePad() {
        padBlocked = false
        resetPadMarks()
        model.setStick(nil)
    }

    // MARK: - 줌

    private var zoomColumn: some View {
        GeometryReader { geo in
            let reach = max(20, geo.size.height / 2 - 40)
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.black.opacity(0.35))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.12), lineWidth: 1))
                Capsule().fill(Color.white.opacity(0.12)).frame(width: 10, height: reach * 2)
                VStack {
                    Image(systemName: "plus.magnifyingglass")
                    Spacer()
                    Image(systemName: "minus.magnifyingglass")
                }
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(ink.opacity(0.8))
                .padding(.vertical, 8)
                if model.canZoom {
                    Circle()
                        .fill(model.zoomDirection == 0 ? Color.white.opacity(0.95) : Color.cyan)
                        .frame(width: 24, height: 24)
                        .offset(y: zoomKnob * reach)
                } else {
                    Text("SC\n줌 없음")
                        .font(.system(size: 11, weight: .bold))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(ink)
                        .padding(.vertical, 6)
                        .background(RoninTheme.card)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($zoomTouching) { _, touching, _ in touching = true }
                    .onChanged { value in
                        guard !zoomBlocked else { return }
                        zoomKnob = max(-1, min(1, (value.location.y - geo.size.height / 2) / reach))
                        // 가운데 12% 는 멈춤 자리입니다.
                        model.setZoom(abs(zoomKnob) < 0.12 ? 0 : (zoomKnob < 0 ? 1 : -1))
                    }
                    .onEnded { _ in releaseZoom() }
            )
        }
        .opacity(model.canZoom ? 1 : 0.45)
        .allowsHitTesting(model.canZoom)
        .accessibilityLabel(model.canZoom ? "포커스휠 줌. 위로 밀면 줌인" : "SC 는 줌이 없습니다")
    }

    private func releaseZoom() {
        zoomBlocked = false
        zoomKnob = 0
        model.setZoom(0)
    }

    // MARK: - 한계 정하기

    private var limitBar: some View {
        HStack(spacing: 10) {
            Text("팬 한계 ±\(Int(limits.hardPanHalf.rounded()))°")
                .font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(ink)
                .fixedSize()
            Slider(
                value: Binding(get: { limits.hardPanHalf }, set: { limits.setPanHardHalfFromStage($0) }),
                in: (StageAxisLimits.softMinHalf + 4)...StageAxisLimits.panHardHalfCap
            )
            .accessibilityLabel("팬 한계")
            barButton("취소") { model.cancelLimitSetup() }
            barButton("완료", fill: RoninTheme.accent) { model.finishLimitSetup() }
        }
        .padding(8)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - 아래 버튼

    @ViewBuilder
    private var bottomBar: some View {
        if isPhone {
            twoRows
        } else {
            // 세 대를 나란히 두면 한 줄에 다 들어가지 않으므로 아이폰처럼 두 줄로 나눕니다.
            ViewThatFits(in: .horizontal) {
                desktopRow(compact: false)
                desktopRow(compact: true)
                twoRows
            }
        }
    }

    private var twoRows: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                speedSegment(compact: true)
                Spacer(minLength: 0)
                barButton("기본 방향") { confirmSetup = true }
                barButton("잠금 해제") { model.unlock() }
            }
            HStack(spacing: 8) {
                barButton("홈", stretch: true) { model.home() }
                barButton("정지", fill: RoninTheme.stop, stretch: true) { model.stop() }
            }
        }
    }

    private func desktopRow(compact: Bool) -> some View {
        HStack(spacing: 6) {
            speedSegment(compact: compact)
            Spacer(minLength: 4)
            barButton("기본 방향", compact: compact) { confirmSetup = true }
            barButton("잠금 해제", compact: compact) { model.unlock() }
            barButton("홈", compact: compact, wide: true) { model.home() }
            barButton("정지", fill: RoninTheme.stop, compact: compact, wide: true) { model.stop() }
        }
    }

    private func speedSegment(compact: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(SpeedTier.allCases) { tier in
                let selected = model.speedTier == tier
                Button { model.setSpeed(tier) } label: {
                    VStack(spacing: 2) {
                        HStack(spacing: -4) {
                            ForEach(0..<tier.runnerCount, id: \.self) { _ in Image(systemName: "figure.run") }
                        }
                        .font(.system(size: 11, weight: .bold))
                        Text(tier.title).font(.system(size: 12, weight: .bold))
                    }
                    .foregroundStyle(selected ? Color.white : ink.opacity(0.85))
                    .frame(width: compact ? 44 : 54, height: 42)
                    .background(selected ? RoninTheme.accent : Color.clear)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("속도 \(tier.title)")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .background(Color.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.12), lineWidth: 1))
        .fixedSize()
    }

    private func barButton(
        _ title: String, fill: Color = Color.white.opacity(0.12),
        compact: Bool = true, wide: Bool = false, stretch: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: stretch || wide ? 16 : 13, weight: .bold))
                .foregroundStyle(ink)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, wide ? (compact ? 14 : 22) : (compact ? 9 : 12))
                .frame(maxWidth: stretch ? .infinity : nil)
                .frame(height: 42)
                .background(fill, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
