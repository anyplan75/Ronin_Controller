import SwiftUI

/// 남는 사각에 원(지름=min의 2/3, 확대 금지) + 코너 줌/요 아이콘 + 오즈모 버튼.
struct NdiControlPad: View {
    @ObservedObject var slot: NdiControlSlotModel
    @ObservedObject private var ble: PhoneCamBleGimbal
    @ObservedObject private var session: PhoneCamSession
    @State private var pan: Double = 0
    @State private var tilt: Double = 0
    @State private var yaw: Double = 0
    @State private var zoom: Double = 0
    @State private var cornerHold: CornerAxis?

    init(slot: NdiControlSlotModel) {
        self.slot = slot
        self._ble = ObservedObject(wrappedValue: slot.session.ble)
        self._session = ObservedObject(wrappedValue: slot.session)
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

    private var osmoActionsEnabled: Bool {
        slot.driveKind == .osmoBle || slot.driveKind == .cameraTcp
    }

    var body: some View {
        VStack(spacing: 3) {
            // 상태만 한 줄. 조작 버튼은 원 밖 남은 사각에 둠.
            statusRow
                .padding(.horizontal, 4)
                .fixedSize(horizontal: false, vertical: true)

            GeometryReader { geo in
                // 원 확대 금지: 지름 = min(w,h) × 2/3 → 반지름 = min/3.
                let side = min(geo.size.width, geo.size.height)
                let circleR = side * (1.0 / 3.0)
                let stickReach = circleR * 0.82
                let cx = geo.size.width * 0.5
                let cy = geo.size.height * 0.5
                ZStack {
                    Color.black.opacity(0.45)

                    // 스틱·코너 제스처(아래). 오즈모 버튼은 위에 올려 탭 선점.
                    Color.clear
                        .contentShape(Rectangle())
                        .gesture(padGesture(size: geo.size, circleR: circleR, stickReach: stickReach))

                    Circle()
                        .stroke(Color.white.opacity(0.22), lineWidth: 1.5)
                        .frame(width: circleR * 2, height: circleR * 2)
                        .position(x: cx, y: cy)
                        .allowsHitTesting(false)
                    Path { p in
                        p.move(to: CGPoint(x: cx - stickReach, y: cy))
                        p.addLine(to: CGPoint(x: cx + stickReach, y: cy))
                        p.move(to: CGPoint(x: cx, y: cy - stickReach))
                        p.addLine(to: CGPoint(x: cx, y: cy + stickReach))
                    }
                    .stroke(Color.white.opacity(0.1), lineWidth: 1)
                    .allowsHitTesting(false)

                    Circle()
                        .fill(Color.white.opacity(0.92))
                        .frame(width: 22, height: 22)
                        .position(x: cx + pan * stickReach, y: cy - tilt * stickReach)
                        .allowsHitTesting(false)

                    // 코너 줌/요 아이콘 유지.
                    cornerIcon("plus.magnifyingglass", active: cornerHold == .zoomIn)
                        .position(x: 10 + 14, y: 8 + 12)
                    cornerIcon("minus.magnifyingglass", active: cornerHold == .zoomOut)
                        .position(x: geo.size.width - 10 - 14, y: 8 + 12)
                    cornerIcon("arrow.counterclockwise", active: cornerHold == .yawLeft)
                        .position(x: 10 + 14, y: geo.size.height - 8 - 12)
                    cornerIcon("arrow.clockwise", active: cornerHold == .yawRight)
                        .position(x: geo.size.width - 10 - 14, y: geo.size.height - 8 - 12)

                    // 위쪽 남은 띠: Lock / Follow / FPV
                    modeCluster
                        .position(x: cx, y: max(22, cy - circleR - 18))

                    // 왼쪽 남은 띠: 홈 · 패닉
                    VStack(spacing: 6) {
                        leftoverButton("홈", tint: .accentColor, prominent: true) {
                            slot.recenter()
                        }
                        leftoverButton("패닉", tint: .red, prominent: false) {
                            slot.panicStop()
                        }
                    }
                    .position(x: max(36, cx - circleR - 34), y: cy)

                    // 오른쪽 남은 띠: 추적 · 스틸(미모 후보)
                    VStack(spacing: 6) {
                        leftoverButton(
                            session.subjectTracking ? "추적ON" : "추적",
                            tint: session.subjectTracking ? Color.cyan : .accentColor,
                            prominent: session.subjectTracking
                        ) {
                            slot.toggleSubjectTracking()
                        }
                        leftoverButton("스틸", tint: .gray, prominent: false) {
                            slot.captureStill()
                        }
                    }
                    .position(x: min(geo.size.width - 36, cx + circleR + 34), y: cy)
                    .opacity(osmoActionsEnabled ? 1 : 0.35)
                    .disabled(!osmoActionsEnabled)

                    // 아래쪽 남은 띠: 속도 3단
                    speedTierBar
                        .position(x: cx, y: min(geo.size.height - 18, cy + circleR + 18))
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var statusRow: some View {
        HStack(spacing: 6) {
            Text(padStatusLine)
                .font(.caption2.weight(.bold))
                .foregroundStyle(padReady
                                 ? Color(red: 0.35, green: 0.85, blue: 0.45)
                                 : .secondary)
                .lineLimit(1)
            Text(actionPathLabel)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
    }

    private var padStatusLine: String {
        switch slot.driveKind {
        case .osmoBle: return slot.osmoPairLine
        case .cameraTcp: return slot.session.wifiOsmoLine
        default: return slot.driveStatusTitle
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

    private var modeCluster: some View {
        HStack(spacing: 4) {
            modeButton(0, "L")
            modeButton(1, "F")
            modeButton(2, "P")
        }
        .opacity(osmoActionsEnabled ? 1 : 0.35)
        .disabled(!osmoActionsEnabled)
    }

    private func leftoverButton(_ title: String, tint: Color, prominent: Bool, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.system(size: 11, weight: .bold))
            .buttonStyle(.borderedProminent)
            .tint(tint)
            .controlSize(.mini)
            .opacity(prominent ? 1 : 0.92)
            .disabled(slot.driveKind == .previewOnly)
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
                    // 버튼 영역은 Button이 선점. 여기선 코너(원 밖 사분면)만.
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
        // 모서리 근처만 코너로 인정(중앙 띠 버튼과 겹침 줄임).
        let edgeX = min(point.x, size.width - point.x)
        let edgeY = min(point.y, size.height - point.y)
        if edgeX > 56 && edgeY > 40 { return nil }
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
        .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.white.opacity(0.15), lineWidth: 1))
    }

    private func modeButton(_ mode: Int, _ title: String) -> some View {
        Button(title) { slot.setMode(mode) }
            .font(.caption2.weight(.bold))
            .buttonStyle(.bordered)
            .tint(session.selectedMode == mode ? .accentColor : .gray)
            .controlSize(.mini)
    }
}
