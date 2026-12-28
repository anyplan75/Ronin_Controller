import Foundation

/// 폰카메라·OM 로컬제어 공통 상수. 클라우드·암호 필드 없음.
enum PhoneCamProto {
    static let version = 1
    static let bonjourType = "_ronin-phonecam._tcp"
    static let controlPort = 9091
    static let lastHostKey = "[로닌컨트롤]_phonecam_last_host"
    static let lastPortKey = "[로닌컨트롤]_phonecam_last_port"
    /// Control·Camera 설정: 스틸 셔터음. 기본 ON. 조용한 행사에서 OFF.
    static let shutterSoundKey = "[로닌컨트롤]_shutter_sound"

    /// 저장된 셔터음 여부(기본 true).
    static var shutterSoundEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: shutterSoundKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: shutterSoundKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: shutterSoundKey) }
    }
    static let pingInterval: TimeInterval = 1.0
    static let pongTimeout: TimeInterval = 3.0
    /// Vision·추적 부하 중 pong 1~2회 놓쳐도 화면은 살아 있는데 「끊김」만 뜨던 것 완화.
    static let missLimit = 6
    /// BLE stick WwR 주기 ~30Hz(25–30Hz). 10ms 폭주는 크레딧 wait·체감 단차 붕괴.
    static let bleWriteInterval: TimeInterval = 0.033
    /// Control→Camera stick TCP flush. BLE와 맞춤.
    static let stickFlushInterval: TimeInterval = 0.033
    /// 제어권한 keepalive(0x04/0x10) 주기. 핸드셰이크 한 번만내면 stick이 무시되는 OM이 있음.
    static let bleKeepaliveInterval: TimeInterval = 1.0
    /// 지연 경고(ms). Soft/hard·NDI와 무관. Heartbeat RTT만.
    static let rttWarnMs = 200
    static let rttBadMs = 500
    /// 제어 전용 큐 라벨. NDI 브릿지는 이 라벨·소켓을 쓰지 않음.
    static let controlQueueLabel = "ronin.phonecam.control"
    static let hostQueueLabel = "ronin.phonecam.host"
    /// BLE Write 전용 큐. NDI·제어 TCP와 분리. 20ms(50Hz) 스로틀.
    static let bleWriteQueueLabel = "ronin.phonecam.blewrite"
    /// NDI 자리 전용 라벨. BLE Write와 공유 금지.
    static let ndiQueueLabel = "ronin.phonecam.ndi"
    /// Android: GATT 연결 실패 N회 후 캐시 refresh+재스캔.
    static let bleConnectFailRefreshLimit = 3
}

enum PhoneCamLinkState: Equatable {
    case offline
    case discovering
    case connecting
    case online
    case reconnecting

    var title: String {
        switch self {
        case .offline: return "오프라인"
        case .discovering: return "찾는 중"
        case .connecting: return "연결 중"
        case .online: return "온라인"
        case .reconnecting: return "재연결"
        }
    }
}

/// 줄단위 JSON 한 건.
struct PhoneCamMessage {
    var op: String
    var fields: [String: Any]

    static func decode(_ line: String) -> PhoneCamMessage? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let data = trimmed.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let op = obj["op"] as? String
        else { return nil }
        return PhoneCamMessage(op: op, fields: obj)
    }

    func encodeLine() -> String? {
        var body = fields
        body["op"] = op
        body["v"] = PhoneCamProto.version
        guard JSONSerialization.isValidJSONObject(body),
              let data = try? JSONSerialization.data(withJSONObject: body, options: []),
              let text = String(data: data, encoding: .utf8)
        else { return nil }
        return text + "\n"
    }

    static func hello(role: String) -> PhoneCamMessage {
        PhoneCamMessage(op: "hello", fields: [
            "role": role,
            "ts": Int(Date().timeIntervalSince1970 * 1000)
        ])
    }

    static func helloOk(
        deviceId: String,
        name: String,
        ndiName: String,
        gimbal: String,
        ble: String,
        gimbalKind: String = ""
    ) -> PhoneCamMessage {
        var f: [String: Any] = [
            "deviceId": deviceId,
            "name": name,
            "ndiName": ndiName,
            "gimbal": gimbal,
            "ble": ble,
            "ts": Int(Date().timeIntervalSince1970 * 1000)
        ]
        if !gimbalKind.isEmpty { f["gimbalKind"] = gimbalKind }
        return PhoneCamMessage(op: "helloOk", fields: f)
    }

    static func ping() -> PhoneCamMessage {
        PhoneCamMessage(op: "ping", fields: [
            "ts": Int(Date().timeIntervalSince1970 * 1000)
        ])
    }

    static func pong(
        echoTs: Int,
        batt: Int?,
        tempC: Double?,
        gimbal: String? = nil,
        ble: String? = nil,
        ndiName: String? = nil,
        blackout: Bool? = nil,
        sendPortrait: Bool? = nil,
        calibration: OsmoCalibration? = nil,
        gimbalKind: String? = nil
    ) -> PhoneCamMessage {
        var f: [String: Any] = [
            "ts": echoTs,
            "serverTs": Int(Date().timeIntervalSince1970 * 1000)
        ]
        if let batt { f["batt"] = batt }
        if let tempC { f["tempC"] = tempC }
        // 빈 gimbal/ble도 실어 Control이 idle↔online을 갱신.
        if let gimbal { f["gimbal"] = gimbal }
        if let ble { f["ble"] = ble }
        if let gimbalKind, !gimbalKind.isEmpty { f["gimbalKind"] = gimbalKind }
        if let ndiName, !ndiName.isEmpty { f["ndiName"] = ndiName }
        if let blackout { f["blackout"] = blackout }
        if let sendPortrait { f["sendPortrait"] = sendPortrait }
        if let calibration {
            f["calibPct"] = calibration.percent
            f["calibState"] = calibration.state
        }
        return PhoneCamMessage(op: "pong", fields: f)
    }

    /// Control → Camera: NDI 송출 가로(false)/세로(true).
    static func sendPortrait(_ on: Bool) -> PhoneCamMessage {
        PhoneCamMessage(op: "sendPortrait", fields: [
            "on": on,
            "ts": Int(Date().timeIntervalSince1970 * 1000)
        ])
    }

    static func status(
        batt: Int?,
        tempC: Double?,
        awake: Bool,
        blackout: Bool,
        ndiName: String,
        gimbal: String,
        ble: String,
        gimbalKind: String = ""
    ) -> PhoneCamMessage {
        var f: [String: Any] = [
            "awake": awake,
            "blackout": blackout,
            "ndiName": ndiName,
            "gimbal": gimbal,
            "ble": ble,
            "ts": Int(Date().timeIntervalSince1970 * 1000)
        ]
        if !gimbalKind.isEmpty { f["gimbalKind"] = gimbalKind }
        if let batt { f["batt"] = batt }
        if let tempC { f["tempC"] = tempC }
        return PhoneCamMessage(op: "status", fields: f)
    }

    static func ctrl(keys: [String: Any], seq: Int) -> PhoneCamMessage {
        PhoneCamMessage(op: "ctrl", fields: [
            "keys": keys,
            "seq": seq,
            "ts": Int(Date().timeIntervalSince1970 * 1000)
        ])
    }

    static func recenter() -> PhoneCamMessage {
        PhoneCamMessage(op: "recenter", fields: [
            "ts": Int(Date().timeIntervalSince1970 * 1000)
        ])
    }

    static func calibrate() -> PhoneCamMessage {
        PhoneCamMessage(op: "calibrate", fields: [
            "ts": Int(Date().timeIntervalSince1970 * 1000)
        ])
    }

    static func rollAdjust(step: Int) -> PhoneCamMessage {
        PhoneCamMessage(op: "rollAdjust", fields: [
            "step": step,
            "ts": Int(Date().timeIntervalSince1970 * 1000)
        ])
    }

    static func mode(_ mode: Int) -> PhoneCamMessage {
        PhoneCamMessage(op: "mode", fields: [
            "mode": mode,
            "ts": Int(Date().timeIntervalSince1970 * 1000)
        ])
    }

    static func blackout(_ on: Bool) -> PhoneCamMessage {
        PhoneCamMessage(op: "blackout", fields: [
            "on": on,
            "ts": Int(Date().timeIntervalSince1970 * 1000)
        ])
    }

    static func wake(_ on: Bool) -> PhoneCamMessage {
        PhoneCamMessage(op: "wake", fields: [
            "on": on,
            "ts": Int(Date().timeIntervalSince1970 * 1000)
        ])
    }

    /// 패닉스톱: 전 축 속도0 + recenter.
    static func panic() -> PhoneCamMessage {
        PhoneCamMessage(op: "panic", fields: [
            "ts": Int(Date().timeIntervalSince1970 * 1000)
        ])
    }

    /// Camera Osmo 세션 유지/재연결 요청.
    static func bleEnsure() -> PhoneCamMessage {
        PhoneCamMessage(op: "bleEnsure", fields: [
            "ts": Int(Date().timeIntervalSince1970 * 1000)
        ])
    }

    /// Camera Vision 피사체 추적 ON/OFF.
    static func subjectTrack(_ on: Bool) -> PhoneCamMessage {
        PhoneCamMessage(op: "subjectTrack", fields: [
            "on": on,
            "ts": Int(Date().timeIntervalSince1970 * 1000)
        ])
    }

    /// Control → Camera: 미리보기 탭(정규화 0…1, 원점=좌상단).
    static func subjectTrackTap(nx: Double, ny: Double) -> PhoneCamMessage {
        PhoneCamMessage(op: "subjectTrackTap", fields: [
            "nx": nx,
            "ny": ny,
            "ts": Int(Date().timeIntervalSince1970 * 1000)
        ])
    }

    /// Control → Camera: 추적 구역(head / upperBody / fullBody).
    static func subjectTrackRegion(_ region: String) -> PhoneCamMessage {
        PhoneCamMessage(op: "subjectTrackRegion", fields: [
            "region": region,
            "ts": Int(Date().timeIntervalSince1970 * 1000)
        ])
    }

    /// Control → Camera: 추적이 따라가는 속도(0 느림 · 1 보통 · 2 빠름). 옛 Camera는 모르는 op라 무시한다.
    static func subjectTrackSpeed(_ tier: Int) -> PhoneCamMessage {
        PhoneCamMessage(op: "subjectTrackSpeed", fields: [
            "tier": tier,
            "ts": Int(Date().timeIntervalSince1970 * 1000)
        ])
    }

    /// Camera → Control: 박스·단계 미러(정규화 l/t/r/b).
    static func subjectTrackState(
        on: Bool,
        phase: String,
        locked: Bool,
        left: Double?,
        top: Double?,
        right: Double?,
        bottom: Double?,
        region: String
    ) -> PhoneCamMessage {
        var f: [String: Any] = [
            "on": on,
            "phase": phase,
            "locked": locked,
            "region": region,
            "ts": Int(Date().timeIntervalSince1970 * 1000)
        ]
        if let left, let top, let right, let bottom {
            f["l"] = left
            f["t"] = top
            f["r"] = right
            f["b"] = bottom
        }
        return PhoneCamMessage(op: "subjectTrackState", fields: f)
    }
}

/// Latest-Value-Wins. 키마다 최신 값 하나만.
final class PhoneCamLatestQueue: @unchecked Sendable {
    private let lock = NSLock()
    private var pending: [String: Any] = [:]
    private var seq = 0

    func merge(_ keys: [String: Any]) {
        lock.lock()
        defer { lock.unlock() }
        for (k, v) in keys { pending[k] = v }
        seq += 1
    }

    func take() -> (keys: [String: Any], seq: Int)? {
        lock.lock()
        defer { lock.unlock() }
        guard !pending.isEmpty else { return nil }
        let snap = pending
        let s = seq
        pending.removeAll(keepingCapacity: true)
        return (snap, s)
    }
}
