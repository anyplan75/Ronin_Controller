import Foundation

/// Osmo Mobile 기종. 이름 힌트로만 구분(광고 문자열).
enum OsmoMobileKind: String, Equatable {
    case om4
    case om5
    case om6
    case om7
    case osmoOther
    case unknown

    var title: String {
        switch self {
        case .om4: return "OM4"
        case .om5: return "OM5"
        case .om6: return "OM6"
        case .om7: return "OM7"
        case .osmoOther: return "Osmo"
        case .unknown: return "?"
        }
    }

    /// 공백·하이픈 제거(「OM 4」「OM-4」→ OM4).
    private static func compact(_ name: String) -> String {
        name.uppercased().replacingOccurrences(of: "[\\s\\-_]+", with: "", options: .regularExpression)
    }

    /// BLE 광고 이름 → 기종. OM4/5/6/7 · Osmo Mobile · HG/DS 코드.
    static func detect(name: String) -> OsmoMobileKind? {
        let t = name.uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return nil }
        let n = compact(t)
        // 숫자 큰 쪽 먼저(OM7이 OM에 걸려 osmoOther로 떨어지지 않게).
        if n.contains("OM7") || n.contains("MOBILE7") || t.contains("MOBILE 7") { return .om7 }
        if n.contains("OM6") || n.contains("MOBILE6") || t.contains("MOBILE 6") { return .om6 }
        if n.contains("OM5") || n.contains("MOBILE5") || t.contains("MOBILE 5") { return .om5 }
        if n.contains("OM4") || n.contains("MOBILE4") || t.contains("MOBILE 4") { return .om4 }
        // HG210=OM4, HG211=OM5, HG212/214=OM6 · DS307/DS507=OM7/7P
        if n.contains("HG210") || n.contains("HG203") { return .om4 }
        if n.contains("HG211") { return .om5 }
        if n.contains("HG212") || n.contains("HG214") { return .om6 }
        if n.contains("DS307") || n.contains("DS507") { return .om7 }
        if n.contains("OSMO") || n.contains("HG2") { return .osmoOther }
        if n.contains("DJI") && (n.contains("MOBILE") || n.contains("GIMBAL") || n.contains("OM")) {
            return .osmoOther
        }
        // 「DJI-XXXX」짧은 광고명(OM4가 이름만 DJI로 나오는 경우).
        if t.range(of: #"^DJI[-_]?[A-Z0-9]{2,8}$"#, options: .regularExpression) != nil {
            return .osmoOther
        }
        return nil
    }

    /// 이름 · FFF0 · DJI 제조사바이트면 후보.
    static func isCandidate(name: String, hasFFF0: Bool, looksLikeDji: Bool = false) -> Bool {
        if hasFFF0 || looksLikeDji { return true }
        return detect(name: name) != nil
    }

    static func isCandidate(name: String) -> Bool {
        isCandidate(name: name, hasFFF0: false, looksLikeDji: false)
    }

    /// FFF0/DJI 바이트만 있고 이름이 비면 osmoOther로 잡고 연결 후 확인.
    static func detect(name: String, hasFFF0: Bool, looksLikeDji: Bool = false) -> OsmoMobileKind? {
        if let k = detect(name: name) { return k }
        if hasFFF0 || looksLikeDji { return .osmoOther }
        return nil
    }

    /// DJI Company ID 0x08A6 + RoninControl 패턴 0xAA 0x08 … 0xFA.
    static func looksLikeDjiManufacturer(_ data: Data?) -> Bool {
        guard let data, !data.isEmpty else { return false }
        let raw = [UInt8](data)
        if raw.count >= 2 {
            let companyId = Int(raw[0]) | (Int(raw[1]) << 8)
            if companyId == 0x08A6 { return true }
        }
        guard raw.count >= 5 else { return false }
        var i = 0
        while i <= raw.count - 5 {
            if raw[i] == 0xAA && raw[i + 1] == 0x08 && raw[i + 4] == 0xFA {
                return true
            }
            i += 1
        }
        return false
    }
}

/// 앱→짐벌 이동 명령 종류. joystick = 04/01 축값 · speed = 04/0C °/s.
enum OsmoStickCommand: Equatable {
    case joystick
    case speed
}

/// 기종 배율 — 추적 PD·최종 stick에 **한 번만** 곱함(Control OsmoStickSpeed와 별개).
/// OM4↑ / OM6·7↓ (준 2026-12-15).
enum OsmoModelGain {
    static func trackMultiplier(for kind: OsmoMobileKind) -> Float {
        switch kind {
        /// OM4: 따라잡기 과감(준 TF111). 소폭 금지. OM5 유지.
        case .om4: return 5.0
        case .om6, .om7: return 0.35
        /// OM5 04/0C. 준 TF103: OM5 정상 — 값 유지.
        case .om5: return 0.35
        case .osmoOther, .unknown: return 1.0
        }
    }

    /// SPEED 잔류 흐름 방지용 최소 입력(패드). 추적 데드존(5–7%)과 별개.
    static let speedEps: Float = 0.02
}

/// 기종별 한계·핸드셰이크·축 매핑. 프레임 조립은 `DumlFrame` 공통.
/// soft/hard ° 한계는 **미실측**이라 nil. 지어낸 숫자를 넣지 않음.
/// 줌은 Osmo BLE가 아니라 **Camera 디지털 줌**(TCP `zoom` 키).
protocol GimbalProtocolAdapter {
    var kind: OsmoMobileKind { get }
    /// 조이스틱 정규화[-1,1] → °/s 상한. Assist Force 피크 27과 동일 기본.
    var maxStickDps: Float { get }
    /// DumlFrame: `axis = 1024 + (dps/maxStickDps)*stickAxisPeakDelta`. Assist Force=400.
    var stickAxisPeakDelta: Float { get }
    /// 실측 전 nil(빈 자리). 생기면 어댑터만 채움. 추측 ° 금지.
    var softPanDeg: Float? { get }
    var softTiltDeg: Float? { get }
    var hardPanDeg: Float? { get }
    var hardTiltDeg: Float? { get }
    func handshakeFrames(startingSeq: inout UInt16) -> [[UInt8]]
    /// 연결 중 약 1초마다 보낼 추가 프레임. 기본 없음(OM4 기준 그대로).
    func heartbeatFrames(seq: inout UInt16) -> [[UInt8]]
    func clampStick(pan: Float, tilt: Float, roll: Float) -> (panDps: Float, pitchDps: Float, rollDps: Float)
    /// 앱 이동 명령. 기본 04/01(OM4 기준).
    var stickCommand: OsmoStickCommand { get }
    /// 이번 입력을 실제로 보낼 명령. 기본은 `stickCommand`. OM4만 요가 있을 때 04/0C.
    func command(forRoll roll: Float) -> OsmoStickCommand
    /// 04/0C로 보낼 때 축별 °/s.
    func speedDps(pan: Float, tilt: Float, roll: Float) -> (panDps: Float, pitchDps: Float, rollDps: Float)
    /// stick 프레임 최소 간격(초). 0 = 공통 BLE 간격.
    var stickMinInterval: TimeInterval { get }
    /// 연결 직후 04/4C 모드. 2 = FPV(OM4 기준: 요=roll 개방) · 1 = Follow.
    var driveMode: UInt8 { get }
    var levelsAfterRecenter: Bool { get }
}

extension GimbalProtocolAdapter {
    var stickAxisPeakDelta: Float { 660 }
    var stickCommand: OsmoStickCommand { .joystick }
    var stickMinInterval: TimeInterval { 0 }
    var driveMode: UInt8 { 2 }
    /// 손 뗀 뒤 정지 프레임을 몇 장 연속 보낼지(stick 간격마다). 한 장이 빠져도 잔여 속도가 남지 않게.
    var stopBurstCount: Int { stickCommand == .speed ? 8 : 0 }
    /// 홈 뒤 자세(04/05)로 수평 맞춤. 기본은 홈 한 장 그대로(OM4 기준).
    var levelsAfterRecenter: Bool { false }
    /// speed에서 입력 1.0의 °/s(OM 공개 상한 120).
    var speedPeakDps: Float { 120 }
    func heartbeatFrames(seq: inout UInt16) -> [[UInt8]] { [] }
    func command(forRoll roll: Float) -> OsmoStickCommand { stickCommand }
    func speedDps(pan: Float, tilt: Float, roll: Float) -> (panDps: Float, pitchDps: Float, rollDps: Float) {
        let dps = clampStick(pan: pan, tilt: tilt, roll: roll)
        let k = speedPeakDps / maxStickDps
        return (dps.panDps * k, dps.pitchDps * k, dps.rollDps * k)
    }

    /// 정규화 입력 → 이 기종이 받는 이동 프레임 한 장.
    /// `rollScale`은 eps·클램프 **뒤**에만 곱함. 반으로 줄여도 원래 움직이던 요는 패킷에 남음.
    func stickFrame(seq: UInt16, pan: Float, tilt: Float, roll: Float, rollScale: Float = 1) -> [UInt8] {
        switch command(forRoll: roll) {
        case .joystick:
            let dps = clampStick(pan: pan, tilt: tilt, roll: roll)
            return DumlFrame.stick(seq: seq, panDps: dps.panDps, pitchDps: dps.pitchDps,
                                   rollDps: dps.rollDps * rollScale,
                                   refDps: maxStickDps, peakDelta: stickAxisPeakDelta)
        case .speed:
            let dps = speedDps(pan: pan, tilt: tilt, roll: roll)
            return DumlFrame.speed(seq: seq, panDps: dps.panDps, pitchDps: dps.pitchDps,
                                   rollDps: dps.rollDps * rollScale)
        }
    }

    /// 손을 뗄 때 한 번 보낼 정지 프레임. 04/01 기종은 짐벌 쪽 시간 초과로 멈춰 nil.
    func stopFrame(seq: UInt16) -> [UInt8]? {
        stickCommand == .speed ? DumlFrame.speed(seq: seq, panDps: 0, pitchDps: 0, holdDeci: 1) : nil
    }
    /// 기본(OM6 기준): 축 그대로 · roll 유지. 기종 보정은 각 Adapter.
    func clampStick(pan: Float, tilt: Float, roll: Float) -> (panDps: Float, pitchDps: Float, rollDps: Float) {
        func unit(_ v: Float) -> Float {
            if v > 1 { return 1 }
            if v < -1 { return -1 }
            return v
        }
        let m = maxStickDps
        return (unit(pan) * m, unit(tilt) * m, unit(roll) * m)
    }

    /// 첫 연결 준비: 상태조회 → 깨우기 → 제어권한 keepalive → **FPV(2)**.
    /// Follow(1)는 OM에서 롤(요) 잠금 → Assist roll 무반응. FPV로 3축(요=roll) 개방.
    /// Lock(0)만내면 모터·본체 조작이 멈춘다.
    func commonHandshake(startingSeq seq: inout UInt16) -> [[UInt8]] {
        var frames: [[UInt8]] = []
        frames.append(DumlFrame.statusQuery(seq: seq)); seq &+= 1
        frames.append(DumlFrame.wake(seq: seq)); seq &+= 1
        frames.append(DumlFrame.keepalive(seq: seq)); seq &+= 1
        frames.append(DumlFrame.mode(seq: seq, mode: driveMode)); seq &+= 1
        return frames
    }
}

/// OM4 기준(실기 성공). 팬·틸트 = **04/01 Assist Δ660** · Mimo 없음.
/// 요(roll) = **04/0C 속도**. 04/01의 roll 칸은 실기에서 계속 무반응이고(12-10~12-28),
/// 공개 자료 om-research(OM2~4)도 roll은 속도 모드에서만 돌았다고 적음.
/// 준 TF103: 04/0C로 바꾸자 전 단 최고속·틸트 반대·요 과속·추적 인식 급락 → 성공 경로로 복구.
struct OM4Adapter: GimbalProtocolAdapter {
    let kind: OsmoMobileKind = .om4
    let maxStickDps: Float = 27
    /// TF39 peak 6600=조기포화. Assist 풀편차 Δ660만 — 전 패드 선형.
    let stickAxisPeakDelta: Float = 660
    let softPanDeg: Float? = nil
    let softTiltDeg: Float? = nil
    let hardPanDeg: Float? = nil
    let hardTiltDeg: Float? = nil
    func handshakeFrames(startingSeq: inout UInt16) -> [[UInt8]] {
        commonHandshake(startingSeq: &startingSeq)
    }
    /// Assist `04/01` = tilt|roll|pan. 요=roll · 팬=pan 분리.
    /// 요→팬 합산=실패. 틸트− 유지(04/0C에서 부호가 뒤집혀 보였음).
    func clampStick(pan: Float, tilt: Float, roll: Float) -> (panDps: Float, pitchDps: Float, rollDps: Float) {
        func unit(_ v: Float) -> Float {
            if v > 1 { return 1 }
            if v < -1 { return -1 }
            return v
        }
        let m = maxStickDps
        return (unit(pan) * m, unit(-tilt) * m, unit(roll) * m)
    }

    /// 요 입력 1.0의 °/s. TF103은 78~120이라 「요 과속」 → OM5 보통~빠름(24~42) 사이.
    static let yawPeakDps: Float = 30
    /// 요와 함께 누른 팬·틸트. 04/01 풀스틱 실측(약 15~19°/s)에 맞춰 명령이 바뀌어도 속도가 튀지 않게.
    static let mixedPeakDps: Float = 18

    func command(forRoll roll: Float) -> OsmoStickCommand {
        abs(roll) >= OsmoModelGain.speedEps ? .speed : .joystick
    }

    /// 틸트 부호는 04/01과 반대(TF103에서 −를 그대로 써 위아래가 뒤집힘).
    func speedDps(pan: Float, tilt: Float, roll: Float) -> (panDps: Float, pitchDps: Float, rollDps: Float) {
        func unit(_ v: Float) -> Float { abs(v) < OsmoModelGain.speedEps ? 0 : max(-1, min(1, v)) }
        return (unit(pan) * Self.mixedPeakDps, unit(tilt) * Self.mixedPeakDps, unit(roll) * Self.yawPeakDps)
    }
}

/// OM5. 광고명 OM5·HG211.
/// 준 2026-12-19: 줌(Camera 디지털)만 되고 팬·틸트·요 무반응.
/// 줌은 BLE stick이 아니라서 연결·GATT는 살아 있고, 이동만 막힌 상태.
/// OM6와 같은 패턴(04/01 ACK만·본체 무시) → 속도 04/0C + Mimo 준비.
/// 축 매핑·부호는 바꾸지 않음(추측 스왑 금지). 홈은 FE 01만(수평 맞춤 없음).
struct OM5Adapter: GimbalProtocolAdapter {
    let kind: OsmoMobileKind = .om5
    let maxStickDps: Float = 27
    let stickAxisPeakDelta: Float = 660
    let softPanDeg: Float? = nil
    let softTiltDeg: Float? = nil
    let hardPanDeg: Float? = nil
    let hardTiltDeg: Float? = nil
    let stickCommand: OsmoStickCommand = .speed
    let stickMinInterval: TimeInterval = 0
    let driveMode: UInt8 = 2
    var levelsAfterRecenter: Bool { false }
    func handshakeFrames(startingSeq: inout UInt16) -> [[UInt8]] {
        DumlFrame.Mimo.setup(seq: &startingSeq) + commonHandshake(startingSeq: &startingSeq)
    }
    func heartbeatFrames(seq: inout UInt16) -> [[UInt8]] {
        DumlFrame.Mimo.heartbeat(seq: &seq)
    }
    /// 요=roll 칸만 · 팬에 안 섞음. 잔류만 eps로 0. 틸트 부호 그대로.
    func clampStick(pan: Float, tilt: Float, roll: Float) -> (panDps: Float, pitchDps: Float, rollDps: Float) {
        func unit(_ v: Float) -> Float { abs(v) < OsmoModelGain.speedEps ? 0 : max(-1, min(1, v)) }
        let m = maxStickDps
        return (unit(pan) * m, unit(tilt) * m, unit(roll) * m)
    }
}

struct OM6Adapter: GimbalProtocolAdapter {
    let kind: OsmoMobileKind = .om6
    let maxStickDps: Float = 27
    /// Assist 풀 Δ660 — 체감 축 스케일(매핑·부호 유지).
    let stickAxisPeakDelta: Float = 660
    let softPanDeg: Float? = nil
    let softTiltDeg: Float? = nil
    let hardPanDeg: Float? = nil
    let hardTiltDeg: Float? = nil
    /// OM6는 04/01을 ACK 00으로 받고도 안 움직임(2026-12-12 Galaxy·iPhone 둘 다) → 속도 04/0C.
    let stickCommand: OsmoStickCommand = .speed
    /// 공통 BLE ~30Hz. 예전 40ms 이중 스로틀 제거.
    let stickMinInterval: TimeInterval = 0
    /// FPV(2)=롤(요) 개방 · 홈·팬이 TF64에서 정상이던 모드.
    /// Follow(1)로 바꾸면 롤 잠금 + 홈이 위로 감(준 2026-12-13). 손 뗀 뒤 흐름은 정지 8장·eps 0으로 막음.
    let driveMode: UInt8 = 2
    /// Mimo 준비 순서를 공통 핸드셰이크 앞에 둠.
    func handshakeFrames(startingSeq: inout UInt16) -> [[UInt8]] {
        DumlFrame.Mimo.setup(seq: &startingSeq) + commonHandshake(startingSeq: &startingSeq)
    }
    func heartbeatFrames(seq: inout UInt16) -> [[UInt8]] {
        DumlFrame.Mimo.heartbeat(seq: &seq)
    }
    /// 홈(04/4C FE 01) 뒤 짐벌 자세(04/05)를 읽어 틸트·롤을 0으로 맞춤.
    /// 준 TF67~69: 홈이 위를 봄(모드 Follow·FPV 모두). 위를 본 채면 렌즈축 회전(요)이 팬처럼 보임.
    var levelsAfterRecenter: Bool { true }
    /// 요(roll 입력)는 롤 칸에만 · 팬 칸에 섞지 않음. 축 매핑만(게인·단 배율 금지).
    /// 잔류 속도만 eps로 0 — 추적 데드존·Control 속도표와 중복 클램프 없음.
    func clampStick(pan: Float, tilt: Float, roll: Float) -> (panDps: Float, pitchDps: Float, rollDps: Float) {
        func unit(_ v: Float) -> Float { abs(v) < OsmoModelGain.speedEps ? 0 : max(-1, min(1, v)) }
        let m = maxStickDps
        return (unit(pan) * m, unit(tilt) * m, unit(roll) * m)
    }
}

/// 짐벌이 알려 준 자세(04/05) — 방위·롤·틸트(°). 틸트 + = 위.
struct OsmoAttitude: Equatable {
    var yaw: Float
    var roll: Float
    var pitch: Float
}

/// 홈 뒤 수평 맞춤 계획. 자세 알림이 1초 간격이라 「정해진 °/s로 몇 초」를 보내고 다시 읽는 방식.
/// 축마다 부호·배율을 실제 움직임으로 배움(첫 수에서 반대로 가면 부호 뒤집기). 추측 상수에 기대지 않음.
enum OsmoLevel {
    struct Axis: Equatable {
        /// +1: 속도 칸 + = 각도 +.
        var sign: Float = 1
        /// 보낸 각도 대비 실제 움직임 보정(1 = 그대로).
        var gain: Float = 1
        var alive = true
        var lastErr: Float?
        /// 지난 수에서 기대한 각도 변화(°, 부호 포함). 0 = 안 움직임.
        var lastCmdDeg: Float = 0
        var deadMoves = 0
    }

    struct Step: Equatable {
        /// 정규화 입력(1 = speedPeakDps).
        var tilt: Float
        var roll: Float
        var duration: TimeInterval
    }

    static let toleranceDeg: Float = 1.5
    static let cruiseDps: Float = 20
    static let minDps: Float = 3
    static let maxDps: Float = 40
    static let maxSteps = 5
    static let settleAfterRecenter: TimeInterval = 1.8
    static let settleAfterStop: TimeInterval = 0.45
    static let sampleTimeout: TimeInterval = 2.5

    /// 지난 수의 결과로 부호·배율을 고침.
    static func learn(_ axis: inout Axis, newErr: Float) {
        defer { axis.lastErr = newErr; axis.lastCmdDeg = 0 }
        guard axis.alive, let old = axis.lastErr, axis.lastCmdDeg != 0 else { return }
        let moved = newErr - old
        if abs(moved) < 0.3 {
            axis.deadMoves += 1
            if axis.deadMoves >= 2 { axis.alive = false }
            return
        }
        axis.deadMoves = 0
        if moved * axis.lastCmdDeg < 0 {
            axis.sign = -axis.sign
            return
        }
        let ratio = moved / axis.lastCmdDeg
        axis.gain = max(0.25, min(4, axis.gain / ratio))
    }

    /// 남은 오차로 다음 한 수. 둘 다 허용 범위면 nil.
    static func plan(pitchErr: Float, rollErr: Float, pitch: inout Axis, roll: inout Axis,
                     speedPeakDps: Float = 120) -> Step? {
        let needP = pitch.alive && abs(pitchErr) > toleranceDeg
        let needR = roll.alive && abs(rollErr) > toleranceDeg
        guard needP || needR else { return nil }
        let cmdP: Float = needP ? -pitchErr : 0
        let cmdR: Float = needR ? -rollErr : 0
        let big = max(abs(cmdP * pitch.gain), abs(cmdR * roll.gain))
        var duration = TimeInterval(max(0.25, min(2.0, big / cruiseDps)))
        if Float(duration) * minDps > big { duration = TimeInterval(max(0.1, big / minDps)) }
        func norm(_ cmd: Float, _ axis: Axis) -> Float {
            guard cmd != 0 else { return 0 }
            var dps = cmd * axis.gain / Float(duration)
            dps = max(-maxDps, min(maxDps, dps))
            if abs(dps) < minDps { dps = dps < 0 ? -minDps : minDps }
            return axis.sign * dps / speedPeakDps
        }
        let step = Step(tilt: norm(cmdP, pitch), roll: norm(cmdR, roll), duration: duration)
        pitch.lastCmdDeg = cmdP
        roll.lastCmdDeg = cmdR
        return step
    }
}

struct OM7Adapter: GimbalProtocolAdapter {
    let kind: OsmoMobileKind = .om7
    let maxStickDps: Float = 27
    /// Assist 풀 Δ660 — 체감 축 스케일(매핑·부호 유지).
    let stickAxisPeakDelta: Float = 660
    let softPanDeg: Float? = nil
    let softTiltDeg: Float? = nil
    let hardPanDeg: Float? = nil
    let hardTiltDeg: Float? = nil
    /// OM6와 동일: 04/01(joystick)는 ACK만 나고 본체 미미 → 속도 04/0C(준 TF88 아주 작게).
    let stickCommand: OsmoStickCommand = .speed
    let stickMinInterval: TimeInterval = 0
    let driveMode: UInt8 = 2
    /// 홈(04/4C FE 01) 뒤 짐벌 자세(04/05)로 틸트·롤을 0에 맞춤(OM6와 같은 OsmoLevel).
    /// 준 2026-12-13: OM7 홈이 아직 약간 위를 봄 → FE 01만으로는 부족.
    var levelsAfterRecenter: Bool { true }
    func handshakeFrames(startingSeq: inout UInt16) -> [[UInt8]] {
        // OM6와 같이 Mimo 준비 + FPV. 04/0C 속도 경로 전제.
        DumlFrame.Mimo.setup(seq: &startingSeq) + commonHandshake(startingSeq: &startingSeq)
    }
    func heartbeatFrames(seq: inout UInt16) -> [[UInt8]] {
        DumlFrame.Mimo.heartbeat(seq: &seq)
    }
    /// OM7: 축 그대로. 추적 중 pan=0·tilt=피치면 pan+=tilt가 팬+틸트를 동시에 밀어
    /// 요가 도는 것처럼 보임(준 2026-12-17). 속도·배율은 Control/PD 한곳만.
    func clampStick(pan: Float, tilt: Float, roll: Float) -> (panDps: Float, pitchDps: Float, rollDps: Float) {
        func unit(_ v: Float) -> Float {
            if abs(v) < OsmoModelGain.speedEps { return 0 }
            if v > 1 { return 1 }
            if v < -1 { return -1 }
            return v
        }
        let m = maxStickDps
        return (unit(pan) * m, unit(tilt) * m, unit(roll) * m)
    }
}

struct OsmoOtherAdapter: GimbalProtocolAdapter {
    let kind: OsmoMobileKind = .osmoOther
    let maxStickDps: Float = 27
    /// Assist 풀 Δ660 — 체감 축 스케일(매핑·부호 유지).
    let stickAxisPeakDelta: Float = 660
    let softPanDeg: Float? = nil
    let softTiltDeg: Float? = nil
    let hardPanDeg: Float? = nil
    let hardTiltDeg: Float? = nil
    func handshakeFrames(startingSeq: inout UInt16) -> [[UInt8]] {
        commonHandshake(startingSeq: &startingSeq)
    }
    /// 이름 미확정(Osmo/DJI-xxxx)도 OM7류 틸트 반전 가정 — 미적용 시 위아래 뒤바뀜 지속.
    func clampStick(pan: Float, tilt: Float, roll: Float) -> (panDps: Float, pitchDps: Float, rollDps: Float) {
        func unit(_ v: Float) -> Float {
            if v > 1 { return 1 }
            if v < -1 { return -1 }
            return v
        }
        let m = maxStickDps
        return (unit(pan) * m, unit(-tilt) * m, unit(roll) * m)
    }
}

enum GimbalProtocolAdapters {
    static func make(_ kind: OsmoMobileKind) -> GimbalProtocolAdapter {
        switch kind {
        case .om4: return OM4Adapter()
        case .om5: return OM5Adapter()
        case .om6: return OM6Adapter()
        case .om7: return OM7Adapter()
        case .osmoOther, .unknown: return OsmoOtherAdapter()
        }
    }
}
