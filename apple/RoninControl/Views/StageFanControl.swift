import SwiftUI

/// 무대 부채꼴·틸트에 쓰는 soft/hard 한계(도).
/// soft = 화면에 그리는 가동 범위, hard = 절대 홈 기준 상한(팬 좌·우 각 120° 미만).
/// 런타임 기기세팅이 오면 soft만 덮어쓰고 hard는 올리지 않습니다(soft 홈 드리프트 금지).
enum StageAxisLimits {
    /// 팬 soft 반각 기본(홈 기준 ±). hard 미만으로 유지.
    static let panSoftHalfDefault = 80.0
    /// 팬 hard 반각 — 좌·우 각 120° 미만(모터 잠김·선꼬임 방지).
    static let panHardHalfCap = 119.0
    /// 틸트 soft 위(+)/아래(−) 기본.
    static let tiltSoftUpDefault = 35.0
    static let tiltSoftDownDefault = 30.0
    /// 틸트 hard(기계·앱 공통 안전).
    static let tiltHardUpCap = 90.0
    static let tiltHardDownCap = 56.0

    /// soft 팬 반각을 hard 캡으로 자릅니다.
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

/// 무대에 자리를 잡은 **로닌(RS2/SC)** 주 조작판.
/// PTZ는 느려서 부채 Force 방식이 안 맞아 기존 원형 패드를 유지한다(이 뷰 미사용).
/// **부채꼴** + **중앙 원 버튼(줌 게이트)** + **세로 틸트** + **양옆(위=요·아래=팬)**.
///
/// # Force Mobile 식 매핑(앱→기존 stick/zoom 경로)
/// - **부채 각도 → 팬(-1…1)** (항상). soft 반각 가장자리=풀.
/// - **줌은 중앙 원을 누른 채** 부채를 끌 때만: 반지름→줌 rate  
///   (안쪽 줌아웃 · 중앙띠 정지 · 바깥 줌인). 중앙을 안 누르면 위치(팬)만.
/// - **왼쪽 세로 슬라이드 → 틸트만**. **양옆** 위=요 · 아래=팬 홀드.
/// - **손 떼기 → stop**. soft 홈 재설정 없음.
struct StageFanControl: View {
    var title: String = "무대"
    @Binding var speedTier: Int
    var statusText: String = "대기"
    var statusKind: PadStatusKind = .idle
    /// soft 가동 반각(도). hard 캡으로 잘린 값.
    var softPanHalfDegrees: Double = StageAxisLimits.softPanHalf()
    var softTiltUpDegrees: Double = StageAxisLimits.softTiltUp()
    var softTiltDownDegrees: Double = StageAxisLimits.softTiltDown()
    /// 줌 조작 표시(RS2). SC 등은 false.
    var showZoom: Bool = true
    var showFocus: Bool = false
    var showIris: Bool = false
    var volunteerLock: Bool = false

    /// pan/tilt = -1…1, speed = 공용 단 배율(기존 onNudge와 동일).
    var onNudge: (_ pan: Double, _ tilt: Double, _ speed: Double) -> Void
    /// 부채에서 팬·틸트·줌을 한 번에 보낼 때. zoomDir: -1/0/+1.
    var onDrive: ((_ pan: Double, _ tilt: Double, _ zoomDir: Int, _ speed: Double) -> Void)? = nil
    /// 양옆 위칸 요 홀드. sign -1=왼쪽 · +1=오른쪽. 기존 rate roll(°/s) 경로.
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
    /// 중앙 원 버튼을 누르고 있는 동안(다른 손가락으로 부채 드래그 시 줌 허용).
    @State private var centerHeld = false
    /// 이번 부채 드래그가 줌을 쓸지(중앙에서 시작했거나 중앙 홀드 중).
    @State private var fanZoomArmed = false
    /// 중앙 원 제스처가 부채 드래그까지 이끌었는지(한 손가락 팬+줌).
    @State private var centerDrivesFan = false
    /// 부채 양옆 홀드: 요 또는 팬 단추(부호 −1/+1).
    @State private var sideHold: SideAxisHold? = nil
    @State private var fingerInFan: CGPoint? = nil
    @State private var holdRefresh: Timer? = nil

    private let accent = Color(red: 0.18, green: 0.55, blue: 0.95)
    private let moveAmber = Color(red: 0.95, green: 0.72, blue: 0.28)
    private let okGreen = Color(red: 0.35, green: 0.78, blue: 0.55)
    private let failOrange = Color(red: 0.95, green: 0.45, blue: 0.25)
    private let pad = Color(red: 0.16, green: 0.17, blue: 0.19)
    private let ink = Color.white.opacity(0.92)
    /// 준 표 App↔C3 UDP 20ms.
    private let holdRefreshSec: TimeInterval = 0.02

    private var tier: SpeedTier { SpeedTier(rawValue: speedTier) ?? .normal }
    private var panHalf: Double { StageAxisLimits.softPanHalf(softPanHalfDegrees) }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            headerRow
            GeometryReader { geo in
                // 속도·틸트는 유지. 부채 양옆에 요/팬 열(속도·고정9는 건드리지 않음).
                let railW: CGFloat = max(64, min(92, geo.size.width * 0.13))
                let tiltW: CGFloat = max(48, min(62, geo.size.width * 0.09))
                let sideW: CGFloat = max(52, min(68, geo.size.width * 0.10))
                let fanW = max(140, geo.size.width - railW - tiltW - sideW * 2 - 16)
                HStack(alignment: .center, spacing: 4) {
                    speedStopRail
                        .frame(width: railW, height: geo.size.height)
                    tiltSlide
                        .frame(width: tiltW, height: max(140, geo.size.height - 4))
                    sideAxisColumn(sign: -1)
                        .frame(width: sideW, height: geo.size.height)
                    fanSector
                        .frame(width: fanW, height: geo.size.height)
                        .frame(maxWidth: .infinity)
                    sideAxisColumn(sign: 1)
                        .frame(width: sideW, height: geo.size.height)
                }
                .padding(4)
                .frame(width: geo.size.width, height: geo.size.height)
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
            Text("부채=팬 · 중앙 누른 채=줌 · 세로=틸트 · 양옆 요/팬 · ±\(Int(panHalf.rounded()))°")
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
                    .help("시선고정으로 둔 기본 위치로 복귀합니다. soft 홈을 다시 잡지 않습니다.")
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

    /// 공용 느림·보통·빠름 + 정지(새 연속 속도 슬라이더 없음).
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

    /// 부채 양옆: 위=요 · 아래=팬. sign −1=왼쪽 · +1=오른쪽. 홀드 반복·떼면 정지.
    private func sideAxisColumn(sign: Double) -> some View {
        let arrow = sign < 0 ? "◀" : "▶"
        let sideLabel = sign < 0 ? "왼쪽" : "오른쪽"
        return VStack(spacing: 4) {
            sideHoldCell(
                title: "요",
                subtitle: arrow,
                axis: .yaw,
                sign: sign,
                accessibility: "요 \(sideLabel)"
            )
            sideHoldCell(
                title: "팬",
                subtitle: arrow,
                axis: .pan,
                sign: sign,
                accessibility: "팬 \(sideLabel)"
            )
        }
        .padding(.vertical, 2)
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
        return VStack(spacing: 2) {
            Text(title)
                .font(.system(size: 14, weight: .bold))
            Text(subtitle)
                .font(.system(size: 16, weight: .bold))
        }
        .foregroundStyle(held ? Color.black : ink)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(held ? moveAmber : Color.white.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(held ? moveAmber : Color.white.opacity(0.28), lineWidth: held ? 2 : 1)
        )
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    let next: SideAxisHold = axis == .yaw ? .yaw(sign) : .pan(sign)
                    if sideHold != next {
                        // 양옆은 부채·틸트와 동시에 안 씀(한 축만).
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
        .help(axis == .yaw
              ? "누르는 동안 요(짐벌 방위)를 \(sign < 0 ? "왼쪽" : "오른쪽")으로 돌립니다."
              : "누르는 동안 팬을 \(sign < 0 ? "왼쪽" : "오른쪽")으로 돌립니다.")
    }

    /// 부채 바로 왼쪽 세로 틸트. 위=카메라 위(+), 아래=아래(−).
    private var tiltSlide: some View {
        GeometryReader { geo in
            let track = RoundedRectangle(cornerRadius: 10)
            let knobY = geo.size.height * 0.5 - CGFloat(tiltNorm) * (geo.size.height * 0.42)
            ZStack {
                track.fill(Color.black.opacity(0.55))
                track.stroke(tiltActive ? moveAmber : Color.white.opacity(0.25), lineWidth: tiltActive ? 2 : 1)
                // 중앙 0선
                Path { p in
                    p.move(to: CGPoint(x: 6, y: geo.size.height * 0.5))
                    p.addLine(to: CGPoint(x: geo.size.width - 6, y: geo.size.height * 0.5))
                }
                .stroke(Color.white.opacity(0.35), lineWidth: 1)
                VStack {
                    Text("위")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(ink.opacity(0.8))
                    Spacer()
                    Text("틸트")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(ink)
                    Text("±\(Int(max(softTiltUpDegrees, softTiltDownDegrees).rounded()))°")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(ink.opacity(0.65))
                    Spacer()
                    Text("아래")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(ink.opacity(0.8))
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
            .help("위아래로 밀어 틸트만 조종합니다. 손을 떼면 정지합니다.")
        }
    }

    /// soft 가동 부채. 각도=팬. 줌은 중앙 원을 누른 채(또는 중앙에서 드래그)일 때만.
    private var fanSector: some View {
        GeometryReader { geo in
            let apex = CGPoint(x: geo.size.width * 0.5, y: geo.size.height * 0.92)
            let radius = min(geo.size.width * 0.48, geo.size.height * 0.82)
            let centerR = max(26, min(34, radius * 0.18))
            // 중앙 원은 꼭짓점(카메라) 바로 위 — 누르고 끌면 팬+줌.
            let centerPt = CGPoint(x: apex.x, y: apex.y - centerR * 0.15)
            let zoomOn = showZoom && (centerHeld || fanZoomArmed)
            ZStack {
                fanPath(apex: apex, radius: radius, halfDegrees: StageAxisLimits.panHardHalfCap)
                    .stroke(Color.white.opacity(0.10), lineWidth: 1)
                fanPath(apex: apex, radius: radius, halfDegrees: panHalf)
                    .fill(Color(red: 0.20, green: 0.45, blue: 0.75).opacity(0.28))
                fanPath(apex: apex, radius: radius, halfDegrees: panHalf)
                    .stroke(fanActive ? moveAmber : accent.opacity(0.85), lineWidth: fanActive ? 2.5 : 1.5)
                Path { p in
                    p.move(to: apex)
                    p.addLine(to: CGPoint(x: apex.x, y: apex.y - radius))
                }
                .stroke(Color.white.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                if showZoom {
                    fanPath(apex: apex, radius: radius * 0.55, halfDegrees: panHalf)
                        .stroke(Color.white.opacity(zoomOn ? 0.35 : 0.12), lineWidth: 1)
                    fanPath(apex: apex, radius: radius * 0.45, halfDegrees: panHalf)
                        .stroke(Color.white.opacity(zoomOn ? 0.35 : 0.12), lineWidth: 1)
                }
                Text("시선")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(ink.opacity(0.7))
                    .position(x: apex.x, y: apex.y - radius - 10)
                Text("◀ \(Int(panHalf.rounded()))°")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(ink.opacity(0.65))
                    .position(x: apex.x - radius * 0.55, y: apex.y - radius * 0.35)
                Text("\(Int(panHalf.rounded()))° ▶")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(ink.opacity(0.65))
                    .position(x: apex.x + radius * 0.55, y: apex.y - radius * 0.35)
                if showZoom {
                    Text(zoomOn ? "줌아웃" : "")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(ink.opacity(0.55))
                        .position(x: apex.x, y: apex.y - radius * 0.28)
                    Text(zoomOn ? "줌인" : "위치만 · 중앙=줌")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(ink.opacity(0.55))
                        .position(x: apex.x, y: apex.y - radius * 0.78)
                }
                if let finger = fingerInFan {
                    Circle()
                        .fill(moveAmber)
                        .frame(width: 18, height: 18)
                        .position(finger)
                }
                // 중앙 원: 누른 채 부채를 끌면 팬+줌. 안 누르면 팬만.
                if showZoom {
                    fanCenterButton(size: centerR * 2, held: centerHeld || fanZoomArmed)
                        .position(centerPt)
                        .simultaneousGesture(
                            // 부채와 같은 좌표 공간 — 중앙에서 끌면 팬+줌.
                            DragGesture(minimumDistance: 0, coordinateSpace: .named("roninFan"))
                                .onChanged { value in
                                    centerHeld = true
                                    sideHold = nil
                                    if !fanActive {
                                        fanZoomArmed = true
                                    }
                                    // 중앙에서 충분히 끌면 이 손가락이 부채를 담당.
                                    if hypot(value.translation.width, value.translation.height) > 10 {
                                        centerDrivesFan = true
                                    }
                                    applyFanTouch(
                                        at: value.location,
                                        apex: apex,
                                        radius: radius,
                                        allowZoom: true
                                    )
                                }
                                .onEnded { _ in
                                    centerHeld = false
                                    if centerDrivesFan {
                                        centerDrivesFan = false
                                        endFanGesture()
                                    } else {
                                        // 중앙만 뗌: 줌 게이트 해제. 다른 손가락 팬은 유지.
                                        fanZoomArmed = false
                                        if fanZoomDir != 0 {
                                            fanZoomDir = 0
                                            onZoomStop()
                                        }
                                        if fanActive {
                                            emitMotion()
                                        }
                                    }
                                }
                        )
                }
                Text(showZoom ? (zoomOn ? "팬+줌" : "팬만") : "각도=팬")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(ink.opacity(0.85))
                    .position(x: apex.x, y: min(geo.size.height - 8, apex.y + centerR + 14))
            }
            .contentShape(Rectangle())
            .coordinateSpace(name: "roninFan")
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("roninFan"))
                    .onChanged { value in
                        if !fanActive {
                            let sx = value.startLocation.x - centerPt.x
                            let sy = value.startLocation.y - centerPt.y
                            let fromCenter = showZoom && hypot(sx, sy) <= centerR
                            fanZoomArmed = fromCenter || centerHeld
                        }
                        applyFanTouch(
                            at: value.location,
                            apex: apex,
                            radius: radius,
                            allowZoom: showZoom && (fanZoomArmed || centerHeld)
                        )
                    }
                    .onEnded { _ in
                        endFanGesture()
                    }
            )
            .accessibilityLabel("가동 부채. 팬은 끌기, 줌은 중앙 원을 누른 채.")
        }
    }

    private func fanCenterButton(size: CGFloat, held: Bool) -> some View {
        ZStack {
            Circle()
                .fill(held ? moveAmber : Color(red: 0.28, green: 0.29, blue: 0.32))
            Circle()
                .stroke(held ? moveAmber : Color.white.opacity(0.55), lineWidth: held ? 2.5 : 1.5)
            VStack(spacing: 0) {
                Image(systemName: "plus.magnifyingglass")
                    .font(.system(size: max(12, size * 0.28), weight: .bold))
                Text("줌")
                    .font(.system(size: max(9, size * 0.18), weight: .bold))
            }
            .foregroundStyle(held ? Color.black : ink)
        }
        .frame(width: size, height: size)
        .accessibilityLabel("줌 중앙 버튼. 누른 채 부채를 끌면 팬과 줌.")
        .help("누른 채로 부채를 끌면 위치와 줌을 함께 움직입니다. 안 누르면 위치만.")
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
                Button("+조리개") { onIrisStep(1) }
                    .buttonStyle(DeskButtonStyle())
                Button("−조리개") { onIrisStep(-1) }
                    .buttonStyle(DeskButtonStyle())
                Button("자동") { onIrisAuto() }
                    .buttonStyle(DeskButtonStyle(selected: true))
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

    private func fanPath(apex: CGPoint, radius: CGFloat, halfDegrees: Double) -> Path {
        var path = Path()
        let start = (-halfDegrees - 90) * .pi / 180
        let end = (halfDegrees - 90) * .pi / 180
        path.move(to: apex)
        path.addArc(center: apex, radius: radius, startAngle: .radians(start), endAngle: .radians(end), clockwise: false)
        path.closeSubpath()
        return path
    }

    /// 꼭짓점=카메라, 위=시선. 각도→팬. allowZoom일 때만 반지름→줌.
    private func applyFanTouch(at point: CGPoint, apex: CGPoint, radius: CGFloat, allowZoom: Bool) {
        sideHold = nil
        let dx = point.x - apex.x
        let dy = apex.y - point.y // 위가 +
        let dist = hypot(dx, dy)
        guard dist > 8 else {
            fanActive = true
            fanPan = 0
            fanZoomDir = 0
            fingerInFan = apex
            emitMotion()
            startHoldRefresh()
            return
        }
        // atan2(x, y): 시선(위)=0°, 오른쪽=+
        let deg = atan2(dx, dy) * 180 / .pi
        let clampedDeg = min(panHalf, max(-panHalf, Double(deg)))
        let pan = clampedDeg / panHalf
        var zoomDir = 0
        // 중앙 원을 누른 채(또는 중앙에서 시작)일 때만 깊이=줌.
        if allowZoom && showZoom {
            let r = min(1, Double(dist / radius))
            if r < 0.45 {
                zoomDir = -1
            } else if r > 0.55 {
                zoomDir = 1
            }
        }
        let clipped = CGPoint(
            x: apex.x + CGFloat(sin(clampedDeg * .pi / 180)) * min(CGFloat(dist), radius),
            y: apex.y - CGFloat(cos(clampedDeg * .pi / 180)) * min(CGFloat(dist), radius)
        )
        fanActive = true
        fanPan = pan
        fanZoomDir = zoomDir
        fingerInFan = clipped
        emitMotion()
        startHoldRefresh()
    }

    private func emitMotion() {
        if let sideHold {
            switch sideHold {
            case .yaw(let sign):
                onYawHold(sign)
            case .pan(let sign):
                onNudge(sign, 0, tier.amount)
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
                if zoomDir != 0 {
                    onZoomHold(zoomDir)
                } else {
                    onZoomStop()
                }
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

/// 부채 양옆 홀드 축.
private enum SideAxisKind {
    case yaw
    case pan
}

private enum SideAxisHold: Equatable {
    case yaw(Double)
    case pan(Double)
}
