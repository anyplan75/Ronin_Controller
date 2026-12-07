import CoreBluetooth
import Foundation

/// 카메라 폰이 OM4/5/6/Osmo 에 직접 붙는 BLE Central.
/// GATT: FFF0 / write FFF5 WwR / notify FFF4. DUML은 `DumlFrame` + `GimbalProtocolAdapter`.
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
    @Published private(set) var note = "블루투스 대기"
    @Published private(set) var lastNotifyHex = ""
    /// 마지막 조립 DUML stick/deadman (루프백·실 BLE 공통). soft/hard 추측 없음.
    @Published private(set) var lastDumlHex = ""
    @Published private(set) var lastTiltAxis: UInt16 = 1024
    @Published private(set) var lastRollAxis: UInt16 = 1024
    @Published private(set) var lastPanAxis: UInt16 = 1024
    /// 마지막 one-shot이 recenter 였는지(루프백·스모크).
    @Published private(set) var lastWasRecenter = false
    /// 마지막 mode 값(0/1/2). recenter면 nil 유지.
    @Published private(set) var lastModeValue: UInt8?
    @Published private(set) var loopbackEnabled = false

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var writeChar: CBCharacteristic?
    private var notifyChar: CBCharacteristic?
    private var adapter: GimbalProtocolAdapter = OsmoOtherAdapter()
    private var seq: UInt16 = 0x0100
    private var stickPan: Float = 0
    private var stickTilt: Float = 0
    private var stickRoll: Float = 0
    private var writeTimer: Timer?
    private var pendingOneShot: [UInt8]?
    private var peripherals: [UUID: CBPeripheral] = [:]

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

    /// GATT 없이 stick→DUML 경로만 돌립니다(로컬 루프백·시뮬).
    func enableLoopback(kind: OsmoMobileKind = .om5) {
        linkedKind = kind
        adapter = GimbalProtocolAdapters.make(kind)
        loopbackEnabled = true
        phase = .ready
        note = "루프백 · \(kind.title) · DUML stick/deadman"
        startWriteLoop()
        _ = emitStickFrame()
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
        guard central.state == .poweredOn else {
            note = "블루투스를 켜 주세요."
            return
        }
        phase = .scanning
        note = "OM4/OM5/OM6/Osmo 이름만 찾습니다."
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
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
        note = "끊음"
    }

    /// 정규화 조이스틱 [-1,1]. Latest 값만 보관 → emit/타이머가 DUML stick·deadman.
    func setStick(pan: Float, tilt: Float, roll: Float = 0) {
        stickPan = pan
        stickTilt = tilt
        stickRoll = roll
        if loopbackEnabled || writeChar != nil {
            _ = emitStickFrame()
        }
    }

    func deadman() {
        setStick(pan: 0, tilt: 0, roll: 0)
    }

    func recenter() {
        let frame = DumlFrame.recenter(seq: nextSeq())
        pendingOneShot = frame
        remember(frame)
        flushOneShotIfPossible()
    }

    func setMode(_ mode: UInt8) {
        let frame = DumlFrame.mode(seq: nextSeq(), mode: mode)
        pendingOneShot = frame
        remember(frame)
        flushOneShotIfPossible()
    }

    /// Host/스모크용: 지금 stick 목표로 DUML 한 프레임 조립(실 BLE면 WwR).
    @discardableResult
    func emitStickFrame() -> [UInt8] {
        let dps = adapter.clampStick(pan: stickPan, tilt: stickTilt, roll: stickRoll)
        let frame = DumlFrame.stick(seq: nextSeq(), panDps: dps.panDps, pitchDps: dps.pitchDps, rollDps: dps.rollDps)
        remember(frame)
        if let ch = writeChar, let p = peripheral {
            p.writeValue(Data(frame), for: ch, type: .withoutResponse)
            phase = .writing
        } else if loopbackEnabled {
            phase = .ready
        }
        return frame
    }

    // MARK: - 내부

    private func nextSeq() -> UInt16 {
        let s = seq
        seq &+= 1
        return s
    }

    private func remember(_ frame: [UInt8]) {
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

    private func flushOneShotIfPossible() {
        guard let one = pendingOneShot else { return }
        if let ch = writeChar, let p = peripheral {
            pendingOneShot = nil
            p.writeValue(Data(one), for: ch, type: .withoutResponse)
            phase = .writing
        } else if loopbackEnabled {
            pendingOneShot = nil
        }
    }

    private func startWriteLoop() {
        stopWriteLoop()
        let t = Timer.scheduledTimer(withTimeInterval: PhoneCamProto.bleWriteInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tickWrite() }
        }
        writeTimer = t
    }

    private func stopWriteLoop() {
        writeTimer?.invalidate()
        writeTimer = nil
    }

    private func tickWrite() {
        if let one = pendingOneShot {
            flushOneShotIfPossible()
            if pendingOneShot == nil { return }
            // 실 BLE 없으면 one-shot만 기억에 남김
            if loopbackEnabled {
                pendingOneShot = nil
            }
            return
        }
        guard writeChar != nil || loopbackEnabled else { return }
        _ = emitStickFrame()
        if writeChar != nil { phase = .ready }
    }

    private func finishReady() {
        var s = seq
        let frames = adapter.handshakeFrames(startingSeq: &s)
        seq = s
        if let ch = writeChar, let p = peripheral {
            for f in frames {
                p.writeValue(Data(f), for: ch, type: .withoutResponse)
            }
        }
        phase = .ready
        note = "\(linkedKind.title) 준비 · FFF5 WwR"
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
        let name = peripheral.name
            ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String)
            ?? ""
        guard OsmoMobileKind.isCandidate(name: name), let kind = OsmoMobileKind.detect(name: name) else { return }
        Task { @MainActor in
            peripherals[peripheral.identifier] = peripheral
            let item = Seen(id: peripheral.identifier, name: name, kind: kind, rssi: RSSI.intValue)
            if let i = seen.firstIndex(where: { $0.id == item.id }) {
                seen[i] = item
            } else {
                seen.append(item)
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
            phase = .failed
            note = error?.localizedDescription ?? "연결 실패"
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        Task { @MainActor in
            stopWriteLoop()
            writeChar = nil
            notifyChar = nil
            phase = error == nil ? .idle : .failed
            note = error?.localizedDescription ?? "BLE 끊김"
        }
    }
}

extension PhoneCamBleGimbal: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        Task { @MainActor in
            if let error {
                phase = .failed
                note = error.localizedDescription
                return
            }
            guard let service = peripheral.services?.first(where: { $0.uuid == CBUUID(string: "FFF0") }) else {
                phase = .failed
                note = "FFF0 없음"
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
                phase = .failed
                note = error.localizedDescription
                return
            }
            writeChar = service.characteristics?.first(where: { $0.uuid == CBUUID(string: "FFF5") })
            notifyChar = service.characteristics?.first(where: { $0.uuid == CBUUID(string: "FFF4") })
            guard writeChar != nil else {
                phase = .failed
                note = "FFF5 없음"
                return
            }
            if let n = notifyChar {
                peripheral.setNotifyValue(true, for: n)
                // 페어 트리거 [0x01,0x00] — ronin_ble.cpp 와 동일 자리.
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
