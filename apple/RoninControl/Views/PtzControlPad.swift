import SwiftUI

/// 원형 4방향 패드에 속도(느림|보통|빠름)·정지를 한 덩어리로 붙입니다.
/// 촬영기법(이동·뮤뱅)·고정 프리셋은 오른쪽 패널입니다.
struct PtzControlPad: View {
    var title: String = "PTZ"
    /// 공용 속도 단(0=느림·미세, 1=보통, 2=빠름).
    @Binding var speedTier: Int
    @Binding var zoom: Double
    @Binding var focus: Double
    @Binding var iris: Double
    var showFocus: Bool = true
    var showIris: Bool = true
    var showZoom: Bool = true
    var statusText: String = "대기"
    var statusKind: PadStatusKind = .idle
    var heldDirection: Int? = nil
    /// pan/tilt 는 -1…1, speed 는 공용 단 배율.
    var onNudge: (_ pan: Double, _ tilt: Double, _ speed: Double) -> Void
    var onStop: () -> Void
    var onHome: (() -> Void)? = nil
    /// 절대 줌(0…1). 홀드 버튼이 주 조작이고, 장면 저장 등과 맞출 때 씁니다.
    var onZoomChanged: (Double) -> Void
    /// 줌 홀드: +1 줌인, −1 줌아웃, 떼면 onZoomStop.
    var onZoomHold: (Int) -> Void = { _ in }
    var onZoomStop: () -> Void = {}
    var onFocusHold: (Int) -> Void
    var onFocusStop: () -> Void
    var onIrisStep: (Int) -> Void
    var onIrisAuto: () -> Void
    var volunteerLock: Bool = false
    /// 중앙 홈을 눌러 드래그 중이면 조이스틱 모드.
    @State private var homeStickActive = false
    @State private var heldCorner: String? = nil
    /// 8방향 쐐기: 누른 동안 20ms UDP 재송신(준 표 App↔C3).
    @State private var heldPadDir: PadDir? = nil
    @State private var holdPan: Double = 0
    @State private var holdTilt: Double = 0
    @State private var holdRefresh: Timer? = nil
    /// 모서리(줌 등) 홀드 틱. nil 이면 패드의 onNudge(holdPan/Tilt).
    @State private var holdCornerTick: (() -> Void)? = nil

    private let accent = Color(red: 0.18, green: 0.55, blue: 0.95)
    /// 준 표: App↔C3 UDP 20ms 고정.
    private let holdRefreshSec: TimeInterval = 0.02
    private let pad = Color(red: 0.16, green: 0.17, blue: 0.19)
    private let ink = Color.white.opacity(0.92)
    private let moveAmber = Color(red: 0.95, green: 0.72, blue: 0.28)
    private let okGreen = Color(red: 0.35, green: 0.78, blue: 0.55)
    private let failOrange = Color(red: 0.95, green: 0.45, blue: 0.25)

    private var tier: SpeedTier { SpeedTier(rawValue: speedTier) ?? .normal }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(ink)
                    .lineLimit(1)
                statusChip
                if volunteerLock {
                    Text("잠금")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.white.opacity(0.12), in: Capsule())
                }
                Spacer(minLength: 0)
                Text("제자리=기본 복귀 · 시선고정=리셋")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            // 속도·정지를 원형 패드와 같은 카드에 완전 부착(틈·다른 배경 없음).
            GeometryReader { geo in
                // TF104: 속도 레일 1/4 축소 → 원형 패드 확대.
                let railW: CGFloat = max(66, min(84, geo.size.width * 0.165))
                let padSide = max(140, min(geo.size.height - 8, geo.size.width - railW - 10))
                HStack(alignment: .center, spacing: 0) {
                    leftButtonRail
                        .frame(width: railW, height: padSide)
                    eightWayPad
                        .frame(width: padSide, height: padSide)
                        .clipped()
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
        }
    }

    /// 패드에 붙은 속도·정지 레일. 줌·포커스·조리개는 원형 모서리·아래.
    private var leftButtonRail: some View {
        GeometryReader { geo in
            let innerW = geo.size.width - 6
            let gaps: CGFloat = 3 * 3
            let each = max(40, (geo.size.height - gaps - 6) / 4)
            VStack(spacing: 3) {
                ForEach(SpeedTier.allCases) { item in
                    speedTierButton(item)
                        .frame(width: innerW, height: each)
                }
                railActionButton(title: "정지", symbol: "stop.fill", selected: false) {
                    onStop()
                }
                .frame(width: innerW, height: each)
            }
            .padding(.leading, 2)
            .padding(.vertical, 2)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .center)
            .clipped()
        }
    }

    private func speedTierButton(_ item: SpeedTier) -> some View {
        let selected = speedTier == item.rawValue
        return Button {
            speedTier = item.rawValue
        } label: {
            VStack(spacing: 2) {
                runnerStack(count: item.runnerCount, selected: selected)
                Text(item.title)
                    .font(.system(size: 12, weight: .bold))
            }
            .foregroundStyle(selected ? ink : ink.opacity(0.85))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(selected ? accent.opacity(0.45) : Color.white.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(selected ? accent : Color.white.opacity(0.2), lineWidth: selected ? 2 : 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("속도 \(item.title)")
    }

    private func railActionButton(title: String, symbol: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .bold))
                Text(title)
                    .font(.system(size: 12, weight: .bold))
            }
            .foregroundStyle(ink)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(selected ? Color(red: 0.36, green: 0.28, blue: 0.12) : Color.white.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(selected ? Color(red: 0.93, green: 0.78, blue: 0.42) : Color.white.opacity(0.25), lineWidth: selected ? 2 : 1)
            )
        }
        .buttonStyle(.plain)
    }

    private var statusChip: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)
            Text(statusText)
                .font(.caption2.weight(.bold))
                .foregroundStyle(statusColor)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(statusColor.opacity(0.15), in: Capsule())
        .accessibilityLabel("상태 \(statusText)")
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

    /// 원형 4방향 + 모서리 줌/포커스. 아래에 조리개(밝기).
    private var eightWayPad: some View {
        GeometryReader { geo in
            let showIrisRow = showIris && !volunteerLock
            let irisH: CGFloat = showIrisRow ? max(40, min(52, geo.size.height * 0.14)) : 0
            let side = max(130, min(geo.size.width, geo.size.height - irisH - (showIrisRow ? 4 : 0)) - 1)
            VStack(spacing: 2) {
                padDisk(side: side)
                    .frame(width: geo.size.width, height: side)
                if showIrisRow {
                    irisBrightnessRow
                        .frame(width: max(0, geo.size.width - 8), height: irisH)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .center)
        }
    }

    private func padDisk(side: CGFloat) -> some View {
        let btn = max(48, side * 0.22)
        let ring = max(38, side * 0.5 - btn * 0.5)
        let home = max(60, side * 0.28)
        let corner = max(44, side * 0.20)
        return ZStack {
            Circle()
                .fill(Color.black.opacity(0.55))
                .overlay(Circle().stroke(Color.white.opacity(0.25), lineWidth: 1.5))
                .frame(width: side, height: side)
            // 상하좌우만 — 대각은 줌·포커스 자리.
            ForEach([PadDir.up, .right, .down, .left]) { dir in
                padWedge(dir, ring: ring, button: btn)
            }
            // 오른쪽: 대각 위=줌인 · 대각 아래=줌아웃. 왼쪽: 포커스.
            if showZoom {
                cornerHold(id: "zoomIn", title: "T", subtitle: "줌인", size: corner) {
                    onZoomHold(1)
                } onEnd: {
                    onZoomStop()
                }
                .offset(cornerOffset(degrees: 45, ring: ring))
                cornerHold(id: "zoomOut", title: "W", subtitle: "줌아웃", size: corner) {
                    onZoomHold(-1)
                } onEnd: {
                    onZoomStop()
                }
                .offset(cornerOffset(degrees: 135, ring: ring))
            }
            if showFocus {
                cornerHold(id: "focusFar", title: "F+", subtitle: "포커스", size: corner) {
                    onFocusHold(1)
                } onEnd: {
                    onFocusStop()
                }
                .offset(cornerOffset(degrees: 315, ring: ring))
                cornerHold(id: "focusNear", title: "F−", subtitle: "포커스", size: corner) {
                    onFocusHold(-1)
                } onEnd: {
                    onFocusStop()
                }
                .offset(cornerOffset(degrees: 225, ring: ring))
            }
            homeButton(size: home)
        }
        .frame(width: side, height: side)
    }

    private func cornerOffset(degrees: Double, ring: CGFloat) -> CGSize {
        let rad = degrees * .pi / 180
        return CGSize(width: sin(rad) * Double(ring), height: -cos(rad) * Double(ring))
    }

    private func cornerHold(
        id: String,
        title: String,
        subtitle: String,
        size: CGFloat,
        onBegin: @escaping () -> Void,
        onEnd: @escaping () -> Void
    ) -> some View {
        let held = heldCorner == id
        let fontSize = max(12, size * 0.32)
        return VStack(spacing: 0) {
            Text(title)
                .font(.system(size: fontSize, weight: .bold))
            Text(subtitle)
                .font(.system(size: max(9, size * 0.18), weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .foregroundStyle(held ? Color.black : ink)
        .frame(width: size, height: size)
        .background(Circle().fill(held ? moveAmber : Color.white.opacity(0.12)))
        .overlay(Circle().stroke(held ? moveAmber : Color.white.opacity(0.35), lineWidth: held ? 2 : 1))
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    // 첫 누름 + 20ms 재송신(모서리 rate/zoom). 손가락 정지 시에도 Timer.
                    if heldCorner != id {
                        heldCorner = id
                        onBegin()
                        startHoldRefresh(pan: 0, tilt: 0, cornerTick: onBegin)
                    }
                }
                .onEnded { _ in
                    heldCorner = nil
                    stopHoldRefresh()
                    onEnd()
                }
        )
        .accessibilityLabel("\(subtitle) \(title)")
        .help(subtitle)
    }

    private func homeButton(size: CGFloat) -> some View {
        let icon = max(18, size * 0.36)
        let stickThreshold: CGFloat = 12
        let stickRadius = max(size * 0.45, 28)
        return Image(systemName: homeStickActive ? "circle.circle.fill" : "house.fill")
            .font(.system(size: icon, weight: .bold))
            .foregroundStyle(homeStickActive ? Color.black : ink)
            .frame(width: size, height: size)
            .background(
                Circle().fill(homeStickActive ? moveAmber : Color(red: 0.28, green: 0.29, blue: 0.32))
            )
            .overlay(
                Circle().stroke(
                    homeStickActive ? moveAmber : Color.white.opacity(0.45),
                    lineWidth: homeStickActive ? 2 : 1.5
                )
            )
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let dx = value.translation.width
                    let dy = value.translation.height
                    let dist = hypot(dx, dy)
                    if dist >= stickThreshold {
                        homeStickActive = true
                        // TF104: PTZ 팬 좌우 반전(화면 왼쪽=카메라 왼쪽).
                        let pan = Double(min(1, max(-1, -dx / stickRadius)))
                        let tilt = Double(min(1, max(-1, -dy / stickRadius)))
                        onNudge(pan, tilt, tier.amount)
                        startHoldRefresh(pan: pan, tilt: tilt)
                    }
                }
                .onEnded { value in
                    let wasStick = homeStickActive
                    homeStickActive = false
                    stopHoldRefresh()
                    if wasStick || hypot(value.translation.width, value.translation.height) >= stickThreshold {
                        onStop()
                    } else if let onHome {
                        onHome()
                    } else {
                        onStop()
                    }
                }
        )
        .accessibilityLabel("제자리 복귀 · 끌면 조이스틱")
        .help("짧게 누르면 시선고정으로 둔 기본 위치로 복귀합니다. 리셋(영점)은 시선고정입니다. 누른 채 끌면 조이스틱입니다.")
    }

    private func padWedge(_ dir: PadDir, ring: CGFloat, button: CGFloat) -> some View {
        let rad = dir.degrees * .pi / 180
        let held = heldDirection == dir.rawValue
        let fontSize = max(18, button * 0.42)
        let dx = sin(rad) * Double(ring)
        let dy = -cos(rad) * Double(ring)
        return Text(dir.symbol)
            .font(.system(size: fontSize, weight: .bold))
            .foregroundStyle(held ? Color.black : ink)
            .frame(width: button, height: button)
            .background(Circle().fill(held ? moveAmber : Color.white.opacity(0.10)))
            .overlay(Circle().stroke(held ? moveAmber : Color.white.opacity(0.28), lineWidth: held ? 2 : 1))
            .offset(x: dx, y: dy)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        // 방향 변경 즉시 + 누른 동안 20ms 재송신(손가락 정지해도 UDP 유지).
                        if heldPadDir != dir {
                            heldPadDir = dir
                            onNudge(dir.pan, dir.tilt, tier.amount)
                            startHoldRefresh(pan: dir.pan, tilt: dir.tilt)
                        }
                    }
                    .onEnded { _ in
                        heldPadDir = nil
                        stopHoldRefresh()
                        onStop()
                    }
            )
            .accessibilityLabel(dir.label)
    }

    /// 달리는 사람 아이콘을 count개 살짝 겹쳐 그립니다(1=느림, 2=보통, 3=빠름).
    private func runnerStack(count: Int, selected: Bool) -> some View {
        let n = max(1, min(3, count))
        let step: CGFloat = 7
        let width = 14 + CGFloat(n - 1) * step
        return ZStack(alignment: .leading) {
            ForEach(0..<n, id: \.self) { i in
                Image(systemName: "figure.run")
                    .font(.system(size: 14, weight: .bold))
                    .opacity(selected ? 1.0 : 0.75 - Double(n - 1 - i) * 0.08)
                    .offset(x: CGFloat(i) * step)
            }
        }
        .frame(width: width, height: 16, alignment: .leading)
        .frame(maxWidth: .infinity)
    }

    /// iris = 조리개(밝기). 원형 패드 바로 아래에 둡니다.
    private var irisBrightnessRow: some View {
        HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 0) {
                Text("조리개")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(ink)
                Text("밝기")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(ink.opacity(0.7))
            }
            .frame(minWidth: 40)
            Button("+") { onIrisStep(1) }
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(ink)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                .buttonStyle(.plain)
                .accessibilityLabel("조리개 열기 밝게")
            Button("−") { onIrisStep(-1) }
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(ink)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                .buttonStyle(.plain)
                .accessibilityLabel("조리개 닫기 어둡게")
            Button("자동") { onIrisAuto() }
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(ink)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(red: 0.36, green: 0.28, blue: 0.12), in: RoundedRectangle(cornerRadius: 6))
                .buttonStyle(.plain)
                .accessibilityLabel("조리개 자동")
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
        .help("조리개(Iris)는 렌즈 구멍 크기로 화면 밝기를 바꿉니다.")
    }

    /// 누른 동안 20ms마다 재송신. 값은 갱신만 하고 타이머는 재시작하지 않음.
    private func startHoldRefresh(pan: Double, tilt: Double, cornerTick: (() -> Void)? = nil) {
        holdPan = pan
        holdTilt = tilt
        holdCornerTick = cornerTick
        if holdRefresh != nil { return }
        let timer = Timer.scheduledTimer(withTimeInterval: holdRefreshSec, repeats: true) { _ in
            if let tick = holdCornerTick {
                tick()
            } else {
                onNudge(holdPan, holdTilt, tier.amount)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        holdRefresh = timer
    }

    private func stopHoldRefresh() {
        holdRefresh?.invalidate()
        holdRefresh = nil
        holdCornerTick = nil
    }
}

enum PadStatusKind {
    case idle
    case connected
    case moving
    case recording
    case failed
}

enum SpeedTier: Int, CaseIterable, Identifiable {
    case slow = 0
    case normal = 1
    case fast = 2
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .slow: return "느림"
        case .normal: return "보통"
        case .fast: return "빠름"
        }
    }
    /// 러너 겹침 개수: 느림1 · 보통2 · 빠름3.
    var runnerCount: Int {
        switch self {
        case .slow: return 1
        case .normal: return 2
        case .fast: return 3
        }
    }
    /// 느림=미세(0.18), 보통(0.5), 빠름(1.0). PTZ·줌 배율용. 단 간격은 체감이 나게 유지.
    var amount: Double {
        switch self {
        case .slow: return 0.18
        case .normal: return 0.5
        case .fast: return 1.0
        }
    }
    /// 로닌 사다리꼴 풀스틱 °/s. TF124: 빠름=하드웨어 허용 최댓값(절대각 따라잡기 천장).
    /// 범위 세부는 준이 맞출 예정 — 느림/보통은 상대 간격만 유지.
    var panDpsAtFull: Double {
        switch self {
        case .slow: return 14
        case .normal: return 48
        case .fast: return SpeedTier.hardwareMaxPanDps
        }
    }
    /// 틸트 — 팬과 같은 3단. 빠름=하드웨어 최대.
    var tiltDpsAtFull: Double {
        switch self {
        case .slow: return 12
        case .normal: return 40
        case .fast: return SpeedTier.hardwareMaxTiltDps
        }
    }
    /// 요(롤). 빠름=하드웨어 최대.
    var yawDpsAtFull: Double {
        switch self {
        case .slow: return 12
        case .normal: return 40
        case .fast: return SpeedTier.hardwareMaxYawDps
        }
    }
    /// Assist 스틱 포화(~27°/s)보다 큰 절대각 따라잡기 천장. 빠름 단=이 값.
    static let hardwareMaxPanDps: Double = 120
    static let hardwareMaxTiltDps: Double = 100
    static let hardwareMaxYawDps: Double = 100
    /// RS 줌 홀드 기본 속도(보통 단). 느림/빠름은 amount로 배율.
    var zoomHoldBase: Double { 120 }
}

enum PadDir: Int, CaseIterable, Identifiable {
    case up, upRight, right, downRight, down, downLeft, left, upLeft
    var id: Int { rawValue }
    var degrees: Double {
        switch self {
        case .up: return 0
        case .upRight: return 45
        case .right: return 90
        case .downRight: return 135
        case .down: return 180
        case .downLeft: return 225
        case .left: return 270
        case .upLeft: return 315
        }
    }
    /// TF118: 왼쪽 버튼=카메라 왼쪽(Visca 0x01 ← 음수 pan). TF104 반전은 반대로 가서 원복.
    var pan: Double {
        switch self {
        case .left, .upLeft, .downLeft: return -1
        case .right, .upRight, .downRight: return 1
        default: return 0
        }
    }
    var tilt: Double {
        switch self {
        case .up, .upLeft, .upRight: return 1
        case .down, .downLeft, .downRight: return -1
        default: return 0
        }
    }
    var symbol: String {
        switch self {
        case .up: return "▲"
        case .down: return "▼"
        case .left: return "◀"
        case .right: return "▶"
        case .upLeft: return "↖"
        case .upRight: return "↗"
        case .downLeft: return "↙"
        case .downRight: return "↘"
        }
    }
    var label: String {
        switch self {
        case .up: return "위"
        case .down: return "아래"
        case .left: return "왼쪽"
        case .right: return "오른쪽"
        case .upLeft: return "왼쪽 위"
        case .upRight: return "오른쪽 위"
        case .downLeft: return "왼쪽 아래"
        case .downRight: return "오른쪽 아래"
        }
    }
}
