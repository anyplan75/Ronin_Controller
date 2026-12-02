import SwiftUI

/// 방향마다 느림·보통·빠름 3단이 있는 PTZ·로닌 조작판입니다. 속도 슬라이더는 쓰지 않습니다.
struct PtzControlPad: View {
    var title: String = "PTZ"
    /// 방향별 속도 단(0=느림·미세, 1=보통, 2=빠름). 키는 PadDir.rawValue.
    @Binding var directionSpeeds: [Int: Int]
    @Binding var zoom: Double
    @Binding var focus: Double
    @Binding var iris: Double
    var showFocus: Bool = true
    var showIris: Bool = true
    var showZoom: Bool = true
    /// 연결됨 / 이동 중 / 실패 / 대기 등 눈확인 상태.
    var statusText: String = "대기"
    var statusKind: PadStatusKind = .idle
    /// 지금 누르고 있는 방향(하이라이트).
    var heldDirection: Int? = nil
    var scenes: [PtzScene]
    var selectedScene: Int?
    var twoStep: Binding<Bool>
    /// pan/tilt 는 -1…1 방향, speed 는 0…1 배율.
    var onNudge: (_ pan: Double, _ tilt: Double, _ speed: Double) -> Void
    var onStop: () -> Void
    /// 가운데 버튼: 제자리(홈).
    var onHome: (() -> Void)? = nil
    var onZoomChanged: (Double) -> Void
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
    /// 자원봉사자 잠금: 프리셋 저장·경로 편집 숨김, 호출·패드만.
    var volunteerLock: Bool = false

    private let accent = Color(red: 0.18, green: 0.55, blue: 0.95)
    private let pad = Color(red: 0.16, green: 0.17, blue: 0.19)
    private let ink = Color.white.opacity(0.92)
    private let moveAmber = Color(red: 0.95, green: 0.72, blue: 0.28)
    private let okGreen = Color(red: 0.35, green: 0.78, blue: 0.55)
    private let failOrange = Color(red: 0.95, green: 0.45, blue: 0.25)
    private let fixedTeal = Color(red: 0.30, green: 0.72, blue: 0.78)
    private let pathAmber = Color(red: 0.92, green: 0.62, blue: 0.22)

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ink)
                statusChip
                if volunteerLock {
                    Text("잠금")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.12), in: Capsule())
                }
                Spacer(minLength: 0)
                // Home / Stop 자리는 탭이 바뀌어도 같은 위치(P1).
                Button("제자리") { onHome?() ?? onStop() }
                    .buttonStyle(DeskButtonStyle(selected: true))
                Button("정지") { onStop(); onStopPreset() }
                    .buttonStyle(DeskButtonStyle())
            }

            HStack(alignment: .top, spacing: 10) {
                HStack(alignment: .center, spacing: 8) {
                    directionBankPad
                        .frame(minWidth: 200, minHeight: 168)
                    HStack(alignment: .bottom, spacing: 8) {
                        if showZoom {
                            verticalSlider(
                                top: "Tele",
                                bottom: "Wide",
                                label: "Zoom",
                                value: Binding(
                                    get: { zoom },
                                    set: { zoom = $0; onZoomChanged($0) }
                                ),
                                range: 0...1
                            )
                        }
                        if showFocus {
                            focusHoldColumn
                        }
                    }
                }
                .padding(8)
                .background(pad, in: RoundedRectangle(cornerRadius: 10))

                HStack(alignment: .top, spacing: 8) {
                    if showIris && !volunteerLock {
                        irisColumn
                    }
                    presetBlock
                }
                .padding(8)
                .background(pad, in: RoundedRectangle(cornerRadius: 10))
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if (!movePaths.isEmpty || onAddPathStep != nil) && !volunteerLock {
                movePathBlock
                    .padding(8)
                    .background(pad, in: RoundedRectangle(cornerRadius: 10))
            } else if !movePaths.isEmpty {
                // 잠금 모드: 이동 경로 호출만.
                movePathBlock
                    .padding(8)
                    .background(pad, in: RoundedRectangle(cornerRadius: 10))
            }
        }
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

    /// 방향마다 느림/보통/빠름 버튼을 둡니다. 누르는 동안만 이동, 떼면 정지.
    private var directionBankPad: some View {
        VStack(spacing: 6) {
            // 위
            speedTrio(.up)
            HStack(spacing: 6) {
                speedTrio(.upLeft, compact: true)
                Spacer(minLength: 0)
                speedTrio(.upRight, compact: true)
            }
            HStack(alignment: .center, spacing: 8) {
                // 왼쪽 세로 3단
                VStack(spacing: 3) {
                    ForEach(SpeedTier.allCases) { tier in
                        speedMoveButton(dir: .left, tier: tier, compact: true)
                    }
                }
                // 홈
                VStack(spacing: 0) {
                    Text("홈")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(ink)
                }
                .frame(width: 44, height: 44)
                .background(Color(red: 0.28, green: 0.29, blue: 0.32), in: Circle())
                .overlay(Circle().stroke(Color.white.opacity(0.45), lineWidth: 1.5))
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onEnded { _ in
                            if let onHome { onHome() } else { onStop() }
                        }
                )
                .accessibilityLabel("제자리")
                // 오른쪽 세로 3단
                VStack(spacing: 3) {
                    ForEach(SpeedTier.allCases) { tier in
                        speedMoveButton(dir: .right, tier: tier, compact: true)
                    }
                }
            }
            HStack(spacing: 6) {
                speedTrio(.downLeft, compact: true)
                Spacer(minLength: 0)
                speedTrio(.downRight, compact: true)
            }
            speedTrio(.down)
            Text("방향마다 느림=미세 · 보통 · 빠름")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(6)
        .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
    }

    private func speedTrio(_ dir: PadDir, compact: Bool = false) -> some View {
        HStack(spacing: 3) {
            ForEach(SpeedTier.allCases) { tier in
                speedMoveButton(dir: dir, tier: tier, compact: compact)
            }
        }
    }

    private func speedMoveButton(dir: PadDir, tier: SpeedTier, compact: Bool) -> some View {
        let selected = (directionSpeeds[dir.rawValue] ?? SpeedTier.normal.rawValue) == tier.rawValue
        let held = heldDirection == dir.rawValue && selected
        let label = compact ? "\(dir.symbol)\(tier.short)" : "\(dir.symbol) \(tier.title)"
        return Text(label)
            .font(compact ? .system(size: 11, weight: .bold) : .caption2.weight(.bold))
            .foregroundStyle(held ? Color.black : ink)
            .frame(minWidth: compact ? 28 : 44, minHeight: compact ? 24 : 28)
            .padding(.horizontal, compact ? 2 : 4)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(held ? moveAmber : (selected ? accent.opacity(0.35) : Color.white.opacity(0.08)))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(held ? moveAmber : (selected ? accent : Color.white.opacity(0.2)), lineWidth: held ? 2 : 1)
            )
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        setTier(dir, tier)
                        onNudge(dir.pan, dir.tilt, tier.amount)
                    }
                    .onEnded { _ in
                        onStop()
                    }
            )
            .accessibilityLabel("\(dir.label) \(tier.title)")
    }

    private func setTier(_ dir: PadDir, _ tier: SpeedTier) {
        directionSpeeds[dir.rawValue] = tier.rawValue
    }

    private func verticalSlider(top: String, bottom: String, label: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        VStack(spacing: 4) {
            Text(top).font(.caption2).foregroundStyle(.secondary)
            Slider(value: value, in: range)
                .rotationEffect(.degrees(-90))
                .frame(width: 84, height: 24)
                .frame(width: 28, height: 84)
                .tint(accent)
            Text(bottom).font(.caption2).foregroundStyle(.secondary)
            Text(label).font(.caption2.weight(.semibold)).foregroundStyle(ink)
        }
        .frame(width: 40)
    }

    private var focusHoldColumn: some View {
        VStack(spacing: 4) {
            Text("Far").font(.caption2).foregroundStyle(.secondary)
            Text("▲")
                .font(.caption2.weight(.bold))
                .frame(width: 28, height: 28)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in onFocusHold(1) }
                        .onEnded { _ in onFocusStop() }
                )
            Slider(value: $focus, in: 0...1)
                .rotationEffect(.degrees(-90))
                .frame(width: 70, height: 20)
                .frame(width: 26, height: 70)
                .tint(accent)
            Text("▼")
                .font(.caption2.weight(.bold))
                .frame(width: 28, height: 28)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in onFocusHold(-1) }
                        .onEnded { _ in onFocusStop() }
                )
            Text("Focus").font(.caption2.weight(.semibold)).foregroundStyle(ink)
        }
        .frame(width: 40)
    }

    private var irisColumn: some View {
        VStack(spacing: 6) {
            Button("+") { onIrisStep(1) }
                .buttonStyle(DeskButtonStyle())
                .frame(width: 36)
            Slider(value: $iris, in: 0...1)
                .rotationEffect(.degrees(-90))
                .frame(width: 70, height: 20)
                .frame(width: 26, height: 70)
                .tint(accent)
            Button("−") { onIrisStep(-1) }
                .buttonStyle(DeskButtonStyle())
                .frame(width: 36)
            Button("Auto") { onIrisAuto() }
                .buttonStyle(DeskButtonStyle(selected: true))
                .frame(width: 44)
            Text("Iris").font(.caption2.weight(.semibold)).foregroundStyle(ink)
        }
        .frame(width: 48)
    }

    private var presetBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if !volunteerLock {
                    Toggle("2 Step", isOn: twoStep)
                        .toggleStyle(.checkbox)
                        .font(.caption2)
                }
                Spacer(minLength: 0)
                Button("Recall") { onRecall() }
                    .buttonStyle(DeskButtonStyle(selected: true))
                Button("Stop") { onStopPreset() }
                    .buttonStyle(DeskButtonStyle())
            }
            // 고정 프리셋 = 청록, 이동 경로에 쓰인 번호 = 호박.
            let pathSceneNumbers = Set(movePaths.flatMap { $0.steps.map(\.sceneNumber) })
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                ForEach(Array(scenes.prefix(9))) { scene in
                    let isMove = pathSceneNumbers.contains(scene.number)
                    Button {
                        onSelectScene(scene.number)
                        if !twoStep.wrappedValue {
                            onRecall()
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 4) {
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
                            RoundedRectangle(cornerRadius: 3)
                                .fill(Color.black.opacity(0.55))
                                .frame(height: 22)
                                .overlay(
                                    Text(scene.saved ? "저장" : "빈칸")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                )
                        }
                        .padding(6)
                        .frame(maxWidth: .infinity, alignment: .leading)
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
                    .disabled(!scene.saved && twoStep.wrappedValue == false)
                }
            }
        }
    }

    private var movePathBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("이동형 프리셋")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ink)
                Text("뮤비·생방 경로")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(pathAmber)
            }
            if !volunteerLock {
                Text("정지 장면을 순서대로 불러 경로를 만듭니다. Recall 은 시퀀스, Stop 은 중단입니다.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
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
}

/// 패드 상태 색(Companion·ATEM식 눈확인).
enum PadStatusKind {
    case idle
    case connected
    case moving
    case recording
    case failed
}

/// 느림(미세)·보통·빠름. 배율은 명령에 바로 곱합니다.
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
    var short: String {
        switch self {
        case .slow: return "느"
        case .normal: return "보"
        case .fast: return "빠"
        }
    }
    /// 느림=미세 조종(0.18), 보통(0.5), 빠름(1.0).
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
