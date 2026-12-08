import SwiftUI

/// 상위 레이아웃이 남긴 사각에 원 맞춤. 원 밖 네 모서리=줌인/줌아웃/요좌/요우.
struct NdiControlPad: View {
    @ObservedObject var slot: NdiControlSlotModel
    @ObservedObject private var ble: PhoneCamBleGimbal
    @State private var pan: Double = 0
    @State private var tilt: Double = 0
    @State private var yaw: Double = 0
    @State private var zoom: Double = 0
    @State private var cornerHold: CornerAxis?

    init(slot: NdiControlSlotModel) {
        self.slot = slot
        self._ble = ObservedObject(wrappedValue: slot.session.ble)
    }

    private enum CornerAxis {
        case zoomIn, zoomOut, yawLeft, yawRight
    }

    private var speed: Float {
        switch slot.speedTier {
        case 0: return 0.28
        case 2: return 1.0
        default: return 0.55
        }
    }

    private var padReady: Bool {
        if slot.driveKind == .osmoBle { return ble.isDriveReady }
        return slot.driveStatusReady
    }

    var body: some View {
        VStack(spacing: 6) {
            statusRow
                .padding(.horizontal, 6)
                .frame(height: 28)

            // 모든 칸 동일 높이 조작열(Osmo/PTZ/미리보기).
            actionRow
                .padding(.horizontal, 6)
                .frame(height: 52)

            // 남은 사각 전체. 원=가운데, 네 모서리 라벨·히트는 항상 보임.
            GeometryReader { geo in
                let cornerBand = max(22.0, min(geo.size.width, geo.size.height) * 0.18)
                let circleR = max(20.0, min(geo.size.width, geo.size.height) * 0.5 - cornerBand * 0.35)
                let stickReach = circleR * 0.82
                ZStack {
                    Color.black.opacity(0.45)

                    // 원 밖 네 모서리 히트존(남는 사각). 분기 원 사등분 아님.
                    cornerZone(active: cornerHold == .zoomIn)
                        .frame(width: geo.size.width * 0.42, height: geo.size.height * 0.42)
                        .position(x: geo.size.width * 0.21, y: geo.size.height * 0.21)
                        .allowsHitTesting(false)
                    cornerZone(active: cornerHold == .zoomOut)
                        .frame(width: geo.size.width * 0.42, height: geo.size.height * 0.42)
                        .position(x: geo.size.width * 0.79, y: geo.size.height * 0.21)
                        .allowsHitTesting(false)
                    cornerZone(active: cornerHold == .yawLeft)
                        .frame(width: geo.size.width * 0.42, height: geo.size.height * 0.42)
                        .position(x: geo.size.width * 0.21, y: geo.size.height * 0.79)
                        .allowsHitTesting(false)
                    cornerZone(active: cornerHold == .yawRight)
                        .frame(width: geo.size.width * 0.42, height: geo.size.height * 0.42)
                        .position(x: geo.size.width * 0.79, y: geo.size.height * 0.79)
                        .allowsHitTesting(false)

                    cornerMark("줌인", active: cornerHold == .zoomIn)
                        .position(x: 8 + 22, y: 8 + 12)
                    cornerMark("줌아웃", active: cornerHold == .zoomOut)
                        .position(x: geo.size.width - 8 - 28, y: 8 + 12)
                    cornerMark("요좌", active: cornerHold == .yawLeft)
                        .position(x: 8 + 22, y: geo.size.height - 8 - 12)
                    cornerMark("요우", active: cornerHold == .yawRight)
                        .position(x: geo.size.width - 8 - 22, y: geo.size.height - 8 - 12)

                    Circle()
                        .stroke(Color.white.opacity(0.22), lineWidth: 1.5)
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
            .layoutPriority(2)
        }
    }

    private var statusRow: some View {
        HStack(spacing: 6) {
            Text(slot.driveKind == .osmoBle ? slot.osmoPairLine : slot.driveStatusTitle)
                .font(.caption.weight(.bold))
                .foregroundStyle(padReady
                                 ? Color(red: 0.35, green: 0.85, blue: 0.45)
                                 : .secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
            speedTierBar
        }
    }

    /// 홈 크게 · 패닉 · 모드. 칸마다 같은 자리(PTZ는 모드 비활성 표시).
    private var actionRow: some View {
        HStack(spacing: 8) {
            Button {
                slot.recenter()
            } label: {
                Text("홈")
                    .font(.title3.weight(.bold))
                    .frame(minWidth: 72, minHeight: 44)
                    .padding(.horizontal, 10)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(slot.driveKind == .previewOnly)

            Button {
                slot.panicStop()
            } label: {
                Text("패닉")
                    .font(.subheadline.weight(.bold))
                    .frame(minWidth: 56, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .tint(.red)
            .controlSize(.large)
            .disabled(slot.driveKind == .previewOnly)

            VStack(alignment: .leading, spacing: 4) {
                Text(actionPathLabel)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                HStack(spacing: 4) {
                    modeButton(0, "Lock")
                    modeButton(1, "Follow")
                    modeButton(2, "FPV")
                }
                .disabled(slot.driveKind == .viscaPtz || slot.driveKind == .previewOnly)
                .opacity(slot.driveKind == .viscaPtz || slot.driveKind == .previewOnly ? 0.35 : 1)
            }
            Spacer(minLength: 0)
        }
    }

    private var actionPathLabel: String {
        switch slot.driveKind {
        case .osmoBle: return "BLE"
        case .cameraTcp: return "WiFi"
        case .viscaPtz: return "PTZ"
        case .previewOnly: return "미리보기"
        }
    }

    private func cornerZone(active: Bool) -> some View {
        RoundedRectangle(cornerRadius: 8)
            .fill(active ? Color.cyan.opacity(0.18) : Color.white.opacity(0.04))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(active ? Color.cyan.opacity(0.55) : Color.white.opacity(0.12), lineWidth: 1)
            )
    }

    private func cornerMark(_ title: String, active: Bool) -> some View {
        Text(title)
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(active ? Color.cyan : Color.white.opacity(0.78))
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.black.opacity(0.45))
            )
            .allowsHitTesting(false)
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
                    yaw = 0
                    zoom = 0
                    let nx = max(-1, min(1, value.translation.width / max(stickReach, 1)))
                    let ny = max(-1, min(1, -value.translation.height / max(stickReach, 1)))
                    pan = nx
                    tilt = ny
                    emitAxes()
                } else {
                    pan = 0
                    tilt = 0
                    let hit = corner(at: value.location, size: size, circleR: circleR)
                        ?? corner(at: start, size: size, circleR: circleR)
                    applyCorner(hit)
                }
            }
            .onEnded { _ in
                pan = 0
                tilt = 0
                yaw = 0
                zoom = 0
                cornerHold = nil
                slot.deadman()
            }
    }

    private func corner(at point: CGPoint, size: CGSize, circleR: CGFloat) -> CornerAxis? {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let dx = point.x - center.x
        let dy = point.y - center.y
        if (dx * dx + dy * dy) <= (circleR * circleR) { return nil }
        let left = point.x < center.x
        let top = point.y < center.y
        if top && left { return .zoomIn }
        if top && !left { return .zoomOut }
        if !top && left { return .yawLeft }
        return .yawRight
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
            .controlSize(.regular)
    }
}
