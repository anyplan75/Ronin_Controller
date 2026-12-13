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
    /// stick 프레임 최소 간격(초). 0 = 공통 BLE 간격.
    var stickMinInterval: TimeInterval { get }
    /// 연결 직후 04/4C 모드. 2 = FPV(OM4 기준: 요=roll 개방) · 1 = Follow.
    var driveMode: UInt8 { get }
}

extension GimbalProtocolAdapter {
    var stickAxisPeakDelta: Float { 660 }
    var stickCommand: OsmoStickCommand { .joystick }
    var stickMinInterval: TimeInterval { 0 }
    var driveMode: UInt8 { 2 }
    /// 손 뗀 뒤 정지 프레임을 몇 장 연속 보낼지(stick 간격마다). 한 장이 빠져도 잔여 속도가 남지 않게.
    var stopBurstCount: Int { stickCommand == .speed ? 8 : 0 }
    /// speed에서 입력 1.0의 °/s(OM 공개 상한 120).
    var speedPeakDps: Float { 120 }
    func heartbeatFrames(seq: inout UInt16) -> [[UInt8]] { [] }

    /// 정규화 입력 → 이 기종이 받는 이동 프레임 한 장.
    func stickFrame(seq: UInt16, pan: Float, tilt: Float, roll: Float) -> [UInt8] {
        let dps = clampStick(pan: pan, tilt: tilt, roll: roll)
        switch stickCommand {
        case .joystick:
            return DumlFrame.stick(seq: seq, panDps: dps.panDps, pitchDps: dps.pitchDps, rollDps: dps.rollDps,
                                   refDps: maxStickDps, peakDelta: stickAxisPeakDelta)
        case .speed:
            let k = speedPeakDps / maxStickDps
            return DumlFrame.speed(seq: seq, panDps: dps.panDps * k, pitchDps: dps.pitchDps * k,
                                   rollDps: dps.rollDps * k)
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
    /// Assist `04/01` = tilt|roll|pan. 요=roll(2번째) · 팬=pan(3번째) 분리.
    /// 예전 요→팬 합산은 요가 팬처럼만 움직임=실패. 틸트− 유지.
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

/// OM5 자리(실기 전). 광고명 OM5·HG211로 감지 · 핸드셰이크·04/01은 공통 그대로.
/// 실기에서 ACK 00인데 안 움직이면 OM6처럼 `stickCommand = .speed`로 바꿔 시험.
struct OM5Adapter: GimbalProtocolAdapter {
    let kind: OsmoMobileKind = .om5
    let maxStickDps: Float = 27
    /// Assist 풀 Δ660 — OM4와 동일 축 스케일(매핑·부호 유지).
    let stickAxisPeakDelta: Float = 660
    let softPanDeg: Float? = nil
    let softTiltDeg: Float? = nil
    let hardPanDeg: Float? = nil
    let hardTiltDeg: Float? = nil
    func handshakeFrames(startingSeq: inout UInt16) -> [[UInt8]] {
        commonHandshake(startingSeq: &startingSeq)
    }
    /// Assist 요=roll 분리. 틸트 부호 기본(미반전).
    func clampStick(pan: Float, tilt: Float, roll: Float) -> (panDps: Float, pitchDps: Float, rollDps: Float) {
        func unit(_ v: Float) -> Float {
            if v > 1 { return 1 }
            if v < -1 { return -1 }
            return v
        }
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
    let stickMinInterval: TimeInterval = 0.040
    /// FPV(2)=롤(요) 개방 · 홈·팬이 TF64에서 정상이던 모드.
    /// Follow(1)로 바꾸면 롤 잠금 + 홈이 위로 감(준 2026-12-13). 손 뗀 뒤 흐름은 정지 8장·2% 0으로 막음.
    let driveMode: UInt8 = 2
    /// Mimo 준비 순서를 공통 핸드셰이크 앞에 둠.
    func handshakeFrames(startingSeq: inout UInt16) -> [[UInt8]] {
        DumlFrame.Mimo.setup(seq: &startingSeq) + commonHandshake(startingSeq: &startingSeq)
    }
    func heartbeatFrames(seq: inout UInt16) -> [[UInt8]] {
        DumlFrame.Mimo.heartbeat(seq: &seq)
    }
    /// TF68: 04/0C 롤 칸 = 팬 모터와 동일축·방향만 반대. 롤 칸으로는 요 분리 불가.
    /// 요는 팬 칸에 합산(요왼쪽=pan왼쪽 → pan+roll) · 롤 칸은 0. 팬·틸트 부호는 TF64 그대로.
    /// 속도 명령은 아주 작은 값도 계속 흐르므로 2% 미만은 0.
    func clampStick(pan: Float, tilt: Float, roll: Float) -> (panDps: Float, pitchDps: Float, rollDps: Float) {
        func unit(_ v: Float) -> Float { abs(v) < 0.02 ? 0 : max(-1, min(1, v)) }
        let m = maxStickDps
        return (unit(pan + roll) * m, unit(tilt) * m, 0)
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
    func handshakeFrames(startingSeq: inout UInt16) -> [[UInt8]] {
        commonHandshake(startingSeq: &startingSeq)
    }
    /// OM7: 순수 틸트만 팬 섞임 보정(pan≈0일 때 pan+=tilt).
    /// 팬·틸트 동시(대각)는 의도한 pan 유지 — pan+=tilt 하면 대각이 깨짐.
    func clampStick(pan: Float, tilt: Float, roll: Float) -> (panDps: Float, pitchDps: Float, rollDps: Float) {
        func unit(_ v: Float) -> Float {
            if v > 1 { return 1 }
            if v < -1 { return -1 }
            return v
        }
        let m = maxStickDps
        // 속도 3단은 Control `OsmoStickSpeed` 넓힘 표(짐벌 조이스틱 「빠름」 전제). 여기서 √ 등 곡선을 더하면 단 차이가 다시 줄어듦.
        let t = unit(tilt)
        let p = unit(pan)
        // |pan|<0.05 = 순수 틸트 → 하드웨어 팬 섞임 상쇄. 그 외(대각·순수팬)=입력 그대로.
        let panOut = abs(p) < 0.05 ? unit(p + t) : p
        return (panOut * m, t * m, unit(roll) * m)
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
