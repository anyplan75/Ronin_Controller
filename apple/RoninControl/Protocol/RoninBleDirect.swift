import CoreBluetooth
import Foundation

/// 아이패드 → RS2 FFF5 **직결**(1홉). Force/Assist 와 같은 BLE 경로.
/// ⚠️ 근거리·리허설 전용. 무대 FOH 거리에서는 GATT가 안 닿음 → **C3(짐벌 옆)이 본선**.
/// Music Bank 본선은 App→(저지연 IP)→C3→BLE. rate 강제 시험 없음.
@MainActor
final class RoninBleDirect: NSObject, ObservableObject {
    struct Seen: Identifiable, Equatable {
        var id: UUID
        var name: String
        var rssi: Int
    }

    @Published var phase = "BLE 대기"
    @Published var linked = false
    @Published var scanning = false
    @Published var bluetoothNote = "블루투스를 확인하는 중"
    @Published var seen: [Seen] = []
    @Published var pairedName = ""

    private var central: CBCentralManager!
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var peripheral: CBPeripheral?
    private var writeChar: CBCharacteristic?
    private var notifyChar: CBCharacteristic?
    private var seq: UInt16 = 0x0100
    private var zoomPos: UInt16 = 20

    private var ratePan = 0.0
    private var ratePitch = 0.0
    private var rateRoll = 0.0
    private var rateHold = false
    private var zoomSpeed = 0
    private var zoomHold = false

    private var stickTimer: Timer?
    private var zoomTimer: Timer?
    private var hostTimer: Timer?

    private var connectCont: CheckedContinuation<Void, Error>?
    private var serviceCont: CheckedContinuation<Void, Error>?
    private var charCont: CheckedContinuation<Void, Error>?

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    func startScan(seconds: TimeInterval = 8) {
        guard central.state == .poweredOn else {
            bluetoothNote = bleStateText(central.state)
            phase = bluetoothNote
            return
        }
        seen.removeAll()
        scanning = true
        phase = "RS2 찾는 중"
        central.scanForPeripherals(
            withServices: [CBUUID(string: "FFF0")],
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
        )
        // 이름만 광고하는 경우도 있어 전체 스캔도 병행.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            self?.stopScan()
        }
    }

    func stopScan() {
        central.stopScan()
        scanning = false
        if !linked { phase = seen.isEmpty ? "RS2 없음" : "RS2 \(seen.count)대" }
    }

    /// C3 가 RS2 를 잡고 있으면 먼저 drop 한 뒤 호출하세요(GATT 1연결).
    func connect(to id: UUID? = nil) async -> Bool {
        stopScan()
        guard central.state == .poweredOn else {
            phase = bleStateText(central.state)
            return false
        }
        let target: CBPeripheral?
        if let id, let p = peripherals[id] {
            target = p
        } else if let first = seen.first, let p = peripherals[first.id] {
            target = p
        } else {
            // 저장된/재발견 이름 힌트.
            startScan(seconds: 5)
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            stopScan()
            if let first = seen.first, let p = peripherals[first.id] {
                target = p
            } else {
                phase = "RS2를 찾지 못했습니다"
                return false
            }
        }
        guard let peri = target else { return false }
        do {
            try await attach(peri)
            pairedName = peri.name ?? "DJI RS 2"
            linked = true
            phase = "직결 · \(pairedName)"
            prepareSession()
            startHostBeat()
            return true
        } catch {
            phase = "직결 실패 · \(error.localizedDescription)"
            linked = false
            return false
        }
    }

    func drop() {
        stopHoldTimers()
        hostTimer?.invalidate()
        hostTimer = nil
        if let p = peripheral {
            central.cancelPeripheralConnection(p)
        }
        peripheral = nil
        writeChar = nil
        notifyChar = nil
        linked = false
        pairedName = ""
        phase = "BLE 끊김"
    }

    func prepareSession() {
        guard linked, writeChar != nil else { return }
        write(DumlFrame.resume(seq: nextSeq()))
        write(DumlFrame.setMode(seq: nextSeq(), mode: 1)) // follow
        write(DumlFrame.hostBeat(seq: nextSeq()))
    }

    /// °/s. 0/0/0 이면 hold 해제 + 중립스틱 1회.
    func offerRate(panDps: Double, pitchDps: Double, rollDps: Double = 0) {
        guard linked else { return }
        ratePan = panDps
        ratePitch = pitchDps
        rateRoll = rollDps
        let moving = !(panDps == 0 && pitchDps == 0 && rollDps == 0)
        rateHold = moving
        writeStickNow()
        if moving {
            ensureStickTimer()
        } else {
            stickTimer?.invalidate()
            stickTimer = nil
        }
    }

    /// 틱당 pos 가산(상한 120). 0=홀드 해제(같은 pos 1회).
    func offerZoom(speed: Int) {
        guard linked else { return }
        var step = speed
        if step > 120 { step = 120 }
        if step < -120 { step = -120 }
        zoomSpeed = step
        zoomHold = step != 0
        writeZoomNow()
        if zoomHold {
            ensureZoomTimer()
        } else {
            zoomTimer?.invalidate()
            zoomTimer = nil
        }
    }

    func stopMotion() {
        rateHold = false
        zoomHold = false
        ratePan = 0
        ratePitch = 0
        rateRoll = 0
        zoomSpeed = 0
        stopHoldTimers()
        writeStickNow()
        writeZoomNow()
    }

    // MARK: - private

    private func nextSeq() -> UInt16 {
        seq &+= 1
        return seq
    }

    private func attach(_ peri: CBPeripheral) async throws {
        peri.delegate = self
        peripheral = peri
        if peri.state != .connected {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                connectCont = cont
                central.connect(peri, options: nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                    guard let self, let c = self.connectCont else { return }
                    self.connectCont = nil
                    c.resume(throwing: NSError(domain: "RoninBle", code: 1, userInfo: [NSLocalizedDescriptionKey: "연결 시간 초과"]))
                }
            }
        }
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            serviceCont = cont
            peri.discoverServices([CBUUID(string: "FFF0")])
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
                guard let self, let c = self.serviceCont else { return }
                self.serviceCont = nil
                c.resume(throwing: NSError(domain: "RoninBle", code: 2, userInfo: [NSLocalizedDescriptionKey: "FFF0 없음"]))
            }
        }
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            charCont = cont
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
                guard let self, let c = self.charCont else { return }
                self.charCont = nil
                c.resume(throwing: NSError(domain: "RoninBle", code: 3, userInfo: [NSLocalizedDescriptionKey: "FFF5 없음"]))
            }
        }
        guard writeChar != nil else {
            throw NSError(domain: "RoninBle", code: 3, userInfo: [NSLocalizedDescriptionKey: "FFF5 쓰기 없음"])
        }
    }

    private func write(_ frame: [UInt8]) {
        guard let peri = peripheral, let ch = writeChar, peri.state == .connected else { return }
        let data = Data(frame)
        let type: CBCharacteristicWriteType = ch.properties.contains(.write) ? .withResponse : .withoutResponse
        // Assist 스틱은 writeWithoutResponse 가 자연. 가능하면 withoutResponse 우선.
        let prefer: CBCharacteristicWriteType = ch.properties.contains(.writeWithoutResponse) ? .withoutResponse : type
        peri.writeValue(data, for: ch, type: prefer)
    }

    private func writeStickNow() {
        write(DumlFrame.stick(seq: nextSeq(), panDps: ratePan, pitchDps: ratePitch, rollDps: rateRoll))
    }

    private func writeZoomNow() {
        if zoomSpeed != 0 {
            let next = Int(zoomPos) + zoomSpeed
            zoomPos = UInt16(min(4100, max(20, next)))
        }
        write(DumlFrame.zoomPos(seq: nextSeq(), pos: zoomPos))
    }

    private func ensureStickTimer() {
        if stickTimer != nil { return }
        // Assist hold ≈200ms
        stickTimer = Timer.scheduledTimer(withTimeInterval: 0.20, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.rateHold else { return }
                self.writeStickNow()
            }
        }
    }

    private func ensureZoomTimer() {
        if zoomTimer != nil { return }
        // Assist 줌 ≈50ms
        zoomTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.zoomHold else { return }
                self.writeZoomNow()
            }
        }
    }

    private func startHostBeat() {
        hostTimer?.invalidate()
        hostTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.linked else { return }
                // hold 중에도 Assist처럼 ~1s
                self.write(DumlFrame.hostBeat(seq: self.nextSeq()))
            }
        }
    }

    private func stopHoldTimers() {
        stickTimer?.invalidate()
        stickTimer = nil
        zoomTimer?.invalidate()
        zoomTimer = nil
    }

    private func bleStateText(_ state: CBManagerState) -> String {
        switch state {
        case .poweredOn: return "블루투스 켜짐"
        case .poweredOff: return "블루투스가 꺼져 있습니다"
        case .unauthorized: return "블루투스 권한이 없습니다"
        case .unsupported: return "이 기기는 블루투스를 지원하지 않습니다"
        default: return "블루투스 준비 중"
        }
    }

    private func looksLikeRs2(_ name: String?) -> Bool {
        guard let n = name?.lowercased() else { return false }
        if n.contains("rs 2") || n.contains("rs2") { return true }
        if n.contains("dji rs") { return true }
        if n.contains("ronin") && n.contains("rs") { return true }
        return false
    }
}

extension RoninBleDirect: CBCentralManagerDelegate, CBPeripheralDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        Task { @MainActor in
            bluetoothNote = bleStateText(central.state)
            if central.state != .poweredOn {
                linked = false
                phase = bluetoothNote
            }
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        Task { @MainActor in
            let name = peripheral.name
                ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String)
            guard looksLikeRs2(name) else { return }
            peripherals[peripheral.identifier] = peripheral
            let item = Seen(id: peripheral.identifier, name: name ?? "DJI RS 2", rssi: RSSI.intValue)
            if let idx = seen.firstIndex(where: { $0.id == item.id }) {
                seen[idx] = item
            } else {
                seen.append(item)
                seen.sort { $0.rssi > $1.rssi }
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        Task { @MainActor in
            connectCont?.resume()
            connectCont = nil
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        Task { @MainActor in
            connectCont?.resume(throwing: error ?? NSError(domain: "RoninBle", code: 1, userInfo: [NSLocalizedDescriptionKey: "연결 실패"]))
            connectCont = nil
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        Task { @MainActor in
            if self.peripheral?.identifier == peripheral.identifier {
                stopHoldTimers()
                hostTimer?.invalidate()
                hostTimer = nil
                linked = false
                writeChar = nil
                phase = "RS2 연결 끊김"
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        Task { @MainActor in
            if let error {
                serviceCont?.resume(throwing: error)
                serviceCont = nil
                return
            }
            guard let service = peripheral.services?.first(where: { $0.uuid == CBUUID(string: "FFF0") }) else {
                serviceCont?.resume(throwing: NSError(domain: "RoninBle", code: 2, userInfo: [NSLocalizedDescriptionKey: "FFF0 서비스 없음"]))
                serviceCont = nil
                return
            }
            serviceCont?.resume()
            serviceCont = nil
            peripheral.discoverCharacteristics(
                [CBUUID(string: "FFF4"), CBUUID(string: "FFF5")],
                for: service
            )
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        Task { @MainActor in
            if let error {
                charCont?.resume(throwing: error)
                charCont = nil
                return
            }
            writeChar = service.characteristics?.first { $0.uuid == CBUUID(string: "FFF5") }
            notifyChar = service.characteristics?.first { $0.uuid == CBUUID(string: "FFF4") }
            if let n = notifyChar {
                peripheral.setNotifyValue(true, for: n)
            }
            if writeChar != nil {
                charCont?.resume()
                charCont = nil
            }
        }
    }
}
