import SwiftUI

/// 원형 4방향 패드 + 모서리 줌/포커스 + 공용 느림|보통|빠름 + 정지.
/// 왼쪽 위=줌아웃, 오른쪽 위=줌인, 아래 왼쪽·오른쪽=포커스. 조리개(밝기)=iris.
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
    var scenes: [PtzScene]
    var selectedScene: Int?
    var twoStep: Binding<Bool>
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
    var onSelectScene: (Int) -> Void
    var onRecall: () -> Void
    var onStopPreset: () -> Void
    var movePaths: [PtzMovePath] = []
    var recallingPathId: UUID? = nil
    var onRecallPath: ((PtzMovePath) -> Void)?
    var onAddPathStep: ((Int) -> Void)?
    var onClearPath: (() -> Void)?
    var volunteerLock: Bool = false
    /// Music Bank: 고정 장면 / 이동 경로.
    @Binding var bankMode: MusicBankMode
    /// 중앙 홈을 눌러 드래그 중이면 조이스틱 모드.
    @State private var homeStickActive = false
    @State private var heldCorner: String? = nil

    private let accent = Color(red: 0.18, green: 0.55, blue: 0.95)
    private let pad = Color(red: 0.16, green: 0.17, blue: 0.19)
    private let ink = Color.white.opacity(0.92)
    private let moveAmber = Color(red: 0.95, green: 0.72, blue: 0.28)
    private let okGreen = Color(red: 0.35, green: 0.78, blue: 0.55)
    private let failOrange = Color(red: 0.95, green: 0.45, blue: 0.25)
    private let fixedTeal = Color(red: 0.30, green: 0.72, blue: 0.78)
    private let pathAmber = Color(red: 0.92, green: 0.62, blue: 0.22)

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
            }

            // 패드는 높이만큼 정사각, 남는 폭은 왼쪽·Music Bank. 양옆은 약간의 간격만.
            GeometryReader { geo in
                let gap: CGFloat = 8
                let minLeft: CGFloat = 92
                let minRight: CGFloat = 220
                let maxPad = max(120, geo.size.width - minLeft - minRight - gap * 2)
                let padSide = max(120, min(geo.size.height, maxPad))
                let leftW = max(minLeft, min(120, (geo.size.width - padSide - gap * 2) * 0.28))
                HStack(alignment: .center, spacing: gap) {
                    leftButtonRail
                        .frame(width: leftW, height: geo.size.height)
                        .background(pad, in: RoundedRectangle(cornerRadius: 8))

                    eightWayPad
                        .frame(width: padSide, height: padSide)
                        .clipped()
                        .background(pad, in: RoundedRectangle(cornerRadius: 8))

                    musicBankBlock
                        .padding(2)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .frame(height: geo.size.height)
                        .background(pad, in: RoundedRectangle(cornerRadius: 8))
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// 왼쪽은 속도·정지만. 줌·포커스·조리개는 원형 패드 모서리·아래에 둡니다.
    private var leftButtonRail: some View {
        GeometryReader { geo in
            let innerW = geo.size.width - 4
            let gaps: CGFloat = 3 * 2
            let each = max(36, (geo.size.height - gaps - 4) / 4)
            VStack(spacing: 2) {
                ForEach(SpeedTier.allCases) { item in
                    speedTierButton(item)
                        .frame(width: innerW, height: each)
                }
                railActionButton(title: "정지", symbol: "stop.fill", selected: false) {
                    onStop()
                    onStopPreset()
                }
                .frame(width: innerW, height: each)
            }
            .padding(2)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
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
                    .font(.system(size: 10, weight: .bold))
            }
            .foregroundStyle(selected ? ink : ink.opacity(0.85))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(selected ? accent.opacity(0.45) : Color.white.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6)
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
                    .font(.system(size: 14, weight: .bold))
                Text(title)
                    .font(.system(size: 10, weight: .bold))
            }
            .foregroundStyle(ink)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(selected ? Color(red: 0.36, green: 0.28, blue: 0.12) : Color.white.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6)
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
            let irisH: CGFloat = showIrisRow ? max(36, min(48, geo.size.height * 0.14)) : 0
            let side = max(110, min(geo.size.width, geo.size.height - irisH - (showIrisRow ? 4 : 0)) - 1)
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
        let btn = max(40, side * 0.20)
        let ring = max(34, side * 0.5 - btn * 0.5)
        let home = max(52, side * 0.27)
        let corner = max(38, side * 0.19)
        return ZStack {
            Circle()
                .fill(Color.black.opacity(0.55))
                .overlay(Circle().stroke(Color.white.opacity(0.25), lineWidth: 1.5))
                .frame(width: side, height: side)
            // 상하좌우만 — 대각은 줌·포커스 자리.
            ForEach([PadDir.up, .right, .down, .left]) { dir in
                padWedge(dir, ring: ring, button: btn)
            }
            if showZoom {
                cornerHold(id: "zoomOut", title: "W", subtitle: "줌아웃", size: corner) {
                    onZoomHold(-1)
                } onEnd: {
                    onZoomStop()
                }
                .offset(cornerOffset(degrees: 315, ring: ring))
                cornerHold(id: "zoomIn", title: "T", subtitle: "줌인", size: corner) {
                    onZoomHold(1)
                } onEnd: {
                    onZoomStop()
                }
                .offset(cornerOffset(degrees: 45, ring: ring))
            }
            if showFocus {
                cornerHold(id: "focusNear", title: "F−", subtitle: "포커스", size: corner) {
                    onFocusHold(-1)
                } onEnd: {
                    onFocusStop()
                }
                .offset(cornerOffset(degrees: 225, ring: ring))
                cornerHold(id: "focusFar", title: "F+", subtitle: "포커스", size: corner) {
                    onFocusHold(1)
                } onEnd: {
                    onFocusStop()
                }
                .offset(cornerOffset(degrees: 135, ring: ring))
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
        let fontSize = max(11, size * 0.32)
        return VStack(spacing: 0) {
            Text(title)
                .font(.system(size: fontSize, weight: .bold))
            Text(subtitle)
                .font(.system(size: max(8, size * 0.18), weight: .semibold))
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
                    if heldCorner != id {
                        heldCorner = id
                    }
                    onBegin()
                }
                .onEnded { _ in
                    heldCorner = nil
                    onEnd()
                }
        )
        .accessibilityLabel("\(subtitle) \(title)")
        .help(subtitle)
    }

    private func homeButton(size: CGFloat) -> some View {
        let icon = max(16, size * 0.36)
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
                        let pan = Double(min(1, max(-1, dx / stickRadius)))
                        let tilt = Double(min(1, max(-1, -dy / stickRadius)))
                        onNudge(pan, tilt, tier.amount)
                    }
                }
                .onEnded { value in
                    let wasStick = homeStickActive
                    homeStickActive = false
                    if wasStick || hypot(value.translation.width, value.translation.height) >= stickThreshold {
                        onStop()
                    } else if let onHome {
                        onHome()
                    } else {
                        onStop()
                    }
                }
        )
        .accessibilityLabel("짐벌 홈 · 끌면 조이스틱")
        .help("짧게 누르면 짐벌 홈, 누른 채 끌면 조이스틱입니다. 무대 배치 제자리와 다릅니다.")
    }

    private func padWedge(_ dir: PadDir, ring: CGFloat, button: CGFloat) -> some View {
        let rad = dir.degrees * .pi / 180
        let held = heldDirection == dir.rawValue
        let fontSize = max(16, button * 0.42)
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
                    .onChanged { _ in onNudge(dir.pan, dir.tilt, tier.amount) }
                    .onEnded { _ in onStop() }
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
                    .font(.system(size: 13, weight: .bold))
                    .opacity(selected ? 1.0 : 0.75 - Double(n - 1 - i) * 0.08)
                    .offset(x: CGFloat(i) * step)
            }
        }
        .frame(width: width, height: 16, alignment: .leading)
        .frame(maxWidth: .infinity)
    }

    private var musicBankBlock: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Text("Music Bank")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(ink)
                Spacer(minLength: 0)
                if !volunteerLock {
                    Toggle("2 Step", isOn: twoStep)
                        .toggleStyle(.checkbox)
                        .font(.caption2)
                }
            }

            HStack(spacing: 2) {
                bankModeButton(.fixed, title: "고정", symbol: "lock.fill", tone: fixedTeal)
                bankModeButton(.move, title: "이동", symbol: "arrow.left.and.right", tone: pathAmber)
            }
            .frame(height: 34)

            HStack(spacing: 2) {
                Button {
                    if bankMode == .fixed {
                        onRecall()
                    } else if let path = movePaths.first {
                        onRecallPath?(path)
                    }
                } label: {
                    Text("Recall")
                        .font(.caption.weight(.bold))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(red: 0.36, green: 0.28, blue: 0.12), in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(red: 0.93, green: 0.78, blue: 0.42), lineWidth: 2))
                }
                .buttonStyle(.plain)
                Button {
                    onStopPreset()
                } label: {
                    Text("Stop")
                        .font(.caption.weight(.bold))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.35), lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
            .frame(height: 34)

            Group {
                if bankMode == .fixed {
                    fixedPresetGrid
                } else {
                    movePathList
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func bankModeButton(_ mode: MusicBankMode, title: String, symbol: String, tone: Color) -> some View {
        let selected = bankMode == mode
        return Button {
            bankMode = mode
        } label: {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                Text(title)
            }
            .font(.caption.weight(.bold))
            .foregroundStyle(selected ? ink : ink.opacity(0.8))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(selected ? tone.opacity(0.35) : Color.white.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(selected ? tone : Color.white.opacity(0.2), lineWidth: selected ? 2 : 1)
            )
        }
        .buttonStyle(.plain)
    }

    private var fixedPresetGrid: some View {
        let pathSceneNumbers = Set(movePaths.flatMap { $0.steps.map(\.sceneNumber) })
        let cells = Array(scenes.prefix(9))
        return VStack(spacing: 2) {
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: 2) {
                    ForEach(0..<3, id: \.self) { col in
                        let index = row * 3 + col
                        if index < cells.count {
                            presetCell(cells[index], isMove: pathSceneNumbers.contains(cells[index].number))
                        } else {
                            Color.clear
                        }
                    }
                }
                .frame(maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func presetCell(_ scene: PtzScene, isMove: Bool) -> some View {
        Button {
            onSelectScene(scene.number)
            if !twoStep.wrappedValue {
                onRecall()
            }
        } label: {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 3) {
                    Text("\(scene.number)")
                        .font(.caption2.weight(.bold))
                    Text(isMove ? "이동" : "고정")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(isMove ? pathAmber : fixedTeal)
                    Spacer(minLength: 0)
                }
                Text(scene.name)
                    .font(.caption2)
                    .lineLimit(1)
                Text(scene.saved ? "저장" : "빈칸")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 3))
            }
            .padding(4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(selectedScene == scene.number ? accent.opacity(0.25) : Color.white.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(
                        selectedScene == scene.number
                        ? accent
                        : (isMove ? pathAmber.opacity(0.7) : Color.white.opacity(0.2)),
                        lineWidth: selectedScene == scene.number ? 2 : 1
                    )
            )
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .disabled(!scene.saved && twoStep.wrappedValue == false)
    }

    private var movePathList: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let onAddPathStep, !volunteerLock {
                HStack {
                    ForEach([1, 2, 3, 4, 5], id: \.self) { n in
                        Button("+\(n)") { onAddPathStep(n) }
                            .buttonStyle(DeskButtonStyle())
                    }
                    if let onClearPath {
                        Button("경로 비우기") { onClearPath() }
                            .buttonStyle(DeskButtonStyle())
                    }
                }
            }
            if movePaths.isEmpty {
                Text("이동 경로가 없습니다. 고정 장면을 순서대로 넣으세요.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            ForEach(movePaths) { path in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text(path.name).font(.caption.weight(.semibold))
                            Text("이동")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(pathAmber)
                            if recallingPathId == path.id {
                                Text("호출 중")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(moveAmber)
                            }
                        }
                        Text(path.steps.map { "\($0.sceneNumber)" }.joined(separator: " → "))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Recall") { onRecallPath?(path) }
                        .buttonStyle(DeskButtonStyle(selected: true))
                    Button("Stop") { onStopPreset() }
                        .buttonStyle(DeskButtonStyle())
                }
                .padding(4)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(recallingPathId == path.id ? pathAmber.opacity(0.15) : Color.clear)
                )
            }
        }
    }

    /// iris = 조리개(밝기). 원형 패드 바로 아래에 둡니다.
    private var irisBrightnessRow: some View {
        HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 0) {
                Text("조리개")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(ink)
                Text("밝기")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(ink.opacity(0.7))
            }
            .frame(minWidth: 36)
            Button("+") { onIrisStep(1) }
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(ink)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 5))
                .buttonStyle(.plain)
                .accessibilityLabel("조리개 열기 밝게")
            Button("−") { onIrisStep(-1) }
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(ink)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 5))
                .buttonStyle(.plain)
                .accessibilityLabel("조리개 닫기 어둡게")
            Button("자동") { onIrisAuto() }
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(ink)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(red: 0.36, green: 0.28, blue: 0.12), in: RoundedRectangle(cornerRadius: 5))
                .buttonStyle(.plain)
                .accessibilityLabel("조리개 자동")
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
        .help("조리개(Iris)는 렌즈 구멍 크기로 화면 밝기를 바꿉니다.")
    }
}

enum MusicBankMode: String, CaseIterable, Identifiable {
    case fixed
    case move
    var id: String { rawValue }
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
    /// 느림=미세(0.18), 보통(0.5), 빠름(1.0).
    var amount: Double {
        switch self {
        case .slow: return 0.18
        case .normal: return 0.5
        case .fast: return 1.0
        }
    }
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

#if os(macOS)
private extension ToggleStyle where Self == CheckboxToggleStyle {
    static var checkbox: CheckboxToggleStyle { CheckboxToggleStyle() }
}
#else
private struct SimpleCheckToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: configuration.isOn ? "checkmark.square.fill" : "square")
                configuration.label
            }
        }
        .buttonStyle(.plain)
    }
}
private extension ToggleStyle where Self == SimpleCheckToggleStyle {
    static var checkbox: SimpleCheckToggleStyle { SimpleCheckToggleStyle() }
}
#endif
