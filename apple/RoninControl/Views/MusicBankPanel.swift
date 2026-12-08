import SwiftUI

/// 오른쪽 촬영기법 탭(기본·연출). 고정 9칸은 패드 바로 옆에 둡니다.
enum MusicBankMode: String, CaseIterable, Identifiable {
    case move
    case music
    var id: String { rawValue }
    var title: String {
        switch self {
        case .move: return "기본"
        case .music: return "연출"
        }
    }
    var symbol: String {
        switch self {
        case .move: return "arrow.left.and.right"
        case .music: return "sparkles"
        }
    }
}

/// 뮤뱅 화려한 기법 한 줄(표시용). PTZ·로닌이 서로 다른 목록을 넣습니다.
struct BankSkillRow: Identifiable, Equatable {
    var id: Int
    var title: String
    var blurb: String
}

/// PTZ 뮤뱅 — 한계 안쪽·**느리고 부드러운** 워킹·푸시·드리프트(휩/크래시 없음).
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
    // 11–22: 부드러운 워킹·드리프트 추가
    case softDiagUL
    case softDiagDR
    case softDiagDL
    case softDriftLR
    case softDriftRL
    case softWalkIn
    case softWalkOut
    case softSway
    case softRisePush
    case softSettlePull
    case softCreepPan
    case softFloatTilt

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
        case .softDiagUL: return "소프트 대각(우하→좌상)"
        case .softDiagDR: return "소프트 대각(좌상→우하)"
        case .softDiagDL: return "소프트 대각(우상→좌하)"
        case .softDriftLR: return "드리프트 좌→우"
        case .softDriftRL: return "드리프트 우→좌"
        case .softWalkIn: return "워킹 인(푸시)"
        case .softWalkOut: return "워킹 아웃(풀)"
        case .softSway: return "스웨이(왕복 팬)"
        case .softRisePush: return "라이즈+푸시"
        case .softSettlePull: return "세틀+풀"
        case .softCreepPan: return "크리프 팬"
        case .softFloatTilt: return "플로트 틸트"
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
        case .softDiagUL: return "우하→좌상 대각 워킹"
        case .softDiagDR: return "좌상→우하 대각 워킹"
        case .softDiagDL: return "우상→좌하 대각 워킹"
        case .softDriftLR: return "아주 느린 좌→우 드리프트"
        case .softDriftRL: return "아주 느린 우→좌 드리프트"
        case .softWalkIn: return "약한 팬+느린 줌인"
        case .softWalkOut: return "약한 팬+느린 줌아웃"
        case .softSway: return "좌우 왕복 스웨이"
        case .softRisePush: return "올려 보며 천천히 줌인"
        case .softSettlePull: return "내려 보며 천천히 줌아웃"
        case .softCreepPan: return "미세 팬(거의 안 움직임)"
        case .softFloatTilt: return "미세 틸트 업다운"
        }
    }
    var pan: Double {
        switch self {
        case .softPanLR, .softDiagUR, .softDiagDR: return 0.18
        case .softPanRL, .softDiagUL, .softDiagDL: return -0.18
        case .softArc: return 0.16
        case .softPushIn, .softWalkIn: return 0.05
        case .softPullBack, .softWalkOut: return -0.05
        case .softDriftLR: return 0.10
        case .softDriftRL: return -0.10
        case .softSway: return 0.14
        case .softCreepPan: return 0.06
        default: return 0
        }
    }
    var tilt: Double {
        switch self {
        case .softTiltUp, .softDiagUR, .softDiagUL, .softRisePush: return 0.12
        case .softTiltDown, .softDiagDR, .softDiagDL, .softSettlePull: return -0.12
        case .softArc: return 0.10
        case .softFloatTilt: return 0.08
        case .softSway: return 0.04
        default: return 0
        }
    }
    var zoom: Double {
        switch self {
        case .softPushIn, .softWalkIn, .softRisePush: return 0.12
        case .softPullBack, .softWalkOut, .softSettlePull: return -0.12
        default: return 0
        }
    }
    var duration: Double {
        switch self {
        case .softReveal, .softClose: return 0.2
        case .softArc, .softSway, .softFloatTilt: return 5.5
        case .softDriftLR, .softDriftRL, .softCreepPan: return 6.0
        case .softWalkIn, .softWalkOut, .softRisePush, .softSettlePull: return 5.0
        default: return 4.2
        }
    }
    /// PTZ 연속 구동 틱(느리고 부드럽게 — 로닌 휩보다 듬성).
    var tick: Double {
        switch self {
        case .softDriftLR, .softDriftRL, .softCreepPan, .softFloatTilt: return 0.06
        case .softWalkIn, .softWalkOut, .softRisePush, .softSettlePull: return 0.05
        default: return 0.04
        }
    }
    var isHomeWide: Bool { self == .softReveal }
    var isCloseLock: Bool { self == .softClose }
    var isOrbit: Bool { self == .softArc || self == .softSway || self == .softFloatTilt }
    /// 중간에 팬 부호 반전(스웨이·플로트).
    var reversesPanAtMid: Bool { self == .softSway }
    /// PTZ 상대각 한계(도). 이 안쪽에서만 움직입니다.
    static let yawLimit = 90.0
    static let pitchLimit = 35.0
}

/// 로닌 뮤뱅 — 빠른 MV + 연계 프리셋. Zeiss 24–70 · RS2 포커스휠 줌.
/// rate(°/s)×짧은 홀드. **soft±45 / hard±110 · 틸트 soft** (`StageAxisLimits`) 안만.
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
    // 13–28: 빠른 MV
    case snapWhipL
    case snapWhipR
    case stingBackL
    case stingBackR
    case diagWhipUR
    case diagWhipUL
    case slamTiltUp
    case slamTiltDown
    case zigzagPan
    case boomZoomUp
    case boomZoomDown
    case crashTiltIn
    case popIn
    case popOut
    case orbitReverse
    case yoyoZoom
    // 29–36: 연계동작 프리셋(휩+줌·오빗+틸트 등)
    case whipZoomOut
    case orbitTilt
    case whipTiltUp
    case whipTiltDown
    case crashWhipL
    case crashWhipR
    case orbitZoomIn
    case panTiltZoom
    // tip #28 콤보 유지(좌/우·풀대각)
    case comboPanZoomTiltR
    case comboPanZoomTiltL
    case comboPullDiagR

    var id: Int { rawValue }
    var row: BankSkillRow { BankSkillRow(id: id, title: title, blurb: blurb) }

    /// soft 가드(도). OLED soft±45 · 틸트 soft와 맞춤.
    static var panSoftBudget: Double { StageAxisLimits.softPanHalf() }
    static var tiltSoftBudget: Double { min(StageAxisLimits.softTiltUp(), StageAxisLimits.softTiltDown()) }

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
        case .snapWhipL: return "스냅 휩 왼쪽"
        case .snapWhipR: return "스냅 휩 오른쪽"
        case .stingBackL: return "스팅 복귀 왼쪽"
        case .stingBackR: return "스팅 복귀 오른쪽"
        case .diagWhipUR: return "대각 휩 우상"
        case .diagWhipUL: return "대각 휩 좌상"
        case .slamTiltUp: return "슬램 틸트 업"
        case .slamTiltDown: return "슬램 틸트 다운"
        case .zigzagPan: return "지그재그 팬"
        case .boomZoomUp: return "붐업+줌"
        case .boomZoomDown: return "붐다운+줌"
        case .crashTiltIn: return "크래시 틸트인"
        case .popIn: return "팝 인"
        case .popOut: return "팝 아웃"
        case .orbitReverse: return "역오빗 스윕"
        case .yoyoZoom: return "요요 줌"
        case .whipZoomOut: return "휩+줌아웃"
        case .orbitTilt: return "오빗+틸트"
        case .whipTiltUp: return "휩+틸트업"
        case .whipTiltDown: return "휩+틸트다운"
        case .crashWhipL: return "크래시+휩 왼쪽"
        case .crashWhipR: return "크래시+휩 오른쪽"
        case .orbitZoomIn: return "오빗+줌인"
        case .panTiltZoom: return "팬+틸트+줌"
        case .comboPanZoomTiltR: return "콤보 우·줌·틸트"
        case .comboPanZoomTiltL: return "콤보 좌·줌·틸트"
        case .comboPullDiagR: return "콤보 풀·대각"
        }
    }
    var blurb: String {
        switch self {
        case .whipPanLR: return "짧은 rate 휩 ≈28° · soft±45 안"
        case .whipPanRL: return "짧은 rate 휩 ≈28° · soft±45 안"
        case .crashZoomIn: return "포커스휠 줌 · 와이드→텔레(짧은 홀드)"
        case .crashZoomOut: return "포커스휠 줌 · 텔레→와이드(짧은 홀드)"
        case .pushIn: return "약한 팬+줌인 · soft±45 안"
        case .pullBack: return "약한 팬+줌아웃 · soft±45 안"
        case .orbitSweep: return "원호≈22° · 중반 줌 펄스"
        case .whipZoomIn: return "연계 · 휩+텔레 들이댐"
        case .vertigoCrash: return "줌인+반대 팬 · 짧은 돌리줌"
        case .tiltPunchZoom: return "연계 · 틸트업+줌인"
        case .revealWide: return "홈+포커스휠 와이드(24쪽)"
        case .snapClose: return "포커스휠 텔레(70쪽)"
        case .snapWhipL: return "초단 스냅 ≈14° · 왼쪽 컷"
        case .snapWhipR: return "초단 스냅 ≈14° · 오른쪽 컷"
        case .stingBackL: return "왼쪽으로 나갔다 중반 복귀"
        case .stingBackR: return "오른쪽으로 나갔다 중반 복귀"
        case .diagWhipUR: return "우상 대각 휩 · 짧은 MV"
        case .diagWhipUL: return "좌상 대각 휩 · 짧은 MV"
        case .slamTiltUp: return "세게 올려치기 · 틸트 soft 안"
        case .slamTiltDown: return "세게 내려찍기 · 틸트 soft 안"
        case .zigzagPan: return "짧은 좌우 지그재그 팬"
        case .boomZoomUp: return "연계 · 붐업+줌인"
        case .boomZoomDown: return "연계 · 붐다운+줌아웃"
        case .crashTiltIn: return "연계 · 틸트업+크래시 줌"
        case .popIn: return "초단 팝 인(줌+약한 팬)"
        case .popOut: return "초단 팝 아웃(줌아웃)"
        case .orbitReverse: return "반대 방향 원호 · 중반 줌 펄스"
        case .yoyoZoom: return "줌인→중반 줌아웃 요요"
        case .whipZoomOut: return "연계 · 휩+와이드 줌아웃"
        case .orbitTilt: return "연계 · 원호 팬+틸트 스윕"
        case .whipTiltUp: return "연계 · 휩+올려치기"
        case .whipTiltDown: return "연계 · 휩+내려찍기"
        case .crashWhipL: return "연계 · 줌인하며 왼쪽 휩"
        case .crashWhipR: return "연계 · 줌인하며 오른쪽 휩"
        case .orbitZoomIn: return "연계 · 오빗 중 줌인 강화"
        case .panTiltZoom: return "연계 · 팬+틸트+줌 동시"
        case .comboPanZoomTiltR: return "팬우+줌인+틸트업 동시 · soft 안"
        case .comboPanZoomTiltL: return "팬좌+줌인+틸트업 동시 · soft 안"
        case .comboPullDiagR: return "팬우+줌아웃+틸트다운 · soft 안"
        }
    }
    /// 스킬 팬 °/s (부호=방향). 짧은 버스트만 패드보다 조금 높게(상한 22).
    var panDps: Double {
        switch self {
        case .whipPanLR, .whipZoomIn, .whipZoomOut, .snapWhipR, .stingBackR, .diagWhipUR,
             .whipTiltUp, .whipTiltDown, .crashWhipR, .panTiltZoom: return 20
        case .whipPanRL, .snapWhipL, .stingBackL, .diagWhipUL, .crashWhipL: return -20
        case .pushIn, .popIn: return 8
        case .pullBack, .popOut: return -7
        case .orbitSweep, .orbitTilt, .orbitZoomIn, .zigzagPan: return 14
        case .orbitReverse: return -14
        case .vertigoCrash: return -12
        case .crashZoomIn, .crashTiltIn: return 3
        case .crashZoomOut: return -3
        case .boomZoomUp: return 5
        case .boomZoomDown: return -5
        case .comboPanZoomTiltR, .comboPullDiagR: return 12
        case .comboPanZoomTiltL: return -12
        default: return 0
        }
    }
    var tiltDps: Double {
        switch self {
        case .tiltPunchZoom, .slamTiltUp, .crashTiltIn, .whipTiltUp: return 14
        case .slamTiltDown, .boomZoomDown, .whipTiltDown: return -12
        case .orbitSweep, .orbitReverse, .orbitTilt, .orbitZoomIn: return 10
        case .diagWhipUR, .diagWhipUL, .boomZoomUp, .panTiltZoom: return 10
        case .pushIn, .popIn, .crashWhipL, .crashWhipR: return 4
        case .pullBack, .popOut: return -3
        case .whipZoomIn, .whipZoomOut, .vertigoCrash: return 4
        case .zigzagPan: return 6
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
        case .crashZoomIn, .snapClose, .crashTiltIn, .popIn, .yoyoZoom,
             .crashWhipL, .crashWhipR, .orbitZoomIn, .panTiltZoom: return 0.85
        case .crashZoomOut, .revealWide, .popOut, .whipZoomOut: return -0.85
        case .comboPullDiagR: return -0.65
        case .comboPanZoomTiltR, .comboPanZoomTiltL: return 0.75
        case .pushIn, .whipZoomIn, .tiltPunchZoom, .boomZoomUp: return 0.7
        case .pullBack, .boomZoomDown: return -0.7
        case .vertigoCrash: return 0.85
        case .orbitSweep, .orbitReverse, .orbitTilt: return 0.3
        default: return 0
        }
    }
    /// 짧은 홀드 — soft±45 / 틸트 soft 예산 안(목표 ≈15–35°).
    var duration: Double {
        switch self {
        case .snapWhipL, .snapWhipR, .popIn, .popOut: return 0.70
        case .whipPanLR, .whipPanRL, .whipZoomOut, .whipTiltUp, .whipTiltDown: return 1.20
        case .whipZoomIn, .tiltPunchZoom, .diagWhipUR, .diagWhipUL,
             .crashWhipL, .crashWhipR, .panTiltZoom: return 1.20
        case .crashZoomIn, .crashZoomOut, .vertigoCrash, .crashTiltIn, .yoyoZoom: return 1.10
        case .pushIn, .pullBack, .boomZoomUp, .boomZoomDown: return 1.25
        case .orbitSweep, .orbitReverse, .orbitTilt, .orbitZoomIn,
             .stingBackL, .stingBackR: return 1.50
        case .slamTiltUp, .slamTiltDown: return 0.85
        case .zigzagPan: return 1.40
        case .revealWide, .snapClose: return 1.00
        case .comboPanZoomTiltR, .comboPanZoomTiltL, .comboPullDiagR: return 1.35
        }
    }
    /// 준 표 App↔C3 UDP — 홀드는 40ms 스로틀과 맞춤.
    var tick: Double { 0.04 }
    /// 오빗: 중반에 틸트 반전.
    var isOrbit: Bool {
        self == .orbitSweep || self == .orbitReverse || self == .orbitTilt || self == .orbitZoomIn
    }
    /// 중반에 팬 부호 반전(스팅 복귀).
    var reversesPanAtMid: Bool {
        self == .stingBackL || self == .stingBackR
    }
    /// 중반에 줌 부호 반전(요요).
    var reversesZoomAtMid: Bool { self == .yoyoZoom }
    /// 1/4·3/4에서 팬 부호 토글(지그재그).
    var zigzagPan: Bool { self == .zigzagPan }
    /// 오빗 계열 중반 이후 줌 펄스.
    var zoomAfterHalf: Double? {
        switch self {
        case .orbitSweep, .orbitReverse, .orbitTilt: return 0.65
        case .orbitZoomIn: return 0.85
        default: return nil
        }
    }
    /// 홈 각으로 돌리며 와이드 줌(리빌). 절대홈 유지(홈을 다시 잡지 않음).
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

    private let ink = StudioPalette.ink
    private let fixedTeal = StudioPalette.muted
    private let accent = StudioPalette.accent

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            fixedGrid
            if let onSaveScene, !volunteerLock {
                Button("현재 각도 저장", action: onSaveScene)
                    .buttonStyle(DeskButtonStyle(selected: true, expand: true))
                    .frame(minHeight: StudioPalette.buttonMinHeight)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(StudioPalette.panel, in: RoundedRectangle(cornerRadius: StudioPalette.cardRadius))
        .overlay(RoundedRectangle(cornerRadius: StudioPalette.cardRadius).stroke(StudioPalette.slate, lineWidth: 1))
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
            VStack(spacing: 2) {
                Text("\(scene.number)")
                    .font(.title3.weight(.bold).monospacedDigit())
                    .foregroundStyle(ink)
                Text("고정")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(selected ? ink : fixedTeal)
                if !scene.saved {
                    Text("빈칸")
                        .font(.system(size: 8))
                        .foregroundStyle(.secondary)
                } else if selected && twoStep {
                    Text("다시")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(accent)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .frame(minHeight: StudioPalette.buttonMinHeight)
            .background(
                RoundedRectangle(cornerRadius: StudioPalette.buttonRadius)
                    .fill(selected ? StudioPalette.accent : StudioPalette.panel)
            )
            .overlay(
                RoundedRectangle(cornerRadius: StudioPalette.buttonRadius)
                    .stroke(selected ? StudioPalette.accent : StudioPalette.slate, lineWidth: 1)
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
        .accessibilityLabel("고정 \(scene.number)\(scene.saved ? "" : " 빈칸")")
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
    /// 목표 목업: 정지·캡션·2단 토글 숨김.
    var hideChrome: Bool = false

    private let ink = StudioPalette.ink
    private let skillTone = StudioPalette.accent
    private let pathAmber = StudioPalette.warn
    private let accent = StudioPalette.accent

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("촬영 기법")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(ink)
                Spacer(minLength: 0)
                if !hideChrome {
                    Button(action: onStop) {
                        Text("정지")
                            .font(.caption.weight(.bold))
                            .frame(minWidth: 52, minHeight: StudioPalette.buttonMinHeight)
                    }
                    .buttonStyle(DeskButtonStyle(tone: .stop))
                }
            }

            HStack(spacing: 4) {
                ForEach(MusicBankMode.allCases) { item in
                    modeButton(item)
                }
            }
            .frame(height: 40)

            if !hideChrome {
                Text(mode == .music ? skillCaption : "기본 이동 프리셋")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                if !volunteerLock {
                    Toggle(isOn: $twoStep) {
                        Text(twoStep ? "2단(고르기→실행)" : "바로 실행")
                            .font(.caption2.weight(.semibold))
                    }
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                }
            }

            Group {
                switch mode {
                case .music:
                    skillList
                case .move:
                    moveGrid
                }
            }
            // 목업: 남은 높이를 카드가 아래까지 채움(임의 축소·스크롤 빈칸 금지).
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: hideChrome ? .center : .top)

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
            .frame(minHeight: StudioPalette.buttonMinHeight)
            .background(
                RoundedRectangle(cornerRadius: StudioPalette.buttonRadius)
                    .fill(selected ? StudioPalette.accent : StudioPalette.panel)
            )
            .overlay(
                RoundedRectangle(cornerRadius: StudioPalette.buttonRadius)
                    .stroke(selected ? StudioPalette.accent : StudioPalette.slate, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(item.title) 탭")
    }

    @ViewBuilder
    private var skillList: some View {
        // 목표 목업(hideChrome): 상위 5장을 같은 높이로 패널 아래까지 채움. 스크롤·고정 72pt 축소 금지.
        if hideChrome {
            GeometryReader { geo in
                let rows = Array(skills.prefix(5))
                let gap: CGFloat = 8
                let count = max(1, rows.count)
                let each = max(44, (geo.size.height - gap * CGFloat(count - 1)) / CGFloat(count))
                VStack(alignment: .center, spacing: gap) {
                    ForEach(rows) { skill in
                        skillCard(skill)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .frame(height: each)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(skills) { skill in
                        skillCard(skill)
                    }
                }
                .padding(.bottom, 8)
            }
        }
    }

    private func skillCard(_ skill: BankSkillRow) -> some View {
        let selected = selectedSkill == skill.id
        return Button {
            tapSkill(skill.id)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: skillIcon(for: skill.title))
                    .font(.system(size: hideChrome ? 22 : 17, weight: .semibold))
                    .foregroundStyle(selected ? ink : skillTone)
                    .frame(width: hideChrome ? 28 : 28)
                Text(skill.title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(ink)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if selected && twoStep {
                    Text("다시")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(ink.opacity(0.9))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, hideChrome ? 10 : 14)
            .frame(
                maxWidth: .infinity,
                minHeight: hideChrome ? 44 : 72,
                maxHeight: hideChrome ? .infinity : nil,
                alignment: hideChrome ? .center : .leading
            )
            .background(
                RoundedRectangle(cornerRadius: StudioPalette.cardRadius)
                    .fill(selected ? StudioPalette.accent : StudioPalette.panel)
            )
            .overlay(
                RoundedRectangle(cornerRadius: StudioPalette.cardRadius)
                    .stroke(selected ? StudioPalette.accent : StudioPalette.slate, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(skill.title)
        .accessibilityHint(skill.blurb)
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

    /// 연출 카드 아이콘 — 제목 키워드만 보고 고릅니다.
    private func skillIcon(for title: String) -> String {
        if title.contains("휩") || title.contains("팬") { return "arrow.left.arrow.right" }
        if title.contains("크래시") || title.contains("줌") { return "plus.magnifyingglass" }
        if title.contains("푸시") || title.contains("인") { return "arrow.up.forward" }
        if title.contains("풀") || title.contains("아웃") { return "arrow.down.backward" }
        if title.contains("오빗") || title.contains("원호") { return "arrow.triangle.2.circlepath" }
        if title.contains("틸트") { return "arrow.up.and.down" }
        return "film"
    }
}
