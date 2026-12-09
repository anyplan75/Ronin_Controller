import SwiftUI

/// 상위 레이아웃이 남긴 사각에 원 맞춤.
/// 원 안=팬/틸트 · 네 모서리=줌±/요 L/R · 원 밖 위쪽 남는 띠=요 · 아래 남는 띠=팬.
struct NdiControlPad: View {
    @ObservedObject var slot: NdiControlSlotModel
    @ObservedObject private var ble: PhoneCamBleGimbal
    @State private var pan: Double = 0
    @State private var tilt: Double = 0
    @State private var yaw: Double = 0
    @State private var zoom: Double = 0
    @State private var cornerHold: CornerAxis?
    @State private var stripHold: StripAxis?

    init(slot: NdiControlSlotModel) {
        self.slot = slot
        self._ble = ObservedObject(wrappedValue: slot.session.ble)
    }

    private enum CornerAxis {
        case zoomIn, zoomOut, yawLeft, yawRight
    }

    private enum StripAxis {
        case yaw, pan
    }

    private var speed: Float {
        switch slot.speedTier {
        case 0: return 0.28
        case 2: return 1.0
        default: return 0.55
        }
    }

    /// Osmo는 ble 관찰로 즉시 활성. 재진입 불필요.
    private var padReady: Bool {
        if slot.driveKind == .osmoBle { return ble.isDriveReady }
        return slot.driveStatusReady
    }

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 6) {
                Text(slot.driveKind == .osmoBle ? slot.osmoPairLine : slot.driveStatusTitle)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(padReady
                                     ? Color(red: 0.35, green: 0.85, blue: 0.45)
                                     : .secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                speedTierBar
                Button("홈") { slot.recenter() }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Button("정지") { slot.panicStop() }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .tint(.red)
                    .controlSize(.small)
            }
            .padding(.horizontal, 6)
            .fixedSize(horizontal: false, vertical: true)

            // 남은 사각 전체. 원 지름 = min(w,h)에 맞춤.
            GeometryReader { geo in
                let circleR = min(geo.size.width, geo.size.height) * 0.5
                let stickReach = circleR * 0.82
                ZStack {
                    Color.black.opacity(0.45)

                    // 원 밖 위·아래 띠 안내(모서리 줌/요와 겹치지 않는 가운데).
                    stripMark("요", active: stripHold == .yaw)
                        .position(x: geo.size.width * 0.5, y: max(14, (geo.size.height * 0.5 - circleR) * 0.55))
                    stripMark("팬", active: stripHold == .pan)
                        .position(
                            x: geo.size.width * 0.5,
                            y: min(
                                geo.size.height - 14,
                                geo.size.height * 0.5 + circleR + max(0, (geo.size.height * 0.5 - circleR) * 0.45)
                            )
                        )

                    cornerMark("＋", active: cornerHold == .zoomIn)
                        .position(x: geo.size.width * 0.07, y: geo.size.height * 0.09)
                    cornerMark("−", active: cornerHold == .zoomOut)
                        .position(x: geo.size.width * 0.93, y: geo.size.height * 0.09)
                    cornerMark("◀", active: cornerHold == .yawLeft)
                        .position(x: geo.size.width * 0.07, y: geo.size.height * 0.91)
                    cornerMark("▶", active: cornerHold == .yawRight)
                        .position(x: geo.size.width * 0.93, y: geo.size.height * 0.91)

                    Circle()
                        .stroke(Color.white.opacity(0.2), lineWidth: 1.5)
                        .frame(width: circleR * 2, height: circleR * 2)
                    Path { p in
                        let c = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
                        p.move(to: CGPoint(x: c.x - stickReach, y: c.y))
                        p.addLine(to: CGPoint(x: c.x + stickReach, y: c.y))
                        p.move(to: CGPoint(x: c.x, y: c.y - stickReach))
                        p.addLine(to: CGPoint(x: c.x, y: c.y + stickReach))
                    }
                    .stroke(Color.white.opacity(0.1), lineWidth: 1)

                    Circle()
                        .fill(Color.white.opacity(0.92))
                        .frame(width: 28, height: 28)
                        .offset(x: pan * stickReach, y: -tilt * stickReach)
                }
                .contentShape(Rectangle())
                .gesture(padGesture(size: geo.size, circleR: circleR, stickReach: stickReach))
                .frame(width: geo.size.width, height: geo.size.height)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Osmo 모드: TF 구조(패드 아래 한 줄) 유지 · 살짝만 키움(가로 비율 안 깨짐).
            if slot.driveKind == .osmoBle || slot.driveKind == .cameraTcp {
                HStack(spacing: 6) {
                    modeButton(0, "Lock")
                    modeButton(1, "Follow")
                    modeButton(2, "FPV")
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func cornerMark(_ title: String, active: Bool) -> some View {
        Text(title)
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(active ? Color.cyan : Color.white.opacity(0.4))
    }

    private func stripMark(_ title: String, active: Bool) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(active ? Color.cyan : Color.white.opacity(0.35))
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(Color.white.opacity(active ? 0.14 : 0.06), in: Capsule())
    }

    private func padGesture(size: CGSize, circleR: CGFloat, stickReach: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let start = value.startLocation
                let dx0 = start.x - center.x
                let dy0 = start.y - center.y
                let inCircleAtStart = (dx0 * dx0 + dy0 * dy0) <= (circleR * circleR)

                if inCircleAtStart {
                    cornerHold = nil
                    stripHold = nil
                    yaw = 0
                    zoom = 0
                    let nx = max(-1, min(1, value.translation.width / max(stickReach, 1)))
                    let ny = max(-1, min(1, -value.translation.height / max(stickReach, 1)))
                    pan = nx
                    tilt = ny
                    emitAxes()
                } else {
                    applyOutside(at: value.location, size: size, circleR: circleR, fallback: start)
                }
            }
            .onEnded { _ in
                pan = 0
                tilt = 0
                yaw = 0
                zoom = 0
                cornerHold = nil
                stripHold = nil
                slot.deadman()
            }
    }

    /// 모서리 존 우선, 그다음 위=요·아래=팬 띠. 모서리 규칙과 충돌하지 않음.
    private func applyOutside(at point: CGPoint, size: CGSize, circleR: CGFloat, fallback: CGPoint) {
        let hit = corner(at: point, size: size, circleR: circleR)
            ?? corner(at: fallback, size: size, circleR: circleR)
        if let hit {
            stripHold = nil
            pan = 0
            tilt = 0
            applyCorner(hit)
            return
        }
        cornerHold = nil
        zoom = 0
        tilt = 0
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let nx = max(-1, min(1, Double((point.x - center.x) / max(size.width * 0.5, 1))))
        if point.y < center.y {
            stripHold = .yaw
            yaw = nx
            pan = 0
        } else {
            stripHold = .pan
            pan = nx
            yaw = 0
        }
        emitAxes()
    }

    /// 원 밖·모서리 inset 안만 줌/요 버튼. 가운데 띠는 남김.
    private func corner(at point: CGPoint, size: CGSize, circleR: CGFloat) -> CornerAxis? {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let dx = point.x - center.x
        let dy = point.y - center.y
        if (dx * dx + dy * dy) <= (circleR * circleR) { return nil }
        let insetX = size.width * 0.22
        let insetY = size.height * 0.22
        let left = point.x <= insetX
        let right = point.x >= size.width - insetX
        let top = point.y <= insetY
        let bottom = point.y >= size.height - insetY
        if top && left { return .zoomIn }
        if top && right { return .zoomOut }
        if bottom && left { return .yawLeft }
        if bottom && right { return .yawRight }
        return nil
    }

    private func applyCorner(_ hit: CornerAxis?) {
        cornerHold = hit
        switch hit {
        case .zoomIn:
            zoom = 1; yaw = 0
        case .zoomOut:
            zoom = -1; yaw = 0
        case .yawLeft:
            yaw = -1; zoom = 0
        case .yawRight:
            yaw = 1; zoom = 0
        case nil:
            yaw = 0; zoom = 0
        }
        emitAxes()
    }

    private func emitAxes() {
        slot.setAxes(
            pan: Float(pan) * speed,
            tilt: Float(tilt) * speed,
            yaw: Float(yaw) * speed,
            zoom: Float(zoom) * speed
        )
    }

    private var speedTierBar: some View {
        HStack(spacing: 0) {
            ForEach([(0, "느림"), (1, "보통"), (2, "빠름")], id: \.0) { tier, title in
                Button(title) { slot.setSpeedTier(tier) }
                    .font(.system(size: 10, weight: .bold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 5)
                    .background(slot.speedTier == tier ? Color.white.opacity(0.22) : Color.clear)
            }
        }
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
    }

    private func modeButton(_ mode: Int, _ title: String) -> some View {
        Button(title) { slot.setMode(mode) }
            .font(.caption.weight(.bold))
            .buttonStyle(.bordered)
            .tint(slot.session.selectedMode == mode ? .accentColor : .gray)
            .controlSize(.small)
            .frame(maxWidth: .infinity)
    }
}
