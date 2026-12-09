import Foundation

/// Osmo Mobile 기종. 이름 힌트로만 구분(광고 문자열).
enum OsmoMobileKind: String, Equatable {
    case om4
    case om5
    case om6
    case osmoOther
    case unknown

    var title: String {
        switch self {
        case .om4: return "OM4"
        case .om5: return "OM5"
        case .om6: return "OM6"
        case .osmoOther: return "Osmo"
        case .unknown: return "?"
        }
    }

    /// BLE 광고 이름 → 기종. 필터 후보: OM4/OM5/OM6/Osmo/HG2xx.
    static func detect(name: String) -> OsmoMobileKind? {
        let t = name.uppercased()
        if t.isEmpty { return nil }
        if t.contains("OM6") || t.contains("MOBILE 6") || t.contains("MOBILE6") { return .om6 }
        if t.contains("OM5") || t.contains("MOBILE 5") || t.contains("MOBILE5") { return .om5 }
        if t.contains("OM4") || t.contains("MOBILE 4") || t.contains("MOBILE4") { return .om4 }
        if t.contains("OSMO") || t.contains("HG210") || t.contains("HG211") || t.contains("HG212") {
            return .osmoOther
        }
        // DJI 광고에 "DJI"만 있고 Osmo 문자열이 빠진 경우(가까운 이름).
        if t.contains("DJI") && (t.contains("MOBILE") || t.contains("GIMBAL")) {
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

    /// RoninControl OsmoRadio와 동일 DJI 제조사 패턴(0xAA 0x08 … 0xFA). 광고 어디든 검색.
    static func looksLikeDjiManufacturer(_ data: Data?) -> Bool {
        guard let data, data.count >= 5 else { return false }
        let raw = [UInt8](data)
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

/// 기종별 한계·핸드셰이크만 분리. 프레임 조립은 `DumlFrame` 공통.
/// soft/hard ° 한계는 **미실측**이라 nil. 지어낸 숫자를 넣지 않음.
protocol GimbalProtocolAdapter {
    var kind: OsmoMobileKind { get }
    /// 조이스틱 정규화[-1,1] → °/s 상한. Assist Force 피크 27과 동일 기본.
    var maxStickDps: Float { get }
    /// 실측 전 nil(빈 자리). 생기면 어댑터만 채움. 추측 ° 금지.
    var softPanDeg: Float? { get }
    var softTiltDeg: Float? { get }
    var hardPanDeg: Float? { get }
    var hardTiltDeg: Float? { get }
    func handshakeFrames(startingSeq: inout UInt16) -> [[UInt8]]
    func clampStick(pan: Float, tilt: Float, roll: Float) -> (panDps: Float, pitchDps: Float, rollDps: Float)
}

extension GimbalProtocolAdapter {
    func clampStick(pan: Float, tilt: Float, roll: Float) -> (panDps: Float, pitchDps: Float, rollDps: Float) {
        func unit(_ v: Float) -> Float {
            if v > 1 { return 1 }
            if v < -1 { return -1 }
            return v
        }
        let m = maxStickDps
        return (unit(pan) * m, unit(tilt) * m, unit(roll) * m)
    }

    /// 첫 연결 핸드셰이크: 상태조회 → 깨우기 → 제어권한 keepalive.
    func commonHandshake(startingSeq seq: inout UInt16) -> [[UInt8]] {
        var frames: [[UInt8]] = []
        frames.append(DumlFrame.statusQuery(seq: seq)); seq &+= 1
        frames.append(DumlFrame.wake(seq: seq)); seq &+= 1
        frames.append(DumlFrame.keepalive(seq: seq)); seq &+= 1
        return frames
    }
}

struct OM4Adapter: GimbalProtocolAdapter {
    let kind: OsmoMobileKind = .om4
    let maxStickDps: Float = 27
    let softPanDeg: Float? = nil
    let softTiltDeg: Float? = nil
    let hardPanDeg: Float? = nil
    let hardTiltDeg: Float? = nil
    func handshakeFrames(startingSeq: inout UInt16) -> [[UInt8]] {
        commonHandshake(startingSeq: &startingSeq)
    }
}

struct OM5Adapter: GimbalProtocolAdapter {
    let kind: OsmoMobileKind = .om5
    let maxStickDps: Float = 27
    let softPanDeg: Float? = nil
    let softTiltDeg: Float? = nil
    let hardPanDeg: Float? = nil
    let hardTiltDeg: Float? = nil
    func handshakeFrames(startingSeq: inout UInt16) -> [[UInt8]] {
        commonHandshake(startingSeq: &startingSeq)
    }
}

struct OM6Adapter: GimbalProtocolAdapter {
    let kind: OsmoMobileKind = .om6
    let maxStickDps: Float = 27
    let softPanDeg: Float? = nil
    let softTiltDeg: Float? = nil
    let hardPanDeg: Float? = nil
    let hardTiltDeg: Float? = nil
    func handshakeFrames(startingSeq: inout UInt16) -> [[UInt8]] {
        commonHandshake(startingSeq: &startingSeq)
    }
}

struct OsmoOtherAdapter: GimbalProtocolAdapter {
    let kind: OsmoMobileKind = .osmoOther
    let maxStickDps: Float = 27
    let softPanDeg: Float? = nil
    let softTiltDeg: Float? = nil
    let hardPanDeg: Float? = nil
    let hardTiltDeg: Float? = nil
    func handshakeFrames(startingSeq: inout UInt16) -> [[UInt8]] {
        commonHandshake(startingSeq: &startingSeq)
    }
}

enum GimbalProtocolAdapters {
    static func make(_ kind: OsmoMobileKind) -> GimbalProtocolAdapter {
        switch kind {
        case .om4: return OM4Adapter()
        case .om5: return OM5Adapter()
        case .om6: return OM6Adapter()
        case .osmoOther, .unknown: return OsmoOtherAdapter()
        }
    }
}
