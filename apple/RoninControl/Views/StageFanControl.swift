import SwiftUI

/// 무대 사다리꼴·틸트에 쓰는 soft/hard 한계(도).
/// soft = 화면에 그리는 가동 범위, hard = 절대 홈 기준 상한(팬 좌·우 각 120° 미만).
/// 런타임 기기세팅이 오면 soft만 덮어쓰고 hard는 올리지 않습니다(soft 홈 드리프트 금지).
enum StageAxisLimits {
    static let panSoftHalfDefault = 80.0
    static let panHardHalfCap = 119.0
    static let tiltSoftUpDefault = 35.0
    static let tiltSoftDownDefault = 30.0
    static let tiltHardUpCap = 90.0
    static let tiltHardDownCap = 56.0

    static func softPanHalf(_ configured: Double? = nil) -> Double {
        let raw = configured ?? panSoftHalfDefault
        return min(panHardHalfCap, max(8, raw))
    }

    static func softTiltUp(_ configured: Double? = nil) -> Double {
        min(tiltHardUpCap, max(5, configured ?? tiltSoftUpDefault))
    }

    static func softTiltDown(_ configured: Double? = nil) -> Double {
        min(tiltHardDownCap, max(5, configured ?? tiltSoftDownDefault))
    }
}

/// 로닌(RS2/SC) 주 조작판 — **큰 사다리꼴**이 예전 원형 패드 자리를 채웁니다.
/// PTZ는 원형 패드 유지(이 뷰 미사용).
///
/// # 매핑
/// - 사다리꼴 가로 위치 → 팬(-1…1). 위쪽(멀리)=줌인 쪽 깊이.
/// - **줌 선택(사다리꼴 안 중앙 원)** 을 누른 채 끌기 → 팬+줌. 안 누르면 팬만.
/// - 왼쪽 세로=틸트. 사다리꼴 **양옆 남는 칸**(좁게): 위=요 · 아래=팬.
struct StageFanControl: View {
    var title: String = "무대"
    @Binding var speedTier: Int
    var statusText: String = "대기"
    var statusKind: PadStatusKind = .idle
    var softPanHalfDegrees: Double = StageAxisLimits.softPanHalf()
    var softTiltUpDegrees: Double = StageAxisLimits.softTiltUp()
    var softTiltDownDegrees: Double = StageAxisLimits.softTiltDown()
    var showZoom: Bool = true
    var showFocus: Bool = false
    var showIris: Bool = false
    var volunteerLock: Bool = false

    var onNudge: (_ pan: Double, _ tilt: Double, _ speed: Double) -> Void
    var onDrive: ((_ pan: Double, _ tilt: Double, _ zoomDir: Int, _ speed: Double) -> Void)? = nil
    var onYawHold: (_ sign: Double) -> Void = { _ in }
    var onStop: () -> Void
    var onHome: (() -> Void)? = nil
    var onZoomHold: (Int) -> Void = { _ in }
    var onZoomStop: () -> Void = {}
    var onFocusHold: (Int) -> Void = { _ in }
    var onFocusStop: () -> Void = {}
    var onIrisStep: (Int) -> Void = { _ in }
    var onIrisAuto: () -> Void = {}

    @State private var fanPan: Double = 0
    @State private var fanZoomDir: Int = 0
    @State private var tiltNorm: Double = 0
    @State private var fanActive = false
    @State private var tiltActive = false
    @State private var centerHeld = false
    @State private var fanZoomArmed = false
    @State private var centerDrivesFan = false
    @State private var sideHold: SideAxisHold? = nil
    @State private var fingerInFan: CGPoint? = nil
    @State private var holdRefresh: Timer? = nil

    private let accent = Color(red: 0.18, green: 0.55, blue: 0.95)
    private let moveAmber = Color(red: 0.95, green: 0.72, blue: 0.28)
    private let okGreen = Color(red: 0.35, green: 0.78, blue: 0.55)
    private let failOrange = Color(red: 0.95, green: 0.45, blue: 0.25)
    private let pad = Color(red: 0.16, green: 0.17, blue: 0.19)
    private let ink = Color.white.opacity(0.92)
    private let holdRefreshSec: TimeInterval = 0.02

    private var tier: SpeedTier { SpeedTier(rawValue: speedTier) ?? .normal }
    private var panHalf: Double { StageAxisLimits.softPanHalf(softPanHalfDegrees) }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            headerRow
            // PTZ 원형 패드와 같이: 카드가 슬롯을 채우고, 가운데 사다리꼴이 주 조작.
            GeometryReader { geo in
                let railW: CGFloat = max(72, min(96, geo.size.width * 0.14))
                let tiltW: CGFloat = max(44, min(56, geo.size.width * 0.07))
                let slotH = max(160, geo.size.height - 4)
                let slotW = max(200, geo.size.width - railW - tiltW - 6)
                HStack(alignment: .center, spacing: 0) {
                    speedStopRail
                        .frame(width: railW, height: slotH)
                    tiltSlide
                        .frame(width: tiltW, height: slotH)
                    mainTrapezoidSlot
                        .frame(width: slotW, height: slotH)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .padding(4)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .center)
                .background(pad, in: RoundedRectangle(cornerRadius: 14))
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(Color.white.opacity(0.14), lineWidth: 1)
                )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if showFocus || showIris {
                auxRow
            }
        }
    }

    private var headerRow: some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(ink)
                .lineLimit(1)
            statusChip
            Text("사다리꼴=팬 · 안쪽 줌버튼 · ±\(Int(panHalf.rounded()))°")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
            if let onHome {
                Button("제자리") { onHome() }
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(ink)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.white.opacity(0.10), in: Capsule())
                    .buttonStyle(.plain)
                    .accessibilityLabel("제자리 복귀")
            }
            if volunteerLock {
                Text("잠금")
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Color.white.opacity(0.12), in: Capsule())
            }
        }
    }

    private var statusChip: some View {
        HStack(spacing: 5) {
            Circle().fill(statusColor).frame(width: 8, height: 8)
            Text(statusText)
                .font(.caption2.weight(.bold))
                .foregroundStyle(statusColor)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(statusColor.opacity(0.15), in: Capsule())
    }

    private var statusColor: Color {
        switch statusKind {
        case .connected: return okGreen
        case .moving: return moveAmber
        case .recording: return Color(red: 0.86, green: 0.28, blue: 0.28)
        case .failed: return failOrange
        case .idle: return Color.white.opacity(0.55)
        }
    }

    /// 속도 3단 + 정지 — 사다리꼴 왼쪽, 폭 축소(사다리꼴이 주).
    private var speedStopRail: some View {
        GeometryReader { geo in
            let innerW = geo.size.width - 4
            let each = max(36, (geo.size.height - 12) / 4)
            VStack(spacing: 3) {
                ForEach(SpeedTier.allCases) { item in
                    Button {
                        speedTier = item.rawValue
                    } label: {
                        VStack(spacing: 1) {
                            runnerStack(count: item.runnerCount, selected: speedTier == item.rawValue)
                            Text(item.title)
                                .font(.system(size: 11, weight: .bold))
                        }
                        .foregroundStyle(ink)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(speedTier == item.rawValue ? accent.opacity(0.45) : Color.white.opacity(0.06))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(speedTier == item.rawValue ? accent : Color.white.opacity(0.2),
                                        lineWidth: speedTier == item.rawValue ? 2 : 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .frame(width: innerW, height: each)
                    .accessibilityLabel("속도 \(item.title)")
                }
                Button {
                    releaseAll()
                    onStop()
                } label: {
                    VStack(spacing: 1) {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 14, weight: .bold))
                        Text("정지")
                            .font(.system(size: 11, weight: .bold))
                    }
                    .foregroundStyle(ink)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.25), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .frame(width: innerW, height: each)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .center)
        }
    }

    /// 사다리꼴(넓게) + 양옆 남는 직사각(좁게, 위=요·아래=팬).
    private var mainTrapezoidSlot: some View {
        GeometryReader { geo in
            // 양옆은 남는 공간만 — 사다리꼴이 슬롯의 주 면적.
            let sideW: CGFloat = max(40, min(54, geo.size.width * 0.09))
            let trapW = max(160, geo.size.width - sideW * 2)
            HStack(spacing: 0) {
                sideAxisColumn(sign: -1)
                    .frame(width: sideW, height: geo.size.height)
                trapezoidSurface
                    .frame(width: trapW, height: geo.size.height)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                sideAxisColumn(sign: 1)
                    .frame(width: sideW, height: geo.size.height)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    /// 양옆 남는 칸을 직사각으로 채움(떠 있는 작은 버튼 아님).
    private func sideAxisColumn(sign: Double) -> some View {
        let arrow = sign < 0 ? "◀" : "▶"
        let sideLabel = sign < 0 ? "왼쪽" : "오른쪽"
        return VStack(spacing: 0) {
            sideHoldCell(title: "요", subtitle: arrow, axis: .yaw, sign: sign, accessibility: "요 \(sideLabel)")
            Rectangle().fill(Color.white.opacity(0.12)).frame(height: 1)
            sideHoldCell(title: "팬", subtitle: arrow, axis: .pan, sign: sign, accessibility: "팬 \(sideLabel)")
        }
        .background(Color.black.opacity(0.35))
        .overlay(Rectangle().stroke(Color.white.opacity(0.18), lineWidth: 1))
    }

    private func sideHoldCell(
        title: String,
        subtitle: String,
        axis: SideAxisKind,
        sign: Double,
        accessibility: String
    ) -> some View {
        let held: Bool = {
            guard let sideHold else { return false }
            switch (sideHold, axis) {
            case (.yaw(let s), .yaw), (.pan(let s), .pan):
                return s == sign
            default:
                return false
            }
        }()
        return VStack(spacing: 4) {
            Text(title)
                .font(.system(size: 16, weight: .bold))
            Text(subtitle)
                .font(.system(size: 18, weight: .bold))
        }
        .foregroundStyle(held ? Color.black : ink)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(held ? moveAmber : Color.white.opacity(0.05))
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    let next: SideAxisHold = axis == .yaw ? .yaw(sign) : .pan(sign)
                    if sideHold != next {
                        fanActive = false
                        tiltActive = false
                        fanPan = 0
                        tiltNorm = 0
                        fanZoomDir = 0
                        fingerInFan = nil
                        onZoomStop()
                        sideHold = next
                        emitMotion()
                        startHoldRefresh()
                    }
                }
                .onEnded { _ in
                    sideHold = nil
                    stopHoldRefresh()
                    onStop()
                }
        )
        .accessibilityLabel(accessibility)
    }

    private var tiltSlide: some View {
        GeometryReader { geo in
            let track = RoundedRectangle(cornerRadius: 8)
            let knobY = geo.size.height * 0.5 - CGFloat(tiltNorm) * (geo.size.height * 0.42)
            ZStack {
                track.fill(Color.black.opacity(0.55))
                track.stroke(tiltActive ? moveAmber : Color.white.opacity(0.25), lineWidth: tiltActive ? 2 : 1)
                Path { p in
                    p.move(to: CGPoint(x: 4, y: geo.size.height * 0.5))
                    p.addLine(to: CGPoint(x: geo.size.width - 4, y: geo.size.height * 0.5))
                }
                .stroke(Color.white.opacity(0.35), lineWidth: 1)
                VStack {
                    Text("위").font(.system(size: 10, weight: .bold)).foregroundStyle(ink.opacity(0.8))
                    Spacer()
                    Text("틸트").font(.system(size: 11, weight: .bold)).foregroundStyle(ink)
                    Spacer()
                    Text("아래").font(.system(size: 10, weight: .bold)).foregroundStyle(ink.opacity(0.8))
                }
                .padding(.vertical, 6)
                Circle()
                    .fill(tiltActive ? moveAmber : Color.white.opacity(0.85))
                    .frame(width: 22, height: 22)
                    .position(x: geo.size.width * 0.5, y: min(geo.size.height - 14, max(14, knobY)))
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let mid = geo.size.height * 0.5
                        let span = geo.size.height * 0.42
                        let raw = Double((mid - value.location.y) / span)
                        tiltNorm = min(1, max(-1, raw))
                        sideHold = nil
                        tiltActive = true
                        emitMotion()
                        startHoldRefresh()
                    }
                    .onEnded { _ in
                        tiltActive = false
                        tiltNorm = 0
                        if fanActive {
                            emitMotion()
                        } else {
                            stopHoldRefresh()
                            onZoomStop()
                            onStop()
                        }
                    }
            )
            .accessibilityLabel("틸트 세로 슬라이드")
        }
    }

    /// 슬롯을 채우는 큰 사다리꼴. 아래(카메라)=좁음 · 위(멀리)=넓음.
    private var trapezoidSurface: some View {
        GeometryReader { geo in
            let geom = TrapezoidGeom(size: geo.size)
            let zoomOn = showZoom && (centerHeld || fanZoomArmed)
            let zoomBtn = max(48, min(64, min(geo.size.width, geo.size.height) * 0.14))
            let zoomPt = CGPoint(x: geom.apex.x, y: geom.apex.y - zoomBtn * 0.55)
            ZStack {
                Color.black.opacity(0.25)
                geom.path
                    .fill(Color(red: 0.18, green: 0.42, blue: 0.72).opacity(0.38))
                geom.path
                    .stroke(fanActive ? moveAmber : accent.opacity(0.9), lineWidth: fanActive ? 3 : 2)
                // 시선 중심선
                Path { p in
                    p.move(to: geom.apex)
                    p.addLine(to: CGPoint(x: geom.apex.x, y: geom.topY))
                }
                .stroke(Color.white.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                if showZoom {
                    // 줌 깊이 안내 띠(사다리꼴 안)
                    let midY = geom.apex.y - geom.height * 0.5
                    Path { p in
                        p.move(to: CGPoint(x: geom.leftX(atY: midY), y: midY))
                        p.addLine(to: CGPoint(x: geom.rightX(atY: midY), y: midY))
                    }
                    .stroke(Color.white.opacity(zoomOn ? 0.4 : 0.15), lineWidth: 1)
                }
                Text("◀ \(Int(panHalf.rounded()))°")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(ink.opacity(0.7))
                    .position(x: geom.leftX(atY: geom.apex.y - geom.height * 0.55) + 28,
                              y: geom.apex.y - geom.height * 0.55)
                Text("\(Int(panHalf.rounded()))° ▶")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(ink.opacity(0.7))
                    .position(x: geom.rightX(atY: geom.apex.y - geom.height * 0.55) - 28,
                              y: geom.apex.y - geom.height * 0.55)
                Text(zoomOn ? "줌인(멀리)" : "팬만 · 중앙 줌")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(ink.opacity(0.65))
                    .position(x: geom.apex.x, y: geom.topY + 16)
                if zoomOn {
                    Text("줌아웃(가까이)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(ink.opacity(0.55))
                        .position(x: geom.apex.x, y: geom.apex.y - zoomBtn - 8)
                }
                if let finger = fingerInFan {
                    Circle()
                        .fill(moveAmber)
                        .frame(width: 20, height: 20)
                        .position(finger)
                }
                // 줌 선택 — 사다리꼴 **안** 중앙(아래쪽).
                if showZoom {
                    zoomSelectButton(size: zoomBtn, held: zoomOn)
                        .position(zoomPt)
                        .simultaneousGesture(
                            DragGesture(minimumDistance: 0, coordinateSpace: .named("roninTrap"))
                                .onChanged { value in
                                    centerHeld = true
                                    sideHold = nil
                                    if !fanActive { fanZoomArmed = true }
                                    if hypot(value.translation.width, value.translation.height) > 10 {
                                        centerDrivesFan = true
                                    }
                                    applyTrapTouch(at: value.location, geom: geom, allowZoom: true)
                                }
                                .onEnded { _ in
                                    centerHeld = false
                                    if centerDrivesFan {
                                        centerDrivesFan = false
                                        endFanGesture()
                                    } else {
                                        fanZoomArmed = false
                                        if fanZoomDir != 0 {
                                            fanZoomDir = 0
                                            onZoomStop()
                                        }
                                        if fanActive { emitMotion() }
                                    }
                                }
                        )
                }
            }
            .contentShape(Rectangle())
            .coordinateSpace(name: "roninTrap")
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("roninTrap"))
                    .onChanged { value in
                        if !fanActive {
                            let sx = value.startLocation.x - zoomPt.x
                            let sy = value.startLocation.y - zoomPt.y
                            let fromZoom = showZoom && hypot(sx, sy) <= zoomBtn * 0.55
                            fanZoomArmed = fromZoom || centerHeld
                        }
                        applyTrapTouch(
                            at: value.location,
                            geom: geom,
                            allowZoom: showZoom && (fanZoomArmed || centerHeld)
                        )
                    }
                    .onEnded { _ in endFanGesture() }
            )
            .accessibilityLabel("가동 사다리꼴. 팬은 끌기, 줌은 안쪽 원을 누른 채.")
        }
    }

    private func zoomSelectButton(size: CGFloat, held: Bool) -> some View {
        ZStack {
            Circle()
                .fill(held ? moveAmber : Color(red: 0.28, green: 0.29, blue: 0.32))
            Circle()
                .stroke(held ? moveAmber : Color.white.opacity(0.6), lineWidth: held ? 3 : 2)
            VStack(spacing: 1) {
                Image(systemName: "plus.magnifyingglass")
                    .font(.system(size: max(14, size * 0.28), weight: .bold))
                Text("줌")
                    .font(.system(size: max(11, size * 0.2), weight: .bold))
            }
            .foregroundStyle(held ? Color.black : ink)
        }
        .frame(width: size, height: size)
        .accessibilityLabel("줌 선택. 누른 채 사다리꼴을 끌면 팬과 줌.")
        .help("사다리꼴 안에서 이 버튼을 누른 채 끌면 위치와 줌을 함께 움직입니다.")
    }

    private func endFanGesture() {
        fanActive = false
        fanPan = 0
        fanZoomDir = 0
        fanZoomArmed = false
        centerDrivesFan = false
        fingerInFan = nil
        onZoomStop()
        if tiltActive || centerHeld {
            emitMotion()
        } else {
            stopHoldRefresh()
            onStop()
        }
    }

    private var auxRow: some View {
        HStack(spacing: 6) {
            if showFocus {
                holdChip("F+", "포커스+") { onFocusHold(1) } end: { onFocusStop() }
                holdChip("F−", "포커스−") { onFocusHold(-1) } end: { onFocusStop() }
            }
            if showIris {
                Button("+조리개") { onIrisStep(1) }.buttonStyle(DeskButtonStyle())
                Button("−조리개") { onIrisStep(-1) }.buttonStyle(DeskButtonStyle())
                Button("자동") { onIrisAuto() }.buttonStyle(DeskButtonStyle(selected: true))
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
    }

    private func holdChip(_ title: String, _ label: String, begin: @escaping () -> Void, end: @escaping () -> Void) -> some View {
        Text(title)
            .font(.caption.weight(.bold))
            .foregroundStyle(ink)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.white.opacity(0.10), in: Capsule())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in begin() }
                    .onEnded { _ in end() }
            )
            .accessibilityLabel(label)
    }

    private func runnerStack(count: Int, selected: Bool) -> some View {
        let n = max(1, min(3, count))
        let step: CGFloat = 6
        return ZStack(alignment: .leading) {
            ForEach(0..<n, id: \.self) { i in
                Image(systemName: "figure.run")
                    .font(.system(size: 12, weight: .bold))
                    .opacity(selected ? 1.0 : 0.75)
                    .offset(x: CGFloat(i) * step)
            }
        }
        .frame(width: 12 + CGFloat(n - 1) * step, height: 14, alignment: .leading)
        .frame(maxWidth: .infinity)
    }

    /// 사다리꼴 안 터치: 가로→팬, 깊이→줌(게이트 열렸을 때).
    private func applyTrapTouch(at point: CGPoint, geom: TrapezoidGeom, allowZoom: Bool) {
        sideHold = nil
        let dx = point.x - geom.apex.x
        let dy = geom.apex.y - point.y
        let dist = hypot(dx, dy)
        let maxDist = max(geom.height, 1)
        guard dist > 6 else {
            fanActive = true
            fanPan = 0
            fanZoomDir = 0
            fingerInFan = geom.apex
            emitMotion()
            startHoldRefresh()
            return
        }
        // 해당 깊이에서 사다리꼴 반폭으로 팬 정규화(가장자리=±1).
        let y = min(geom.apex.y, max(geom.topY, point.y))
        let halfW = max(8, (geom.rightX(atY: y) - geom.leftX(atY: y)) * 0.5)
        let pan = min(1, max(-1, Double(dx) / Double(halfW)))
        var zoomDir = 0
        if allowZoom && showZoom {
            let r = min(1, Double(dist / maxDist))
            if r < 0.42 {
                zoomDir = -1
            } else if r > 0.58 {
                zoomDir = 1
            }
        }
        let clampedX = geom.apex.x + CGFloat(pan) * halfW
        let clampedY = y
        fanActive = true
        fanPan = pan
        fanZoomDir = zoomDir
        fingerInFan = CGPoint(x: clampedX, y: clampedY)
        emitMotion()
        startHoldRefresh()
    }

    private func emitMotion() {
        if let sideHold {
            switch sideHold {
            case .yaw(let sign): onYawHold(sign)
            case .pan(let sign): onNudge(sign, 0, tier.amount)
            }
            return
        }
        let pan = fanActive ? fanPan : 0
        let tilt = tiltActive ? tiltNorm : 0
        let zoomDir = (showZoom && fanActive) ? fanZoomDir : 0
        if let onDrive {
            onDrive(pan, tilt, zoomDir, tier.amount)
        } else {
            onNudge(pan, tilt, tier.amount)
            if showZoom {
                if zoomDir != 0 { onZoomHold(zoomDir) } else { onZoomStop() }
            }
        }
    }

    private func startHoldRefresh() {
        if holdRefresh != nil { return }
        let timer = Timer.scheduledTimer(withTimeInterval: holdRefreshSec, repeats: true) { _ in
            if fanActive || tiltActive || sideHold != nil {
                emitMotion()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        holdRefresh = timer
    }

    private func stopHoldRefresh() {
        holdRefresh?.invalidate()
        holdRefresh = nil
    }

    private func releaseAll() {
        fanActive = false
        tiltActive = false
        centerHeld = false
        fanZoomArmed = false
        centerDrivesFan = false
        sideHold = nil
        fanPan = 0
        tiltNorm = 0
        fanZoomDir = 0
        fingerInFan = nil
        stopHoldRefresh()
        onZoomStop()
    }
}

/// 아래(카메라) 좁고 위(멀리) 넓은 사다리꼴 — 예전 패드 슬롯을 채움.
private struct TrapezoidGeom {
    let size: CGSize
    /// 아래 변 폭 비율(카메라 쪽).
    private let bottomRatio: CGFloat = 0.42
    /// 위 변 폭 비율(멀리).
    private let topRatio: CGFloat = 0.96
    private let vPad: CGFloat = 0.04

    var topY: CGFloat { size.height * vPad }
    var bottomY: CGFloat { size.height * (1 - vPad) }
    var height: CGFloat { bottomY - topY }
    var apex: CGPoint { CGPoint(x: size.width * 0.5, y: bottomY) }

    var topLeft: CGPoint {
        let w = size.width * topRatio
        return CGPoint(x: (size.width - w) * 0.5, y: topY)
    }
    var topRight: CGPoint {
        let w = size.width * topRatio
        return CGPoint(x: (size.width + w) * 0.5, y: topY)
    }
    var bottomLeft: CGPoint {
        let w = size.width * bottomRatio
        return CGPoint(x: (size.width - w) * 0.5, y: bottomY)
    }
    var bottomRight: CGPoint {
        let w = size.width * bottomRatio
        return CGPoint(x: (size.width + w) * 0.5, y: bottomY)
    }

    var path: Path {
        var p = Path()
        p.move(to: bottomLeft)
        p.addLine(to: topLeft)
        p.addLine(to: topRight)
        p.addLine(to: bottomRight)
        p.closeSubpath()
        return p
    }

    /// 높이 y에서 사다리꼴 왼쪽 x.
    func leftX(atY y: CGFloat) -> CGFloat {
        let t = min(1, max(0, (bottomY - y) / max(height, 1)))
        return bottomLeft.x + (topLeft.x - bottomLeft.x) * t
    }

    func rightX(atY y: CGFloat) -> CGFloat {
        let t = min(1, max(0, (bottomY - y) / max(height, 1)))
        return bottomRight.x + (topRight.x - bottomRight.x) * t
    }
}

private enum SideAxisKind {
    case yaw
    case pan
}

private enum SideAxisHold: Equatable {
    case yaw(Double)
    case pan(Double)
}
