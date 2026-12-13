import Foundation

/// DJI DUML(SOF 0x55). `esp32-c3/include/dji_duml.h` 와 같은 CRC·프레임.
/// CmdSet 0x04: stick 0x01 · recenter/mode 0x4C · wake 0x0F · keepalive 0x10.
enum DumlFrame {
    static let senderApp: UInt8 = 0x02
    static let recvGimbal: UInt8 = 0x04

    static func crc8(_ data: [UInt8]) -> UInt8 {
        var crc: UInt8 = 0x77
        for byte in data {
            crc ^= byte
            for _ in 0..<8 {
                if crc & 1 != 0 { crc = (crc >> 1) ^ 0x8C }
                else { crc >>= 1 }
            }
        }
        return crc
    }

    static func crc16(_ data: [UInt8]) -> UInt16 {
        var crc: UInt16 = 0x3692
        for byte in data {
            crc ^= UInt16(byte)
            for _ in 0..<8 {
                if crc & 1 != 0 { crc = (crc >> 1) ^ 0x8408 }
                else { crc >>= 1 }
            }
        }
        return crc
    }

    static func build(
        sender: UInt8 = senderApp,
        receiver: UInt8 = recvGimbal,
        seq: UInt16,
        flags: UInt8,
        cmdSet: UInt8,
        cmdId: UInt8,
        payload: [UInt8]
    ) -> [UInt8] {
        let total = 13 + payload.count
        var out = [UInt8](repeating: 0, count: total)
        out[0] = 0x55
        out[1] = UInt8(total & 0xFF)
        out[2] = UInt8(((total >> 8) & 0x03) | (1 << 2))
        out[3] = crc8(Array(out.prefix(3)))
        out[4] = sender
        out[5] = receiver
        out[6] = UInt8(seq & 0xFF)
        out[7] = UInt8((seq >> 8) & 0xFF)
        out[8] = flags
        out[9] = cmdSet
        out[10] = cmdId
        for (i, b) in payload.enumerated() { out[11 + i] = b }
        let c16 = crc16(Array(out.prefix(total - 2)))
        out[total - 2] = UInt8(c16 & 0xFF)
        out[total - 1] = UInt8((c16 >> 8) & 0xFF)
        return out
    }

    /// 조이스틱 0x04/0x01. tilt·roll·pan LE + 00 00 02. center=1024.
    /// `axis = 1024 + (dps/refDps)*peakDelta`. 기본 Assist ref=27·peak=400.
    /// 축은 Assist 유효 **364…1684**만(바깥은 OM 무시 → 조기포화처럼 보임).
    static func stick(
        seq: UInt16,
        panDps: Float,
        pitchDps: Float,
        rollDps: Float = 0,
        refDps: Float = 27,
        peakDelta: Float = 400
    ) -> [UInt8] {
        let ref = refDps == 0 ? 27 : refDps
        // peak가 Assist 풀편차(660)를 넘으면 조기포화 — 상한 660으로 캡.
        let peak = min(Double(peakDelta), 660.0)
        func axis(_ dps: Float) -> UInt16 {
            var t = Double(dps) / Double(ref)
            if t > 1 { t = 1 }
            if t < -1 { t = -1 }
            var v = Int((1024.0 + t * peak).rounded())
            if v < 364 { v = 364 }
            if v > 1684 { v = 1684 }
            return UInt16(v)
        }
        let tilt = axis(pitchDps)
        let roll = axis(rollDps)
        let pan = axis(panDps)
        let payload: [UInt8] = [
            UInt8(tilt & 0xFF), UInt8(tilt >> 8),
            UInt8(roll & 0xFF), UInt8(roll >> 8),
            UInt8(pan & 0xFF), UInt8(pan >> 8),
            0x00, 0x00, 0x02
        ]
        return build(seq: seq, flags: 0x40, cmdSet: 0x04, cmdId: 0x01, payload: payload)
    }

    /// 속도 프레임 한 장이 유지되는 시간(0.1초 단위). 손을 떼면 정지 프레임도 따로 보냄.
    static let speedHoldDeci: UInt8 = 3

    /// 속도 0x04/0x0C. 팬(yaw)·롤·틸트 int16 LE(0.1°/s, ±1800) + 0x80(속도 모드) + 지속(0.1초).
    /// 순서·모드 바이트는 om-research(OM2~OM4 실기 회전) · esp32 `dumlSpeed`와 같음.
    static func speed(seq: UInt16, panDps: Float, pitchDps: Float, rollDps: Float = 0,
                      holdDeci: UInt8 = speedHoldDeci) -> [UInt8] {
        func d(_ v: Float) -> UInt16 {
            UInt16(bitPattern: Int16(max(-1800, min(1800, (v * 10).rounded()))))
        }
        let p = d(panDps), r = d(rollDps), t = d(pitchDps)
        let payload: [UInt8] = [
            UInt8(p & 0xFF), UInt8(p >> 8),
            UInt8(r & 0xFF), UInt8(r >> 8),
            UInt8(t & 0xFF), UInt8(t >> 8),
            0x80, max(1, holdDeci)
        ]
        return build(seq: seq, flags: 0x40, cmdSet: 0x04, cmdId: 0x0C, payload: payload)
    }

    /// 0x04/0x0C 요청이면 (팬, 틸트, 롤) 0.1°/s.
    static func speedValues(_ raw: [UInt8]) -> (pan: Int, tilt: Int, roll: Int)? {
        guard raw.count >= 21, isValid(raw), raw[9] == 0x04, raw[10] == 0x0C, raw[8] & 0x80 == 0 else { return nil }
        func s16(_ i: Int) -> Int { Int(Int16(bitPattern: UInt16(raw[i]) | (UInt16(raw[i + 1]) << 8))) }
        return (s16(11), s16(15), s16(13))
    }

    /// deadman: 세 축 0°/s (center×3).
    static func deadman(seq: UInt16) -> [UInt8] {
        stick(seq: seq, panDps: 0, pitchDps: 0, rollDps: 0)
    }

    /// 제자리 0x04/0x4C FE 01.
    static func recenter(seq: UInt16) -> [UInt8] {
        build(seq: seq, flags: 0x40, cmdSet: 0x04, cmdId: 0x4C, payload: [0xFE, 0x01])
    }

    /// 0x04/0x3A 클램프 방향. 페이로드 = 절대 각도 int16 LE(0.1° 단위) — 토글 아님.
    /// Mimo HCI(2026-12-11)에서 세로 = `84 03`(+90.0°), 짐벌 응답 00(성공). 가로 = 0°.
    static let portraitDeciDeg: Int16 = 900
    static let landscapeDeciDeg: Int16 = 0

    /// 짐벌 알림 0x04/0x30 = 자동 캘리브레이션 진행. 페이로드 [퍼센트, 상태].
    /// Mimo HCI(2026-12-12): 상태 01 = 진행 중(0→5→…→90) · 00 = 완료(100) · 03 = 중간에 멈춤(40에서). 다른 프레임이면 nil.
    static func calibrationProgress(_ raw: [UInt8]) -> (percent: Int, state: Int)? {
        guard raw.count >= 15, isValid(raw), raw[9] == 0x04, raw[10] == 0x30, raw[8] & 0x80 == 0 else { return nil }
        return (Int(raw[11]), Int(raw[12]))
    }

    /// 0x04/0x08 자동 캘리브레이션. 페이로드 없음. Mimo HCI(2026-12-12), 짐벌 응답 00(성공).
    static func autoCalibrate(seq: UInt16) -> [UInt8] {
        build(seq: seq, flags: 0x40, cmdSet: 0x04, cmdId: 0x08, payload: [])
    }

    /// 0x04/0x07 수평(롤) 미세 조정 한 칸. 페이로드 = [칸 수 int8, 00]. -1 = 왼쪽(ff) · +1 = 오른쪽(01).
    /// Mimo HCI(2026-12-12)에서 버튼 한 번에 한 프레임, 짐벌 응답 00 00(성공).
    static func rollFinetune(seq: UInt16, step: Int) -> [UInt8] {
        let s = Int8(max(-1, min(1, step)))
        return build(seq: seq, flags: 0x40, cmdSet: 0x04, cmdId: 0x07, payload: [UInt8(bitPattern: s), 0])
    }

    static func rotateCameraX(seq: UInt16, deciDeg: Int16) -> [UInt8] {
        let v = UInt16(bitPattern: deciDeg)
        return build(seq: seq, flags: 0x40, cmdSet: 0x04, cmdId: 0x3A,
                     payload: [UInt8(v & 0xFF), UInt8(v >> 8)])
    }

    /// 짐벌 상태 알림 0x04/0x27의 세로 비트(페이로드 2번째 바이트 0x10). 다른 프레임이면 nil.
    static func portraitFromStatus(_ raw: [UInt8]) -> Bool? {
        guard isValid(raw), raw.count >= 16, raw[9] == 0x04, raw[10] == 0x27,
              raw[8] & 0x80 == 0 else { return nil }
        return raw[13] & 0x10 != 0
    }

    /// 짐벌 자세 알림 0x04/0x05(약 1초마다). 페이로드 앞 int16 LE 셋 = 방위·롤·틸트(0.1°).
    /// OM6 Mimo HCI(2026-12-12): 가만히 있을 때 틸트 -0.7° · 조이스틱 위로 밀면 +28.5 → +83.2°(위를 봄) · 세로(04/27)에서도 롤 0.
    static func attitude(_ raw: [UInt8]) -> OsmoAttitude? {
        guard isValid(raw), raw.count >= 19, raw[4] == recvGimbal, raw[9] == 0x04, raw[10] == 0x05,
              raw[8] & 0x80 == 0 else { return nil }
        func s16(_ i: Int) -> Float { Float(Int16(bitPattern: UInt16(raw[i]) | (UInt16(raw[i + 1]) << 8))) / 10 }
        return OsmoAttitude(yaw: s16(11), roll: s16(13), pitch: s16(15))
    }

    /// 0x04/0x3A 응답이면 결과 코드(00=성공), 아니면 nil.
    static func rotateAckResult(_ raw: [UInt8]) -> UInt8? {
        guard isValid(raw), raw.count >= 14, raw[9] == 0x04, raw[10] == 0x3A,
              raw[8] & 0x80 != 0 else { return nil }
        return raw[11]
    }

    /// 알림 한 덩어리 안의 완전한 DUML 프레임들(잘린 조각은 버림).
    static func frames(in bytes: [UInt8]) -> [[UInt8]] {
        var out: [[UInt8]] = []
        var i = 0
        while i + 13 <= bytes.count {
            if bytes[i] == 0x55 {
                let total = Int(bytes[i + 1]) | (Int(bytes[i + 2] & 0x03) << 8)
                if total >= 13, i + total <= bytes.count {
                    let f = Array(bytes[i..<(i + total)])
                    if isValid(f) {
                        out.append(f)
                        i += total
                        continue
                    }
                }
            }
            i += 1
        }
        return out
    }

    /// 모드 0x04/0x4C {mode,0}. 0=lock 1=follow 2=fpv.
    static func mode(seq: UInt16, mode: UInt8) -> [UInt8] {
        build(seq: seq, flags: 0x40, cmdSet: 0x04, cmdId: 0x4C, payload: [mode, 0])
    }

    /// 상태조회 자리: CmdSet 0x00 / CmdId 0x01 빈 핑 (`dumlAssistEmptyPing`).
    static func statusQuery(seq: UInt16, receiver: UInt8 = recvGimbal) -> [UInt8] {
        build(sender: senderApp, receiver: receiver, seq: seq, flags: 0x00, cmdSet: 0x00, cmdId: 0x01, payload: [])
    }

    /// 깨우기 0x04/0x0F.
    static func wake(seq: UInt16) -> [UInt8] {
        build(seq: seq, flags: 0x40, cmdSet: 0x04, cmdId: 0x0F, payload: [0x23, 0x01, 0x00])
    }

    /// 제어권한 keepalive 0x04/0x10.
    static func keepalive(seq: UInt16) -> [UInt8] {
        build(seq: seq, flags: 0x40, cmdSet: 0x04, cmdId: 0x10, payload: [0x12])
    }

    /// Mimo↔OM6 HCI(2026-12-12)에서 그대로 옮긴 프레임. 의미는 미확정 — 바이트만 같게.
    enum Mimo {
        static let handle: UInt8 = 0x27

        /// 연결 직후·조이스틱 조작 전 Mimo 순서: 04/65 → 04/1e → 04/0f 85·22 → 04/6d.
        static func setup(seq: inout UInt16) -> [[UInt8]] {
            let items: [(UInt8, [UInt8])] = [
                (0x65, [0x01, 0x01, 0x00]),
                (0x1E, [0x71, 0xFF, 0x04, 0x00]),
                (0x0F, [0x85, 0x01, 0x00]),
                (0x0F, [0x22, 0x01, 0x00]),
                (0x6D, [0x03, 0x04, 0xC0, 0x00, 0x00, 0x00]),
            ]
            return items.map { cmd, payload in
                defer { seq &+= 1 }
                return build(seq: seq, flags: 0x40, cmdSet: 0x04, cmdId: cmd, payload: payload)
            }
        }

        /// Mimo가 연결 내내 약 1초마다 보내는 묶음.
        static func heartbeat(seq: inout UInt16) -> [[UInt8]] {
            var out: [[UInt8]] = []
            func add(_ f: [UInt8]) { out.append(f); seq &+= 1 }
            for p: UInt8 in [0x22, 0x69, 0x85] {
                add(build(seq: seq, flags: 0x40, cmdSet: 0x04, cmdId: 0x10, payload: [p]))
            }
            add(build(seq: seq, flags: 0x40, cmdSet: 0x04, cmdId: 0x68,
                      payload: [0x32, 0x08, 0x00, 0x00, 0x80, 0x00, 0x00, 0x00, 0x00, 0x00]))
            add(build(seq: seq, flags: 0x40, cmdSet: 0x04, cmdId: 0x50, payload: [0x01, 0x04, 0x05]))
            let ee: [UInt8] = [0x25, 0x42, 0x00, 0x00, 0x80, 0x3F, 0x04]
            add(build(seq: seq, flags: 0x00, cmdSet: 0xEE, cmdId: 0x02, payload: ee))
            add(build(receiver: handle, seq: seq, flags: 0x00, cmdSet: 0xEE, cmdId: 0x02, payload: ee))
            add(build(receiver: handle, seq: seq, flags: 0x00, cmdSet: 0x00, cmdId: 0x00, payload: [0x02, 0x00]))
            return out
        }
    }

    static func isStatusQuery(_ raw: [UInt8]) -> Bool {
        guard isValid(raw), raw.count >= 13, raw[9] == 0x00, raw[10] == 0x01 else { return false }
        return raw.count == 13
    }

    static func isKeepalive(_ raw: [UInt8]) -> Bool {
        guard isValid(raw), raw.count >= 14, raw[9] == 0x04, raw[10] == 0x10 else { return false }
        return raw[11] == 0x12
    }

    /// CRC가 맞는 프레임인지 빠르게 검사(테스트·수신 스캔용).
    static func isValid(_ raw: [UInt8]) -> Bool {
        guard raw.count >= 13, raw[0] == 0x55 else { return false }
        let total = Int(raw[1]) | (Int(raw[2] & 0x03) << 8)
        guard total == raw.count, total <= 1024 else { return false }
        guard crc8(Array(raw.prefix(3))) == raw[3] else { return false }
        let expect = crc16(Array(raw.prefix(total - 2)))
        let got = UInt16(raw[total - 2]) | (UInt16(raw[total - 1]) << 8)
        return expect == got
    }


    /// 제자리 프레임(0x4C + FE 01)인지.
    static func isRecenter(_ raw: [UInt8]) -> Bool {
        guard isValid(raw), raw.count >= 15, raw[9] == 0x04, raw[10] == 0x4C else { return false }
        return raw[11] == 0xFE && raw[12] == 0x01
    }

    /// 모드 프레임이면 0/1/2, 아니면 nil. recenter(FE 01)는 nil.
    static func modeValue(_ raw: [UInt8]) -> UInt8? {
        guard isValid(raw), raw.count >= 15, raw[9] == 0x04, raw[10] == 0x4C else { return nil }
        if raw[11] == 0xFE { return nil }
        let m = raw[11]
        guard m <= 2, raw[12] == 0 else { return nil }
        return m
    }

    /// stick(0x04/0x01) 페이로드 tilt·roll·pan (center=1024).
    static func seq(_ raw: [UInt8]) -> UInt16? {
        guard raw.count >= 8 else { return nil }
        return UInt16(raw[6]) | (UInt16(raw[7]) << 8)
    }

    /// 짐벌이 처리한 이동(04/01 stick · 04/0C 속도)의 응답 seq. 보낸 seq와의 차 = 짐벌 쪽 적체.
    static func stickAckSeq(_ raw: [UInt8]) -> UInt16? {
        guard isValid(raw), raw.count >= 13, raw[9] == 0x04, raw[10] == 0x01 || raw[10] == 0x0C,
              raw[8] & 0x80 != 0 else { return nil }
        return seq(raw)
    }

    /// 이동 응답의 결과 코드(00=성공). 페이로드 없으면 nil.
    static func stickAckCode(_ raw: [UInt8]) -> UInt8? {
        guard stickAckSeq(raw) != nil, raw.count >= 14 else { return nil }
        return raw[11]
    }

    static func stickAxes(_ raw: [UInt8]) -> (tilt: UInt16, roll: UInt16, pan: UInt16)? {
        guard isValid(raw), raw.count >= 22, raw[9] == 0x04, raw[10] == 0x01 else { return nil }
        let tilt = UInt16(raw[11]) | (UInt16(raw[12]) << 8)
        let roll = UInt16(raw[13]) | (UInt16(raw[14]) << 8)
        let pan = UInt16(raw[15]) | (UInt16(raw[16]) << 8)
        return (tilt, roll, pan)
    }
}
