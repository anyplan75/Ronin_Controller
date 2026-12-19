import SwiftUI

/// Control25 기준: 모드 · 원형 레이더 패드 + 세로 줌 · 하단 속도|추적|홈|스틸·REC.
/// leftover: 위=요. 모서리 위=요 회전 · 아래=팬 화살표(큼). 정지 버튼 없음.
struct NdiControlPad: View {
    @ObservedObject var slot: NdiControlSlotModel
    @ObservedObject private var ble: PhoneCamBleGimbal
    @ObservedObject private var session: PhoneCamSession
    @Environment(\.ndiControlLayoutChrome) private var chrome
    @State private var pan: Double = 0
    @State private var tilt: Double = 0
    @State private var yaw: Double = 0
    @State private var zoom: Double = 0
    @State private var cornerHold: CornerAxis?
    @State private var stripHold: StripAxis?
    @State private var zoomHold: Int = 0
    @State private var zoomTimer: Timer?

    private var isPhone: Bool { chrome.isPhonePortrait }

    init(slot: NdiControlSlotModel) {
        self.slot = slot
        self._ble = ObservedObject(wrappedValue: slot.session.ble)
        self._session = ObservedObject(wrappedValue: slot.session)
    }

    private enum CornerAxis {
        case yawLeft, yawRight, panLeft, panRight
    }

    private enum StripAxis {
        case yaw
    }

    /// 팬 화살표·요 회전 아이콘(28의 ⅔ ≈ 19).
    private let cornerIconSize: CGFloat = 19

    private let ink = Color(red: 0.93, green: 0.94, blue: 0.95)
    private let accent = Color(red: 0.22, green: 0.48, blue: 0.95)
    private let stopRed = Color(red: 0.78, green: 0.22, blue: 0.22)
    /// REC 대기 색(#EF4444).
    private let recRed = Color(red: 239 / 255, green: 68 / 255, blue: 68 / 255)

    /// 비-Osmo(PTZ 등) 단 배율.
    private func nonOsmoAmount(_ tier: Int) -> Float {
        switch tier {
        case 0: return 0.35
        case 2: return 1.0
        default: return 0.65
        }
    }

    /// raw 축에 편향 곡선×단 천장 적용. Osmo=OsmoStickSpeed, 그 외=기존 배율.
    /// 줌(motion=false)은 기종 무관 줌 표 — 짐벌 조이스틱 속도와 상관없는 Camera 디지털 줌.
    private func scaledAxis(_ raw: Double, motion: Bool = true) -> Float {
        let osmo = slot.driveKind == .osmoBle || slot.driveKind == .cameraTcp
        if osmo {
            return motion
                ? OsmoStickSpeed.scale(tier: slot.speedTier, raw: Float(raw), kind: slot.osmoKind)
                : OsmoStickSpeed.scaleZoom(tier: slot.speedTier, raw: Float(raw))
        }
        return Float(raw) * nonOsmoAmount(slot.speedTier)
    }

    private var padReady: Bool {
        // Osmo=로컬 BLE 또는 폰캠 TCP 경유(Camera에 Osmo 붙은 경우).
        slot.driveStatusReady
    }

    /// 피사체 추적 버튼. PTZ는 IP만 있으면 ON(미리보기 없어도 활성화 — 프레임 오면 Vision).
    private var trackActionsEnabled: Bool {
        switch slot.driveKind {
        case .viscaPtz:
            return slot.driveStatusReady
        case .osmoBle, .cameraTcp:
            return true
        case .previewOnly:
            return false
        }
    }

    var body: some View {
        VStack(spacing: isPhone ? 4 : 6) {
            // 아이폰: 조이스틱 ~82% + 줌 ~18%. 맥 열: 열 너비에 맞게(줌 고정 44 제거).
            GeometryReader { geo in
                let gap: CGFloat = isPhone ? 6 : 8
                let zoomShare: CGFloat = isPhone ? 0.18 : 0.14
                let zoomW = max(isPhone ? 40 : 44, min(geo.size.width * zoomShare, isPhone ? 72 : 64))
                let padW = max(0, geo.size.width - zoomW - gap)
                HStack(spacing: gap) {
                    radarPad
                        .frame(width: padW, height: geo.size.height)
                    zoomColumn(width: zoomW)
                        .frame(width: zoomW, height: geo.size.height)
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
            // 아이폰: phoneLayout 12 + 여기 8 = 화면 가장자리 ~20. 느림·홈이 끝에 붙지 않게.
            .padding(.horizontal, isPhone ? 8 : 8)
            .padding(.top, isPhone ? 2 : 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            bottomBar
                .padding(.horizontal, isPhone ? 8 : 8)
                .padding(.bottom, isPhone ? 10 : 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onDisappear { stopZoomHold() }
    }

    // MARK: - 레이더 원형 패드 (Control25) + leftover 요/팬 + 모서리 줌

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

                // 위 leftover: 요 안내. 아래 leftover: 피사체 추적.
                stripMark("요", active: stripHold == .yaw)
                    .position(x: cx, y: max(14, (cy - circleR) * 0.55))

                // 모서리 위=요 회전 아이콘 · 아래=팬 화살표(같은 큰 크기). 줌은 세로 페이더만.
                yawRotateMark(system: "arrow.counterclockwise", active: cornerHold == .yawLeft)
                    .position(x: geo.size.width * 0.08, y: geo.size.height * 0.10)
                yawRotateMark(system: "arrow.clockwise", active: cornerHold == .yawRight)
                    .position(x: geo.size.width * 0.92, y: geo.size.height * 0.10)
                panArrowMark(system: "arrowtriangle.left.fill", active: cornerHold == .panLeft)
                    .position(x: geo.size.width * 0.08, y: geo.size.height * 0.90)
                panArrowMark(system: "arrowtriangle.right.fill", active: cornerHold == .panRight)
                    .position(x: geo.size.width * 0.92, y: geo.size.height * 0.90)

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
                    .disabled(slot.driveKind == .previewOnly)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    // MARK: - 세로 줌 슬라이더 (올리고 내리기 · 단순 +/- 버튼 아님)

    private func zoomColumn(width: CGFloat) -> some View {
        GeometryReader { geo in
            let trackTop: CGFloat = isPhone ? 28 : 36
            let trackBottom = max(trackTop + 8, geo.size.height - (isPhone ? 28 : 36))
            let trackH = trackBottom - trackTop
            let t = min(1, max(0, CGFloat((slot.zoomFactor - 1) / 5)))
            let knobY = trackBottom - trackH * t
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.black.opacity(0.35))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.12), lineWidth: 1))
                VStack(spacing: 0) {
                    Text("줌")
                        .font(.system(size: isPhone ? 9 : 10, weight: .bold))
                        .foregroundStyle(.secondary)
                        .padding(.top, 6)
                    Text("+")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(ink.opacity(0.7))
                        .padding(.top, 2)
                    Spacer(minLength: 0)
                    Text(String(format: "%.1fx", slot.zoomFactor))
                        .font(.system(size: isPhone ? 9 : 10, weight: .semibold))
                        .foregroundStyle(ink)
                    Text("−")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(ink.opacity(0.7))
                        .padding(.bottom, 6)
                }
                Capsule()
                    .fill(Color.white.opacity(0.12))
                    .frame(width: 10, height: trackH)
                    .position(x: geo.size.width / 2, y: (trackTop + trackBottom) / 2)
                Capsule()
                    .fill(accent)
                    .frame(width: 10, height: max(4, trackH * t))
                    .position(
                        x: geo.size.width / 2,
                        y: trackBottom - (trackH * t) / 2
                    )
                Circle()
                    .fill(Color.white.opacity(0.95))
                    .frame(width: 18, height: 18)
                    .position(x: geo.size.width / 2, y: knobY)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let y = min(trackBottom, max(trackTop, value.location.y))
                        let ratio = 1 - (y - trackTop) / max(trackH, 1)
                        let factor = Float(1 + ratio * 5)
                        slot.applyZoomFader(factor: factor)
                    }
                    .onEnded { _ in
                        slot.endZoomFader()
                    }
            )
        }
        .frame(width: width)
        .frame(maxHeight: .infinity)
        .opacity(slot.driveKind == .previewOnly ? 0.4 : 1)
        .disabled(slot.driveKind == .previewOnly)
        .onDisappear { stopZoomHold() }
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
    // 아이폰: 2단(위 속도·추적·홈 / 아래 REC·PHOTO 큼). 맥 3열: 기존 1줄 압축.

    private var bottomBar: some View {
        Group {
            if isPhone {
                phoneBottomBar
            } else {
                ViewThatFits(in: .horizontal) {
                    bottomRow(level: 0)
                    bottomRow(level: 1)
                    bottomRow(level: 2)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// 아이폰 세로: 잘림 방지 2단. 좌우 12px는 상위 padding · 버튼이 끝에 붙지 않게.
    private var phoneBottomBar: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                speedSegment(level: 1)
                    .layoutPriority(1)
                Spacer(minLength: 4)
                trackButton(level: 1)
                homeButton(level: 1)
            }
            .frame(maxWidth: .infinity)
            HStack(spacing: 8) {
                phoneRecButton
                phonePhotoButton
            }
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity)
    }

    private var phoneRecButton: some View {
        Button { session.toggleRemoteRecord() } label: {
            Text(session.remoteRecording ? "STOP" : "REC")
                .font(.system(size: 16, weight: .bold))
                .lineLimit(1)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(session.remoteRecording ? stopRed : recRed)
                )
        }
        .buttonStyle(.plain)
    }

    private var phonePhotoButton: some View {
        Button { session.captureStill() } label: {
            Text("PHOTO")
                .font(.system(size: 16, weight: .bold))
                .lineLimit(1)
                .foregroundStyle(ink)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.12)))
        }
        .buttonStyle(.plain)
    }

    private func bottomRow(level: Int) -> some View {
        HStack(spacing: level == 0 ? 6 : 4) {
            speedSegment(level: level)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: level == 0 ? 6 : 4) {
                trackButton(level: level)
                homeButton(level: level)
            }
            .fixedSize()
            recPhotoPair(level: level)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private func speedSegment(level: Int) -> some View {
        HStack(spacing: 0) {
            ForEach([(0, "느림"), (1, "보통"), (2, "빠름")], id: \.0) { tier, title in
                Button { slot.setSpeedTier(tier) } label: {
                    Text(title)
                        .font(.system(size: level == 0 ? 13 : 12, weight: .bold))
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(slot.speedTier == tier ? Color.white : ink.opacity(0.85))
                        .padding(.horizontal, [10, 7, 5][level])
                        .padding(.vertical, 12)
                        .background(slot.speedTier == tier ? accent : Color.clear)
                }
                .buttonStyle(.plain)
            }
        }
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.12), lineWidth: 1))
        .fixedSize()
    }

    // 추적은 홈 왼쪽. 가장 좁을 때(단계 2)는 아이콘+「추적」.
    private func trackButton(level: Int) -> some View {
        Button {
            slot.toggleSubjectTracking()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "viewfinder")
                    .font(.system(size: level == 0 ? 14 : 13, weight: .bold))
                Text(level == 2 ? "추적" : "피사체 추적")
                    .font(.system(size: level == 0 ? 14 : 12, weight: .bold))
                    .lineLimit(1)
            }
            .fixedSize()
            .foregroundStyle(session.subjectTracking ? Color.white : ink)
            .padding(.horizontal, [12, 8, 6][level])
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(session.remoteTrackPhase == .locked
                          ? Color(red: 0.13, green: 0.77, blue: 0.37)
                          : (session.subjectTracking
                             ? Color.orange.opacity(0.85)
                             : Color.white.opacity(0.10)))
            )
        }
        .buttonStyle(.plain)
        .opacity(trackActionsEnabled ? 1 : 0.4)
        .disabled(!trackActionsEnabled)
    }

    private func homeButton(level: Int) -> some View {
        Button { slot.recenter() } label: {
            Text("홈")
                .font(.system(size: level == 0 ? 18 : 16, weight: .bold))
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(ink)
                .padding(.horizontal, [22, 14, 10][level])
                .padding(.vertical, level == 0 ? 16 : 14)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.14)))
        }
        .buttonStyle(.plain)
        .disabled(slot.driveKind == .previewOnly)
    }

    // Camera와 동일: REC|PHOTO 한 묶음.
    private func recPhotoPair(level: Int) -> some View {
        HStack(spacing: 2) {
            Button { session.toggleRemoteRecord() } label: {
                Text(session.remoteRecording ? "STOP" : "REC")
                    .font(.system(size: level == 0 ? 12 : 11, weight: .bold))
                    .lineLimit(1)
                    .fixedSize()
                    .foregroundStyle(.white)
                    .padding(.horizontal, [12, 8, 6][level])
                    .padding(.vertical, 12)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(session.remoteRecording ? stopRed : recRed)
                    )
            }
            .buttonStyle(.plain)

            Button { session.captureStill() } label: {
                Text("PHOTO")
                    .font(.system(size: level == 0 ? 12 : 11, weight: .bold))
                    .lineLimit(1)
                    .fixedSize()
                    .foregroundStyle(ink)
                    .padding(.horizontal, [12, 8, 6][level])
                    .padding(.vertical, 12)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.10)))
            }
            .buttonStyle(.plain)
        }
        .fixedSize()
    }

    // MARK: - 제스처

    private func yawRotateMark(system: String, active: Bool) -> some View {
        Image(systemName: system)
            .font(.system(size: cornerIconSize, weight: .bold))
            .foregroundStyle(active ? Color.cyan : Color.white.opacity(0.55))
    }

    private func panArrowMark(system: String, active: Bool) -> some View {
        Image(systemName: system)
            .font(.system(size: cornerIconSize, weight: .bold))
            .foregroundStyle(active ? Color.cyan : Color.white.opacity(0.55))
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
                    let dx = value.location.x - center.x
                    let dy = value.location.y - center.y
                    let dist = sqrt(dx * dx + dy * dy)
                    let scale = dist > stickReach && stickReach > 0 ? stickReach / dist : 1
                    pan = max(-1, min(1, Double((dx * scale) / max(stickReach, 1))))
                    tilt = max(-1, min(1, Double((-dy * scale) / max(stickReach, 1))))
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

    private func applyOutside(at point: CGPoint, size: CGSize, circleR: CGFloat, fallback: CGPoint) {
        let hit = corner(at: point, size: size, circleR: circleR)
            ?? corner(at: fallback, size: size, circleR: circleR)
        if let hit {
            stripHold = nil
            tilt = 0
            applyCorner(hit)
            return
        }
        // 아래 leftover: 팬 모서리만. (피사체 추적은 하단 바로 이동)
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        if point.y >= center.y {
            cornerHold = nil
            stripHold = nil
            return
        }
        cornerHold = nil
        zoom = 0
        tilt = 0
        let nx = max(-1, min(1, Double((point.x - center.x) / max(size.width * 0.5, 1))))
        stripHold = .yaw
        yaw = nx
        pan = 0
        emitAxes()
    }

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
        if top && left { return .yawLeft }
        if top && right { return .yawRight }
        if bottom && left { return .panLeft }
        if bottom && right { return .panRight }
        return nil
    }

    private func applyCorner(_ hit: CornerAxis?) {
        cornerHold = hit
        switch hit {
        case .yawLeft:
            yaw = -1; pan = 0; zoom = 0
        case .yawRight:
            yaw = 1; pan = 0; zoom = 0
        case .panLeft:
            pan = -1; yaw = 0; zoom = 0
        case .panRight:
            pan = 1; yaw = 0; zoom = 0
        case nil:
            yaw = 0; pan = 0; zoom = 0
        }
        emitAxes()
    }

    private func emitAxes() {
        slot.setAxes(
            pan: scaledAxis(pan),
            tilt: scaledAxis(tilt),
            yaw: scaledAxis(yaw),
            zoom: scaledAxis(zoom, motion: false)
        )
    }
}
