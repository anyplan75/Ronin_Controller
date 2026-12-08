import SwiftUI

/// 목표 이미지: 고정/팔로우/FPV·피사체추적 · 원형 눈금패드+줌페이더 · 속도·원점·가로/세로·정지.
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

            HStack(alignment: .center, spacing: 10) {
                radarPad
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                zoomFader
                    .frame(width: 52)
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            bottomBar
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
        }
    }

    private var modeRow: some View {
        HStack(spacing: 6) {
            HStack(spacing: 0) {
                modeButton(0, "고정")
                modeButton(1, "팔로우")
                modeButton(2, "FPV")
            }
            .clipShape(RoundedRectangle(cornerRadius: NdiControlTheme.radiusControl))
            .opacity(osmoActionsEnabled ? 1 : 0.45)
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
            .opacity(osmoActionsEnabled ? 1 : 0.45)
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

                ForEach([0.34, 0.67, 1.0], id: \.self) { t in
                    Circle()
                        .stroke(Color.white.opacity(t == 1.0 ? 0.30 : 0.14), lineWidth: 1)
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
                .stroke(Color.white.opacity(0.18), lineWidth: 1)
                .allowsHitTesting(false)

                Circle()
                    .fill(padReady ? NdiControlTheme.ink : NdiControlTheme.inkDim)
                    .frame(width: 28, height: 28)
                    .position(x: cx + pan * stickReach, y: cy - tilt * stickReach)
                    .allowsHitTesting(false)

                Color.clear
                    .contentShape(Rectangle())
                    .gesture(padGesture(size: geo.size, stickReach: stickReach))
                    .disabled(uiLocked || slot.driveKind == .previewOnly)
            }
        }
    }

    /// 목업: 위 + · 트랙 · 1.0x · 아래 −
    private var zoomFader: some View {
        VStack(spacing: 4) {
            Text("줌")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(NdiControlTheme.inkDim)
            Text("+")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(NdiControlTheme.ink)
                .frame(height: 24)
                .contentShape(Rectangle())
                .onTapGesture { slot.nudgeZoom(delta: 0.1) }

            GeometryReader { geo in
                let trackH = max(geo.size.height, 1)
                let t = CGFloat((slot.zoomFactor - 1) / 5)
                let knobY = trackH * (1 - t)
                ZStack {
                    Capsule()
                        .fill(NdiControlTheme.chip)
                        .frame(width: 10, height: trackH)
                    Capsule()
                        .fill(NdiControlTheme.accent)
                        .frame(width: 10, height: max(10, trackH * t))
                        .frame(maxHeight: .infinity, alignment: .bottom)
                    Circle()
                        .fill(NdiControlTheme.ink)
                        .frame(width: 18, height: 18)
                        .position(x: geo.size.width / 2, y: knobY)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let y = min(max(0, value.location.y), trackH)
                            let ratio = 1 - (y / trackH)
                            slot.zoomFactor = max(1, min(6, Float(1 + ratio * 5)))
                            slot.applyZoomFactor()
                        }
                )
            }

            Text(String(format: "%.1fx", slot.zoomFactor))
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(NdiControlTheme.ink)
                .frame(height: 18)
            Text("−")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(NdiControlTheme.ink)
                .frame(height: 24)
                .contentShape(Rectangle())
                .onTapGesture { slot.nudgeZoom(delta: -0.1) }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 4)
        .frame(maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: NdiControlTheme.radiusCard)
                .fill(NdiControlTheme.canvas)
        )
        .opacity(uiLocked || slot.driveKind == .previewOnly ? 0.4 : 1)
        .disabled(uiLocked || slot.driveKind == .previewOnly)
    }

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
            ) { slot.recenter() }
            .disabled(uiLocked || slot.driveKind == .previewOnly)
            .opacity(uiLocked || slot.driveKind == .previewOnly ? 0.4 : 1)

            NdiControlTheme.flatButton(
                title: "가로/세로",
                system: "rectangle.landscape.rotate",
                fill: NdiControlTheme.chip
            ) { slot.togglePortrait() }
            .disabled(uiLocked || slot.driveKind == .previewOnly)
            .opacity(uiLocked || slot.driveKind == .previewOnly ? 0.4 : 1)

            NdiControlTheme.flatButton(
                title: "정지",
                system: "stop.circle.fill",
                fill: NdiControlTheme.stop,
                ink: .white
            ) { slot.panicStop() }
            .disabled(slot.driveKind == .previewOnly)
        }
    }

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
                slot.setAxes(pan: Float(pan) * speed, tilt: Float(tilt) * speed, yaw: 0, zoom: 0)
            }
            .onEnded { _ in
                pan = 0
                tilt = 0
                slot.deadman()
            }
    }
}
