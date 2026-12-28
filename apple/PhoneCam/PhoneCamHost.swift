import Foundation
import Network
#if canImport(UIKit)
import UIKit
#endif

/// 카메라 폰 TCP 서버(9091). 컨트롤러 ctrl/ping → BLE 짐벌 · status/pong.
/// NDI와 소켓 공유 없음.
final class PhoneCamHost {
    var onLog: ((String) -> Void)?
    var onClientCount: ((Int) -> Void)?
    /// Latest-Wins 적용 직후 (pan,tilt,roll,seq). 스모크·로그용.
    var onCtrlApplied: ((Float, Float, Float, Int) -> Void)?
    /// Control → Vision 피사체 추적 ON/OFF.
    var onSubjectTrack: ((Bool) -> Void)?
    /// Control → Vision 탭 잠금(정규화 0…1).
    var onSubjectTrackTap: ((Double, Double) -> Void)?
    /// Control → Vision 구역(head/upperBody/fullBody).
    var onSubjectTrackRegion: ((String) -> Void)?
    /// 수동 stick이 들어오면 추적 양보.
    var onManualStick: ((Float, Float, Float) -> Void)?
    /// 추적 stickArmed이면 TCP stick=0이 aim을 덮지 않음.
    var trackingStickArmed: (() -> Bool)?
    /// Control에서 고른 추적 속도 단.
    var onSubjectTrackSpeed: ((Int?) -> Void)?

    fileprivate let workQueue = DispatchQueue(label: PhoneCamProto.hostQueueLabel)
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: PhoneCamHostClient] = [:]
    private let deviceId: String
    /// mDNS 광고명 — NDI sourceName과 같아야 Control TCP/Osmo 바인딩이 맞음.
    private var advertisedName: String
    private weak var ble: PhoneCamBleGimbal?
    private weak var wake: PhoneCamWakeLock?
    private weak var ndi: PhoneCamNdiBridge?
    private let ctrlQueue = PhoneCamLatestQueue()
    private var applyTimer: DispatchSourceTimer?
    /// subjectTrackState 스로틀(초). Control 오버레이용 ~12Hz.
    private var lastTrackStateAt: TimeInterval = 0
    private var lastTrackStateSig = ""

    init(deviceId: String, displayName: String) {
        self.deviceId = deviceId
        self.advertisedName = displayName
    }

    /// 이름 변경 후 mDNS를 NDI sourceName에 맞춤(커스텀+deviceId).
    func refreshAdvertisement() {
        workQueue.async {
            let name = self.ndi?.sourceName ?? self.advertisedName
            self.advertisedName = name
            guard let listener = self.listener else { return }
            listener.service = NWListener.Service(
                name: name,
                type: PhoneCamProto.bonjourType,
                txtRecord: NWTXTRecord([
                    "id": self.deviceId,
                    "name": name,
                    "v": "\(PhoneCamProto.version)"
                ])
            )
            self.onLog?("mDNS 이름 \(name)")
        }
    }

    @MainActor
    func attach(ble: PhoneCamBleGimbal, wake: PhoneCamWakeLock, ndi: PhoneCamNdiBridge) {
        self.ble = ble
        self.wake = wake
        self.ndi = ndi
    }

    /// Control에 보내는 기종 표시 「OM7 · 이름」(Android Camera와 같은 모양).
    /// Control은 이 글자에서 기종을 읽어 속도 3단 표를 고름 — 이름만 보내면 바꾼 이름(DJI-xxxx)일 때 기종을 놓침.
    @MainActor static func gimbalLabel(_ g: PhoneCamBleGimbal?) -> String {
        guard let g else { return "" }
        let kind = g.linkedKind == .unknown ? "" : g.linkedKind.title
        let name = g.linkedName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !kind.isEmpty, !name.isEmpty, name.caseInsensitiveCompare(kind) != .orderedSame { return "\(kind) · \(name)" }
        if !name.isEmpty { return name }
        return kind.isEmpty ? "Osmo" : kind
    }

    /// 속도표용 고정 코드(OM4/OM6/OM7). 미확인은 빈 문자열.
    @MainActor static func gimbalKindCode(_ g: PhoneCamBleGimbal?) -> String {
        guard let g else { return "" }
        switch g.linkedKind {
        case .om4, .om5, .om6, .om7: return g.linkedKind.title
        default: return ""
        }
    }

    /// 앱 GATT 점유·끊김 직후 Control에 즉시 status push(다음 ping 대기 금지).
    @MainActor
    func broadcastBleStatus() {
        let ready = ble?.isDriveReady == true
        let gimbal = ready ? Self.gimbalLabel(ble) : ""
        let bleSt = ready ? (ble?.bleStatusText ?? "online") : "idle"
        let ndiName = ndi?.sourceName ?? "RoninPhoneCam-\(deviceId)"
        let msg = PhoneCamMessage.status(
            batt: Self.batteryPercent(),
            tempC: nil,
            awake: true,
            blackout: wake?.blackout == true,
            ndiName: ndiName,
            gimbal: gimbal,
            ble: bleSt,
            gimbalKind: ready ? Self.gimbalKindCode(ble) : ""
        )
        workQueue.async {
            for c in self.connections.values { c.send(msg) }
        }
    }

    /// Vision 박스·단계를 Control에 미러. 강제(탭/ON) 또는 ~12Hz 스로틀.
    @MainActor
    func broadcastSubjectTrackState(
        on: Bool,
        phase: String,
        locked: Bool,
        rect: CGRect?,
        region: String,
        force: Bool = false
    ) {
        let l = rect.map { Double($0.minX) }
        let t = rect.map { Double($0.minY) }
        let r = rect.map { Double($0.maxX) }
        let b = rect.map { Double($0.maxY) }
        let sig = "\(on)|\(phase)|\(locked)|\(l ?? -1)|\(t ?? -1)|\(r ?? -1)|\(b ?? -1)|\(region)"
        let now = Date().timeIntervalSince1970
        if !force {
            if sig == lastTrackStateSig, now - lastTrackStateAt < 0.08 { return }
            if now - lastTrackStateAt < 0.08, sig.split(separator: "|").prefix(3)
                .elementsEqual(lastTrackStateSig.split(separator: "|").prefix(3)) {
                // 박스만 미세 이동 — 스로틀 유지하되 너무 잦으면 스킵.
                if now - lastTrackStateAt < 0.08 { return }
            }
        }
        lastTrackStateAt = now
        lastTrackStateSig = sig
        let msg = PhoneCamMessage.subjectTrackState(
            on: on, phase: phase, locked: locked,
            left: l, top: t, right: r, bottom: b, region: region
        )
        workQueue.async {
            for c in self.connections.values { c.send(msg) }
        }
    }

    func start() {
        workQueue.async {
            self.stopLocked()
            do {
                let listener = try NWListener(
                    using: .tcp,
                    on: NWEndpoint.Port(rawValue: UInt16(PhoneCamProto.controlPort))!
                )
                let adv = self.ndi?.sourceName ?? self.advertisedName
                self.advertisedName = adv
                listener.service = NWListener.Service(
                    name: adv,
                    type: PhoneCamProto.bonjourType,
                    txtRecord: NWTXTRecord([
                        "id": self.deviceId,
                        "name": adv,
                        "v": "\(PhoneCamProto.version)"
                    ])
                )
                listener.stateUpdateHandler = { [weak self] state in
                    self?.workQueue.async {
                        switch state {
                        case .ready:
                            self?.onLog?("호스트 \(PhoneCamProto.controlPort) 준비 · mDNS")
                        case .failed(let err):
                            self?.onLog?("호스트 실패 \(err.localizedDescription)")
                        default:
                            break
                        }
                    }
                }
                listener.newConnectionHandler = { [weak self] conn in
                    self?.workQueue.async { self?.accept(conn) }
                }
                listener.start(queue: self.workQueue)
                self.listener = listener
                self.startApplyTimer()
            } catch {
                self.onLog?("호스트 시작 실패 \(error.localizedDescription)")
            }
        }
    }

    func stop() {
        workQueue.async { self.stopLocked() }
    }

    private func stopLocked() {
        applyTimer?.cancel()
        applyTimer = nil
        for c in connections.values { c.cancel() }
        connections.removeAll()
        listener?.cancel()
        listener = nil
        onClientCount?(0)
    }

    private func accept(_ conn: NWConnection) {
        let client = PhoneCamHostClient(conn: conn, host: self)
        connections[ObjectIdentifier(client)] = client
        onClientCount?(connections.count)
        client.start()
        onLog?("컨트롤러 접속")
    }

    fileprivate func drop(_ client: PhoneCamHostClient) {
        connections.removeValue(forKey: ObjectIdentifier(client))
        onClientCount?(connections.count)
    }

    private func startApplyTimer() {
        applyTimer?.cancel()
        let t = DispatchSource.makeTimerSource(queue: workQueue)
        t.schedule(deadline: .now() + PhoneCamProto.stickFlushInterval,
                   repeating: PhoneCamProto.stickFlushInterval)
        t.setEventHandler { [weak self] in
            self?.applyLatest()
        }
        t.resume()
        applyTimer = t
    }

    /// 직전 stick. 부분 키(팬만/틸트만)가 오면 빠진 축을 0으로 덮지 않음 → 대각 유지.
    private var lastStickPan: Float = 0
    private var lastStickTilt: Float = 0
    private var lastStickRoll: Float = 0

    private func applyLatest() {
        guard let snap = ctrlQueue.take() else { return }
        let hasStick = snap.keys["pan"] != nil || snap.keys["tilt"] != nil || snap.keys["roll"] != nil
        let pan = snap.keys["pan"] != nil ? Self.floatVal(snap.keys["pan"]) : lastStickPan
        let tilt = snap.keys["tilt"] != nil ? Self.floatVal(snap.keys["tilt"]) : lastStickTilt
        let roll = snap.keys["roll"] != nil ? Self.floatVal(snap.keys["roll"]) : lastStickRoll
        let zoom = snap.keys["zoom"] != nil ? Self.floatVal(snap.keys["zoom"]) : nil
        let seq = snap.seq
        if hasStick {
            lastStickPan = pan
            lastStickTilt = tilt
            lastStickRoll = roll
        }
        Task { @MainActor in
            // 줌만 온 스냅샷이 stick을 0으로 덮어쓰지 않음(패드 유지).
            if hasStick {
                let live = abs(pan) > 0.02 || abs(tilt) > 0.02 || abs(roll) > 0.02
                let armed = self.trackingStickArmed?() == true
                // 추적 중: TCP는 명확한 패드 조작(|v|>0.08)만 양보. deadman·잔여 노이즈는 BLE aim 유지.
                let padOverride = live && (abs(pan) > 0.08 || abs(tilt) > 0.08 || abs(roll) > 0.08)
                if !armed || padOverride {
                    self.onManualStick?(pan, tilt, roll)
                    self.ble?.noteTcpStick(pan: pan, tilt: tilt, roll: roll)
                    self.ble?.setStick(pan: pan, tilt: tilt, roll: roll)
                }
                self.onCtrlApplied?(pan, tilt, roll, seq)
            }
            if let zoom {
                self.ndi?.setZoom(CGFloat(zoom))
            }
        }
    }

    private static func floatVal(_ any: Any?) -> Float {
        if let f = any as? Float { return f }
        if let d = any as? Double { return Float(d) }
        if let n = any as? NSNumber { return n.floatValue }
        if let i = any as? Int { return Float(i) }
        return 0
    }

    fileprivate func handle(_ msg: PhoneCamMessage, from client: PhoneCamHostClient) {
        switch msg.op {
        case "hello":
            Task { @MainActor in
                // 앱 GATT 점유 후에만 기종·online. 시스템 BLE만이면 idle.
                let ready = self.ble?.isDriveReady == true
                let gimbal = ready ? Self.gimbalLabel(self.ble) : ""
                let bleSt = ready ? (self.ble?.bleStatusText ?? "online") : "idle"
                let ndiName = self.ndi?.sourceName ?? "RoninPhoneCam-\(self.deviceId)"
                self.advertisedName = ndiName
                client.send(PhoneCamMessage.helloOk(
                    deviceId: self.deviceId,
                    name: ndiName,
                    ndiName: ndiName,
                    gimbal: gimbal,
                    ble: bleSt,
                    gimbalKind: ready ? Self.gimbalKindCode(self.ble) : ""
                ))
                // 자동 smartConnect 금지 — Camera 목록 선택·점유 후 Control에 표시.
            }
        case "ping":
            let echo = msg.fields["ts"] as? Int ?? 0
            Task { @MainActor in
                let ready = self.ble?.isDriveReady == true
                let gimbal = ready ? Self.gimbalLabel(self.ble) : ""
                let bleSt = ready ? (self.ble?.bleStatusText ?? "online") : "idle"
                let ndiName = self.ndi?.sourceName ?? "RoninPhoneCam-\(self.deviceId)"
                client.send(PhoneCamMessage.pong(
                    echoTs: echo,
                    batt: Self.batteryPercent(),
                    tempC: nil,
                    gimbal: gimbal,
                    ble: bleSt,
                    ndiName: ndiName,
                    blackout: self.wake?.blackout == true,
                    sendPortrait: self.ndi?.sendPortrait == true,
                    calibration: self.ble?.calibration,
                    gimbalKind: ready ? Self.gimbalKindCode(self.ble) : nil
                ))
            }
        case "ctrl":
            if let keys = msg.fields["keys"] as? [String: Any] {
                ctrlQueue.merge(keys)
                // 줌은 stick 타이머와 분리 — still처럼 즉시 적용(축 수정에 묶이지 않음).
                if keys["zoom"] != nil {
                    let z = Self.floatVal(keys["zoom"])
                    Task { @MainActor in
                        self.ndi?.setZoom(CGFloat(z))
                        self.onLog?(String(format: "줌 ×%.2f · TCP즉시", z))
                    }
                }
                if let track = keys["track"] as? Int {
                    let on = track != 0
                    Task { @MainActor in
                        // Follow(1) 금지 — SubjectTrackingService가 FPV 유지·OFF 시 restoreDriveMode.
                        self.onSubjectTrack?(on)
                        self.onLog?(on ? "피사체추적 ON · Vision" : "피사체추적 끔")
                    }
                }
                if keys["still"] != nil {
                    // shutterSound 생략=구버전 Control → ON. 0이면 무음.
                    let playSound: Bool = {
                        if let v = keys["shutterSound"] as? Int { return v != 0 }
                        if let v = keys["shutterSound"] as? Bool { return v }
                        return true
                    }()
                    Task { @MainActor in
                        self.ndi?.captureStillToPhotos(playSound: playSound)
                        self.onLog?(playSound
                            ? "스틸(폰 카메라 프레임) · BLE 촬영 아님"
                            : "스틸 무음 · BLE 촬영 아님")
                    }
                }
                if let send = keys["ndiSend"] as? Int {
                    Task { @MainActor in
                        // 송출 항상 ON — OFF 요청은 무시(목록에서 아이폰 사라짐 방지).
                        self.ndi?.startSending()
                        self.onLog?(send != 0
                            ? "Control → NDI 송출 ON"
                            : "Control → 송출 OFF 무시 · 항상 ON")
                    }
                }
                if let rec = keys["rec"] as? Int {
                    Task { @MainActor in
                        if rec != 0 {
                            self.ndi?.startLocalRecording()
                            self.onLog?("Control → REC(앨범) ON")
                        } else {
                            self.ndi?.stopLocalRecording()
                            self.onLog?("Control → REC(앨범) STOP")
                        }
                    }
                }
            }
        case "recenter":
            Task { @MainActor in self.ble?.recenter() }
        case "calibrate":
            Task { @MainActor in
                self.ble?.autoCalibrate()
                self.onLog?("Control → Osmo 자동 캘리브레이션")
            }
        case "rollAdjust":
            let step = (msg.fields["step"] as? Int) ?? 0
            if step != 0 { Task { @MainActor in self.ble?.adjustRoll(step: step) } }
        case "panic":
            lastStickPan = 0
            lastStickTilt = 0
            lastStickRoll = 0
            Task { @MainActor in
                self.ble?.panicStop()
                self.onLog?("패닉스톱 적용 · 0×3 + recenter")
            }
        case "mode":
            // 키가 빠지거나 숫자 형이 달라도 Follow(1)로 떨어지지 않게 FPV(2). Follow면 요(roll)가 잠김.
            let m: Int = {
                if let i = msg.fields["mode"] as? Int { return i }
                if let n = msg.fields["mode"] as? NSNumber { return n.intValue }
                if let d = msg.fields["mode"] as? Double { return Int(d) }
                return 2
            }()
            Task { @MainActor in self.ble?.setMode(UInt8(clamping: m)) }
        case "subjectTrack":
            let on = (msg.fields["on"] as? Bool) ?? ((msg.fields["on"] as? Int).map { $0 != 0 } ?? false)
            Task { @MainActor in
                // Follow(1) 금지 — SubjectTrackingService가 FPV 유지·OFF 시 restoreDriveMode.
                self.onSubjectTrack?(on)
                self.onLog?(on ? "Control → 피사체추적 ON" : "Control → 피사체추적 끔")
            }
        case "subjectTrackTap":
            let nx = Double(Self.floatVal(msg.fields["nx"]))
            let ny = Double(Self.floatVal(msg.fields["ny"]))
            Task { @MainActor in
                self.onSubjectTrackTap?(nx, ny)
                self.onLog?(String(format: "Control → 추적탭 %.2f,%.2f", nx, ny))
            }
        case "subjectTrackSpeed":
            let tier = (msg.fields["tier"] as? NSNumber)?.intValue
            Task { @MainActor in self.onSubjectTrackSpeed?(tier) }
        case "subjectTrackRegion":
            let region = (msg.fields["region"] as? String) ?? "upperBody"
            Task { @MainActor in
                self.onSubjectTrackRegion?(region)
                self.onLog?("Control → 추적구역 \(region)")
            }
        case "bleEnsure":
            Task { @MainActor in
                guard let g = self.ble else {
                    self.onLog?("bleEnsure · BLE 없음")
                    return
                }
                if g.isDriveReady {
                    let n = g.linkedName.isEmpty ? "Osmo" : g.linkedName
                    self.onLog?("bleEnsure · 앱 점유 · \(n)")
                } else {
                    g.seedConnectedOsmoIntoSeen()
                    self.onLog?("bleEnsure · Camera에서 Osmo 선택 필요")
                }
            }
        case "blackout":
            let on = msg.fields["on"] as? Bool ?? false
            Task { @MainActor in self.wake?.setBlackout(on) }
        case "wake":
            let on = msg.fields["on"] as? Bool ?? true
            Task { @MainActor in self.wake?.setWake(on) }
        case "sendPortrait":
            let on = msg.fields["on"] as? Bool ?? false
            Task { @MainActor in
                self.ndi?.setSendPortrait(on)
                self.ble?.setPhonePortrait(on)
                self.onLog?(on ? "Control → 세로 송출" : "Control → 가로 송출")
            }
        default:
            break
        }
    }

    @MainActor
    private static func batteryPercent() -> Int? {
        #if canImport(UIKit) && !os(macOS)
        UIDevice.current.isBatteryMonitoringEnabled = true
        let v = UIDevice.current.batteryLevel
        if v < 0 { return nil }
        return Int((v * 100).rounded())
        #else
        return nil
        #endif
    }
}

private final class PhoneCamHostClient {
    private let conn: NWConnection
    private weak var host: PhoneCamHost?
    private var buffer = Data()

    init(conn: NWConnection, host: PhoneCamHost) {
        self.conn = conn
        self.host = host
    }

    func start() {
        let q = host?.workQueue ?? .main
        conn.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.receive()
            case .failed, .cancelled:
                self.host?.workQueue.async { self.host?.drop(self) }
            default:
                break
            }
        }
        conn.start(queue: q)
    }

    func cancel() {
        conn.cancel()
    }

    func send(_ msg: PhoneCamMessage) {
        guard let line = msg.encodeLine(), let data = line.data(using: .utf8) else { return }
        conn.send(content: data, completion: .contentProcessed { _ in })
    }

    private func receive() {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                self.buffer.append(data)
                self.drain()
            }
            if error != nil || isComplete {
                self.host?.workQueue.async { self.host?.drop(self) }
                self.conn.cancel()
                return
            }
            self.receive()
        }
    }

    private func drain() {
        while let range = buffer.range(of: Data([0x0A])) {
            let lineData = buffer.subdata(in: buffer.startIndex..<range.lowerBound)
            buffer.removeSubrange(buffer.startIndex...range.lowerBound)
            guard let text = String(data: lineData, encoding: .utf8),
                  let msg = PhoneCamMessage.decode(text)
            else { continue }
            host?.handle(msg, from: self)
        }
    }
}
