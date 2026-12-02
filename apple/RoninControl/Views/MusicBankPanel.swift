import SwiftUI

/// Music Bank 탭: 스킬(카메라 워킹) · 고정 장면 · 이동 프리셋.
enum MusicBankMode: String, CaseIterable, Identifiable {
    case skill
    case fixed
    case move
    var id: String { rawValue }
    var title: String {
        switch self {
        case .skill: return "스킬"
        case .fixed: return "고정"
        case .move: return "이동"
        }
    }
    var symbol: String {
        switch self {
        case .skill: return "film"
        case .fixed: return "lock.fill"
        case .move: return "arrow.left.and.right"
        }
    }
}

/// 기본 카메라 워킹 스킬 10개. 이름·짧은 설명은 현장 안내용입니다.
enum CameraWalkSkill: Int, CaseIterable, Identifiable {
    case slowPanLR = 1
    case slowPanRL
    case slowTiltUp
    case slowTiltDown
    case pushIn
    case pullBack
    case diagUpRight
    case diagUpLeft
    case revealWide
    case closeLock

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .slowPanLR: return "슬로우 팬 좌→우"
        case .slowPanRL: return "슬로우 팬 우→좌"
        case .slowTiltUp: return "슬로우 틸트 업"
        case .slowTiltDown: return "슬로우 틸트 다운"
        case .pushIn: return "와이드→텔레 푸시인"
        case .pullBack: return "텔레→와이드 풀백"
        case .diagUpRight: return "대각 팬(좌하→우상)"
        case .diagUpLeft: return "대각 팬(우하→좌상)"
        case .revealWide: return "무대 중앙 드러내기"
        case .closeLock: return "인물 클로즈 락"
        }
    }

    var blurb: String {
        switch self {
        case .slowPanLR: return "천천히 왼쪽에서 오른쪽으로"
        case .slowPanRL: return "천천히 오른쪽에서 왼쪽으로"
        case .slowTiltUp: return "아래에서 위로 천천히"
        case .slowTiltDown: return "위에서 아래로 천천히"
        case .pushIn: return "넓게 보다가 천천히 줌인"
        case .pullBack: return "클로즈에서 천천히 줌아웃"
        case .diagUpRight: return "왼쪽 아래에서 오른쪽 위로"
        case .diagUpLeft: return "오른쪽 아래에서 왼쪽 위로"
        case .revealWide: return "와이드 홈으로 무대 열기"
        case .closeLock: return "텔레로 인물 고정"
        }
    }

    /// 연속 구동용 방향(느림 단 기준). 홈/줌 고정형은 0.
    var pan: Double {
        switch self {
        case .slowPanLR, .diagUpRight: return 0.22
        case .slowPanRL, .diagUpLeft: return -0.22
        default: return 0
        }
    }
    var tilt: Double {
        switch self {
        case .slowTiltUp, .diagUpRight, .diagUpLeft: return 0.18
        case .slowTiltDown: return -0.18
        default: return 0
        }
    }
    var zoom: Double {
        switch self {
        case .pushIn: return 0.22
        case .pullBack: return -0.22
        default: return 0
        }
    }
    var duration: Double {
        switch self {
        case .revealWide, .closeLock: return 0.05
        case .pushIn, .pullBack: return 4.5
        default: return 5.5
        }
    }
    var isHomeWide: Bool { self == .revealWide }
    var isCloseLock: Bool { self == .closeLock }
}

/// 이동 탭 고정 프리셋 9개.
enum StageMovePreset: Int, CaseIterable, Identifiable {
    case leftRightSlow = 1
    case rightLeftSlow
    case leftRightNormal
    case rightLeftNormal
    case downUpSlow
    case upDownSlow
    case diagLR
    case diagRL
    case arcPan

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .leftRightSlow: return "왼→오 느림"
        case .rightLeftSlow: return "오→왼 느림"
        case .leftRightNormal: return "왼→오 보통"
        case .rightLeftNormal: return "오→왼 보통"
        case .downUpSlow: return "아래→위 느림"
        case .upDownSlow: return "위→아래 느림"
        case .diagLR: return "대각 좌→우"
        case .diagRL: return "대각 우→좌"
        case .arcPan: return "원호 패닝"
        }
    }

    var pan: Double {
        switch self {
        case .leftRightSlow: return 0.18
        case .rightLeftSlow: return -0.18
        case .leftRightNormal: return 0.45
        case .rightLeftNormal: return -0.45
        case .diagLR: return 0.28
        case .diagRL: return -0.28
        case .arcPan: return 0.32
        default: return 0
        }
    }
    var tilt: Double {
        switch self {
        case .downUpSlow: return 0.18
        case .upDownSlow: return -0.18
        case .diagLR: return 0.16
        case .diagRL: return 0.16
        case .arcPan: return 0.10
        default: return 0
        }
    }
    var duration: Double {
        switch self {
        case .leftRightNormal, .rightLeftNormal: return 3.2
        case .arcPan: return 6.0
        default: return 5.0
        }
    }
    /// 원호: 중간에 틸트 방향을 바꿉니다.
    var isArc: Bool { self == .arcPan }
}

/// 오른쪽 Music Bank. 큰 터치 타깃 + 2단 조작(고른 뒤 다시 눌러 실행).
struct MusicBankPanel: View {
    @Binding var mode: MusicBankMode
    @Binding var twoStep: Bool
    var scenes: [PtzScene]
    var selectedScene: Int?
    var selectedSkill: Int?
    var selectedMove: Int?
    var recalling: Bool
    var volunteerLock: Bool
    var enabled: Bool
    var onSelectSkill: (Int) -> Void
    var onRunSkill: (Int) -> Void
    var onSelectScene: (Int) -> Void
    var onRecallScene: () -> Void
    var onSelectMove: (Int) -> Void
    var onRunMove: (Int) -> Void
    var onStop: () -> Void
    var onSaveScene: (() -> Void)?
    var onRenameScene: ((Int, String) -> Void)?

    private let ink = Color.white.opacity(0.92)
    private let skillTone = Color(red: 0.55, green: 0.72, blue: 0.95)
    private let fixedTeal = Color(red: 0.30, green: 0.72, blue: 0.78)
    private let pathAmber = Color(red: 0.92, green: 0.62, blue: 0.22)
    private let accent = Color(red: 0.18, green: 0.55, blue: 0.95)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Music Bank")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(ink)
                Spacer(minLength: 0)
                Button(action: onStop) {
                    Text("정지")
                        .font(.caption.weight(.bold))
                        .frame(minWidth: 56, minHeight: 36)
                }
                .buttonStyle(DeskButtonStyle(tone: .stop))
            }

            // 2단 조작 짧은 설명
            VStack(alignment: .leading, spacing: 4) {
                Toggle(isOn: $twoStep) {
                    Text("2단 조작")
                        .font(.caption.weight(.semibold))
                }
                .toggleStyle(.switch)
                .disabled(volunteerLock)
                Text(twoStep
                     ? "한 번 눌러 고르고, 같은 버튼을 다시 눌러 실행합니다."
                     : "한 번 누르면 바로 실행합니다.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(8)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))

            HStack(spacing: 4) {
                ForEach(MusicBankMode.allCases) { item in
                    modeButton(item)
                }
            }
            .frame(height: 44)

            Group {
                switch mode {
                case .skill:
                    skillList
                case .fixed:
                    fixedGrid
                case .move:
                    moveGrid
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            if mode == .fixed, let onSaveScene, !volunteerLock {
                Button("지금 각을 장면 \(selectedScene ?? 1) 에 저장", action: onSaveScene)
                    .buttonStyle(DeskButtonStyle(selected: true, expand: true))
                    .frame(minHeight: 44)
            }

            if !enabled {
                Text("왼쪽에서 PTZ 또는 로닌을 고르면 실행됩니다.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if recalling {
                Text("실행 중…")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(pathAmber)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .opacity(enabled ? 1 : 0.55)
    }

    private func modeButton(_ item: MusicBankMode) -> some View {
        let selected = mode == item
        let tone: Color = {
            switch item {
            case .skill: return skillTone
            case .fixed: return fixedTeal
            case .move: return pathAmber
            }
        }()
        return Button {
            mode = item
        } label: {
            HStack(spacing: 4) {
                Image(systemName: item.symbol)
                Text(item.title)
            }
            .font(.caption.weight(.bold))
            .foregroundStyle(selected ? ink : ink.opacity(0.8))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(selected ? tone.opacity(0.35) : Color.white.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(selected ? tone : Color.white.opacity(0.2), lineWidth: selected ? 2 : 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(item.title) 탭")
    }

    private var skillList: some View {
        ScrollView {
            LazyVStack(spacing: 6) {
                ForEach(CameraWalkSkill.allCases) { skill in
                    let selected = selectedSkill == skill.id
                    Button {
                        tapSkill(skill.id)
                    } label: {
                        HStack(alignment: .top, spacing: 8) {
                            Text("\(skill.id)")
                                .font(.caption.weight(.bold))
                                .frame(width: 22, height: 22)
                                .background(Circle().fill(skillTone.opacity(0.35)))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(skill.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(ink)
                                    .multilineTextAlignment(.leading)
                                Text(skill.blurb)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.leading)
                            }
                            Spacer(minLength: 0)
                            if selected && twoStep {
                                Text("다시 눌러 실행")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(skillTone)
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 10)
                                .fill(selected ? accent.opacity(0.28) : Color.white.opacity(0.06))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(selected ? accent : Color.white.opacity(0.18), lineWidth: selected ? 2 : 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(!enabled)
                }
            }
            .padding(.bottom, 8)
        }
    }

    private var fixedGrid: some View {
        let cells = Array(scenes.prefix(9))
        return VStack(spacing: 6) {
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: 6) {
                    ForEach(0..<3, id: \.self) { col in
                        let index = row * 3 + col
                        if index < cells.count {
                            fixedCell(cells[index])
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

    private func fixedCell(_ scene: PtzScene) -> some View {
        let selected = selectedScene == scene.number
        return Button {
            tapScene(scene.number)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("\(scene.number)")
                        .font(.caption.weight(.bold))
                    Text("고정")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(fixedTeal)
                    Spacer(minLength: 0)
                }
                Text(scene.name)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(ink)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                Text(scene.saved ? "저장됨" : "빈칸")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if selected && twoStep {
                    Text("다시 눌러 실행")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(accent)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(selected ? accent.opacity(0.28) : Color.white.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(selected ? accent : Color.white.opacity(0.2), lineWidth: selected ? 2 : 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(!enabled || (!scene.saved && !twoStep))
        .contextMenu {
            if let onRenameScene, !volunteerLock {
                Button("이름 · \(scene.name)") {
                    // 호출 쪽에서 알림으로 바꿀 수 있게 번호만 넘김 — 기본은 번호 이름.
                    onRenameScene(scene.number, scene.name)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var moveGrid: some View {
        let items = Array(StageMovePreset.allCases)
        return VStack(spacing: 6) {
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: 6) {
                    ForEach(0..<3, id: \.self) { col in
                        let index = row * 3 + col
                        if index < items.count {
                            moveCell(items[index])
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

    private func moveCell(_ item: StageMovePreset) -> some View {
        let selected = selectedMove == item.id
        return Button {
            tapMove(item.id)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("\(item.id)")
                        .font(.caption.weight(.bold))
                    Text("이동")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(pathAmber)
                    Spacer(minLength: 0)
                }
                Text(item.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(ink)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                if selected && twoStep {
                    Text("다시 눌러 실행")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(pathAmber)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(selected ? pathAmber.opacity(0.22) : Color.white.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(selected ? pathAmber : Color.white.opacity(0.2), lineWidth: selected ? 2 : 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func tapSkill(_ id: Int) {
        if twoStep {
            if selectedSkill == id {
                onRunSkill(id)
            } else {
                onSelectSkill(id)
            }
        } else {
            onSelectSkill(id)
            onRunSkill(id)
        }
    }

    private func tapScene(_ number: Int) {
        if twoStep {
            if selectedScene == number {
                onRecallScene()
            } else {
                onSelectScene(number)
            }
        } else {
            onSelectScene(number)
            onRecallScene()
        }
    }

    private func tapMove(_ id: Int) {
        if twoStep {
            if selectedMove == id {
                onRunMove(id)
            } else {
                onSelectMove(id)
            }
        } else {
            onSelectMove(id)
            onRunMove(id)
        }
    }
}
