import CoreBluetooth
import Foundation

/// 카메라 폰이 OM4/5/6/Osmo 에 직접 붙는 BLE Central.
/// GATT: FFF0 / write FFF5 WwR / notify FFF4.
/// BLE Write는 `bleWriteQueue`(16ms) — NDI·제어 TCP와 비블로킹 분리.
/// Osmo 자동 캘리브레이션 진행(짐벌 알림 04/30). Camera에서 읽고 pong으로 Control에도 전달.
struct OsmoCalibration: Equatable {
    var percent: Int
    /// 01 = 진행 중 · 00 = 완료 · 그 밖 = 중간에 멈춤.
    var state: Int

    var running: Bool { state == 1 }
    var text: String {
        switch state {
        case 1: return "캘리브레이션 진행 중 \(percent)%"
        case 0: return "캘리브레이션 완료"
        default: return String(format: "캘리브레이션 멈춤(코드 %02x) · 평평하게 두고 다시", state)
        }
    }
}

@MainActor
final class PhoneCamBleGimbal: NSObject, ObservableObject {
    enum Phase: String {
        case idle = "대기"
        case scanning = "스캔"
        case connecting = "연결 중"
        case ready = "준비"
        case writing = "쓰기"
        case failed = "실패"
    }

    struct Seen: Identifiable, Equatable {
        var id: UUID
        var name: String
        var kind: OsmoMobileKind
        var rssi: Int
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var seen: [Seen] = []
    @Published private(set) var linkedName = ""
    @Published private(set) var linkedKind: OsmoMobileKind = .unknown
    /// 현재 링크 peripheral id. UI 목록에서 연결됨 표시.
    var linkedPeripheralId: UUID? { peripheral?.identifier }
    @Published private(set) var linkedRssi: Int?
    @Published private(set) var note = "블루투스 대기"
    @Published private(set) var lastNotifyHex = ""
    @Published private(set) var lastDumlHex = ""
    @Published private(set) var lastTiltAxis: UInt16 = 1024
    @Published private(set) var lastRollAxis: UInt16 = 1024
    @Published private(set) var lastPanAxis: UInt16 = 1024
    private var lastStickSentSeq: UInt16?
    private var lastStickAckSeq: UInt16?
    private var lastStickAckCode: UInt8?
    /// 마지막 04/0C (팬, 틸트, 롤) 0.1°/s.
    private var lastSpeedDeci: (pan: Int, tilt: Int, roll: Int) = (0, 0, 0)
    @Published private(set) var lastWasRecenter = false
    @Published private(set) var lastModeValue: UInt8?
    /// 패드 진단 1단: TX/RX·크레딧·TCP 입력. 축·속도 추측 수정용 아님.
    @Published private(set) var diagLine = "dump · idle"
    @Published private(set) var writeDropCount = 0
    @Published private(set) var lastWriteKind = "-" // WR | W | drop | lb
    @Published private(set) var creditOk = true
    @Published private(set) var lastTcpPan: Float = 0
    @Published private(set) var lastTcpTilt: Float = 0
    @Published private(set) var lastTcpRoll: Float = 0
    @Published private(set) var loopbackEnabled = false
    @Published private(set) var handshakeDone = false
    @Published private(set) var lastPanicAt: Date?
    @Published private(set) var connectFailCount = 0
    /// 이름/FFF0 필터에 안 걸린 근처 BLE 수(진단용). soft/hard 무관.
    @Published private(set) var ignoredNearbyCount = 0
    /// true면 필터 없이 근처 BLE를 모두 목록에 넣음(탭 후 FFF0 탐색). 기본 경로에서는 끔.
    @Published var showAllNearby = false
    @Published private(set) var rawNearby: [Seen] = []

    /// OM GATT 서비스. 광고에 이 UUID가 있으면 이름 없어도 후보.
    static let omServiceUUID = CBUUID(string: "FFF0")
    static let lastIdKey = "[로닌컨트롤]_osmo_last_id"
    static let lastNameKey = "[로닌컨트롤]_osmo_last_name"

    /// Control 칸 — 저장 Osmo를 칸마다 분리(전역 한 대 몰아보내기 방지).
    let slotIndex: Int
    private var slotLastIdKey: String { "\(Self.lastIdKey)_\(slotIndex)" }
    private var slotLastNameKey: String { "\(Self.lastNameKey)_\(slotIndex)" }

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var writeChar: CBCharacteristic?
    private var notifyChar: CBCharacteristic?
    private var adapter: GimbalProtocolAdapter = OsmoOtherAdapter()
    private var seq: UInt16 = 0x0100
    private var stickPan: Float = 0
    private var stickTilt: Float = 0
    private var stickRoll: Float = 0
    /// 04/01(joystick) 송신 EMA — 패드·추적 대각 계단·뚝뚝 끊김 완화(준).
    private var smoothPan: Float = 0
    private var smoothTilt: Float = 0
    private var smoothRoll: Float = 0
    /// 송신 EMA — 건들거림↓(패드). 추적은 컨트롤러 쪽 시작/멈춤 EMA.
    private static let joystickSmoothAlpha: Float = 0.30
    /// 준 2026-12-17 17:08: 아이폰 OM7 요만 지금 속도의 반. 패드·추적·프리셋 요가 모두 roll 칸.
    /// 홈 뒤 수평 맞춤(level)은 해당 없음. 팬·틸트·속도 3단 표는 그대로.
    private var stickHalveYaw = false
    private static let om7YawScale: Float = 0.5
    private let bleWriteQueue: DispatchQueue
    private var writeTimer: DispatchSourceTimer?
    private var pendingOneShots: [[UInt8]] = []
    /// withoutResponse 버퍼가 비었을 때만 다음 프레임(폭주 드롭 방지).
    private var bleWriteCredit = true
    /// bleWriteQueue 전용. withResponse write 응답(didWrite) 대기 시작 시각.
    private var withResponseSentAt: Date?
    private static let withResponseTimeoutMs = 400
    /// canSend=false 고착 시작 시각. wait→forceWR 전환용(축과 무관).
    private var canSendBlockedSince: Date?
    private var lastKeepaliveAt: Date = .distantPast
    /// bleWriteQueue 전용. 기종별 1초 하트비트(OM6=Mimo 묶음 · OM4 등은 빈 목록).
    private var lastHeartbeatAt: Date = .distantFuture
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var stickLock = NSLock()
    /// 저장 기기 보이면 바로 붙임(스마트 연결).
    private var autoConnectLast = false
    private var lastSavedId: UUID?

    init(slotIndex: Int = 0) {
        self.slotIndex = slotIndex
        bleWriteQueue = DispatchQueue(label: "\(PhoneCamProto.bleWriteQueueLabel).slot\(slotIndex)")
        if let s = UserDefaults.standard.string(forKey: "\(Self.lastIdKey)_\(slotIndex)"),
           let u = UUID(uuidString: s) {
            lastSavedId = u
        } else if slotIndex == 0,
                  let s = UserDefaults.standard.string(forKey: Self.lastIdKey),
                  let u = UUID(uuidString: s) {
            lastSavedId = u
        } else {
            lastSavedId = nil
        }
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    var bleStatusText: String {
        if loopbackEnabled { return "loopback" }
        switch phase {
        case .ready, .writing: return "online"
        case .connecting, .scanning: return "linking"
        case .failed: return "fail"
        case .idle: return "idle"
        }
    }

    /// 로컬 GATT 쓰기 가능(연결·핸드셰이크 후). Control 패드가 TCP와 병행할 때 사용.
    var isDriveReady: Bool {
        if loopbackEnabled { return true }
        return phase == .ready || phase == .writing
    }

    /// 이전에 붙였던 Osmo UUID가 저장돼 있으면 true.
    var hasSavedDevice: Bool { lastSavedId != nil }

    var savedDeviceName: String {
        if let n = UserDefaults.standard.string(forKey: slotLastNameKey), !n.isEmpty { return n }
        if slotIndex == 0 {
            return UserDefaults.standard.string(forKey: Self.lastNameKey) ?? ""
        }
        return ""
    }

    func enableLoopback(kind: OsmoMobileKind = .om5) {
        linkedKind = kind
        adapter = GimbalProtocolAdapters.make(kind)
        loopbackEnabled = true
        phase = .ready
        handshakeDone = true
        note = "루프백 · \(kind.title) · DUML 16ms 스로틀 · NDI큐 분리"
        startWriteLoop()
        bleWriteQueue.async { [weak self] in self?.tickWriteLocked() }
    }

    func disableLoopback() {
        loopbackEnabled = false
        if writeChar == nil {
            stopWriteLoop()
            phase = .idle
            note = "루프백 끔"
        }
    }

    /// 목록용 검색만. connected GATT도 seen에 넣음. 자동 점유 금지(목록 탭 후 Control 표시).
    func startSmartConnect() {
        showAllNearby = false
        if isDriveReady {
            note = linkedName.isEmpty ? "이미 연결됨 · Osmo" : "이미 연결됨 · \(linkedName)"
            seedConnectedOsmoIntoSeen()
            return
        }
        autoConnectLast = false
        startScan()
    }

    /// 이미 GATT 붙은 Osmo(+저장 UUID·현재 링크)를 seen에 넣음. 스캔 광고에 없어도 목록에 보임.
    func seedConnectedOsmoIntoSeen() {
        func upsert(_ p: CBPeripheral, nameHint: String?, rssi: Int, force: Bool = false) {
            let rawName = nameHint ?? p.name ?? ""
            let saved = lastSavedId == p.identifier
            // OM 4·HG210 등 이름 실매칭. FFF0 connected는 force.
            guard force || saved || OsmoMobileKind.isCandidate(name: rawName) else { return }
            peripherals[p.identifier] = p
            let name: String = {
                if let h = nameHint, !h.isEmpty { return h }
                if let n = p.name, !n.isEmpty { return n }
                if !savedDeviceName.isEmpty { return savedDeviceName }
                return "Osmo"
            }()
            let kind = OsmoMobileKind.detect(name: name)
                ?? OsmoMobileKind.detect(name: name, hasFFF0: force, looksLikeDji: false)
                ?? .osmoOther
            let item = Seen(id: p.identifier, name: name, kind: kind, rssi: rssi)
            if let i = seen.firstIndex(where: { $0.id == item.id }) {
                seen[i] = item
            } else {
                seen.insert(item, at: 0)
            }
        }
        // FFF0로 붙은 기기(OM4 포함) — 이름 없어도 목록에.
        for p in central.retrieveConnectedPeripherals(withServices: [Self.omServiceUUID]) {
            upsert(p, nameHint: p.name, rssi: 0, force: true)
        }
        if let id = lastSavedId {
            for p in central.retrievePeripherals(withIdentifiers: [id]) {
                upsert(p, nameHint: savedDeviceName, rssi: linkedRssi ?? 0, force: true)
            }
        }
        if let p = peripheral, isDriveReady || phase == .connecting || phase == .ready || phase == .writing {
            upsert(p, nameHint: linkedName, rssi: linkedRssi ?? 0, force: true)
        }
    }

    /// Osmo 후보: connected GATT 먼저 + 스캔. 근처 전부 나열 금지.
    func startScan() {
        showAllNearby = false
        seen.removeAll()
        rawNearby.removeAll()
        ignoredNearbyCount = 0
        switch central.state {
        case .poweredOn:
            break
        case .unauthorized:
            note = "설정 → NDI Mobile Camera → 블루투스 허용"
            phase = .failed
            return
        case .poweredOff:
            note = "블루투스를 켜 주세요."
            phase = .failed
            return
        default:
            note = "블루투스 준비 중(\(central.state.rawValue))"
            return
        }
        seedConnectedOsmoIntoSeen()
        phase = .scanning
        if autoConnectLast {
            let label = savedDeviceName.isEmpty ? "Osmo" : savedDeviceName
            note = "이전 기기 \(label) 재연결…"
        } else if !seen.isEmpty {
            note = "연결됨 \(seen.count) · 검색 중…"
        } else {
            note = "검색 중…"
        }
        // 광고에 FFF0 없는 OM이 많아 서비스 필터 없이 스캔 후 이름·FFF0·DJI로만 목록.
        central.stopScan()
        central.scanForPeripherals(
            withServices: nil,
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
        )
    }

    /// 목록 항목 연결(Osmo 후보만). 근처 전부 강제하지 않음.
    func connectRaw(_ item: Seen) {
        showAllNearby = false
        connect(item)
    }

    func stopScan() {
        central.stopScan()
        if phase == .scanning { phase = .idle }
    }

    func connect(_ item: Seen) {
        autoConnectLast = false
        stopScan()
        guard let p = peripherals[item.id] else {
            note = "스캔 목록에 없음"
            phase = .failed
            return
        }
        // 이미 같은 기기 점유 중이면 재연결 생략(Android와 동일).
        if let cur = peripheral, cur.identifier == p.identifier, isDriveReady {
            linkedName = item.name.isEmpty ? linkedName : item.name
            note = "이미 점유 · \(linkedName.isEmpty ? item.kind.title : linkedName)"
            return
        }
        // OM7→OM6 등 기종 전환: 이전 GATT·점유를 먼저 비움(잔존 연결이 Camera를 OM7 상태로 남김).
        if let old = peripheral, old.identifier != p.identifier {
            releasePreviousLink(old)
        }
        linkedName = item.name
        linkedKind = item.kind
        linkedRssi = item.rssi
        adapter = GimbalProtocolAdapters.make(item.kind)
        peripheral = p
        p.delegate = self
        phase = .connecting
        note = "GATT FFF0 연결 중 · \(item.kind.title)"
        // 직전 cancel 직후 즉시 connect 실패 완화.
        let targetId = p.identifier
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, self.phase == .connecting, self.peripheral?.identifier == targetId else { return }
            self.central.connect(p, options: nil)
        }
    }

    /// 다른 Osmo로 바꾸기 직전: Follow 해제·루프 중단·옛 peripheral 끊기.
    private func releasePreviousLink(_ old: CBPeripheral) {
        cancelLevel(note: "-")
        attitude = nil
        osmoPortrait = nil
        alignPending = false
        rotateTries = 0
        if let ch = writeChar {
            let frame = DumlFrame.mode(seq: nextSeq(), mode: 1)
            let type: CBCharacteristicWriteType =
                ch.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
            old.writeValue(Data(frame), for: ch, type: type)
        }
        stopWriteLoop()
        writeChar = nil
        notifyChar = nil
        handshakeDone = false
        central.cancelPeripheralConnection(old)
        note = "이전 짐벌 점유 해제 · 전환 중"
    }

    /// 수동 기종 고정(검색·페어링 없음). Adapter·status gimbalKind만 바꿈.
    func forceKind(_ kind: OsmoMobileKind) {
        guard kind != .unknown else { return }
        linkedKind = kind
        adapter = GimbalProtocolAdapters.make(kind)
        note = "수동 기종 · \(kind.title)"
        publishDiag(txHint: "forceKind")
    }

    func disconnect() {
        autoConnectLast = false
        cancelLevel(note: "-")
        attitude = nil
        // 점유 해제: Follow를 즉시 쓴 뒤 keepalive 중단·GATT 끊기(본체 조작 복귀).
        if let ch = writeChar, let p = peripheral {
            let frame = DumlFrame.mode(seq: nextSeq(), mode: 1)
            let type: CBCharacteristicWriteType =
                ch.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
            p.writeValue(Data(frame), for: ch, type: type)
        }
        stopWriteLoop()
        if let p = peripheral { central.cancelPeripheralConnection(p) }
        peripheral = nil
        writeChar = nil
        notifyChar = nil
        phase = .idle
        linkedName = ""
        linkedKind = .unknown
        linkedRssi = nil
        handshakeDone = false
        note = "끊음 · 점유 해제"
        stickLock.lock()
        stickPan = 0; stickTilt = 0; stickRoll = 0
        smoothPan = 0; smoothTilt = 0; smoothRoll = 0
        stickHalveYaw = false
        stickWasLive = false
        stickLock.unlock()
    }

    private func persistLastDevice(id: UUID, name: String) {
        lastSavedId = id
        UserDefaults.standard.set(id.uuidString, forKey: slotLastIdKey)
        UserDefaults.standard.set(name, forKey: slotLastNameKey)
    }

    /// Control TCP에서 온 정규화 stick(덤프용). 축 매핑 변경 없음.
    func noteTcpStick(pan: Float, tilt: Float, roll: Float) {
        lastTcpPan = pan
        lastTcpTilt = tilt
        lastTcpRoll = roll
        publishDiag(txHint: nil)
    }

    /// Latest만 보관. 논제로면 write 루프를 바로 깨워 홈과 같이 FFF5로 나가게 함.
    private var yawFpvEnsured = false
    /// 추적 세션 동안 FPV 유지 — stick=0마다 yawFpvEnsured를 지우면 mode 폭주·끊김(준 TF89).
    private var trackingFpvHold = false
    /// stickLock 안에서만. 손 뗌 순간(04/0C 정지 프레임) 감지용.
    private var stickWasLive = false
    /// bleWriteQueue 전용. 기종별 stick 최소 간격 확인용.
    private var lastStickEmitAt = Date.distantPast
    /// bleWriteQueue 전용. 손 뗀 뒤 남은 정지 프레임 수(04/0C 기종).
    private var stopFramesLeft = 0
    /// bleWriteQueue 전용. OM4 요(04/0C) 뒤 04/01·홈으로 넘어가기 전에 보낼 속도 0 프레임 수.
    private var yawStopLeft = 0
    private static let yawStopCount = 3
    /// 마지막으로 보낸 이동 명령이 04/0C인지(진단 줄 표시용).
    private var lastMotionWasSpeed = false

    /// 홈 뒤 수평 맞춤(OM6·OM7). 사람이 패드를 움직이면 바로 그만둠. 0 입력(손 뗌 반복)은 무시.
    private var levelGen = 0
    private var levelActive = false
    private var levelNote = "-"
    @Published private(set) var attitude: OsmoAttitude?
    private var attitudeAt = Date.distantPast

    func setStick(pan: Float, tilt: Float, roll: Float = 0) {
        let live = abs(pan) > 0.001 || abs(tilt) > 0.001 || abs(roll) > 0.001
        if levelActive {
            guard live else { return }
            cancelLevel(note: "패드 조작으로 중단")
        }
        applyStick(pan: pan, tilt: tilt, roll: roll, allowFpv: true)
    }

    /// LOCKED 진입 시 Follow→FPV. roll(요) stick 전에 모드를 열어 본체 무반응을 막음.
    func ensureTrackingFpv() {
        guard adapter.driveMode == 2 else { return }
        let already = trackingFpvHold && yawFpvEnsured
        trackingFpvHold = true
        yawFpvEnsured = true
        // 이미 추적 FPV면 mode 재전송 안 함(폭주·자세 흔들림 방지).
        guard !already else { return }
        enqueueOneShot(DumlFrame.mode(seq: nextSeq(), mode: 2))
        bleWriteQueue.async { [weak self] in self?.tickWriteLocked() }
    }

    /// 피사체추적 전용 stick. 가로=팬 · 세로=틸트 · 요(roll)=0. 패드 요는 roll 그대로.
    /// levelActive 중이어도 aim을 반드시 apply·FFF5로 밀어 검지(박스만 움직이고 본체 정지)를 막음.
    func setTrackingStick(pan: Float, tilt: Float, roll: Float) {
        let live = abs(pan) > 0.001 || abs(tilt) > 0.001 || abs(roll) > 0.001
        if levelActive, live {
            cancelLevel(note: "추적으로 중단")
        }
        // 추적 중 요(roll)는 임계 없이 FPV 유지(0.02 미만이면 Follow 잔존 → 본체 안 돔).
        if live, abs(roll) > 0.001, adapter.driveMode == 2, !yawFpvEnsured {
            ensureTrackingFpv()
        }
        applyStick(pan: pan, tilt: tilt, roll: roll, allowFpv: true)
        // 논제로면 쓰기 루프를 즉시 깨워 keepalive가 stick을 가로채지 않게.
        if live {
            bleWriteQueue.async { [weak self] in
                self?.stopFramesLeft = 0
                self?.tickWriteLocked()
            }
        }
    }

    private func applyStick(pan: Float, tilt: Float, roll: Float, allowFpv: Bool) {
        stickLock.lock()
        stickPan = pan
        stickTilt = tilt
        stickRoll = roll
        // 패드 TCP·추적·프리셋은 allowFpv. 수평 맞춤만 false → 요 반속 제외.
        stickHalveYaw = allowFpv && adapter.kind == .om7
        let kick = abs(pan) > 0.001 || abs(tilt) > 0.001 || abs(roll) > 0.001
        // Follow(1)이거나 홈 직후면 요 잠금. 이미 FPV를 보냈다고 표시돼 있어도 다시 연다.
        let followStuck = lastModeValue == 1 || lastWasRecenter
        let needFpv = allowFpv && abs(roll) > 0.02 && adapter.driveMode == 2 && (!yawFpvEnsured || followStuck)
        // 추적 hold 중엔 0 stick으로 FPV 플래그를 지우지 않음.
        if !kick, !trackingFpvHold { yawFpvEnsured = false }
        if needFpv { yawFpvEnsured = true }
        let released = !kick && stickWasLive
        stickWasLive = kick
        stickLock.unlock()
        if needFpv {
            enqueueOneShot(DumlFrame.mode(seq: nextSeq(), mode: 2))
        }
        let burst = adapter.stopBurstCount
        if released, burst > 0 {
            bleWriteQueue.async { [weak self] in
                self?.stopFramesLeft = burst
                self?.tickWriteLocked()
            }
        }
        if kick {
            bleWriteQueue.async { [weak self] in
                self?.stopFramesLeft = 0
                self?.tickWriteLocked()
            }
        }
    }

    func deadman() {
        setStick(pan: 0, tilt: 0, roll: 0)
    }

    /// 피사체 추적 종료/유실/수동 양보 — 속도 0 정지 프레임을 최소 `count`장(사양 3회).
    /// OM6(speed)는 stopFrame 버스트, OM4(joystick)는 center stick을 같은 횟수로 밀어 넣음.
    func requestTrackingStopBurst(count: Int = SubjectTrackingController.stopPacketCount) {
        let n = max(1, count)
        setStick(pan: 0, tilt: 0, roll: 0)
        bleWriteQueue.async { [weak self] in
            guard let self else { return }
            if self.adapter.stopFrame(seq: 0) != nil {
                self.stopFramesLeft = max(self.stopFramesLeft, n)
            } else {
                // joystick 기종: stopFrame=nil → zero stick을 one-shot으로 n장.
                for _ in 0..<n {
                    let frame = self.adapter.stickFrame(seq: self.nextSeq(), pan: 0, tilt: 0, roll: 0)
                    self.pendingOneShots.append(frame)
                }
            }
            self.tickWriteLocked()
        }
    }

    func panicStop() {
        cancelLevel(note: "패닉")
        deadman()
        enqueueOneShot(adapter.stopFrame(seq: nextSeq()) ?? DumlFrame.deadman(seq: nextSeq()))
        let burst = adapter.stopBurstCount
        if burst > 0 { bleWriteQueue.async { [weak self] in self?.stopFramesLeft = burst } }
        enqueueOneShot(DumlFrame.recenter(seq: nextSeq()))
        // 홈(04/4C FE 01) 뒤 요가 잠기지 않게 FPV로 되돌림.
        if adapter.driveMode == 2 {
            yawFpvEnsured = false
            enqueueOneShot(DumlFrame.mode(seq: nextSeq(), mode: 2))
        }
        lastPanicAt = Date()
        note = "패닉스톱 · 0×3 + recenter"
        bleWriteQueue.async { [weak self] in
            self?.tickWriteLocked()
            self?.tickWriteLocked()
        }
    }

    /// 홈 = 04/4C FE 01 한 장(TF64와 같은 바이트). 남은 정지 프레임이 홈 동작을 끊지 않게 비움.
    func recenter() {
        cancelLevel(note: "-")
        bleWriteQueue.async { [weak self] in self?.stopFramesLeft = 0 }
        enqueueOneShot(DumlFrame.recenter(seq: nextSeq()))
        // Android와 같음: 홈 뒤 FPV. 안 보내면 패드 요가 잠긴 채로 남음.
        if adapter.driveMode == 2 {
            yawFpvEnsured = false
            enqueueOneShot(DumlFrame.mode(seq: nextSeq(), mode: 2))
        }
        bleWriteQueue.async { [weak self] in self?.tickWriteLocked() }
        if adapter.levelsAfterRecenter { startLevel() }
    }

    private func cancelLevel(note: String) {
        levelGen &+= 1
        guard levelActive else { return }
        levelActive = false
        levelNote = note
        applyStick(pan: 0, tilt: 0, roll: 0, allowFpv: false)
    }

    /// 홈이 끝난 뒤 04/05 틸트·롤을 0으로. 알림이 없으면 아무것도 안 함(홈 한 장과 같음).
    private func startLevel() {
        levelGen &+= 1
        let gen = levelGen
        levelActive = true
        levelNote = "대기"
        publishDiag(txHint: "level")
        Task { @MainActor [weak self] in
            var pitchAxis = OsmoLevel.Axis()
            var rollAxis = OsmoLevel.Axis()
            try? await Task.sleep(nanoseconds: UInt64(OsmoLevel.settleAfterRecenter * 1e9))
            var mark = Date()
            for _ in 0..<OsmoLevel.maxSteps {
                guard let self, gen == self.levelGen else { return }
                guard let a = await self.freshAttitude(after: mark, gen: gen) else {
                    if gen == self.levelGen { self.finishLevel(note: "자세(04/05) 없음") }
                    return
                }
                OsmoLevel.learn(&pitchAxis, newErr: a.pitch)
                OsmoLevel.learn(&rollAxis, newErr: a.roll)
                guard let step = OsmoLevel.plan(pitchErr: a.pitch, rollErr: a.roll,
                                                pitch: &pitchAxis, roll: &rollAxis,
                                                speedPeakDps: self.adapter.speedPeakDps) else {
                    self.finishLevel(note: String(format: "OK p%.1f r%.1f", a.pitch, a.roll))
                    return
                }
                self.levelNote = String(format: "p%.1f r%.1f", a.pitch, a.roll)
                self.applyStick(pan: 0, tilt: step.tilt, roll: step.roll, allowFpv: false)
                try? await Task.sleep(nanoseconds: UInt64(step.duration * 1e9))
                guard gen == self.levelGen else { return }
                self.applyStick(pan: 0, tilt: 0, roll: 0, allowFpv: false)
                try? await Task.sleep(nanoseconds: UInt64(OsmoLevel.settleAfterStop * 1e9))
                mark = Date()
            }
            guard let self, gen == self.levelGen else { return }
            let left = self.attitude.map { String(format: "p%.1f r%.1f", $0.pitch, $0.roll) } ?? "-"
            self.finishLevel(note: "횟수 끝 \(left)")
        }
    }

    private func finishLevel(note: String) {
        levelActive = false
        levelNote = note
        publishDiag(txHint: "level")
    }

    /// `after` 뒤에 온 자세 알림. 1초 간격이라 최대 `sampleTimeout` 기다림.
    private func freshAttitude(after mark: Date, gen: Int) async -> OsmoAttitude? {
        let deadline = mark.addingTimeInterval(OsmoLevel.sampleTimeout)
        while Date() < deadline {
            guard gen == levelGen else { return nil }
            if attitudeAt > mark, let a = attitude { return a }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return nil
    }

    /// 자동 캘리브레이션(04/08). 짐벌을 평평한 곳에 내려놓고 손대지 않은 상태에서만.
    @Published private(set) var calibration: OsmoCalibration?

    func autoCalibrate() {
        calibration = OsmoCalibration(percent: 0, state: 1)
        enqueueOneShot(DumlFrame.autoCalibrate(seq: nextSeq()))
        bleWriteQueue.async { [weak self] in self?.tickWriteLocked() }
    }

    /// 수평(롤) 미세 조정 한 칸(04/07). step: -1 왼쪽 · +1 오른쪽.
    func adjustRoll(step: Int) {
        enqueueOneShot(DumlFrame.rollFinetune(seq: nextSeq(), step: step))
        bleWriteQueue.async { [weak self] in self?.tickWriteLocked() }
    }

    /// 짐벌이 알려 준 실제 클램프 방향(04/27 세로 비트). 연결마다 nil에서 시작.
    @Published private(set) var osmoPortrait: Bool?
    /// 송출 방향(마지막 요청). 재연결 뒤에도 남아 있어 다시 맞춤.
    private var wantPortrait: Bool?
    private var alignPending = false
    private var alignRequestedAt = Date.distantPast
    private var rotateTries = 0
    private var lastRotateAt = Date.distantPast
    /// 회전 명령 뒤 04/27에 결과가 보일 때까지 기다리는 시간(실기 로그 약 0.9초).
    private static let rotateSettle: TimeInterval = 2.5

    /// 송출 가로/세로에 맞춰 Osmo도 같이 돌림. 실제 방향(04/27)이 이미 같으면 안 보냄.
    func setPhonePortrait(_ portrait: Bool) {
        wantPortrait = portrait
        alignPending = true
        alignRequestedAt = Date()
        rotateTries = 0
        lastRotateAt = .distantPast
        reconcilePortrait()
    }

    /// 절대각: 세로 = +90°(Mimo와 같은 바이트) · 가로 = 0°. 04/27로 확인하고 안 바뀌면 같은 값을 한 번 더.
    /// 미확인(04/27 없음) 상태에서는 04/3A를 보내지 않음 — OM7→OM6 전환 때 폰이 돌아가
    /// 캡처/NDI 미리보기가 검정으로 남는 회귀 방지.
    private func reconcilePortrait() {
        guard alignPending, let want = wantPortrait, handshakeDone, writeChar != nil else { return }
        let now = Date()
        let label = want ? "세로" : "가로"
        if osmoPortrait == want {
            alignPending = false
            if rotateTries > 0 { note = "Osmo \(label) 맞춤 완료(04/27)" }
            return
        }
        if now.timeIntervalSince(lastRotateAt) < Self.rotateSettle {
            scheduleReconcilePortrait()
            return
        }
        if osmoPortrait == nil {
            // 방향 알림이 올 때까지 대기만. 강제 회전 금지.
            if now.timeIntervalSince(alignRequestedAt) < Self.rotateSettle * 4 {
                note = "Osmo 방향 확인 중(04/27)"
                scheduleReconcilePortrait()
                return
            }
            alignPending = false
            note = "Osmo \(label) · 방향 알림(04/27) 없음 · 회전 보류"
            return
        }
        let target = want ? DumlFrame.portraitDeciDeg : DumlFrame.landscapeDeciDeg
        let plan: [Int16] = [target, target]
        guard rotateTries < plan.count else {
            alignPending = false
            note = "Osmo \(label) 전환 반응 없음 · M 두 번으로 맞춰 주세요"
            return
        }
        let deci = plan[rotateTries]
        rotateTries += 1
        lastRotateAt = now
        enqueueOneShot(DumlFrame.rotateCameraX(seq: nextSeq(), deciDeg: deci))
        note = "Osmo \(label) 전환 요청(04/3A \(Int(deci) / 10)°)"
        scheduleReconcilePortrait()
    }

    private var reconcileScheduled = false

    private func scheduleReconcilePortrait() {
        guard !reconcileScheduled else { return }
        reconcileScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.rotateSettle + 0.1) { [weak self] in
            self?.reconcileScheduled = false
            self?.reconcilePortrait()
        }
    }

    private func handleNotify(_ bytes: [UInt8]) {
        for f in DumlFrame.frames(in: bytes) {
            if let p = DumlFrame.portraitFromStatus(f) {
                if osmoPortrait != p { osmoPortrait = p }
                reconcilePortrait()
            } else if let a = DumlFrame.attitude(f) {
                attitude = a
                attitudeAt = Date()
            } else if let c = DumlFrame.calibrationProgress(f) {
                let next = OsmoCalibration(percent: c.percent, state: c.state)
                if calibration != next { calibration = next }
            } else if let a = DumlFrame.stickAckSeq(f) {
                lastStickAckSeq = a
                if let c = DumlFrame.stickAckCode(f) { lastStickAckCode = c }
            } else if let r = DumlFrame.rotateAckResult(f), r != 0 {
                note = String(format: "Osmo 04/3A 거부(코드 %02x)", r)
            }
        }
    }

    func setMode(_ mode: UInt8) {
        enqueueOneShot(DumlFrame.mode(seq: nextSeq(), mode: mode))
        bleWriteQueue.async { [weak self] in self?.tickWriteLocked() }
    }

    /// 기종 기본 모드(대개 FPV=2). Follow(1)는 OM6/OM7에서 홈이 위로 감(준 2026-12-13).
    func restoreDriveMode() {
        trackingFpvHold = false
        yawFpvEnsured = false
        setMode(adapter.driveMode)
    }

    /// 추적 OFF 뒤 수평. 기본 OFF — prefs 켠 경우만(준 TF89: ON/OFF로 각도 누워짐 금지).
    static let levelAfterTrackKey = "[로닌컨트롤]_osmo_level_after_track"
    func restoreLevelAfterTrack() {
        guard adapter.levelsAfterRecenter else { return }
        guard UserDefaults.standard.bool(forKey: Self.levelAfterTrackKey) else { return }
        startLevel()
    }

    @discardableResult
    func emitStickFrame() -> [UInt8] {
        stickLock.lock()
        var pan = stickPan, tilt = stickTilt, roll = stickRoll
        let rollScale = stickHalveYaw ? Self.om7YawScale : 1
        // JOYSTICK EMA 제거 — OM5 SPEED처럼 통과(준 TF111).
        if adapter.stickCommand == .joystick {
            smoothPan = pan; smoothTilt = tilt; smoothRoll = roll
        }
        stickLock.unlock()
        let frame = adapter.stickFrame(seq: nextSeq(), pan: pan, tilt: tilt, roll: roll, rollScale: rollScale)
        if adapter.stickCommand == .joystick, adapter.command(forRoll: roll) == .speed {
            yawStopLeft = Self.yawStopCount
        }
        remember(frame)
        writeFrame(frame, requeueOnFail: false)
        return frame
    }

    func registerConnectFail(_ reason: String) {
        connectFailCount += 1
        phase = .failed
        note = "연결 실패 #\(connectFailCount) · \(reason)"
        if connectFailCount >= PhoneCamProto.bleConnectFailRefreshLimit {
            note = "실패 \(connectFailCount)회 · GATT 캐시 refresh 자리 + 재스캔"
            linkedRssi = nil
            handshakeDone = false
            startScan()
        }
    }

    // MARK: - 내부

    private func nextSeq() -> UInt16 {
        stickLock.lock()
        let s = seq
        seq &+= 1
        stickLock.unlock()
        return s
    }

    private func enqueueOneShot(_ frame: [UInt8]) {
        remember(frame)
        bleWriteQueue.async { [weak self] in
            self?.pendingOneShots.append(frame)
            self?.tickWriteLocked()
        }
    }

    private func remember(_ frame: [UInt8]) {
        Task { @MainActor in
            lastDumlHex = frame.map { String(format: "%02x", $0) }.joined()
            if DumlFrame.isRecenter(frame) {
                lastWasRecenter = true
                publishDiag(txHint: "recenter")
                return
            }
            if let m = DumlFrame.modeValue(frame) {
                lastModeValue = m
                lastWasRecenter = false
                publishDiag(txHint: "mode\(m)")
                return
            }
            if DumlFrame.isKeepalive(frame) {
                publishDiag(txHint: "keepalive")
                return
            }
            if let axes = DumlFrame.stickAxes(frame) {
                lastTiltAxis = axes.tilt
                lastRollAxis = axes.roll
                lastPanAxis = axes.pan
                lastMotionWasSpeed = false
                lastStickSentSeq = DumlFrame.seq(frame)
                lastWasRecenter = false
                publishDiag(txHint: "stick")
            } else if let v = DumlFrame.speedValues(frame) {
                lastSpeedDeci = v
                lastMotionWasSpeed = true
                lastStickSentSeq = DumlFrame.seq(frame)
                lastWasRecenter = false
                publishDiag(txHint: "speed")
            }
        }
    }

    @MainActor
    private func publishDiag(txHint: String?) {
        let ka = Int(Date().timeIntervalSince(lastKeepaliveAt) * 1000)
        let mode = lastModeValue.map(String.init) ?? "-"
        let credit = creditOk ? 1 : 0
        let tip = txHint ?? "-"
        let hex = String(lastDumlHex.prefix(36))
        let rx = lastNotifyHex.isEmpty ? "-" : String(lastNotifyHex.prefix(24))
        // Δ = |axis-1024| — 단·감도 적용 여부 확인용(peak≤660).
        let dTilt = abs(Int(lastTiltAxis) - 1024)
        let dRoll = abs(Int(lastRollAxis) - 1024)
        let dPan = abs(Int(lastPanAxis) - 1024)
        let ori = osmoPortrait.map { $0 ? "세로" : "가로" } ?? "-"
        let lag: String = {
            guard let s = lastStickSentSeq, let a = lastStickAckSeq else { return "-" }
            return String(Int(s &- a))
        }()
        let ack = lastStickAckCode.map { String(format: "%02x", $0) } ?? "-"
        // 04/0C 기종은 축값 대신 보낸 속도(0.1°/s 팬/틸트/롤)를 보여 줌.
        let motion = adapter.stickCommand == .speed || lastMotionWasSpeed
            ? "cmd=0C spd=\(lastSpeedDeci.pan)/\(lastSpeedDeci.tilt)/\(lastSpeedDeci.roll)"
            : String(format: "axis=%u/%u/%u Δ=%d/%d/%d",
                     lastTiltAxis, lastRollAxis, lastPanAxis, dTilt, dRoll, dPan)
        // att = 짐벌 04/05 틸트/롤/방위(°, 틸트+ = 위) · lvl = 홈 뒤 수평 맞춤 결과.
        let att = attitude.map { String(format: "%.1f/%.1f/%.1f", $0.pitch, $0.roll, $0.yaw) } ?? "-"
        diagLine = String(
            format: "%@ · %@ · ori=%@ mode=%@ att=%@ lvl=%@ credit=%d write=%@ drop=%d ka=%dms lag=%@ ack=%@ tcp=%.2f/%.2f/%.2f %@ tx=%@ rx=%@",
            linkedKind.title,
            tip,
            ori,
            mode,
            att,
            levelNote,
            credit,
            lastWriteKind,
            writeDropCount,
            ka,
            lag,
            ack,
            lastTcpPan, lastTcpTilt, lastTcpRoll,
            motion,
            hex.isEmpty ? "-" : hex,
            rx
        )
    }

    /// withoutResponse 콜백이 안 오는 OM(특히 OM6) 대비 — 기본 20ms.
    private func scheduleCreditRecovery(after ms: Int = 20) {
        bleWriteQueue.asyncAfter(deadline: .now() + .milliseconds(ms)) { [weak self] in
            guard let self else { return }
            if let sent = self.withResponseSentAt,
               Date().timeIntervalSince(sent) * 1000 < Double(Self.withResponseTimeoutMs - 5) {
                return
            }
            if !self.bleWriteCredit {
                self.withResponseSentAt = nil
                self.bleWriteCredit = true
                Task { @MainActor in
                    self.creditOk = true
                    self.publishDiag(txHint: "credit+")
                }
                self.tickWriteLocked()
            }
        }
    }

    /// - Parameter requeueOnFail: one-shot(홈·모드·핸드셰이크)은 실패 시 앞에 다시 넣음. stick은 Latest 값 유지로 타이머 재시도.
    private func writeFrame(_ frame: [UInt8], requeueOnFail: Bool) {
        if let ch = writeChar, let p = peripheral {
            DispatchQueue.main.async {
                let hasWR = ch.properties.contains(.writeWithoutResponse)
                let hasW = ch.properties.contains(.write)
                let canSend = p.canSendWriteWithoutResponse

                // canSend일 때만 WR. 아니면 W(가능 시). WR-only+!canSend는 wait→120ms 후 forceWR.
                // (예전: !canSend마다 drop++·20ms 재시도 → drop 수천·미송신 고착)
                let type: CBCharacteristicWriteType
                if hasWR, canSend {
                    self.canSendBlockedSince = nil
                    type = .withoutResponse
                } else if hasW {
                    self.canSendBlockedSince = nil
                    type = .withResponse
                } else if hasWR {
                    let now = Date()
                    if self.canSendBlockedSince == nil {
                        self.canSendBlockedSince = now
                    }
                    let blockedMs = now.timeIntervalSince(self.canSendBlockedSince ?? now) * 1000
                    if blockedMs < 120 {
                        self.lastWriteKind = "wait"
                        self.creditOk = false
                        self.publishDiag(txHint: "wait")
                        let remain = max(20, Int(120 - blockedMs))
                        self.bleWriteQueue.async {
                            self.bleWriteCredit = false
                            if requeueOnFail { self.pendingOneShots.insert(frame, at: 0) }
                            // ready 콜백 대기. 타임아웃 후에만 크레딧 열어 force 경로로.
                            self.scheduleCreditRecovery(after: remain)
                        }
                        return
                    }
                    self.canSendBlockedSince = nil
                    self.lastWriteKind = "forceWR"
                    self.publishDiag(txHint: "force")
                    type = .withoutResponse
                } else {
                    self.writeDropCount += 1
                    self.lastWriteKind = "drop"
                    self.creditOk = false
                    self.publishDiag(txHint: "noWriteProp")
                    self.bleWriteQueue.async {
                        self.bleWriteCredit = false
                        if requeueOnFail { self.pendingOneShots.insert(frame, at: 0) }
                        self.scheduleCreditRecovery(after: 20)
                    }
                    return
                }

                if self.lastWriteKind != "forceWR" {
                    self.lastWriteKind = type == .withResponse ? "W" : "WR"
                }
                self.creditOk = false
                let awaitResponse = type == .withResponse
                self.bleWriteQueue.async {
                    self.bleWriteCredit = false
                    self.withResponseSentAt = awaitResponse ? Date() : nil
                }
                p.writeValue(Data(frame), for: ch, type: type)
                // withResponse는 didWrite까지 다음 write 금지 — 시간으로 열면 iOS가 쓰기를 무한 적재해
                // OM6가 수십 초 지난 stick을 처리(실측 응답 ~35/s · 900프레임 밀림). 시간 상한은 응답 유실 대비만.
                self.scheduleCreditRecovery(after: awaitResponse ? Self.withResponseTimeoutMs : 10)
                self.phase = .writing
            }
        } else if loopbackEnabled {
            Task { @MainActor in
                self.lastWriteKind = "lb"
                self.phase = .ready
                self.publishDiag(txHint: "loopback")
            }
        }
    }

    private func startWriteLoop() {
        stopWriteLoop()
        bleWriteCredit = true
        bleWriteQueue.async { [weak self] in self?.yawStopLeft = 0 }
        lastKeepaliveAt = .distantPast
        let t = DispatchSource.makeTimerSource(queue: bleWriteQueue)
        t.schedule(deadline: .now() + PhoneCamProto.bleWriteInterval,
                   repeating: PhoneCamProto.bleWriteInterval)
        t.setEventHandler { [weak self] in self?.tickWriteLocked() }
        t.resume()
        writeTimer = t
    }

    private func stopWriteLoop() {
        writeTimer?.cancel()
        writeTimer = nil
        bleWriteCredit = true
        lastHeartbeatAt = .distantFuture
        Task { @MainActor in self.canSendBlockedSince = nil }
    }

    /// bleWriteQueue 전용. 조작 중 stick 우선 → (멈춤 시) one-shot → keepalive. 크레딧 없으면 대기.
    private func tickWriteLocked() {
        guard writeChar != nil || loopbackEnabled else { return }
        if writeChar != nil, !bleWriteCredit { return }
        let now = Date()
        stickLock.lock()
        let pan = stickPan, tilt = stickTilt, roll = stickRoll
        stickLock.unlock()
        let stickLive = abs(pan) > 0.001 || abs(tilt) > 0.001 || abs(roll) > 0.001
        // OM4: 요를 놓으면 속도 0을 먼저 보낸다. 안 보내면 마지막 04/0C가 0.3초 남아 홈·팬과 겹침.
        if yawStopLeft > 0, !(stickLive && adapter.command(forRoll: roll) == .speed) {
            if now.timeIntervalSince(lastStickEmitAt) < PhoneCamProto.bleWriteInterval * 0.9 { return }
            lastStickEmitAt = now
            yawStopLeft -= 1
            let stop = DumlFrame.speed(seq: nextSeq(), panDps: 0, pitchDps: 0, holdDeci: 1)
            remember(stop)
            writeFrame(stop, requeueOnFail: false)
            return
        }
        // stick 중엔 하트비트·one-shot이 틱을 훔치지 않게(준 멈칫).
        if !stickLive, writeChar != nil, now.timeIntervalSince(lastHeartbeatAt) >= 1.0 {
            lastHeartbeatAt = now
            stickLock.lock()
            var s = seq
            let beat = adapter.heartbeatFrames(seq: &s)
            seq = s
            stickLock.unlock()
            pendingOneShots.append(contentsOf: beat)
        }
        if stickLive {
            pendingOneShots.removeAll { DumlFrame.isKeepalive($0) }
            // 요를 누르는 동안에도 FPV(모드)는 먼저 보냄. 안 보내면 Follow 잠금이 손 뗄 때까지 남음.
            if let idx = pendingOneShots.firstIndex(where: { DumlFrame.modeValue($0) != nil }) {
                let one = pendingOneShots.remove(at: idx)
                writeFrame(one, requeueOnFail: true)
                return
            }
            // SPEED만 2초 KA. JOYSTICK(OM4)은 stick 유지 — KA로 stick 빼면 끊김·종료 체감(준 TF111).
            if adapter.stickCommand == .speed,
               writeChar != nil,
               now.timeIntervalSince(lastKeepaliveAt) >= 2.0
            {
                lastKeepaliveAt = now
                let frame = DumlFrame.keepalive(seq: nextSeq())
                remember(frame)
                writeFrame(frame, requeueOnFail: true)
                return
            }
        } else if !pendingOneShots.isEmpty {
            let one = pendingOneShots.removeFirst()
            writeFrame(one, requeueOnFail: true)
            return
        }
        if !stickLive, stopFramesLeft > 0, let stop = adapter.stopFrame(seq: nextSeq()) {
            let gap = max(adapter.stickMinInterval, PhoneCamProto.bleWriteInterval)
            if now.timeIntervalSince(lastStickEmitAt) < gap {
                bleWriteQueue.asyncAfter(deadline: .now() + gap) { [weak self] in self?.tickWriteLocked() }
                return
            }
            lastStickEmitAt = now
            stopFramesLeft -= 1
            remember(stop)
            writeFrame(stop, requeueOnFail: false)
            if stopFramesLeft > 0 {
                bleWriteQueue.asyncAfter(deadline: .now() + gap) { [weak self] in self?.tickWriteLocked() }
            }
            return
        }
        if !stickLive {
            if now.timeIntervalSince(lastKeepaliveAt) >= PhoneCamProto.bleKeepaliveInterval {
                let frame = DumlFrame.keepalive(seq: nextSeq())
                remember(frame)
                lastKeepaliveAt = now
                writeFrame(frame, requeueOnFail: true)
            } else if writeChar != nil {
                Task { @MainActor in self.phase = .ready }
            }
            return
        }
        // 조작 중 stick만 — keepalive oneShot이 대각 틱을 가로채지 않게.
        if adapter.stickMinInterval > 0, now.timeIntervalSince(lastStickEmitAt) < adapter.stickMinInterval { return }
        lastStickEmitAt = now
        _ = emitStickFrame()
        if writeChar != nil {
            Task { @MainActor in self.phase = .ready }
        }
    }

    /// 스캔 광고명이 FFF0/DJI로만 잡힌 경우 — 연결 뒤 peripheral.name으로 OM4/6/7을 다시 읽음.
    /// 검색·페어링 절차는 그대로. Control 속도표·Adapter만 맞춤(Android refineLinkedFromDevice와 같음).
    private func refineLinkedFromDevice() {
        let n = peripheral?.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !n.isEmpty else { return }
        let vagueName =
            linkedName.isEmpty ||
            linkedName.hasPrefix("FFF0-") ||
            linkedName.hasPrefix("DJI-") ||
            linkedName.caseInsensitiveCompare("Osmo") == .orderedSame
        if vagueName { linkedName = n }
        guard let detected = OsmoMobileKind.detect(name: n) else { return }
        if linkedKind == .osmoOther || linkedKind == .unknown {
            linkedKind = detected
            adapter = GimbalProtocolAdapters.make(detected)
        }
    }

    private func finishReady() {
        refineLinkedFromDevice()
        handshakeDone = false
        var s = seq
        let frames = adapter.handshakeFrames(startingSeq: &s)
        seq = s
        bleWriteQueue.async { [weak self] in
            guard let self else { return }
            self.pendingOneShots.append(contentsOf: frames)
            for f in frames { self.remember(f) }
            self.lastHeartbeatAt = Date()
            self.bleWriteCredit = true
            self.tickWriteLocked()
            DispatchQueue.main.async {
                self.handshakeDone = true
                self.osmoPortrait = nil
                self.attitude = nil
                self.calibration = nil
                self.connectFailCount = 0
                self.phase = .ready
                self.note = "\(self.linkedKind.title) 준비 · FPV(요=roll) · FFF5"
                if let id = self.peripheral?.identifier {
                    self.persistLastDevice(id: id, name: self.linkedName)
                }
                // OM4/6/7 공통: 연결 직후 04/3A 강제 회전 금지(캡처·NDI 검정 원인).
                // wantPortrait만 남겨 두고, 04/27이 오면 reconcile이 필요할 때만 돌림.
                if self.wantPortrait != nil {
                    self.alignPending = true
                    self.alignRequestedAt = Date()
                    self.rotateTries = 0
                    self.lastRotateAt = .distantPast
                    self.scheduleReconcilePortrait()
                }
            }
        }
        startWriteLoop()
    }
}

extension PhoneCamBleGimbal: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        Task { @MainActor in
            switch central.state {
            case .poweredOn: note = "블루투스 켜짐"
            case .poweredOff: note = "블루투스 꺼짐"; phase = .failed
            case .unauthorized: note = "블루투스 권한 없음"; phase = .failed
            default: note = "블루투스 \(central.state.rawValue)"
            }
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let local = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let name = (peripheral.name?.isEmpty == false ? peripheral.name : nil)
            ?? (local?.isEmpty == false ? local : nil)
            ?? ""
        let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let hasFFF0 = services.contains(Self.omServiceUUID)
        let mfg = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data
        let looksDji = OsmoMobileKind.looksLikeDjiManufacturer(mfg)
        Task { @MainActor in
            self.peripherals[peripheral.identifier] = peripheral
            let label = name.isEmpty
                ? (hasFFF0 ? "FFF0-\(peripheral.identifier.uuidString.prefix(4))"
                   : looksDji ? "DJI-\(peripheral.identifier.uuidString.prefix(4))"
                   : "BLE-\(peripheral.identifier.uuidString.prefix(4))")
                : name
            let rawItem = Seen(
                id: peripheral.identifier,
                name: label,
                kind: OsmoMobileKind.detect(name: name, hasFFF0: hasFFF0, looksLikeDji: looksDji) ?? .unknown,
                rssi: RSSI.intValue
            )
            if let i = self.rawNearby.firstIndex(where: { $0.id == rawItem.id }) {
                self.rawNearby[i] = rawItem
            } else {
                self.rawNearby.append(rawItem)
            }

            let savedHit = self.lastSavedId == peripheral.identifier
            let matched = OsmoMobileKind.isCandidate(name: name, hasFFF0: hasFFF0, looksLikeDji: looksDji)
                || savedHit
            if matched {
                let kind = OsmoMobileKind.detect(name: name, hasFFF0: hasFFF0, looksLikeDji: looksDji)
                    ?? .osmoOther
                let itemLabel = name.isEmpty && savedHit
                    ? (self.savedDeviceName.isEmpty ? label : self.savedDeviceName)
                    : label
                let item = Seen(id: peripheral.identifier, name: itemLabel, kind: kind, rssi: RSSI.intValue)
                if let i = self.seen.firstIndex(where: { $0.id == item.id }) {
                    self.seen[i] = item
                } else {
                    self.seen.append(item)
                }
                // 저장 기기면 목록 없이 바로 연결(Osmo만).
                if self.autoConnectLast, self.phase == .scanning, savedHit {
                    self.connect(item)
                    return
                }
            } else {
                self.ignoredNearbyCount += 1
            }

            if self.showAllNearby {
                self.note = "전체 \(self.rawNearby.count) · 후보 \(self.seen.count) · 탭 후 FFF0 확인"
            } else if self.phase == .scanning {
                if self.autoConnectLast {
                    self.note = "이전 Osmo 찾는 중… · 후보 \(self.seen.count)"
                } else {
                    self.note = "Osmo \(self.seen.count)대"
                }
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        Task { @MainActor in
            note = "서비스 FFF0 검색"
            peripheral.discoverServices([CBUUID(string: "FFF0")])
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        Task { @MainActor in
            self.registerConnectFail(error?.localizedDescription ?? "연결 실패")
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        Task { @MainActor in
            // 기종 전환 직후 옛 peripheral 끊김이 새 OM6 링크 상태를 지우지 않게.
            guard self.peripheral == nil || self.peripheral?.identifier == peripheral.identifier else {
                return
            }
            stopWriteLoop()
            writeChar = nil
            notifyChar = nil
            handshakeDone = false
            if self.peripheral?.identifier == peripheral.identifier {
                self.peripheral = nil
            }
            phase = error == nil ? .idle : .failed
            note = error?.localizedDescription ?? "BLE 끊김"
        }
    }
}

extension PhoneCamBleGimbal: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        Task { @MainActor in
            if let error {
                registerConnectFail(error.localizedDescription)
                return
            }
            guard let service = peripheral.services?.first(where: { $0.uuid == CBUUID(string: "FFF0") }) else {
                registerConnectFail("FFF0 없음")
                return
            }
            peripheral.discoverCharacteristics(
                [CBUUID(string: "FFF5"), CBUUID(string: "FFF4")],
                for: service
            )
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        Task { @MainActor in
            if let error {
                registerConnectFail(error.localizedDescription)
                return
            }
            writeChar = service.characteristics?.first(where: { $0.uuid == CBUUID(string: "FFF5") })
            notifyChar = service.characteristics?.first(where: { $0.uuid == CBUUID(string: "FFF4") })
            guard writeChar != nil else {
                registerConnectFail("FFF5 없음")
                return
            }
            if let n = notifyChar {
                peripheral.setNotifyValue(true, for: n)
                peripheral.writeValue(Data([0x01, 0x00]), for: n, type: .withoutResponse)
            }
            finishReady()
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard characteristic.uuid == CBUUID(string: "FFF4"), let data = characteristic.value else { return }
        let hex = data.map { String(format: "%02x", $0) }.joined()
        let bytes = [UInt8](data)
        Task { @MainActor in
            lastNotifyHex = String(hex.prefix(48))
            handleNotify(bytes)
            publishDiag(txHint: "rx")
        }
    }

    nonisolated func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        bleWriteQueue.async { [weak self] in
            guard let self else { return }
            if self.withResponseSentAt != nil { return }
            self.bleWriteCredit = true
            Task { @MainActor in
                self.canSendBlockedSince = nil
                self.creditOk = true
                self.publishDiag(txHint: "ready")
            }
            self.tickWriteLocked()
        }
    }

    nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didWriteValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        bleWriteQueue.async { [weak self] in
            guard let self else { return }
            self.withResponseSentAt = nil
            self.bleWriteCredit = true
            Task { @MainActor in
                self.creditOk = true
                self.publishDiag(txHint: error == nil ? "wrote" : "writeErr")
            }
            self.tickWriteLocked()
        }
    }
}
