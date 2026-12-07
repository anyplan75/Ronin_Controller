import SwiftUI

/// 무대 사다리꼴·틸트에 쓰는 soft/hard 한계(도).
/// soft = 화면에 그리는 가동 범위, hard = 절대 홈 기준 상한.
/// OLED FW 1.0.100: soft±80 / hard±110 (링크점검·보드 NVS와 맞춤).
/// 런타임 기기세팅이 오면 soft만 덮어쓰고 hard는 올리지 않습니다(soft 홈 드리프트 금지).
enum StageAxisLimits {
    static let panSoftHalfDefault = 80.0
    static let panHardHalfCap = 110.0
    /// 요(롤)도 팬과 같은 soft/hard (OLED 1.0.100).
    static let yawSoftHalfDefault = 80.0
    static let yawHardHalfCap = 110.0
    static let tiltSoftUpDefault = 35.0
    static let tiltSoftDownDefault = 30.0
    static let tiltHardUpCap = 90.0
    static let tiltHardDownCap = 56.0

    static func softPanHalf(_ configured: Double? = nil) -> Double {
        let raw = configured ?? panSoftHalfDefault
        return min(panHardHalfCap, max(8, raw))
    }

    static func softYawHalf(_ configured: Double? = nil) -> Double {
        let raw = configured ?? yawSoftHalfDefault
        return min(yawHardHalfCap, max(8, raw))
    }

    static func softTiltUp(_ configured: Double? = nil) -> Double {
        min(tiltHardUpCap, max(5, configured ?? tiltSoftUpDefault))
    }

    static func softTiltDown(_ configured: Double? = nil) -> Double {
        min(tiltHardDownCap, max(5, configured ?? tiltSoftDownDefault))
    }

    /// soft 근접 여유(도). 뮤뱅·고정이 soft에 닿기 전 멈춤/홈 복귀.
    static let softApproachMargin = 5.0

    /// 절대홈 기준 각을 soft 안에 클램프.
    static func clampPose(pan: Double, tilt: Double) -> (pan: Double, tilt: Double) {
        let panSoft = softPanHalf()
        let tiltUp = softTiltUp()
        let tiltDown = softTiltDown()
        return (min(panSoft, max(-panSoft, pan)), min(tiltUp, max(-tiltDown, tilt)))
    }

    static func nearSoftLimit(pan: Double, tilt: Double) -> Bool {
        let m = softApproachMargin
        if abs(pan) >= softPanHalf() - m { return true }
        if tilt >= softTiltUp() - m { return true }
        if tilt <= -(softTiltDown() - m) { return true }
        return false
    }

    static func pastHardLimit(pan: Double, tilt: Double) -> Bool {
        if abs(pan) >= panHardHalfCap { return true }
        if tilt >= tiltHardUpCap || tilt <= -tiltHardDownCap { return true }
        return false
    }
}

/// 로닌(RS2/SC) 주 조작판 — **큰 사다리꼴**이 예전 원형 패드 자리를 채웁니다.
/// PTZ는 원형 패드 유지(이 뷰 미사용).
///
/// # 매핑
/// - 사다리꼴 가로 → 팬. **줌 버튼=사다리꼴 정중앙**. 홀드+드래그=팬+줌.
/// - **멀티터치:** 줌 홀드 + 사다리꼴 + **왼쪽 틸트 동시** = 팬+줌+틸트 3축.
/// - 빗변밖 △: 위=요 · 아래=팬. 요는 **요 영역에서 새로 시작한 터치만**(사다리꼴→요 미끄러짐 금지).
/// - 왼쪽 세로=틸트.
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
    /// 한 패킷에 pan·tilt·roll(요)·줌방향. 멀티터치 3축용.
    var onAxes: ((_ pan: Double, _ tilt: Double, _ roll: Double, _ zoomDir: Int) -> Void)? = nil
    var onYawHold: (_ sign: Double) -> Void = { _ in }
    var onStop: () -> Void
    var onHome: (() -> Void)? = nil
    /// 보조: 모터 잠김 수동 해제(prepare+절대홈). 자동홈이 우선.
    var onUnlock: (() -> Void)? = nil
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
    /// 슬롯 제스처가 어디서 시작됐는지 — 사다리꼴 시작이면 끝까지 사다리꼴 클램프.
    @State private var slotOrigin: SlotGestureOrigin? = nil
    @State private var fingerInFan: CGPoint? = nil
    @State private var holdRefresh: Timer? = nil
    /// 마지막으로 내보낸 줌 방향. 0을 매 틱 보내면 C3가 줌 BLE를 rate보다 우선해 속도가 흔들림.
    @State private var lastZoomDirSent: Int = 0

    private let accent = Color(red: 0.18, green: 0.55, blue: 0.95)
    private let moveAmber = Color(red: 0.95, green: 0.72, blue: 0.28)
    private let okGreen = Color(red: 0.35, green: 0.78, blue: 0.55)
    private let failOrange = Color(red: 0.95, green: 0.45, blue: 0.25)
    private let pad = Color(red: 0.16, green: 0.17, blue: 0.19)
    private let ink = Color.white.opacity(0.92)
    /// C3 BLE gap≈40ms. 20ms 재송신은 UDP/WS 폭주·끊김 유발.
    private let holdRefreshSec: TimeInterval = 0.04

    private var tier: SpeedTier { SpeedTier(rawValue: speedTier) ?? .normal }
    private var panHalf: Double { StageAxisLimits.softPanHalf(softPanHalfDegrees) }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            headerRow
            // PTZ 원형 패드와 같이: 카드가 슬롯을 채우고, 가운데 사다리꼴이 주 조작.
            GeometryReader { geo in
                // 속도·틸트 레일도 조금 좁혀 사다리꼴 슬롯을 키움(사이드 1/4 축소 취지).
                let railW: CGFloat = max(54, min(72, geo.size.width * 0.105))
                let tiltW: CGFloat = max(33, min(42, geo.size.width * 0.0525))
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
            Text("줌+팬+틸트 동시 · △요는 새 터치 · soft±\(Int(panHalf.rounded()))°")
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
            if let onUnlock {
                Button("잠금 해제") { onUnlock() }
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(failOrange)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(failOrange.opacity(0.18), in: Capsule())
                    .buttonStyle(.plain)
                    .accessibilityLabel("잠금 해제. soft/hard 잠김 후 prepare와 절대홈. 자동홈이 우선이고 이 버튼은 보조.")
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

    /// 슬롯 전체가 사다리꼴+빗변밖 직각삼각형. 별도 직사각 칼럼 없음.
    private var mainTrapezoidSlot: some View {
        trapezoidSurface
            .frame(maxWidth: .infinity, maxHeight: .infinity)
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
            // 줌·사다리꼴과 동시 멀티터치 가능(exclusive 금지).
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let mid = geo.size.height * 0.5
                        let span = geo.size.height * 0.42
                        let raw = Double((mid - value.location.y) / span)
                        tiltNorm = min(1, max(-1, raw))
                        // 틸트만 켬 — sideHold/줌/팬을 끄지 않음(3축 동시).
                        tiltActive = true
                        emitMotion()
                        startHoldRefresh()
                    }
                    .onEnded { _ in
                        tiltActive = false
                        tiltNorm = 0
                        // 줌·사다리꼴이 살아 있으면 정지/줌0 내지 않음.
                        if fanActive || centerHeld || sideHold != nil {
                            emitMotion()
                        } else {
                            stopHoldRefresh()
                            onStop()
                        }
                    }
            )
            .accessibilityLabel("틸트 세로 슬라이드")
        }
    }

    /// 슬롯=큰 사다리꼴 + 빗변밖 직각삼각형(위=요 2/3·아래=팬 1/3). 줌=사다리꼴 정중앙.
    private var trapezoidSurface: some View {
        GeometryReader { geo in
            let geom = TrapezoidGeom(size: geo.size)
            let zoomOn = showZoom && (centerHeld || fanZoomArmed)
            let zoomBtn = max(52, min(68, min(geo.size.width, geo.size.height) * 0.15))
            // 준: 줌 버튼은 사다리꼴 **정중앙(중간)**.
            let zoomPt = geom.center
            // 준 TF103: 요=높이 2/3 · 팬=높이 1/3.
            let splitY = geom.yawPanSplitY
            ZStack {
                Color.black.opacity(0.22)
                // 빗변 밖 직각삼각형 잔여(위=요·아래=팬) — 직사각 칼럼 아님.
                leftoverTriangleFill(geom: geom, sign: -1, axis: .yaw, splitY: splitY)
                leftoverTriangleFill(geom: geom, sign: -1, axis: .pan, splitY: splitY)
                leftoverTriangleFill(geom: geom, sign: 1, axis: .yaw, splitY: splitY)
                leftoverTriangleFill(geom: geom, sign: 1, axis: .pan, splitY: splitY)
                geom.path
                    .fill(Color(red: 0.18, green: 0.42, blue: 0.72).opacity(0.40))
                geom.path
                    .stroke(fanActive ? moveAmber : accent.opacity(0.9), lineWidth: fanActive ? 3 : 2)
                Path { p in
                    p.move(to: geom.apex)
                    p.addLine(to: CGPoint(x: geom.apex.x, y: geom.topY))
                }
                .stroke(Color.white.opacity(0.45), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                // 삼각형 라벨
                triangleLabels(geom: geom, splitY: splitY)
                Text(zoomOn ? "줌인 ↑" : "팬만 · 정중앙 줌")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(ink.opacity(0.65))
                    .position(x: geom.center.x, y: geom.topY + 14)
                if let finger = fingerInFan {
                    Circle()
                        .fill(moveAmber)
                        .frame(width: 20, height: 20)
                        .position(finger)
                }
                if showZoom {
                    zoomSelectButton(size: zoomBtn, held: zoomOn)
                        .position(zoomPt)
                        .simultaneousGesture(
                            DragGesture(minimumDistance: 0, coordinateSpace: .named("roninTrap"))
                                .onChanged { value in
                                    centerHeld = true
                                    // 줌 홀드가 틸트·요를 죽이지 않음. 사다리꼴 제스처만 클램프.
                                    if slotOrigin == nil { slotOrigin = .trap }
                                    if !fanActive { fanZoomArmed = true }
                                    if hypot(value.translation.width, value.translation.height) > 10 {
                                        centerDrivesFan = true
                                    }
                                    let clamped = geom.clampIntoTrapezoid(value.location)
                                    applyTrapTouch(at: clamped, geom: geom, allowZoom: true)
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
                                            emitZoomIfNeeded(0)
                                        }
                                        if fanActive || tiltActive { emitMotion() }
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
                        handleSlotDrag(value: value, geom: geom, zoomPt: zoomPt, zoomBtn: zoomBtn, splitY: splitY)
                    }
                    .onEnded { _ in
                        let wasSide = sideHold != nil
                        sideHold = nil
                        slotOrigin = nil
                        if wasSide {
                            if fanActive || tiltActive || centerHeld {
                                emitMotion()
                            } else {
                                stopHoldRefresh()
                                onStop()
                            }
                        } else {
                            endFanGesture()
                        }
                    }
            )
            .accessibilityLabel("사다리꼴 팬·정중앙 줌. 빗변 밖 삼각형 위=요 2/3 아래=팬 1/3.")
        }
    }

    /// 빗변 밖 직각삼각형 반쪽 칠하기(홀드 하이라이트).
    private func leftoverTriangleFill(geom: TrapezoidGeom, sign: Double, axis: SideAxisKind, splitY: CGFloat) -> some View {
        let held: Bool = {
            guard let sideHold else { return false }
            switch (sideHold, axis) {
            case (.yaw(let s), .yaw), (.pan(let s), .pan): return s == sign
            default: return false
            }
        }()
        let path = geom.leftoverTriangle(sign: sign, axis: axis, splitY: splitY)
        return path
            .fill(held ? moveAmber.opacity(0.55) : Color.white.opacity(0.07))
            .overlay(path.stroke(Color.white.opacity(0.22), lineWidth: 1))
    }

    /// 팬=직선 화살표만, 요=회전 화살표만. 요 아이콘은 요영역(위 2/3)의 **아래 1/3 지점**.
    private func triangleLabels(geom: TrapezoidGeom, splitY: CGFloat) -> some View {
        let yawH = max(1, splitY - geom.topY)
        // 요 히트존은 위 2/3 유지. 아이콘만 그 영역 높이의 아래쪽 1/3 지점.
        let yawIconY = geom.topY + yawH * (2.0 / 3.0)
        let panIconY = (splitY + geom.bottomY) * 0.5
        let leftYaw = CGPoint(x: max(14, geom.bottomLeft.x * 0.38), y: yawIconY)
        let leftPan = CGPoint(x: max(14, geom.bottomLeft.x * 0.42), y: panIconY)
        let rightYaw = CGPoint(
            x: min(geom.size.width - 14, geom.size.width - (geom.size.width - geom.bottomRight.x) * 0.38),
            y: yawIconY
        )
        let rightPan = CGPoint(
            x: min(geom.size.width - 14, geom.size.width - (geom.size.width - geom.bottomRight.x) * 0.42),
            y: panIconY
        )
        return ZStack {
            Image(systemName: "arrow.counterclockwise")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(ink.opacity(0.82))
                .position(leftYaw)
                .accessibilityLabel("요 왼쪽")
            Image(systemName: "arrow.left")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(ink.opacity(0.82))
                .position(leftPan)
                .accessibilityLabel("팬 왼쪽")
            Image(systemName: "arrow.clockwise")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(ink.opacity(0.82))
                .position(rightYaw)
                .accessibilityLabel("요 오른쪽")
            Image(systemName: "arrow.right")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(ink.opacity(0.82))
                .position(rightPan)
                .accessibilityLabel("팬 오른쪽")
        }
    }

    /// 슬롯 드래그: 시작 위치로 origin 고정. 사다리꼴 시작→끝까지 클램프(요로 미끄러져 요 켜짐 금지).
    private func handleSlotDrag(
        value: DragGesture.Value,
        geom: TrapezoidGeom,
        zoomPt: CGPoint,
        zoomBtn: CGFloat,
        splitY: CGFloat
    ) {
        if slotOrigin == nil {
            if let zone = geom.leftoverHit(at: value.startLocation, splitY: splitY) {
                slotOrigin = zone.axis == .yaw ? .sideYaw : .sidePan
            } else {
                slotOrigin = .trap
            }
        }
        switch slotOrigin {
        case .sideYaw, .sidePan:
            // 요/사이드팬: 그 영역에서 **새로 시작한** 터치만. 밖으로 나가면 홀드 유지·갱신만.
            let pt = value.location
            if let zone = geom.leftoverHit(at: pt, splitY: splitY) {
                let next: SideAxisHold = zone.axis == .yaw ? .yaw(zone.sign) : .pan(zone.sign)
                // origin 요인데 팬 삼각형으로 미끄러지면 무시(요 전용 유지).
                if slotOrigin == .sideYaw, zone.axis != .yaw { return }
                if slotOrigin == .sidePan, zone.axis != .pan { return }
                if fanActive {
                    fanActive = false
                    fanPan = 0
                    fanZoomDir = 0
                    fingerInFan = nil
                    // 줌 홀드(다른 손가락)는 유지 — centerHeld 면 줌 끄지 않음.
                    if !centerHeld { emitZoomIfNeeded(0) }
                }
                if sideHold != next {
                    sideHold = next
                    emitMotion()
                    startHoldRefresh()
                } else {
                    emitMotion()
                }
            } else if sideHold != nil {
                // 영역 밖이어도 손가락 떼기 전엔 마지막 sideHold 유지.
                emitMotion()
                startHoldRefresh()
            }
        case .trap, .none:
            // 사다리꼴에서 시작 → 요 삼각형으로 넘어가도 클램프만. 요 켜지 않음.
            sideHold = nil
            if !fanActive {
                let sx = value.startLocation.x - zoomPt.x
                let sy = value.startLocation.y - zoomPt.y
                let fromZoom = showZoom && hypot(sx, sy) <= zoomBtn * 0.55
                fanZoomArmed = fromZoom || centerHeld
            }
            let clamped = geom.clampIntoTrapezoid(value.location)
            applyTrapTouch(
                at: clamped,
                geom: geom,
                allowZoom: showZoom && (fanZoomArmed || centerHeld)
            )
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
        .accessibilityLabel("줌 선택(사다리꼴 정중앙). 누른 채 끌면 팬과 줌.")
        .help("사다리꼴 정중앙 버튼을 누른 채 끌면 위치와 줌을 함께 움직입니다.")
    }

    private func endFanGesture() {
        fanActive = false
        fanPan = 0
        fanZoomDir = 0
        fanZoomArmed = false
        centerDrivesFan = false
        fingerInFan = nil
        if slotOrigin == .trap { slotOrigin = nil }
        emitZoomIfNeeded(0)
        if tiltActive || centerHeld || sideHold != nil {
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

    /// 사다리꼴 안 터치: 가로→팬, 깊이→줌(게이트 열렸을 때). sideHold 를 건드리지 않음(틸트 병행).
    private func applyTrapTouch(at point: CGPoint, geom: TrapezoidGeom, allowZoom: Bool) {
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
        var pan = fanActive ? fanPan : 0
        var roll = 0.0
        if let sideHold {
            switch sideHold {
            case .yaw(let sign):
                roll = sign
            case .pan(let sign):
                pan = sign
            }
        }
        let tilt = tiltActive ? tiltNorm : 0
        // 줌 게이트: 정중앙 홀드·무장 중이고 사다리꼴이 깊이를 줄 때.
        let zoomFinal: Int = {
            guard showZoom, fanActive, (fanZoomArmed || centerHeld) else { return 0 }
            return fanZoomDir
        }()

        if let onAxes {
            onAxes(pan, tilt, roll, zoomFinal)
            emitZoomIfNeeded(zoomFinal)
            return
        }
        if let onDrive {
            onDrive(pan, tilt, zoomFinal, tier.amount)
            if roll != 0 { onYawHold(roll) }
        } else {
            onNudge(pan, tilt, tier.amount)
            if roll != 0 { onYawHold(roll) }
            emitZoomIfNeeded(zoomFinal)
        }
    }

    /// 줌 방향이 바뀔 때만 UDP/WS 전송. 팬-only 틱마다 zoom0 을 뿌리면 C3가 줌을 rate보다 우선해 속도가 끊김.
    private func emitZoomIfNeeded(_ zoomDir: Int) {
        guard showZoom else { return }
        let dir = zoomDir
        guard dir != lastZoomDirSent else { return }
        lastZoomDirSent = dir
        if dir != 0 {
            onZoomHold(dir)
        } else {
            onZoomStop()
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
        slotOrigin = nil
        fanPan = 0
        tiltNorm = 0
        fanZoomDir = 0
        fingerInFan = nil
        stopHoldRefresh()
        emitZoomIfNeeded(0)
    }
}

/// 슬롯 제스처 시작 위치. 사다리꼴에서 시작하면 요로 미끄러져도 요 미활성.
private enum SlotGestureOrigin {
    case trap
    case sideYaw
    case sidePan
}

/// 아래(카메라) 좁고 위(멀리) 거의 슬롯 폭인 사다리꼴.
/// 양옆 잔여는 빗변↔슬롯 모서리의 **직각삼각형**(위 요 2/3 · 아래 팬 1/3).
private struct TrapezoidGeom {
    let size: CGSize
    /// 아래 변(카메라). 잔여 삼각형이 보이도록 좁게.
    private let bottomRatio: CGFloat = 0.48
    /// 위 변 — 슬롯에 거의 붙여 잔여를 직각삼각형으로.
    private let topRatio: CGFloat = 1.0
    private let vPad: CGFloat = 0.02
    private let hPad: CGFloat = 0.0
    /// 요(위) 높이 비율. 나머지=팬.
    private let yawHeightRatio: CGFloat = 2.0 / 3.0

    var topY: CGFloat { size.height * vPad }
    var bottomY: CGFloat { size.height * (1 - vPad) }
    var height: CGFloat { bottomY - topY }
    /// 요/팬 경계 Y (위쪽 yawHeightRatio).
    var yawPanSplitY: CGFloat { topY + height * yawHeightRatio }
    var apex: CGPoint { CGPoint(x: size.width * 0.5, y: bottomY) }
    /// 사다리꼴 정중앙(줌 버튼 자리).
    var center: CGPoint { CGPoint(x: size.width * 0.5, y: (topY + bottomY) * 0.5) }

    var topLeft: CGPoint {
        let w = size.width * topRatio
        return CGPoint(x: (size.width - w) * 0.5 + hPad, y: topY)
    }
    var topRight: CGPoint {
        let w = size.width * topRatio
        return CGPoint(x: (size.width + w) * 0.5 - hPad, y: topY)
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

    func leftX(atY y: CGFloat) -> CGFloat {
        let t = min(1, max(0, (bottomY - y) / max(height, 1)))
        return bottomLeft.x + (topLeft.x - bottomLeft.x) * t
    }

    func rightX(atY y: CGFloat) -> CGFloat {
        let t = min(1, max(0, (bottomY - y) / max(height, 1)))
        return bottomRight.x + (topRight.x - bottomRight.x) * t
    }

    /// 사다리꼴 안으로 클램프(빗변 밖·요 삼각형으로 좌표가 나가도 팬 제스처 유지).
    func clampIntoTrapezoid(_ point: CGPoint) -> CGPoint {
        let y = min(bottomY, max(topY, point.y))
        let lx = leftX(atY: y)
        let rx = rightX(atY: y)
        let x = min(rx, max(lx, point.x))
        return CGPoint(x: x, y: y)
    }

    /// 왼쪽/오른쪽 빗변 밖 잔여를 상하로 나눈 직각삼각형 조각(요 2/3 · 팬 1/3).
    func leftoverTriangle(sign: Double, axis: SideAxisKind, splitY: CGFloat) -> Path {
        var p = Path()
        if sign < 0 {
            // 왼쪽: 슬롯 왼변 + 사다리꼴 왼 빗변.
            if axis == .yaw {
                p.move(to: CGPoint(x: 0, y: topY))
                p.addLine(to: CGPoint(x: 0, y: splitY))
                p.addLine(to: CGPoint(x: leftX(atY: splitY), y: splitY))
                p.addLine(to: topLeft)
            } else {
                p.move(to: CGPoint(x: 0, y: splitY))
                p.addLine(to: CGPoint(x: 0, y: bottomY))
                p.addLine(to: bottomLeft)
                p.addLine(to: CGPoint(x: leftX(atY: splitY), y: splitY))
            }
        } else {
            if axis == .yaw {
                p.move(to: CGPoint(x: size.width, y: topY))
                p.addLine(to: topRight)
                p.addLine(to: CGPoint(x: rightX(atY: splitY), y: splitY))
                p.addLine(to: CGPoint(x: size.width, y: splitY))
            } else {
                p.move(to: CGPoint(x: size.width, y: splitY))
                p.addLine(to: CGPoint(x: rightX(atY: splitY), y: splitY))
                p.addLine(to: bottomRight)
                p.addLine(to: CGPoint(x: size.width, y: bottomY))
            }
        }
        p.closeSubpath()
        return p
    }

    /// 빗변 밖이면 (sign, axis), 사다리꼴 안이면 nil.
    func leftoverHit(at point: CGPoint, splitY: CGFloat) -> (sign: Double, axis: SideAxisKind)? {
        guard point.y >= topY - 1, point.y <= bottomY + 1 else { return nil }
        let lx = leftX(atY: point.y)
        let rx = rightX(atY: point.y)
        if point.x < lx {
            return ( -1, point.y < splitY ? .yaw : .pan )
        }
        if point.x > rx {
            return ( 1, point.y < splitY ? .yaw : .pan )
        }
        return nil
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
