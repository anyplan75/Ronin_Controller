import CoreBluetooth
import Foundation

/// 카메라 폰이 OM4/5/6/Osmo 에 직접 붙는 BLE Central.
/// GATT: FFF0 / write FFF5 WwR / notify FFF4.
/// BLE Write는 `bleWriteQueue`(40ms) — NDI·제어 TCP와 비블로킹 분리.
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
    @Published private(set) var linkedRssi: Int?
    @Published private(set) var note = "블루투스 대기"
    @Published private(set) var lastNotifyHex = ""
    @Published private(set) var lastDumlHex = ""
    @Published private(set) var lastTiltAxis: UInt16 = 1024
    @Published private(set) var lastRollAxis: UInt16 = 1024
    @Published private(set) var lastPanAxis: UInt16 = 1024
    @Published private(set) var lastWasRecenter = false
    @Published private(set) var lastModeValue: UInt8?
    @Published private(set) var loopbackEnabled = false
    @Published private(set) var handshakeDone = false
    @Published private(set) var lastPanicAt: Date?
    @Published private(set) var connectFailCount = 0
    /// 이름/FFF0 필터에 안 걸린 근처 BLE 수(진단용). soft/hard 무관.
    @Published private(set) var ignoredNearbyCount = 0
    /// true면 필터 없이 근처 BLE를 모두 목록에 넣음(탭 후 FFF0 탐색).
    @Published var showAllNearby = false
    @Published private(set) var rawNearby: [Seen] = []

    /// OM GATT 서비스. 광고에 이 UUID가 있으면 이름 없어도 후보.
    static let omServiceUUID = CBUUID(string: "FFF0")

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var writeChar: CBCharacteristic?
    private var notifyChar: CBCharacteristic?
    private var adapter: GimbalProtocolAdapter = OsmoOtherAdapter()
    private var seq: UInt16 = 0x0100
    private var stickPan: Float = 0
    private var stickTilt: Float = 0
    private var stickRoll: Float = 0
    private let bleWriteQueue = DispatchQueue(label: PhoneCamProto.bleWriteQueueLabel)
    private var writeTimer: DispatchSourceTimer?
    private var pendingOneShots: [[UInt8]] = []
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var stickLock = NSLock()

    override init() {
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

    func enableLoopback(kind: OsmoMobileKind = .om5) {
        linkedKind = kind
        adapter = GimbalProtocolAdapters.make(kind)
        loopbackEnabled = true
        phase = .ready
        handshakeDone = true
        note = "루프백 · \(kind.title) · DUML 40ms 스로틀 · NDI큐 분리"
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

    func startScan() {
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
        phase = .scanning
        note = showAllNearby
            ? "근처 BLE 전부 표시 · DJI 앱 연결 해제 후 탭"
            : "OM 이름·FFF0·DJI바이트 스캔 · DJI 앱 끊기"
        // 광고에 FFF0 없는 OM이 많아 처음부터 전체 스캔.
        central.stopScan()
        central.scanForPeripherals(
            withServices: nil,
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
        )
    }

    /// 목록의 임의 항목에 연결 시도(전체표시 모드용). FFF0 없으면 실패 노트.
    func connectRaw(_ item: Seen) {
        showAllNearby = true
        connect(item)
    }

    func stopScan() {
        central.stopScan()
        if phase == .scanning { phase = .idle }
    }

    func connect(_ item: Seen) {
        stopScan()
        guard let p = peripherals[item.id] else {
            note = "스캔 목록에 없음"
            phase = .failed
            return
        }
        linkedName = item.name
        linkedKind = item.kind
        linkedRssi = item.rssi
        adapter = GimbalProtocolAdapters.make(item.kind)
        peripheral = p
        p.delegate = self
        phase = .connecting
        note = "GATT FFF0 연결 중"
        central.connect(p, options: nil)
    }

    func disconnect() {
        stopWriteLoop()
        if let p = peripheral { central.cancelPeripheralConnection(p) }
        peripheral = nil
        writeChar = nil
        notifyChar = nil
        phase = .idle
        linkedName = ""
        linkedRssi = nil
        handshakeDone = false
        note = "끊음"
    }

    /// Latest-Wins. 값은 즉시 보관, 송출은 40ms 루프(+ 0→움직임 첫 킥).
    func setStick(pan: Float, tilt: Float, roll: Float = 0) {
        stickLock.lock()
        let wasIdle = stickPan == 0 && stickTilt == 0 && stickRoll == 0
        stickPan = pan
        stickTilt = tilt
        stickRoll = roll
        let nowActive = pan != 0 || tilt != 0 || roll != 0
        stickLock.unlock()
        if wasIdle && nowActive {
            bleWriteQueue.async { [weak self] in self?.emitStickIfReady() }
        }
    }

    func deadman() {
        setStick(pan: 0, tilt: 0, roll: 0)
    }

    func panicStop() {
        deadman()
        enqueueOneShot(DumlFrame.deadman(seq: nextSeq()))
        enqueueOneShot(DumlFrame.recenter(seq: nextSeq()))
        lastPanicAt = Date()
        note = "패닉스톱 · 0×3 + recenter"
    }

    func recenter() {
        enqueueOneShot(DumlFrame.recenter(seq: nextSeq()))
    }

    func setMode(_ mode: UInt8) {
        enqueueOneShot(DumlFrame.mode(seq: nextSeq(), mode: mode))
    }

    @discardableResult
    func emitStickFrame() -> [UInt8] {
        stickLock.lock()
        let pan = stickPan, tilt = stickTilt, roll = stickRoll
        stickLock.unlock()
        let dps = adapter.clampStick(pan: pan, tilt: tilt, roll: roll)
        let frame = DumlFrame.stick(seq: nextSeq(), panDps: dps.panDps, pitchDps: dps.pitchDps, rollDps: dps.rollDps)
        remember(frame)
        writeFrame(frame)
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
            guard let self else { return }
            self.pendingOneShots.append(frame)
            // 홈/모드가 타이머만 기다리지 않게 즉시 flush.
            self.tickWriteLocked()
        }
    }

    private func remember(_ frame: [UInt8]) {
        Task { @MainActor in
            lastDumlHex = frame.map { String(format: "%02x", $0) }.joined()
            if DumlFrame.isRecenter(frame) {
                lastWasRecenter = true
                return
            }
            if let m = DumlFrame.modeValue(frame) {
                lastModeValue = m
                lastWasRecenter = false
                return
            }
            if let axes = DumlFrame.stickAxes(frame) {
                lastTiltAxis = axes.tilt
                lastRollAxis = axes.roll
                lastPanAxis = axes.pan
                lastWasRecenter = false
            }
        }
    }

    /// stick 스트림 중 phase를 writing↔ready로 翻히면 SwiftUI가 패드를 다시 그려 드래그가 끊김(홈만 되는 증상).
    private func writeFrame(_ frame: [UInt8]) {
        if let ch = writeChar, let p = peripheral {
            DispatchQueue.main.async {
                p.writeValue(Data(frame), for: ch, type: .withoutResponse)
            }
        }
    }

    private func startWriteLoop() {
        stopWriteLoop()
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
    }

    /// bleWriteQueue 전용. one-shot 우선, 없으면 stick 1회.
    private func tickWriteLocked() {
        if !pendingOneShots.isEmpty {
            let one = pendingOneShots.removeFirst()
            writeFrame(one)
            // 같은 틱에 stick도 보내 홈/모드 직후 스틱이 굶지 않게.
            emitStickIfReady()
            return
        }
        emitStickIfReady()
    }

    private func emitStickIfReady() {
        guard writeChar != nil || loopbackEnabled else { return }
        _ = emitStickFrame()
    }

    private func finishReady() {
        handshakeDone = false
        var s = seq
        let frames = adapter.handshakeFrames(startingSeq: &s)
        seq = s
        // 핸드셰이크 후 ready 유지. stick 송출 중 phase 변경 금지.
        bleWriteQueue.async { [weak self] in
            guard let self else { return }
            for f in frames {
                self.remember(f)
                self.writeFrame(f)
            }
            DispatchQueue.main.async {
                self.handshakeDone = true
                self.connectFailCount = 0
                self.phase = .ready
                self.note = "연결됨 · \(self.linkedKind.title)"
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

            let matched = OsmoMobileKind.isCandidate(name: name, hasFFF0: hasFFF0, looksLikeDji: looksDji)
            if matched, let kind = OsmoMobileKind.detect(name: name, hasFFF0: hasFFF0, looksLikeDji: looksDji) {
                let item = Seen(id: peripheral.identifier, name: label, kind: kind, rssi: RSSI.intValue)
                if let i = self.seen.firstIndex(where: { $0.id == item.id }) {
                    self.seen[i] = item
                } else {
                    self.seen.append(item)
                }
            } else {
                self.ignoredNearbyCount += 1
            }

            if self.showAllNearby {
                self.note = "전체 \(self.rawNearby.count) · 후보 \(self.seen.count) · 탭 후 FFF0 확인"
            } else if self.phase == .scanning {
                self.note = "후보 \(self.seen.count) · 근처 \(self.rawNearby.count) · 무시 \(self.ignoredNearbyCount)"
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
            stopWriteLoop()
            writeChar = nil
            notifyChar = nil
            handshakeDone = false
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
        Task { @MainActor in
            lastNotifyHex = String(hex.prefix(48))
        }
    }
}
