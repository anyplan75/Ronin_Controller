import SwiftUI

/// 상위가 남긴 사각에만 원 맞춤(임의 확대 금지). 원 밖 네 모서리=줌인/줌아웃/요좌/요우.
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
        VStack(spacing: 3) {
            // 조작 크롬은 한 줄·작게. 남는 높이 전부 사각→원.
            chromeRow
                .padding(.horizontal, 4)
                .fixedSize(horizontal: false, vertical: true)

            GeometryReader { geo in
                // 지름 = min(w,h). 남는 사각에 맞춤. 키우지 않음.
                let circleR = min(geo.size.width, geo.size.height) * 0.5
                let stickReach = circleR * 0.82
                ZStack {
                    Color.black.opacity(0.45)

                    // 한글 라벨 없음 · 아이콘만(줌인/줌아웃/요좌/요우).
                    cornerIcon("plus.magnifyingglass", active: cornerHold == .zoomIn)
                        .position(x: 10 + 14, y: 8 + 12)
                    cornerIcon("minus.magnifyingglass", active: cornerHold == .zoomOut)
                        .position(x: geo.size.width - 10 - 14, y: 8 + 12)
                    cornerIcon("arrow.counterclockwise", active: cornerHold == .yawLeft)
                        .position(x: 10 + 14, y: geo.size.height - 8 - 12)
                    cornerIcon("arrow.clockwise", active: cornerHold == .yawRight)
                        .position(x: geo.size.width - 10 - 14, y: geo.size.height - 8 - 12)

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
                        .frame(width: 26, height: 26)
                        .offset(x: pan * stickReach, y: -tilt * stickReach)
                }
                .contentShape(Rectangle())
                .gesture(padGesture(size: geo.size, circleR: circleR, stickReach: stickReach))
                .frame(width: geo.size.width, height: geo.size.height)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// 상태·속도·홈·패닉·모드 — 한 줄 컴팩트(미리보기 자리 안 뺏음).
    private var chromeRow: some View {
        HStack(spacing: 4) {
            Text(slot.driveKind == .osmoBle ? slot.osmoPairLine : slot.driveStatusTitle)
                .font(.caption2.weight(.bold))
                .foregroundStyle(padReady
                                 ? Color(red: 0.35, green: 0.85, blue: 0.45)
                                 : .secondary)
                .lineLimit(1)
                .frame(maxWidth: 90, alignment: .leading)

            speedTierBar

            Button("홈") { slot.recenter() }
                .font(.caption.weight(.bold))
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
                .disabled(slot.driveKind == .previewOnly)

            Button("패닉") { slot.panicStop() }
                .font(.caption2.weight(.bold))
                .buttonStyle(.bordered)
                .tint(.red)
                .controlSize(.mini)
                .disabled(slot.driveKind == .previewOnly)

            Text(actionPathLabel)
                .font(.caption2)
                .foregroundStyle(.secondary)
            HStack(spacing: 2) {
                modeButton(0, "L")
                modeButton(1, "F")
                modeButton(2, "P")
            }
            .disabled(slot.driveKind == .viscaPtz || slot.driveKind == .previewOnly)
            .opacity(slot.driveKind == .viscaPtz || slot.driveKind == .previewOnly ? 0.35 : 1)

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

    private func cornerIcon(_ systemName: String, active: Bool) -> some View {
        Image(systemName: systemName)
            .font(.system(size: 16, weight: .bold))
            .foregroundStyle(active ? Color.cyan : Color.white.opacity(0.78))
            .frame(width: 28, height: 28)
            .background(
                Circle()
                    .fill(Color.black.opacity(0.4))
            )
            .allowsHitTesting(false)
            .accessibilityHidden(true)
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
                    .font(.system(size: 9, weight: .bold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 3)
                    .background(slot.speedTier == tier ? Color.white.opacity(0.22) : Color.clear)
            }
        }
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 5))
    }

    private func modeButton(_ mode: Int, _ title: String) -> some View {
        Button(title) { slot.setMode(mode) }
            .font(.caption2.weight(.bold))
            .buttonStyle(.bordered)
            .tint(slot.session.selectedMode == mode ? .accentColor : .gray)
            .controlSize(.mini)
    }
}
