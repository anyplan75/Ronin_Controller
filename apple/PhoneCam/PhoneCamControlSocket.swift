import Foundation
import Network

/// 컨트롤러 → 폰 TCP 제어 소켓. NDI와 완전히 분리된 전용 연결입니다.
/// Latest-Value-Wins 제어 + Heartbeat 워치독 + 자동 재연결.
final class PhoneCamControlSocket {
    var onState: ((PhoneCamLinkState) -> Void)?
    var onStatus: ((_ batt: Int?, _ tempC: Double?, _ rttMs: Int?, _ blackout: Bool, _ detail: String) -> Void)?
    /// Camera pong의 송출 방향(세로=true). 구버전 Camera는 안 보냄.
    var onSendPortrait: ((Bool) -> Void)?
    var onCalibration: ((OsmoCalibration?) -> Void)?
    var onHello: ((_ deviceId: String, _ name: String, _ ndiName: String, _ gimbal: String, _ ble: String) -> Void)?
    /** Camera `gimbalKind`(OM4/OM6/OM7). 속도 3단 표 선택용. */
    private(set) var remoteGimbalKind: String = ""
    var onLog: ((String) -> Void)?
    /// 재연결 시도 횟수(워치독·실패). 수동 connect 시 0으로 리셋.
    var onReconnectCount: ((Int) -> Void)?
    /// Camera → Control 피사체추적 박스 미러.
    var onSubjectTrackState: (([String: Any]) -> Void)?

    /// Control 칸 번호 — lastHost를 칸마다 분리(전역 몰아보내기 방지).
    let slotIndex: Int
    private var hostKey: String { "\(PhoneCamProto.lastHostKey)_\(slotIndex)" }
    private var portKey: String { "\(PhoneCamProto.lastPortKey)_\(slotIndex)" }

    /// 제어 전용 큐. NDI 브릿지·영상 스레드는 절대 이 큐/소켓을 쓰지 않음.
    private let queue: DispatchQueue

    init(slotIndex: Int = 0) {
        self.slotIndex = slotIndex
        queue = DispatchQueue(label: "\(PhoneCamProto.controlQueueLabel).slot\(slotIndex)")
    }
    private var connection: NWConnection?
    private var host = ""
    private var port: UInt16 = UInt16(PhoneCamProto.controlPort)
    private var wantConnected = false
    private var generation = 0
    private var state: PhoneCamLinkState = .offline
    private var helloOk = false
    private var pingTimer: DispatchSourceTimer?
    private var missCount = 0
    private var awaitingPong = false
    private var lastPingTs = 0
    private var reconnectDelay: TimeInterval = 0.5
    private var reconnectWork: DispatchWorkItem?
    private(set) var reconnectCount = 0
    private let ctrlQueue = PhoneCamLatestQueue()
    private var ctrlFlush: DispatchSourceTimer?
    private var buffer = Data()
    private var blackout = false

    func connect(host: String, port: Int = PhoneCamProto.controlPort) {
        queue.async {
            self.wantConnected = true
            self.host = host
            self.port = UInt16(port)
            self.reconnectDelay = 0.5
            self.reconnectCount = 0
            self.publishReconnectCount()
            self.open(reason: "connect")
        }
    }

    /// - Parameter haltDrive: true면 소켓 닫기 직전에 추적 OFF·스틱 0을 보냄(Control 카메라 해제).
    func disconnect(haltDrive: Bool = false) {
        queue.async {
            if haltDrive, self.connection != nil {
                // tearDown 전에 같은 큐에서 전송 — 해제 뒤 Camera/Osmo 잔여 움직임 방지.
                self.send(PhoneCamMessage.subjectTrack(false))
                self.ctrlQueue.merge(["pan": Float(0), "tilt": Float(0), "roll": Float(0)])
                if let snap = self.ctrlQueue.take() {
                    self.send(PhoneCamMessage.ctrl(keys: snap.keys, seq: snap.seq))
                }
                self.send(PhoneCamMessage.panic())
            }
            self.wantConnected = false
            self.reconnectWork?.cancel()
            self.stopTimers()
            self.tearDown()
            self.helloOk = false
            self.setState(.offline, detail: "끊음")
        }
    }

    /// 제어 키를 최신값으로 덮어씁니다. 즉시 flush 타이머가 보냅니다.
    /// 줌만 온 경우 타이머를 기다리지 않고 바로 한 줄 보냄(아이폰 줌 무반응 방지).
    func setControl(_ keys: [String: Any]) {
        ctrlQueue.merge(keys)
        if keys["zoom"] != nil, keys["pan"] == nil, keys["tilt"] == nil, keys["roll"] == nil {
            queue.async { [weak self] in self?.flushControl() }
        }
    }

    func sendBlackout(_ on: Bool) {
        queue.async {
            self.blackout = on
            self.send(PhoneCamMessage.blackout(on))
        }
    }

    func sendSendPortrait(_ on: Bool) {
        queue.async {
            self.send(PhoneCamMessage.sendPortrait(on))
        }
    }

    func sendWake(_ on: Bool) {
        queue.async {
            self.send(PhoneCamMessage.wake(on))
        }
    }

    func sendRecenter() {
        queue.async {
            self.send(PhoneCamMessage.recenter())
        }
    }

    func sendCalibrate() {
        queue.async {
            self.send(PhoneCamMessage.calibrate())
        }
    }

    func sendRollAdjust(step: Int) {
        queue.async {
            self.send(PhoneCamMessage.rollAdjust(step: step))
        }
    }

    func sendSubjectTrack(_ on: Bool) {
        queue.async {
            self.send(PhoneCamMessage.subjectTrack(on))
        }
    }

    /// queue 전용. 다시 연결돼도 같은 단을 보낸다.
    private var trackSpeedTier = 1

    func setTrackSpeed(_ tier: Int) {
        queue.async {
            self.trackSpeedTier = tier
            if self.helloOk { self.send(PhoneCamMessage.subjectTrackSpeed(tier)) }
        }
    }

    func sendSubjectTrackTap(nx: Double, ny: Double) {
        queue.async {
            self.send(PhoneCamMessage.subjectTrackTap(nx: nx, ny: ny))
        }
    }

    func sendSubjectTrackRegion(_ region: String) {
        queue.async {
            self.send(PhoneCamMessage.subjectTrackRegion(region))
        }
    }

    func sendMode(_ mode: Int) {
        queue.async {
            self.send(PhoneCamMessage.mode(mode))
        }
    }

    func sendPanic() {
        queue.async {
            self.ctrlQueue.merge(["pan": Float(0), "tilt": Float(0), "roll": Float(0)])
            self.send(PhoneCamMessage.panic())
        }
    }

    /// Camera Osmo가 이미 연결돼 있으면 유지 · 아니면 smartConnect.
    func sendBleEnsure() {
        queue.async {
            self.send(PhoneCamMessage.bleEnsure())
        }
    }

    // MARK: - 내부

    private func open(reason: String) {
        reconnectWork?.cancel()
        tearDown()
        helloOk = false
        missCount = 0
        awaitingPong = false
        buffer.removeAll(keepingCapacity: true)
        guard wantConnected, !host.isEmpty else {
            setState(.offline, detail: "호스트 없음")
            return
        }
        generation += 1
        let gen = generation
        setState(state == .online || state == .reconnecting ? .reconnecting : .connecting, detail: "\(host):\(port) · \(reason)")
        let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!)
        let conn = NWConnection(to: endpoint, using: .tcp)
        connection = conn
        conn.stateUpdateHandler = { [weak self] st in
            self?.queue.async {
                self?.handle(st, gen: gen)
            }
        }
        conn.start(queue: queue)
        receiveLoop(gen: gen)
    }

    private func handle(_ st: NWConnection.State, gen: Int) {
        guard gen == generation else { return }
        switch st {
        case .ready:
            send(PhoneCamMessage.hello(role: "controller"))
            startTimers()
            onLog?("TCP 준비 · hello 보냄")
        case .failed(let err):
            onLog?("TCP 실패 \(err.localizedDescription)")
            failAndMaybeReconnect()
        case .cancelled:
            break
        case .waiting(let err):
            onLog?("TCP 대기 \(err.localizedDescription)")
        default:
            break
        }
    }

    private func receiveLoop(gen: Int) {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            self?.queue.async {
                guard let self, gen == self.generation else { return }
                if let data, !data.isEmpty {
                    self.buffer.append(data)
                    self.drainLines()
                }
                if let error {
                    self.onLog?("수신 오류 \(error.localizedDescription)")
                    self.failAndMaybeReconnect()
                    return
                }
                if isComplete {
                    self.onLog?("상대가 연결을 닫음")
                    self.failAndMaybeReconnect()
                    return
                }
                self.receiveLoop(gen: gen)
            }
        }
    }

    private func drainLines() {
        while let range = buffer.range(of: Data([0x0A])) {
            let lineData = buffer.subdata(in: buffer.startIndex..<range.lowerBound)
            buffer.removeSubrange(buffer.startIndex...range.lowerBound)
            guard let text = String(data: lineData, encoding: .utf8),
                  let msg = PhoneCamMessage.decode(text)
            else { continue }
            handleMessage(msg)
        }
    }

    private func handleMessage(_ msg: PhoneCamMessage) {
        switch msg.op {
        case "helloOk":
            helloOk = true
            reconnectDelay = 0.5
            let id = msg.fields["deviceId"] as? String ?? ""
            let name = msg.fields["name"] as? String ?? ""
            let ndi = msg.fields["ndiName"] as? String ?? ""
            let gimbal = msg.fields["gimbal"] as? String ?? ""
            let ble = msg.fields["ble"] as? String ?? ""
            if let gk = msg.fields["gimbalKind"] as? String {
                remoteGimbalKind = gk
            } else if gimbal.isEmpty {
                remoteGimbalKind = ""
            }
            setState(.online, detail: "\(name.isEmpty ? host : name)")
            saveLast()
            // Camera Osmo 이미 연결이면 유지 · 아니면 smartConnect.
            send(PhoneCamMessage.bleEnsure())
            send(PhoneCamMessage.subjectTrackSpeed(trackSpeedTier))
            DispatchQueue.main.async {
                self.onHello?(id, name, ndi, gimbal, ble)
                if !gimbal.isEmpty || !ble.isEmpty {
                    self.onStatus?(nil, nil, nil, self.blackout, "\(gimbal) · BLE \(ble)")
                }
            }
        case "pong":
            awaitingPong = false
            missCount = 0
            let echo = msg.fields["ts"] as? Int ?? lastPingTs
            let now = Int(Date().timeIntervalSince1970 * 1000)
            let rtt = max(0, now - echo)
            let batt = msg.fields["batt"] as? Int
            let temp = (msg.fields["tempC"] as? Double) ?? (msg.fields["tempC"] as? NSNumber)?.doubleValue
            let hasGimbal = msg.fields["gimbal"] != nil
            let hasBle = msg.fields["ble"] != nil
            let gimbal = msg.fields["gimbal"] as? String ?? ""
            let ble = msg.fields["ble"] as? String ?? ""
            if let gk = msg.fields["gimbalKind"] as? String {
                remoteGimbalKind = gk
            } else if hasGimbal && gimbal.isEmpty {
                remoteGimbalKind = ""
            }
            // pong에도 ndiName이 있으면 넘김(빈 문자열로 remoteNdi를 지워 교차 거절 유발 금지).
            let ndi = msg.fields["ndiName"] as? String ?? ""
            if hasGimbal || hasBle || !ndi.isEmpty {
                DispatchQueue.main.async {
                    self.onHello?("", "", ndi, gimbal, ble)
                }
            }
            if let b = msg.fields["blackout"] as? Bool { blackout = b }
            if let p = msg.fields["sendPortrait"] as? Bool {
                DispatchQueue.main.async { self.onSendPortrait?(p) }
            }
            let calib: OsmoCalibration? = {
                guard let pct = msg.fields["calibPct"] as? Int, let st = msg.fields["calibState"] as? Int else { return nil }
                return OsmoCalibration(percent: pct, state: st)
            }()
            DispatchQueue.main.async { self.onCalibration?(calib) }
            publishStatus(batt: batt, tempC: temp, rttMs: rtt)
        case "status":
            let batt = msg.fields["batt"] as? Int
            let temp = (msg.fields["tempC"] as? Double) ?? (msg.fields["tempC"] as? NSNumber)?.doubleValue
            if let b = msg.fields["blackout"] as? Bool { blackout = b }
            let hasGimbal = msg.fields["gimbal"] != nil
            let hasBle = msg.fields["ble"] != nil
            let gimbal = msg.fields["gimbal"] as? String ?? ""
            let ble = msg.fields["ble"] as? String ?? ""
            let ndi = msg.fields["ndiName"] as? String ?? ""
            if let gk = msg.fields["gimbalKind"] as? String {
                remoteGimbalKind = gk
            } else if hasGimbal && gimbal.isEmpty {
                remoteGimbalKind = ""
            }
            if hasGimbal || hasBle || !ndi.isEmpty {
                DispatchQueue.main.async {
                    self.onHello?("", "", ndi, gimbal, ble)
                }
            }
            publishStatus(batt: batt, tempC: temp, rttMs: nil)
        case "subjectTrackState":
            let fields = msg.fields
            DispatchQueue.main.async {
                self.onSubjectTrackState?(fields)
            }
        case "err":
            let m = msg.fields["msg"] as? String ?? "오류"
            onLog?(m)
        default:
            break
        }
    }

    private func startTimers() {
        stopTimers()
        let ping = DispatchSource.makeTimerSource(queue: queue)
        ping.schedule(deadline: .now() + PhoneCamProto.pingInterval, repeating: PhoneCamProto.pingInterval)
        ping.setEventHandler { [weak self] in
            self?.tickPing()
        }
        ping.resume()
        pingTimer = ping

        let flush = DispatchSource.makeTimerSource(queue: queue)
        flush.schedule(deadline: .now() + PhoneCamProto.stickFlushInterval,
                       repeating: PhoneCamProto.stickFlushInterval)
        flush.setEventHandler { [weak self] in
            self?.flushControl()
        }
        flush.resume()
        ctrlFlush = flush
    }

    private func stopTimers() {
        pingTimer?.cancel()
        pingTimer = nil
        ctrlFlush?.cancel()
        ctrlFlush = nil
    }

    private func tickPing() {
        guard helloOk else { return }
        if awaitingPong {
            missCount += 1
            if missCount >= PhoneCamProto.missLimit {
                onLog?("pong \(missCount)연 실패 · 재연결")
                failAndMaybeReconnect()
                return
            }
        }
        awaitingPong = true
        let msg = PhoneCamMessage.ping()
        lastPingTs = msg.fields["ts"] as? Int ?? 0
        send(msg)
    }

    private func flushControl() {
        guard helloOk, let snap = ctrlQueue.take() else { return }
        send(PhoneCamMessage.ctrl(keys: snap.keys, seq: snap.seq))
    }

    private func send(_ msg: PhoneCamMessage) {
        guard let line = msg.encodeLine(), let data = line.data(using: .utf8) else { return }
        connection?.send(content: data, completion: .contentProcessed { [weak self] error in
            if let error {
                self?.queue.async {
                    self?.onLog?("송신 실패 \(error.localizedDescription)")
                    self?.failAndMaybeReconnect()
                }
            }
        })
    }

    private func failAndMaybeReconnect() {
        stopTimers()
        tearDown()
        helloOk = false
        awaitingPong = false
        guard wantConnected else {
            setState(.offline, detail: "오프라인")
            return
        }
        reconnectCount += 1
        publishReconnectCount()
        setState(.reconnecting, detail: "재시도 #\(reconnectCount) · \(Int(reconnectDelay * 1000))ms")
        let work = DispatchWorkItem { [weak self] in
            self?.open(reason: "watchdog")
        }
        reconnectWork = work
        queue.asyncAfter(deadline: .now() + reconnectDelay, execute: work)
        reconnectDelay = min(4.0, max(0.5, reconnectDelay * 2))
    }

    private func tearDown() {
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
    }

    private func setState(_ next: PhoneCamLinkState, detail: String) {
        state = next
        DispatchQueue.main.async {
            self.onState?(next)
            self.onStatus?(nil, nil, nil, self.blackout, detail)
        }
    }

    private func publishReconnectCount() {
        let n = reconnectCount
        DispatchQueue.main.async {
            self.onReconnectCount?(n)
        }
    }

    private func publishStatus(batt: Int?, tempC: Double?, rttMs: Int?) {
        let bo = blackout
        let detail = state.title
        DispatchQueue.main.async {
            self.onStatus?(batt, tempC, rttMs, bo, detail)
        }
    }

    private func saveLast() {
        UserDefaults.standard.set(host, forKey: hostKey)
        UserDefaults.standard.set(Int(port), forKey: portKey)
        // 레거시 전역 키는 더 이상 쓰지 않음(칸 혼선).
    }

    var storedLastHost: String? {
        let h = UserDefaults.standard.string(forKey: hostKey) ?? ""
        if !h.isEmpty { return h }
        // 칸0만 예전 전역 키 한 번 이전.
        if slotIndex == 0 {
            let legacy = UserDefaults.standard.string(forKey: PhoneCamProto.lastHostKey) ?? ""
            return legacy.isEmpty ? nil : legacy
        }
        return nil
    }

    var storedLastPort: Int {
        let p = UserDefaults.standard.integer(forKey: portKey)
        if p > 0 { return p }
        if slotIndex == 0 {
            let legacy = UserDefaults.standard.integer(forKey: PhoneCamProto.lastPortKey)
            if legacy > 0 { return legacy }
        }
        return PhoneCamProto.controlPort
    }

    /// 호환용 — 전역 키 읽기 금지. 빈 값.
    static var lastHost: String? { nil }
    static var lastPort: Int { PhoneCamProto.controlPort }
}
