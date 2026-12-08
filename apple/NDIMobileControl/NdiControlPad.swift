import SwiftUI

/// 스크린샷 맞춤: 고정/팔로우/FPV·추적 · 원형 눈금패드+세로줌 · 속도·원점·가로세로·정지.
struct NdiControlPad: View {
    @ObservedObject var slot: NdiControlSlotModel
    @ObservedObject private var ble: PhoneCamBleGimbal
    @ObservedObject private var session: PhoneCamSession
    var uiLocked: Bool
    @State private var pan: Double = 0
    @State private var tilt: Double = 0
    @State private var zoomHold: Int = 0 // -1 / 0 / +1
    @State private var zoomTimer: Timer?

    init(slot: NdiControlSlotModel, uiLocked: Bool) {
        self.slot = slot
        self.uiLocked = uiLocked
        self._ble = ObservedObject(wrappedValue: slot.session.ble)
        self._session = ObservedObject(wrappedValue: slot.session)
    }

    private let ink = Color(red: 0.93, green: 0.94, blue: 0.95)
    private let accent = Color(red: 0.22, green: 0.48, blue: 0.95)
    private let stopRed = Color(red: 0.78, green: 0.22, blue: 0.22)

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
        !uiLocked && (slot.driveKind == .osmoBle || slot.driveKind == .cameraTcp)
    }

    var body: some View {
        VStack(spacing: 6) {
            modeRow
                .padding(.horizontal, 8)
                .padding(.top, 6)

            HStack(spacing: 8) {
                radarPad
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                zoomColumn
                    .frame(width: 44)
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            bottomBar
                .padding(.horizontal, 8)
                .padding(.bottom, 6)
        }
        .onDisappear { stopZoomHold() }
    }

    // MARK: - 모드 · 추적

    private var modeRow: some View {
        HStack(spacing: 6) {
            HStack(spacing: 0) {
                modeButton(0, "고정")
                modeButton(1, "팔로우")
                modeButton(2, "FPV")
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.12), lineWidth: 1))
            .opacity(osmoActionsEnabled ? 1 : 0.4)
            .disabled(!osmoActionsEnabled)

            Spacer(minLength: 4)

            Button {
                slot.toggleSubjectTracking()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "viewfinder")
                        .font(.system(size: 11, weight: .bold))
                    Text("피사체 추적")
                        .font(.system(size: 11, weight: .bold))
                }
                .foregroundStyle(session.subjectTracking ? Color.white : ink)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(session.subjectTracking
                              ? Color(red: 0.18, green: 0.62, blue: 0.38)
                              : Color.white.opacity(0.08))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(session.subjectTracking
                                ? Color.clear
                                : Color.white.opacity(0.18), lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            .opacity(osmoActionsEnabled ? 1 : 0.4)
            .disabled(!osmoActionsEnabled)
        }
    }

    private func modeButton(_ mode: Int, _ title: String) -> some View {
        let on = session.selectedMode == mode && !session.subjectTracking
        return Button(title) { slot.setMode(mode) }
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(on ? Color.white : ink.opacity(0.85))
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(on ? accent : Color.white.opacity(0.06))
    }

    // MARK: - 레이더 원형 패드

    private var radarPad: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let circleR = side * 0.46
            let stickReach = circleR * 0.78
            let cx = geo.size.width * 0.5
            let cy = geo.size.height * 0.5
            ZStack {
                Color.black.opacity(0.35)
                    .clipShape(RoundedRectangle(cornerRadius: 8))

                // 동심원
                ForEach([0.33, 0.66, 1.0], id: \.self) { t in
                    Circle()
                        .stroke(Color.white.opacity(t == 1.0 ? 0.28 : 0.12), lineWidth: t == 1.0 ? 1.5 : 1)
                        .frame(width: circleR * 2 * t, height: circleR * 2 * t)
                        .position(x: cx, y: cy)
                        .allowsHitTesting(false)
                }

                Path { p in
                    p.move(to: CGPoint(x: cx - stickReach, y: cy))
                    p.addLine(to: CGPoint(x: cx + stickReach, y: cy))
                    p.move(to: CGPoint(x: cx, y: cy - stickReach))
                    p.addLine(to: CGPoint(x: cx, y: cy + stickReach))
                }
                .stroke(Color.white.opacity(0.16), lineWidth: 1)
                .allowsHitTesting(false)

                Circle()
                    .fill(Color.white.opacity(padReady ? 0.95 : 0.45))
                    .frame(width: 26, height: 26)
                    .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                    .position(x: cx + pan * stickReach, y: cy - tilt * stickReach)
                    .allowsHitTesting(false)

                Color.clear
                    .contentShape(Rectangle())
                    .gesture(padGesture(size: geo.size, circleR: circleR, stickReach: stickReach))
                    .disabled(uiLocked || slot.driveKind == .previewOnly)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    // MARK: - 세로 줌

    private var zoomColumn: some View {
        VStack(spacing: 4) {
            Text("줌")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.secondary)
            zoomHoldButton("+", dir: 1)
            Text(String(format: "%.1fx", slot.zoomFactor))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(ink)
                .frame(maxHeight: .infinity)
            zoomHoldButton("−", dir: -1)
        }
        .padding(.vertical, 4)
        .frame(maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.black.opacity(0.35))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.12), lineWidth: 1))
        )
        .opacity(uiLocked || slot.driveKind == .previewOnly ? 0.4 : 1)
        .disabled(uiLocked || slot.driveKind == .previewOnly)
    }

    private func zoomHoldButton(_ title: String, dir: Int) -> some View {
        Text(title)
            .font(.system(size: 16, weight: .bold))
            .foregroundStyle(zoomHold == dir ? accent : ink)
            .frame(width: 36, height: 28)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in startZoomHold(dir) }
                    .onEnded { _ in stopZoomHold() }
            )
    }

    private func startZoomHold(_ dir: Int) {
        guard zoomHold != dir else { return }
        zoomHold = dir
        slot.nudgeZoom(delta: Float(dir) * 0.08)
        zoomTimer?.invalidate()
        zoomTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { _ in
            Task { @MainActor in
                slot.nudgeZoom(delta: Float(dir) * 0.08)
            }
        }
    }

    private func stopZoomHold() {
        zoomHold = 0
        zoomTimer?.invalidate()
        zoomTimer = nil
        if slot.driveKind == .viscaPtz {
            slot.deadman()
        }
    }

    // MARK: - 하단 바

    private var bottomBar: some View {
        HStack(spacing: 6) {
            HStack(spacing: 0) {
                ForEach([(0, "느림"), (1, "보통"), (2, "빠름")], id: \.0) { tier, title in
                    Button(title) { slot.setSpeedTier(tier) }
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(slot.speedTier == tier ? Color.white : ink.opacity(0.85))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 7)
                        .background(slot.speedTier == tier ? accent : Color.clear)
                }
            }
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.12), lineWidth: 1))
            .disabled(uiLocked)

            Spacer(minLength: 2)

            bottomChip(title: "원점", system: "arrow.counterclockwise") {
                slot.recenter()
            }
            bottomChip(title: "가로/세로", system: "rectangle.landscape.rotate") {
                slot.togglePortrait()
            }
            Button {
                slot.panicStop()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "stop.circle.fill")
                        .font(.system(size: 11, weight: .bold))
                    Text("정지")
                        .font(.system(size: 10, weight: .bold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 6).fill(stopRed))
            }
            .buttonStyle(.plain)
            .disabled(slot.driveKind == .previewOnly)
        }
    }

    private func bottomChip(title: String, system: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: system)
                    .font(.system(size: 10, weight: .bold))
                Text(title)
                    .font(.system(size: 10, weight: .bold))
            }
            .foregroundStyle(ink)
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.14), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(uiLocked || slot.driveKind == .previewOnly)
        .opacity(uiLocked || slot.driveKind == .previewOnly ? 0.4 : 1)
    }

    // MARK: - 제스처

    private func padGesture(size: CGSize, circleR: CGFloat, stickReach: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let dx = value.location.x - center.x
                let dy = value.location.y - center.y
                let dist = sqrt(dx * dx + dy * dy)
                let scale = dist > stickReach && stickReach > 0 ? stickReach / dist : 1
                pan = Double((dx * scale) / max(stickReach, 1))
                tilt = Double((-dy * scale) / max(stickReach, 1))
                pan = max(-1, min(1, pan))
                tilt = max(-1, min(1, tilt))
                emitAxes()
            }
            .onEnded { _ in
                pan = 0
                tilt = 0
                slot.deadman()
            }
    }

    private func emitAxes() {
        slot.setAxes(
            pan: Float(pan) * speed,
            tilt: Float(tilt) * speed,
            yaw: 0,
            zoom: 0
        )
    }
}
