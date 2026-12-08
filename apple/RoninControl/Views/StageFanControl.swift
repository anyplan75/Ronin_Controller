import SwiftUI

/// 무대·로닌 공통 soft/hard(도). UI·보드 setConfig와 동기.
/// RS·SC·Osmo 모두 이 값을 읽고, soft 감속 규칙은 `RoninSoftAbsolute` 공통.
final class StageAxisLimitsStore: ObservableObject {
    static let shared = StageAxisLimitsStore()
    /// v2: 기본 soft/hard를 여유 있게(옛 ±45 저장값 폐기).
    private let key = "[로닌컨트롤]_stage_axis_limits_v2"

    @Published var softPanHalf: Double = StageAxisLimits.panSoftHalfDefault
    @Published var hardPanHalf: Double = StageAxisLimits.panHardHalfCap
    @Published var softYawHalf: Double = StageAxisLimits.yawSoftHalfDefault
    @Published var hardYawHalf: Double = StageAxisLimits.yawHardHalfCap
    @Published var softTiltUp: Double = StageAxisLimits.tiltSoftUpDefault
    @Published var softTiltDown: Double = StageAxisLimits.tiltSoftDownDefault
    @Published var hardTiltUp: Double = StageAxisLimits.tiltHardUpCap
    @Published var hardTiltDown: Double = StageAxisLimits.tiltHardDownCap

    private init() { load() }

    /// 보드 decideg 설정을 앱 공통 ° 한계로 반영(모든 로닌 동일).
    func apply(from cfg: RoninRuntimeConfig) {
        softPanHalf = cfg.softPan / 10.0
        hardPanHalf = cfg.hardPan / 10.0
        softYawHalf = cfg.softRoll / 10.0
        hardYawHalf = cfg.hardRoll / 10.0
        let softTilt = cfg.softTilt / 10.0
        let hardTilt = cfg.hardTilt / 10.0
        softTiltUp = softTilt
        softTiltDown = softTilt
        hardTiltUp = hardTilt
        hardTiltDown = hardTilt
        clampSelf()
        save()
    }

    func clampSelf() {
        softPanHalf = min(hardPanHalf, max(8, softPanHalf))
        hardPanHalf = min(StageAxisLimits.panHardHalfCap, max(softPanHalf, hardPanHalf))
        softYawHalf = min(hardYawHalf, max(8, softYawHalf))
        hardYawHalf = min(StageAxisLimits.yawHardHalfCap, max(softYawHalf, hardYawHalf))
        softTiltUp = min(hardTiltUp, max(5, softTiltUp))
        softTiltDown = min(hardTiltDown, max(5, softTiltDown))
        hardTiltUp = min(StageAxisLimits.tiltHardUpCap, max(softTiltUp, hardTiltUp))
        hardTiltDown = min(StageAxisLimits.tiltHardDownCap, max(softTiltDown, hardTiltDown))
    }

    private func save() {
        let box: [String: Double] = [
            "softPan": softPanHalf, "hardPan": hardPanHalf,
            "softYaw": softYawHalf, "hardYaw": hardYawHalf,
            "softTiltUp": softTiltUp, "softTiltDown": softTiltDown,
            "hardTiltUp": hardTiltUp, "hardTiltDown": hardTiltDown,
        ]
        UserDefaults.standard.set(box, forKey: key)
    }

    private func load() {
        guard let box = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] else { return }
        if let v = box["softPan"] { softPanHalf = v }
        if let v = box["hardPan"] { hardPanHalf = v }
        if let v = box["softYaw"] { softYawHalf = v }
        if let v = box["hardYaw"] { hardYawHalf = v }
        if let v = box["softTiltUp"] { softTiltUp = v }
        if let v = box["softTiltDown"] { softTiltDown = v }
        if let v = box["hardTiltUp"] { hardTiltUp = v }
        if let v = box["hardTiltDown"] { hardTiltDown = v }
        clampSelf()
    }
}

/// 무대 사다리꼴·틸트에 쓰는 soft/hard 한계(도).
/// soft = 앱 절대위치 창. hard = 백업 천장.
/// TF118: soft 감속 후 정지(하드스톱 금지 · 자동홈 금지). UI·보드 설정은 Store.
enum StageAxisLimits {
    /// TF121: 기본 soft를 여유 있게(±45는 너무 좁다는 피드백).
    static let panSoftHalfDefault = 80.0
    static let panHardHalfCap = 110.0
    /// 요(롤)도 팬과 같은 soft/hard.
    static let yawSoftHalfDefault = 80.0
    static let yawHardHalfCap = 110.0
    static let tiltSoftUpDefault = 40.0
    static let tiltSoftDownDefault = 35.0
    static let tiltHardUpCap = 90.0
    static let tiltHardDownCap = 56.0

    static func softPanHalf(_ configured: Double? = nil) -> Double {
        let store = StageAxisLimitsStore.shared
        let raw = configured ?? store.softPanHalf
        return min(store.hardPanHalf, max(8, raw))
    }

    static func softYawHalf(_ configured: Double? = nil) -> Double {
        let store = StageAxisLimitsStore.shared
        let raw = configured ?? store.softYawHalf
        return min(store.hardYawHalf, max(8, raw))
    }

    static func softTiltUp(_ configured: Double? = nil) -> Double {
        let store = StageAxisLimitsStore.shared
        return min(store.hardTiltUp, max(5, configured ?? store.softTiltUp))
    }

    static func softTiltDown(_ configured: Double? = nil) -> Double {
        let store = StageAxisLimitsStore.shared
        return min(store.hardTiltDown, max(5, configured ?? store.softTiltDown))
    }

    static var panHardHalfCapLive: Double { StageAxisLimitsStore.shared.hardPanHalf }
    static var yawHardHalfCapLive: Double { StageAxisLimitsStore.shared.hardYawHalf }
    static var tiltHardUpCapLive: Double { StageAxisLimitsStore.shared.hardTiltUp }
    static var tiltHardDownCapLive: Double { StageAxisLimitsStore.shared.hardTiltDown }

    /// soft 근접 여유(도). soft 감속 구간에 사용.
    static let softApproachMargin = 3.0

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
        if abs(pan) >= panHardHalfCapLive { return true }
        if tilt >= tiltHardUpCapLive || tilt <= -tiltHardDownCapLive { return true }
        return false
    }
}

/// RS·SC·Osmo 공통: 홈 기준 절대각 + soft 감속(하드스톱 금지).
enum RoninSoftAbsolute {
    struct Pose: Equatable {
        var yaw: Double
        var pitch: Double
        var roll: Double
    }

    /// 진행 방향 soft 여유에 따른 0~1 배율. 최소 12%(중간에 끊기지 않음).
    static func softSpeedScale(current: Double, direction: Double, softLo: Double, softHi: Double) -> Double {
        let margin = max(6.0, StageAxisLimits.softApproachMargin * 3.0)
        if direction > 0 {
            let room = softHi - current
            if room <= 0 { return 0 }
            if room >= margin { return 1 }
            return max(0.12, room / margin)
        } else if direction < 0 {
            let room = current - softLo
            if room <= 0 { return 0 }
            if room >= margin { return 1 }
            return max(0.12, room / margin)
        }
        return 0
    }

    /// 호환: target 쪽으로의 감속 슬루.
    static func softSpeedScale(current: Double, target: Double, softLo: Double, softHi: Double) -> Double {
        softSpeedScale(current: current, direction: target - current, softLo: softLo, softHi: softHi)
    }

    static func slewSoft(
        _ current: Double,
        _ target: Double,
        dps: Double,
        dt: TimeInterval,
        softLo: Double,
        softHi: Double
    ) -> Double {
        let scale = softSpeedScale(current: current, target: target, softLo: softLo, softHi: softHi)
        let step = abs(dps) * dt * scale
        if step <= 0.0001 { return current }
        if abs(target - current) <= step { return target }
        return current + (target > current ? step : -step)
    }

    /// 손가락 정규화(-1…1) = **속도 비율**. soft 근처 감속, soft 밖·hard는 클램프.
    /// (위치 스냅이면 중간에서 멈추고 속도단이 안 느껴짐 → TF122 속도 적분.)
    static func step(
        current: Pose,
        panNorm: Double,
        tiltNorm: Double,
        rollNorm: Double,
        panActive: Bool,
        tiltActive: Bool,
        rollActive: Bool,
        panDps: Double,
        tiltDps: Double,
        yawDps: Double,
        dt: TimeInterval
    ) -> Pose {
        let panSoft = StageAxisLimits.softPanHalf()
        let yawSoft = StageAxisLimits.softYawHalf()
        let tiltUp = StageAxisLimits.softTiltUp()
        let tiltDown = StageAxisLimits.softTiltDown()
        let panHard = StageAxisLimits.panHardHalfCapLive
        let yawHard = StageAxisLimits.yawHardHalfCapLive
        let tiltHardUp = StageAxisLimits.tiltHardUpCapLive
        let tiltHardDown = StageAxisLimits.tiltHardDownCapLive

        var next = current
        if panActive, abs(panNorm) > 0.001 {
            let scale = softSpeedScale(current: current.yaw, direction: panNorm, softLo: -panSoft, softHi: panSoft)
            next.yaw = current.yaw + panNorm * panDps * dt * scale
        }
        if tiltActive, abs(tiltNorm) > 0.001 {
            let scale = softSpeedScale(current: current.pitch, direction: tiltNorm, softLo: -tiltDown, softHi: tiltUp)
            next.pitch = current.pitch + tiltNorm * tiltDps * dt * scale
        }
        if rollActive, abs(rollNorm) > 0.001 {
            let scale = softSpeedScale(current: current.roll, direction: rollNorm, softLo: -yawSoft, softHi: yawSoft)
            next.roll = current.roll + rollNorm * yawDps * dt * scale
        }
        next.yaw = min(panSoft, max(-panSoft, next.yaw))
        next.pitch = min(tiltUp, max(-tiltDown, next.pitch))
        next.roll = min(yawSoft, max(-yawSoft, next.roll))
        next.yaw = min(panHard, max(-panHard, next.yaw))
        next.pitch = min(tiltHardUp, max(-tiltHardDown, next.pitch))
        next.roll = min(yawHard, max(-yawHard, next.roll))
        return next
    }
}

/// 로닌(RS2/SC) 주 조작판 — **큰 사다리꼴**이 예전 원형 패드 자리를 채웁니다.
/// PTZ는 원형 패드 유지(이 뷰 미사용).
///
/// # 매핑 (TF114 손가락 MV)
/// - 사다리꼴 가로 → 팬(**카메라 좌우에 맞게 부호 반전**). 손가락으로 MV 궤적 직접 그림.
/// - **오른쪽 세로=줌**(틸트와 대칭). 가운데 줌 버튼 없음.
/// - **멀티터치:** 사다리꼴 + 왼쪽 틸트 + 오른쪽 줌 = 팬+틸트+줌 동시.
/// - 빗변밖 △: 위=요 · 아래=팬. 요는 **요 영역에서 새로 시작한 터치만**.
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
    /// 목표 목업: soft±·제자리·잠금해제 칩 숨김, 각도 표시.
    var compactChrome: Bool = false
    var angleReadout: String? = nil
    var showFocus: Bool = false
    var showIris: Bool = false
    var volunteerLock: Bool = false

    var onNudge: (_ pan: Double, _ tilt: Double, _ speed: Double) -> Void
    var onDrive: ((_ pan: Double, _ tilt: Double, _ zoomDir: Int, _ speed: Double) -> Void)? = nil
    /// 한 패킷에 pan·tilt·roll(요)·줌방향 + 축 활성. 로닌은 절대각 매핑용(비활성 축은 유지).
    var onAxes: ((_ pan: Double, _ tilt: Double, _ roll: Double, _ zoomDir: Int,
                  _ panActive: Bool, _ tiltActive: Bool, _ rollActive: Bool) -> Void)? = nil
    var onYawHold: (_ sign: Double) -> Void = { _ in }
    var onStop: () -> Void
    var onHome: (() -> Void)? = nil
    /// 보조: 모터 잠김 수동 해제(prepare+절대홈). 자동홈이 우선이 아님(사다리꼴=한계정지).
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
    @State private var zoomNorm: Double = 0
    @State private var fanActive = false
    @State private var tiltActive = false
    @State private var zoomActive = false
    @State private var sideHold: SideAxisHold? = nil
    /// 슬롯 제스처가 어디서 시작됐는지 — 사다리꼴 시작이면 끝까지 사다리꼴 클램프.
    @State private var slotOrigin: SlotGestureOrigin? = nil
    @State private var fingerInFan: CGPoint? = nil
    /// 손가락 MV 궤적(음악방송식 그리기 잔상).
    @State private var fingerTrail: [CGPoint] = []
    @State private var holdRefresh: Timer? = nil
    /// 마지막으로 내보낸 줌 방향. 0을 매 틱 보내면 C3가 줌 BLE를 rate보다 우선해 속도가 흔들림.
    @State private var lastZoomDirSent: Int = 0

    private let accent = StudioPalette.accent
    private let moveAmber = StudioPalette.warn
    private let okGreen = StudioPalette.ok
    private let failOrange = StudioPalette.fail
    private let pad = StudioPalette.panel
    private let ink = StudioPalette.ink
    /// C3 BLE gap≈40ms. 바로바로 반응하되 폭주는 막음.
    private let holdRefreshSec: TimeInterval = 0.04
    private let maxTrailPoints = 48

    private var tier: SpeedTier { SpeedTier(rawValue: speedTier) ?? .normal }
    private var panHalf: Double { StageAxisLimits.softPanHalf(softPanHalfDegrees) }

    var body: some View {
        // compactChrome(목업): 헤더를 오버레이로 올려 조작 영역이 아래까지 꽉 차게 함. 임의 축소 금지.
        VStack(alignment: .leading, spacing: compactChrome ? 0 : 4) {
            if !compactChrome {
                headerRow
            }
            GeometryReader { geo in
                // 목표 JPG: 팬슬라이더=조작H·17.39%, 속도/틸트/패드/줌 = fan폭 비율
                let panH = max(28, geo.size.height * TargetLayoutMetrics.panSliderOfPad)
                let railW = geo.size.width * TargetLayoutMetrics.speedOfFan
                let tiltW = geo.size.width * TargetLayoutMetrics.tiltOfFan
                let zoomW = showZoom ? geo.size.width * TargetLayoutMetrics.zoomOfFan : 0
                let slotH = max(1, geo.size.height - panH)
                let slotW = max(1, geo.size.width - railW - tiltW - zoomW)
                VStack(spacing: 0) {
                    HStack(alignment: .center, spacing: 0) {
                        speedStopRail
                            .frame(width: railW, height: slotH)
                        tiltSlide
                            .padding(.top, compactChrome ? 10 : 0)
                            .frame(width: tiltW, height: slotH)
                        mainTrapezoidSlot
                            .frame(width: slotW, height: slotH)
                        if showZoom {
                            zoomSlide
                                .frame(width: zoomW, height: slotH)
                        }
                    }
                    .overlay(alignment: .bottom) {
                        // 목업: 팬/틸트 각도는 패드 하단 정중앙.
                        if compactChrome, let angleReadout {
                            Text(angleReadout)
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .foregroundStyle(StudioPalette.muted)
                                .lineLimit(1)
                                .padding(.bottom, 6)
                        }
                    }
                    panSlide
                        .frame(width: geo.size.width, height: panH)
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                .background(StudioPalette.panel, in: RoundedRectangle(cornerRadius: StudioPalette.cardRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: StudioPalette.cardRadius)
                        .stroke(StudioPalette.slate, lineWidth: 1)
                )
                .overlay(alignment: .topLeading) {
                    if compactChrome {
                        headerRow
                            .padding(.horizontal, 8)
                            .padding(.top, 6)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if showFocus || showIris {
                auxRow
            }
        }
    }

    private var headerRow: some View {
        HStack(spacing: 6) {
            Text("팬 / 틸트 조작")
                .font(.caption.weight(.bold))
                .foregroundStyle(ink)
                .lineLimit(1)
            if !compactChrome {
                statusChip
                Text("soft±\(Int(panHalf.rounded()))°")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let angleReadout {
                    Text(angleReadout)
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(StudioPalette.muted)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if !compactChrome, let onHome {
                Button("제자리") { onHome() }
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(ink)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(StudioPalette.panel, in: RoundedRectangle(cornerRadius: StudioPalette.buttonRadius))
                    .overlay(RoundedRectangle(cornerRadius: StudioPalette.buttonRadius).stroke(StudioPalette.slate, lineWidth: 1))
                    .buttonStyle(.plain)
                    .accessibilityLabel("제자리 복귀")
            }
            if !compactChrome, let onUnlock {
                Button("잠금 해제") { onUnlock() }
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(failOrange)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(StudioPalette.panel, in: RoundedRectangle(cornerRadius: StudioPalette.buttonRadius))
                    .overlay(RoundedRectangle(cornerRadius: StudioPalette.buttonRadius).stroke(failOrange, lineWidth: 1))
                    .buttonStyle(.plain)
                    .accessibilityLabel("잠금 해제. soft/hard 잠김 후 prepare와 절대홈. 사다리꼴은 한계정지, 이 버튼은 보조.")
            }
            if volunteerLock {
                Text("잠금")
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(StudioPalette.panel, in: RoundedRectangle(cornerRadius: StudioPalette.buttonRadius))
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
        case .recording: return StudioPalette.record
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
                            RoundedRectangle(cornerRadius: StudioPalette.buttonRadius)
                                .fill(speedTier == item.rawValue ? StudioPalette.accent : StudioPalette.panel)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: StudioPalette.buttonRadius)
                                .stroke(speedTier == item.rawValue ? StudioPalette.accent : StudioPalette.slate, lineWidth: 1)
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
                    .foregroundStyle(Color.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(StudioPalette.record, in: RoundedRectangle(cornerRadius: StudioPalette.buttonRadius))
                    .overlay(RoundedRectangle(cornerRadius: StudioPalette.buttonRadius).stroke(StudioPalette.record, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .frame(width: innerW, height: each)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .center)
        }
    }

    private var mainTrapezoidSlot: some View {
        trapezoidSurface
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var tiltSlide: some View {
        GeometryReader { geo in
            let track = RoundedRectangle(cornerRadius: StudioPalette.buttonRadius)
            let knobY = geo.size.height * 0.5 - CGFloat(tiltNorm) * (geo.size.height * 0.42)
            ZStack {
                track.fill(Color.black.opacity(0.55))
                track.stroke(tiltActive ? moveAmber : Color.white.opacity(0.25), lineWidth: tiltActive ? 2 : 1)
                Path { p in
                    p.move(to: CGPoint(x: 4, y: geo.size.height * 0.5))
                    p.addLine(to: CGPoint(x: geo.size.width - 4, y: geo.size.height * 0.5))
                }
                .stroke(Color.white.opacity(0.35), lineWidth: 1)
                if !compactChrome {
                    VStack {
                        Text("위").font(.system(size: 10, weight: .bold)).foregroundStyle(ink.opacity(0.8))
                        Spacer()
                        Text("틸트").font(.system(size: 11, weight: .bold)).foregroundStyle(ink)
                        Spacer()
                        Text("아래").font(.system(size: 10, weight: .bold)).foregroundStyle(ink.opacity(0.8))
                    }
                    .padding(.vertical, 6)
                }
                Circle()
                    .fill(tiltActive ? moveAmber : Color.white.opacity(0.85))
                    .frame(width: 22, height: 22)
                    .position(x: geo.size.width * 0.5, y: min(geo.size.height - 14, max(14, knobY)))
            }
            .contentShape(Rectangle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let mid = geo.size.height * 0.5
                        let span = geo.size.height * 0.42
                        let raw = Double((mid - value.location.y) / span)
                        tiltNorm = min(1, max(-1, raw))
                        tiltActive = true
                        emitMotion()
                        startHoldRefresh()
                    }
                    .onEnded { _ in
                        tiltActive = false
                        tiltNorm = 0
                        if fanActive || zoomActive || sideHold != nil {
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

    /// 오른쪽 줌 축 — 틸트와 대칭. 위=줌인 · 아래=줌아웃.
    private var zoomSlide: some View {
        GeometryReader { geo in
            let track = RoundedRectangle(cornerRadius: StudioPalette.buttonRadius)
            let knobY = geo.size.height * 0.5 - CGFloat(zoomNorm) * (geo.size.height * 0.42)
            ZStack {
                track.fill(Color.black.opacity(0.55))
                track.stroke(zoomActive ? moveAmber : Color.white.opacity(0.25), lineWidth: zoomActive ? 2 : 1)
                Path { p in
                    p.move(to: CGPoint(x: 4, y: geo.size.height * 0.5))
                    p.addLine(to: CGPoint(x: geo.size.width - 4, y: geo.size.height * 0.5))
                }
                .stroke(Color.white.opacity(0.35), lineWidth: 1)
                if !compactChrome {
                    VStack {
                        Text("인").font(.system(size: 10, weight: .bold)).foregroundStyle(ink.opacity(0.8))
                        Spacer()
                        Text("줌").font(.system(size: 11, weight: .bold)).foregroundStyle(ink)
                        Spacer()
                        Text("아웃").font(.system(size: 10, weight: .bold)).foregroundStyle(ink.opacity(0.8))
                    }
                    .padding(.vertical, 6)
                }
                Circle()
                    .fill(zoomActive ? moveAmber : Color.white.opacity(0.85))
                    .frame(width: 22, height: 22)
                    .position(x: geo.size.width * 0.5, y: min(geo.size.height - 14, max(14, knobY)))
            }
            .contentShape(Rectangle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let mid = geo.size.height * 0.5
                        let span = geo.size.height * 0.42
                        let raw = Double((mid - value.location.y) / span)
                        zoomNorm = min(1, max(-1, raw))
                        zoomActive = true
                        if zoomNorm > 0.12 {
                            fanZoomDir = 1
                        } else if zoomNorm < -0.12 {
                            fanZoomDir = -1
                        } else {
                            fanZoomDir = 0
                        }
                        emitMotion()
                        startHoldRefresh()
                    }
                    .onEnded { _ in
                        zoomActive = false
                        zoomNorm = 0
                        fanZoomDir = 0
                        emitZoomIfNeeded(0, force: true)
                        if fanActive || tiltActive || sideHold != nil {
                            emitMotion()
                        } else {
                            stopHoldRefresh()
                            onStop()
                        }
                    }
            )
            .accessibilityLabel("줌 세로 슬라이드. 위 줌인, 아래 줌아웃.")
        }
    }

    /// 하단 가로 팬 슬라이더(좌·우).
    private var panSlide: some View {
        GeometryReader { geo in
            let track = RoundedRectangle(cornerRadius: StudioPalette.buttonRadius)
            let knobX = geo.size.width * 0.5 + CGFloat(fanPan) * (geo.size.width * 0.42)
            ZStack {
                track.fill(Color.black.opacity(0.45))
                track.stroke(fanActive ? moveAmber : StudioPalette.slate, lineWidth: 1)
                Path { p in
                    p.move(to: CGPoint(x: geo.size.width * 0.5, y: 4))
                    p.addLine(to: CGPoint(x: geo.size.width * 0.5, y: geo.size.height - 4))
                }
                .stroke(StudioPalette.dim, lineWidth: 1)
                if !compactChrome {
                    HStack {
                        Text("좌").font(.system(size: 10, weight: .bold)).foregroundStyle(StudioPalette.muted)
                        Spacer()
                        Text("팬").font(.system(size: 11, weight: .bold).monospacedDigit()).foregroundStyle(ink)
                        Spacer()
                        Text("우").font(.system(size: 10, weight: .bold)).foregroundStyle(StudioPalette.muted)
                    }
                    .padding(.horizontal, 10)
                }
                Circle()
                    .fill(fanActive ? moveAmber : Color.white.opacity(0.85))
                    .frame(width: 22, height: 22)
                    .position(x: min(geo.size.width - 14, max(14, knobX)), y: geo.size.height * 0.5)
            }
            .contentShape(Rectangle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let mid = geo.size.width * 0.5
                        let span = geo.size.width * 0.42
                        let raw = Double((value.location.x - mid) / span)
                        fanPan = min(1, max(-1, raw))
                        fanActive = true
                        emitMotion()
                        startHoldRefresh()
                    }
                    .onEnded { _ in
                        fanActive = false
                        fanPan = 0
                        if tiltActive || zoomActive || sideHold != nil {
                            emitMotion()
                        } else {
                            stopHoldRefresh()
                            onStop()
                        }
                    }
            )
            .accessibilityLabel("팬 가로 슬라이드. 좌·우.")
        }
    }

    /// 슬롯 히트/제스처는 사다리꼴 유지. compactChrome(목업) 보이는 면만 사각+크로스헤어+중앙 퍽.
    private var trapezoidSurface: some View {
        GeometryReader { geo in
            let geom = TrapezoidGeom(size: geo.size)
            let splitY = geom.yawPanSplitY
            ZStack {
                if compactChrome {
                    mockSquarePadSurface(size: geo.size, center: geom.center)
                } else {
                    Color.black.opacity(0.22)
                    leftoverTriangleFill(geom: geom, sign: -1, axis: .yaw, splitY: splitY)
                    leftoverTriangleFill(geom: geom, sign: -1, axis: .pan, splitY: splitY)
                    leftoverTriangleFill(geom: geom, sign: 1, axis: .yaw, splitY: splitY)
                    leftoverTriangleFill(geom: geom, sign: 1, axis: .pan, splitY: splitY)
                    geom.path
                        .fill(StudioPalette.accent.opacity(0.40))
                    geom.path
                        .stroke(fanActive ? moveAmber : accent.opacity(0.9), lineWidth: fanActive ? 3 : 2)
                    Path { p in
                        p.move(to: geom.apex)
                        p.addLine(to: CGPoint(x: geom.apex.x, y: geom.topY))
                    }
                    .stroke(Color.white.opacity(0.45), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                    triangleLabels(geom: geom, splitY: splitY)
                }
                // 손가락 MV 궤적
                if fingerTrail.count >= 2 {
                    Path { p in
                        p.move(to: fingerTrail[0])
                        for pt in fingerTrail.dropFirst() {
                            p.addLine(to: pt)
                        }
                    }
                    .stroke(moveAmber.opacity(0.85), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                }
                Text(fanActive ? "팬 MV" : "손가락으로 팬 그리기")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(ink.opacity(0.65))
                    .position(x: geom.center.x, y: compactChrome ? 18 : geom.topY + 14)
                if let finger = fingerInFan {
                    Circle()
                        .fill(moveAmber)
                        .frame(width: 20, height: 20)
                        .position(finger)
                }
            }
            .contentShape(Rectangle())
            .coordinateSpace(name: "roninTrap")
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("roninTrap"))
                    .onChanged { value in
                        handleSlotDrag(value: value, geom: geom, splitY: splitY)
                    }
                    .onEnded { _ in
                        let wasSide = sideHold != nil
                        sideHold = nil
                        slotOrigin = nil
                        if wasSide {
                            if fanActive || tiltActive || zoomActive {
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
            .accessibilityLabel(compactChrome
                ? "팬 틸트 사각 패드. 크로스헤어와 중앙 퍽."
                : "사다리꼴 팬. 빗변 밖 삼각형 위=요 2/3 아래=팬 1/3. 줌은 오른쪽 축.")
        }
    }

    /// 목표 목업 보이는 면: 사각 패널 + 십자선 + 중앙 원 가이드 + 퍽. 히트 로직은 건드리지 않음.
    private func mockSquarePadSurface(size: CGSize, center: CGPoint) -> some View {
        let inset: CGFloat = 6
        let rect = CGRect(
            x: inset,
            y: inset,
            width: max(1, size.width - inset * 2),
            height: max(1, size.height - inset * 2)
        )
        let guideR = min(rect.width, rect.height) * 0.22
        let puckR: CGFloat = 14
        let stroke = fanActive ? moveAmber : StudioPalette.slate
        return ZStack {
            RoundedRectangle(cornerRadius: StudioPalette.cardRadius)
                .fill(StudioPalette.panel)
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
            RoundedRectangle(cornerRadius: StudioPalette.cardRadius)
                .stroke(stroke, lineWidth: fanActive ? 2 : 1)
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
            // 크로스헤어
            Path { p in
                p.move(to: CGPoint(x: rect.minX + 10, y: center.y))
                p.addLine(to: CGPoint(x: rect.maxX - 10, y: center.y))
                p.move(to: CGPoint(x: center.x, y: rect.minY + 10))
                p.addLine(to: CGPoint(x: center.x, y: rect.maxY - 10))
            }
            .stroke(Color.white.opacity(0.28), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            // 중앙 가이드 원
            Circle()
                .stroke(Color.white.opacity(0.22), lineWidth: 1.5)
                .frame(width: guideR * 2, height: guideR * 2)
                .position(center)
            // 중앙 퍽(손가락 없을 때). 드래그 중엔 fingerInFan이 대체.
            if fingerInFan == nil {
                Circle()
                    .fill(Color.white.opacity(0.55))
                    .frame(width: puckR * 2, height: puckR * 2)
                    .position(center)
            }
        }
        .allowsHitTesting(false)
    }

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

    private func triangleLabels(geom: TrapezoidGeom, splitY: CGFloat) -> some View {
        let yawH = max(1, splitY - geom.topY)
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

    private func handleSlotDrag(
        value: DragGesture.Value,
        geom: TrapezoidGeom,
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
            let pt = value.location
            if let zone = geom.leftoverHit(at: pt, splitY: splitY) {
                let next: SideAxisHold = zone.axis == .yaw ? .yaw(zone.sign) : .pan(zone.sign)
                if slotOrigin == .sideYaw, zone.axis != .yaw { return }
                if slotOrigin == .sidePan, zone.axis != .pan { return }
                if fanActive {
                    fanActive = false
                    fanPan = 0
                    fingerInFan = nil
                    fingerTrail = []
                }
                if sideHold != next {
                    sideHold = next
                    emitMotion()
                    startHoldRefresh()
                } else {
                    emitMotion()
                }
            } else if sideHold != nil {
                emitMotion()
                startHoldRefresh()
            }
        case .trap, .none:
            sideHold = nil
            let clamped = geom.clampIntoTrapezoid(value.location)
            applyTrapTouch(at: clamped, geom: geom)
        }
    }

    private func endFanGesture() {
        fanActive = false
        fanPan = 0
        fingerInFan = nil
        fingerTrail = []
        if slotOrigin == .trap { slotOrigin = nil }
        if tiltActive || zoomActive || sideHold != nil {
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

    /// 사다리꼴 안 터치: 가로→팬(왼쪽=음수). 줌은 오른쪽 축.
    private func applyTrapTouch(at point: CGPoint, geom: TrapezoidGeom) {
        let dx = point.x - geom.apex.x
        let dist = hypot(dx, geom.apex.y - point.y)
        let y = min(geom.apex.y, max(geom.topY, point.y))
        let halfW = max(8, (geom.rightX(atY: y) - geom.leftX(atY: y)) * 0.5)
        guard dist > 2 else {
            fanActive = true
            fanPan = 0
            fingerInFan = geom.apex
            appendTrail(geom.apex)
            emitMotion()
            startHoldRefresh()
            return
        }
        let pan = min(1, max(-1, Double(dx) / Double(halfW)))
        let clampedX = geom.apex.x + CGFloat(pan) * halfW
        let clamped = CGPoint(x: clampedX, y: y)
        fanActive = true
        fanPan = pan
        fingerInFan = clamped
        appendTrail(clamped)
        emitMotion()
        startHoldRefresh()
    }

    private func appendTrail(_ point: CGPoint) {
        if let last = fingerTrail.last, hypot(last.x - point.x, last.y - point.y) < 2 {
            return
        }
        fingerTrail.append(point)
        if fingerTrail.count > maxTrailPoints {
            fingerTrail.removeFirst(fingerTrail.count - maxTrailPoints)
        }
    }

    private func emitMotion() {
        // TF122: 실기·화각과 맞춤. TF121 추가 반전은 패드/화각만 반대로 가서 제거.
        // 사다리꼴 왼쪽(fanPan−) → 음수 팬(카메라 왼쪽). 요/팬 삼각형 부호도 동일.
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
        let zoomFinal: Int = {
            guard showZoom, zoomActive else { return 0 }
            return fanZoomDir
        }()

        if let onAxes {
            let panActive = fanActive || {
                if case .pan = sideHold { return true }
                return false
            }()
            let rollActive: Bool = {
                if case .yaw = sideHold { return true }
                return false
            }()
            onAxes(pan, tilt, roll, zoomFinal, panActive, tiltActive, rollActive)
            emitZoomIfNeeded(zoomFinal, force: false)
            return
        }
        if let onDrive {
            onDrive(pan, tilt, zoomFinal, tier.amount)
            if roll != 0 { onYawHold(roll) }
        } else {
            onNudge(pan, tilt, tier.amount)
            if roll != 0 { onYawHold(roll) }
            emitZoomIfNeeded(zoomFinal, force: false)
        }
    }

    /// 줌 홀드 중 속도단을 바꿔도 새 속도가 나가게 함(같은 방향이라도 주기적으로 재전송).
    private func emitZoomIfNeeded(_ zoomDir: Int, force: Bool) {
        guard showZoom else { return }
        let dir = zoomDir
        if !force, dir == lastZoomDirSent, dir == 0 { return }
        if !force, dir == lastZoomDirSent, dir != 0 {
            // 같은 방향 유지: 속도단 반영을 위해 부모 throttle에 맡기고 재호출.
            onZoomHold(dir)
            return
        }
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
            if fanActive || tiltActive || zoomActive || sideHold != nil {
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
        zoomActive = false
        sideHold = nil
        slotOrigin = nil
        fanPan = 0
        tiltNorm = 0
        zoomNorm = 0
        fanZoomDir = 0
        fingerInFan = nil
        fingerTrail = []
        stopHoldRefresh()
        emitZoomIfNeeded(0, force: true)
    }
}

private enum SlotGestureOrigin {
    case trap
    case sideYaw
    case sidePan
}

/// 아래(카메라) 좁고 위(멀리) 거의 슬롯 폭인 사다리꼴.
private struct TrapezoidGeom {
    let size: CGSize
    private let bottomRatio: CGFloat = 0.48
    private let topRatio: CGFloat = 1.0
    private let vPad: CGFloat = 0.02
    private let hPad: CGFloat = 0.0
    private let yawHeightRatio: CGFloat = 2.0 / 3.0

    var topY: CGFloat { size.height * vPad }
    var bottomY: CGFloat { size.height * (1 - vPad) }
    var height: CGFloat { bottomY - topY }
    var yawPanSplitY: CGFloat { topY + height * yawHeightRatio }
    var apex: CGPoint { CGPoint(x: size.width * 0.5, y: bottomY) }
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

    func clampIntoTrapezoid(_ point: CGPoint) -> CGPoint {
        let y = min(bottomY, max(topY, point.y))
        let lx = leftX(atY: y)
        let rx = rightX(atY: y)
        let x = min(rx, max(lx, point.x))
        return CGPoint(x: x, y: y)
    }

    func leftoverTriangle(sign: Double, axis: SideAxisKind, splitY: CGFloat) -> Path {
        var p = Path()
        if sign < 0 {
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

    func leftoverHit(at point: CGPoint, splitY: CGFloat) -> (sign: Double, axis: SideAxisKind)? {
        guard point.y >= topY - 1, point.y <= bottomY + 1 else { return nil }
        let lx = leftX(atY: point.y)
        let rx = rightX(atY: point.y)
        if point.x < lx {
            return (-1, point.y < splitY ? .yaw : .pan)
        }
        if point.x > rx {
            return (1, point.y < splitY ? .yaw : .pan)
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
