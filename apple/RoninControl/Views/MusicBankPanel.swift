import SwiftUI

/// 오른쪽 촬영기법 탭(이동·뮤뱅). 고정 9칸은 패드 바로 옆에 둡니다.
enum MusicBankMode: String, CaseIterable, Identifiable {
    case move
    case music
    var id: String { rawValue }
    var title: String {
        switch self {
        case .move: return "이동"
        case .music: return "뮤뱅"
        }
    }
    var symbol: String {
        switch self {
        case .move: return "arrow.left.and.right"
        case .music: return "film"
        }
    }
}

/// 뮤뱅 화려한 기법 한 줄(표시용). PTZ·로닌이 서로 다른 목록을 넣습니다.
struct BankSkillRow: Identifiable, Equatable {
    var id: Int
    var title: String
    var blurb: String
}

/// PTZ 뮤뱅 10개 — 한계 안쪽·부드러운 화려한 워킹(휩/크래시 없음).
enum PtzWalkSkill: Int, CaseIterable, Identifiable {
    case softPanLR = 1
    case softPanRL
    case softTiltUp
    case softTiltDown
    case softPushIn
    case softPullBack
    case softDiagUR
    case softArc
    case softReveal
    case softClose

    var id: Int { rawValue }
    var row: BankSkillRow { BankSkillRow(id: id, title: title, blurb: blurb) }

    var title: String {
        switch self {
        case .softPanLR: return "소프트 팬 좌→우"
        case .softPanRL: return "소프트 팬 우→좌"
        case .softTiltUp: return "소프트 틸트 업"
        case .softTiltDown: return "소프트 틸트 다운"
        case .softPushIn: return "소프트 푸시인"
        case .softPullBack: return "소프트 풀백"
        case .softDiagUR: return "소프트 대각(좌하→우상)"
        case .softArc: return "소프트 원호"
        case .softReveal: return "소프트 리빌(와이드)"
        case .softClose: return "소프트 클로즈"
        }
    }
    var blurb: String {
        switch self {
        case .softPanLR: return "한계 안에서 천천히 좌→우"
        case .softPanRL: return "한계 안에서 천천히 우→좌"
        case .softTiltUp: return "부드럽게 올려 보기"
        case .softTiltDown: return "부드럽게 내려 보기"
        case .softPushIn: return "천천히 줌인(한계 안)"
        case .softPullBack: return "천천히 줌아웃"
        case .softDiagUR: return "대각으로 부드럽게"
        case .softArc: return "원호로 부드럽게 훑기"
        case .softReveal: return "와이드 홈으로 부드럽게"
        case .softClose: return "텔레로 부드럽게 고정"
        }
    }
    var pan: Double {
        switch self {
        case .softPanLR, .softDiagUR: return 0.22
        case .softPanRL: return -0.22
        case .softArc: return 0.2
        case .softPushIn: return 0.06
        default: return 0
        }
    }
    var tilt: Double {
        switch self {
        case .softTiltUp, .softDiagUR: return 0.16
        case .softTiltDown: return -0.16
        case .softArc: return 0.12
        default: return 0
        }
    }
    var zoom: Double {
        switch self {
        case .softPushIn: return 0.18
        case .softPullBack: return -0.18
        default: return 0
        }
    }
    var duration: Double {
        switch self {
        case .softReveal, .softClose: return 0.2
        case .softArc: return 4.5
        default: return 3.8
        }
    }
    /// 준 표 App↔C3 UDP 20ms.
    var tick: Double { 0.02 }
    var isHomeWide: Bool { self == .softReveal }
    var isCloseLock: Bool { self == .softClose }
    var isOrbit: Bool { self == .softArc }
    /// PTZ 상대각 한계(도). 이 안쪽에서만 움직입니다.
    static let yawLimit = 90.0
    static let pitchLimit = 35.0
}

/// 로닌 뮤뱅 — 빠른 MV + 팬·줌·틸트 연계 콤보. soft±80 안에서만.
/// rate(°/s)×짧은 홀드. 끝단 soft 근접 시 앱이 축 클램프/스킵.
enum RoninWalkSkill: Int, CaseIterable, Identifiable {
    case whipPanLR = 1
    case whipPanRL
    case crashZoomIn
    case crashZoomOut
    case pushIn
    case pullBack
    case orbitSweep
    case whipZoomIn
    case vertigoCrash
    case tiltPunchZoom
    case revealWide
    case snapClose
    /// 연계: 팬→우 + 줌인 + 틸트업 (동시).
    case comboPanZoomTiltR
    /// 연계: 팬→좌 + 줌인 + 틸트업 (동시).
    case comboPanZoomTiltL
    /// 연계: 팬→우 + 줌아웃 + 틸트다운.
    case comboPullDiagR

    var id: Int { rawValue }
    var row: BankSkillRow { BankSkillRow(id: id, title: title, blurb: blurb) }

    /// 앱 soft 가드(도). OLED soft±80과 맞춤. 넘기면 축 0·스킵.
    static let panSoftBudget = StageAxisLimits.panSoftHalfDefault
    static let tiltSoftBudget = min(StageAxisLimits.tiltSoftUpDefault, StageAxisLimits.tiltSoftDownDefault)

    var title: String {
        switch self {
        case .whipPanLR: return "휩 팬 좌→우"
        case .whipPanRL: return "휩 팬 우→좌"
        case .crashZoomIn: return "크래시 줌인"
        case .crashZoomOut: return "크래시 줌아웃"
        case .pushIn: return "푸시인"
        case .pullBack: return "풀백"
        case .orbitSweep: return "오빗 스윕"
        case .whipZoomIn: return "휩+줌인"
        case .vertigoCrash: return "버티고 크래시"
        case .tiltPunchZoom: return "틸트펀치+줌"
        case .revealWide: return "리빌 와이드(24)"
        case .snapClose: return "스냅 텔레(70)"
        case .comboPanZoomTiltR: return "콤보 우·줌·틸트"
        case .comboPanZoomTiltL: return "콤보 좌·줌·틸트"
        case .comboPullDiagR: return "콤보 풀·대각"
        }
    }
    var blurb: String {
        switch self {
        case .whipPanLR: return "짧은 rate 휩 ≈28° · 좌→우 MV 컷"
        case .whipPanRL: return "짧은 rate 휩 ≈28° · 우→좌 MV 컷"
        case .crashZoomIn: return "포커스휠 줌 · 와이드→텔레(짧은 홀드)"
        case .crashZoomOut: return "포커스휠 줌 · 텔레→와이드(짧은 홀드)"
        case .pushIn: return "약한 팬+줌인 · soft 전 클램프"
        case .pullBack: return "약한 팬+줌아웃 · soft 전 클램프"
        case .orbitSweep: return "원호≈22° · 중반 줌 펄스"
        case .whipZoomIn: return "휩+텔레 들이댐(짧은 MV 컷)"
        case .vertigoCrash: return "줌인+반대 팬 · 짧은 돌리줌"
        case .tiltPunchZoom: return "아래에서 올려치며 줌인"
        case .revealWide: return "홈+포커스휠 와이드(24쪽)"
        case .snapClose: return "포커스휠 텔레(70쪽)"
        case .comboPanZoomTiltR: return "팬우+줌인+틸트업 동시 · soft 안"
        case .comboPanZoomTiltL: return "팬좌+줌인+틸트업 동시 · soft 안"
        case .comboPullDiagR: return "팬우+줌아웃+틸트다운 · soft 안"
        }
    }
    /// 스킬 팬 °/s (부호=방향). 패드 상한(15)보다 짧은 버스트만 조금 높게.
    var panDps: Double {
        switch self {
        case .whipPanLR, .whipZoomIn: return 20
        case .whipPanRL: return -20
        case .pushIn: return 8
        case .pullBack: return -7
        case .orbitSweep: return 14
        case .vertigoCrash: return -12
        case .crashZoomIn: return 3
        case .crashZoomOut: return -3
        case .comboPanZoomTiltR, .comboPullDiagR: return 12
        case .comboPanZoomTiltL: return -12
        default: return 0
        }
    }
    var tiltDps: Double {
        switch self {
        case .tiltPunchZoom: return 16
        case .orbitSweep: return 10
        case .pushIn: return 4
        case .pullBack: return -3
        case .whipZoomIn: return 4
        case .vertigoCrash: return 3
        case .comboPanZoomTiltR, .comboPanZoomTiltL: return 6
        case .comboPullDiagR: return -5
        default: return 0
        }
    }
    /// 호환용(절대각 경로 잔재). rate 스킬은 panDps/tiltDps 사용.
    var pan: Double { panDps / 20 }
    var tilt: Double { tiltDps / 20 }
    /// 포커스휠 줌 속도 배율(−1…1). RS2 OLED만 실기. SC는 자리만.
    var zoom: Double {
        switch self {
        case .crashZoomIn, .snapClose: return 0.85
        case .crashZoomOut, .revealWide: return -0.85
        case .pushIn, .whipZoomIn, .tiltPunchZoom: return 0.7
        case .pullBack: return -0.7
        case .vertigoCrash: return 0.85
        case .orbitSweep: return 0.3
        case .comboPanZoomTiltR, .comboPanZoomTiltL: return 0.75
        case .comboPullDiagR: return -0.65
        default: return 0
        }
    }
    /// 짧은 홀드 — 긴 full-stick 이 끝단 삑·잠김.
    var duration: Double {
        switch self {
        case .whipPanLR, .whipPanRL: return 1.40
        case .whipZoomIn, .tiltPunchZoom: return 1.20
        case .crashZoomIn, .crashZoomOut, .vertigoCrash: return 1.10
        case .pushIn, .pullBack: return 1.25
        case .orbitSweep: return 1.60
        case .revealWide, .snapClose: return 1.00
        case .comboPanZoomTiltR, .comboPanZoomTiltL, .comboPullDiagR: return 1.35
        }
    }
    /// 준 표 App↔C3 UDP 20ms.
    var tick: Double { 0.02 }
    /// 오빗: 중반에 틸트 반전.
    var isOrbit: Bool { self == .orbitSweep }
    /// 오빗만 중반 이후 줌을 세게(펄스).
    var zoomAfterHalf: Double? {
        switch self {
        case .orbitSweep: return 0.65
        default: return nil
        }
    }
    /// 홈 각으로 돌리며 와이드 줌(리빌).
    var isHomeWide: Bool { self == .revealWide }
    /// 텔레 스냅(각 유지·줌만).
    var isCloseLock: Bool { self == .snapClose }
    /// 줌이 필요한 스킬(RS2). SC에서는 팬·틸트만.
    var needsFocusWheelZoom: Bool { abs(zoom) > 0.01 || isHomeWide || isCloseLock }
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

/// 패드 바로 옆 고정 프리셋 9(3×3). 가로 레이아웃에서 조종판 옆에 붙입니다.
struct FixedPresetBesidePad: View {
    var scenes: [PtzScene]
    var selectedScene: Int?
    var twoStep: Bool
    var volunteerLock: Bool
    var enabled: Bool
    var onSelectScene: (Int) -> Void
    var onRecallScene: () -> Void
    var onSaveScene: (() -> Void)?
    var onRenameScene: ((Int, String) -> Void)?

    private let ink = Color.white.opacity(0.92)
    private let fixedTeal = Color(red: 0.30, green: 0.72, blue: 0.78)
    private let accent = Color(red: 0.18, green: 0.55, blue: 0.95)

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("고정 9")
                .font(.caption.weight(.bold))
                .foregroundStyle(ink)
            fixedGrid
            if let onSaveScene, !volunteerLock {
                Button("지금 각 저장", action: onSaveScene)
                    .buttonStyle(DeskButtonStyle(selected: true, expand: true))
                    .frame(minHeight: 36)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(red: 0.16, green: 0.17, blue: 0.19), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.14), lineWidth: 1))
        .opacity(enabled ? 1 : 0.55)
    }

    private var fixedGrid: some View {
        let cells = Array(scenes.prefix(9))
        return VStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: 4) {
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
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 2) {
                    Text("\(scene.number)")
                        .font(.caption2.weight(.bold))
                    Text("고정")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(fixedTeal)
                    Spacer(minLength: 0)
                }
                Text(scene.name)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(ink)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                Text(scene.saved ? "저장" : "빈칸")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                if selected && twoStep {
                    Text("다시 실행")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(accent)
                }
            }
            .padding(6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(selected ? accent.opacity(0.28) : Color.white.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(selected ? accent : Color.white.opacity(0.2), lineWidth: selected ? 2 : 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(!enabled || (!scene.saved && !twoStep))
        .contextMenu {
            if let onRenameScene, !volunteerLock {
                Button("이름 · \(scene.name)") {
                    onRenameScene(scene.number, scene.name)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
}

/// 오른쪽 패널. 2단 설명 → 이동/뮤뱅(화려한 기법). 고정은 패드 옆.
struct MusicBankPanel: View {
    @Binding var mode: MusicBankMode
    @Binding var twoStep: Bool
    /// 뮤뱅 화려한 기법(PTZ=소프트, 로닌=뮤비).
    var skills: [BankSkillRow]
    var skillCaption: String = "뮤뱅"
    var selectedSkill: Int?
    var selectedMove: Int?
    var recalling: Bool
    var volunteerLock: Bool
    var enabled: Bool
    var onSelectSkill: (Int) -> Void
    var onRunSkill: (Int) -> Void
    var onSelectMove: (Int) -> Void
    var onRunMove: (Int) -> Void
    var onStop: () -> Void

    private let ink = Color.white.opacity(0.92)
    private let skillTone = Color(red: 0.55, green: 0.72, blue: 0.95)
    private let pathAmber = Color(red: 0.92, green: 0.62, blue: 0.22)
    private let accent = Color(red: 0.18, green: 0.55, blue: 0.95)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // 2단 조작을 맨 위에 둡니다(준 요청).
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Toggle(isOn: $twoStep) {
                        Text("2단 조작")
                            .font(.subheadline.weight(.bold))
                    }
                    .toggleStyle(.switch)
                    .disabled(volunteerLock)
                    Spacer(minLength: 0)
                    Button(action: onStop) {
                        Text("정지")
                            .font(.caption.weight(.bold))
                            .frame(minWidth: 56, minHeight: 36)
                    }
                    .buttonStyle(DeskButtonStyle(tone: .stop))
                }
                Text(twoStep
                     ? "한 번 눌러 고르고, 같은 버튼을 다시 눌러 실행합니다."
                     : "한 번 누르면 바로 실행합니다.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))

            HStack(spacing: 6) {
                Text("촬영기법")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(ink)
                Text(mode == .music ? skillCaption : "이동 프리셋 9")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }

            HStack(spacing: 4) {
                ForEach(MusicBankMode.allCases) { item in
                    modeButton(item)
                }
            }
            .frame(height: 48)

            Group {
                switch mode {
                case .music:
                    skillList
                case .move:
                    moveGrid
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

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
            case .music: return skillTone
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
            .font(.subheadline.weight(.bold))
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
                ForEach(skills) { skill in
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
