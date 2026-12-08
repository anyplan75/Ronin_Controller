import SwiftUI

/// 플랫 다크: 고정/팔로우/FPV·추적 · 원형 눈금패드+줌 페이더 · 속도·원점·가로세로·정지.
struct NdiControlPad: View {
    @ObservedObject var slot: NdiControlSlotModel
    @ObservedObject private var ble: PhoneCamBleGimbal
    @ObservedObject private var session: PhoneCamSession
    var uiLocked: Bool
    @State private var pan: Double = 0
    @State private var tilt: Double = 0

    init(slot: NdiControlSlotModel, uiLocked: Bool) {
        self.slot = slot
        self.uiLocked = uiLocked
        self._ble = ObservedObject(wrappedValue: slot.session.ble)
        self._session = ObservedObject(wrappedValue: slot.session)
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
        !uiLocked && (slot.driveKind == .osmoBle || slot.driveKind == .cameraTcp)
    }

    var body: some View {
        VStack(spacing: 8) {
            modeRow
                .padding(.horizontal, 8)
                .padding(.top, 8)

            HStack(spacing: 10) {
                radarPad
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                zoomFader
                    .frame(width: 48)
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            bottomBar
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
        }
    }

    // MARK: - 모드 · 추적

    private var modeRow: some View {
        HStack(spacing: 6) {
            HStack(spacing: 0) {
                modeButton(0, "고정")
                modeButton(1, "팔로우")
                modeButton(2, "FPV")
            }
            .clipShape(RoundedRectangle(cornerRadius: NdiControlTheme.radiusControl))
            .opacity(osmoActionsEnabled ? 1 : 0.4)
            .disabled(!osmoActionsEnabled)

            Spacer(minLength: 4)

            Button {
                slot.toggleSubjectTracking()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "viewfinder")
                        .font(.system(size: 13, weight: .bold))
                    Text("피사체 추적")
                        .font(.system(size: 13, weight: .bold))
                }
                .foregroundStyle(NdiControlTheme.ink)
                .frame(height: NdiControlTheme.buttonH)
                .padding(.horizontal, 12)
                .background(
                    RoundedRectangle(cornerRadius: NdiControlTheme.radiusControl)
                        .fill(session.subjectTracking ? NdiControlTheme.live : NdiControlTheme.chip)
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
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(NdiControlTheme.ink)
            .frame(height: NdiControlTheme.buttonH)
            .padding(.horizontal, 12)
            .background(NdiControlTheme.segmentFill(on: on))
    }

    // MARK: - 원형 눈금 패드 (섀도우 없음)

    private var radarPad: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let circleR = side * 0.46
            let stickReach = circleR * 0.78
            let cx = geo.size.width * 0.5
            let cy = geo.size.height * 0.5
            ZStack {
                RoundedRectangle(cornerRadius: NdiControlTheme.radiusCard)
                    .fill(NdiControlTheme.canvas)

                ForEach([0.33, 0.66, 1.0], id: \.self) { t in
                    Circle()
                        .stroke(Color.white.opacity(t == 1.0 ? 0.28 : 0.12), lineWidth: 1)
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
                    .position(x: cx + pan * stickReach, y: cy - tilt * stickReach)
                    .allowsHitTesting(false)

                Color.clear
                    .contentShape(Rectangle())
                    .gesture(padGesture(size: geo.size, stickReach: stickReach))
                    .disabled(uiLocked || slot.driveKind == .previewOnly)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    // MARK: - 세로 줌 페이더

    private var zoomFader: some View {
        VStack(spacing: 6) {
            Text("줌")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(NdiControlTheme.inkDim)
            Text("+")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(NdiControlTheme.ink)
            GeometryReader { geo in
                let trackH = geo.size.height
                let t = CGFloat((slot.zoomFactor - 1) / 5) // 1…6 → 0…1
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(NdiControlTheme.chip)
                    RoundedRectangle(cornerRadius: 3)
                        .fill(NdiControlTheme.accent)
                        .frame(height: max(8, trackH * t))
                    RoundedRectangle(cornerRadius: 3)
                        .fill(NdiControlTheme.ink)
                        .frame(width: 28, height: 10)
                        .offset(y: -(trackH * t) + 5)
                }
                .frame(width: 16)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let y = min(max(0, value.location.y), trackH)
                            let ratio = 1 - (y / max(trackH, 1))
                            let z = Float(1 + ratio * 5)
                            slot.zoomFactor = max(1, min(6, z))
                            slot.applyZoomFactor()
                        }
                )
            }
            Text(String(format: "%.1fx", slot.zoomFactor))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(NdiControlTheme.ink)
            Text("−")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(NdiControlTheme.ink)
        }
        .padding(.vertical, 6)
        .frame(maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: NdiControlTheme.radiusCard)
                .fill(NdiControlTheme.canvas)
        )
        .opacity(uiLocked || slot.driveKind == .previewOnly ? 0.4 : 1)
        .disabled(uiLocked || slot.driveKind == .previewOnly)
    }

    // MARK: - 하단 바

    private var bottomBar: some View {
        HStack(spacing: 6) {
            HStack(spacing: 0) {
                ForEach([(0, "느림"), (1, "보통"), (2, "빠름")], id: \.0) { tier, title in
                    Button(title) { slot.setSpeedTier(tier) }
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(NdiControlTheme.ink)
                        .frame(height: NdiControlTheme.buttonH)
                        .padding(.horizontal, 10)
                        .background(NdiControlTheme.segmentFill(on: slot.speedTier == tier))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: NdiControlTheme.radiusControl))
            .disabled(uiLocked)

            Spacer(minLength: 2)

            NdiControlTheme.flatButton(
                title: "원점",
                system: "arrow.counterclockwise",
                fill: NdiControlTheme.chip
            ) {
                slot.recenter()
            }
            .disabled(uiLocked || slot.driveKind == .previewOnly)
            .opacity(uiLocked || slot.driveKind == .previewOnly ? 0.4 : 1)

            NdiControlTheme.flatButton(
                title: "가로/세로",
                system: "rectangle.landscape.rotate",
                fill: NdiControlTheme.chip
            ) {
                slot.togglePortrait()
            }
            .disabled(uiLocked || slot.driveKind == .previewOnly)
            .opacity(uiLocked || slot.driveKind == .previewOnly ? 0.4 : 1)

            NdiControlTheme.flatButton(
                title: "정지",
                system: "stop.circle.fill",
                fill: NdiControlTheme.stop,
                ink: .white
            ) {
                slot.panicStop()
            }
            .disabled(slot.driveKind == .previewOnly)
        }
    }

    // MARK: - 제스처

    private func padGesture(size: CGSize, stickReach: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let dx = value.location.x - center.x
                let dy = value.location.y - center.y
                let dist = sqrt(dx * dx + dy * dy)
                let scale = dist > stickReach && stickReach > 0 ? stickReach / dist : 1
                pan = max(-1, min(1, Double((dx * scale) / max(stickReach, 1))))
                tilt = max(-1, min(1, Double((-dy * scale) / max(stickReach, 1))))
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
