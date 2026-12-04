import Foundation

/// DJI DUML(SOF 0x55). RS2 Assist/Force Mobile 이 FFF5 에 쓰는 프레임.
/// CRC·헤더는 C3 `dji_duml.h` 와 동일. (AA R SDK 프레임 `DjiRFrame` 과 다름)
/// 직결(`RoninBleDirect`)·향후 앱측 미리보기용. 무대 본선 송신은 C3 경유.
enum DumlFrame {
    static let senderApp: UInt8 = 0x02
    static let recvGimbal: UInt8 = 0x04
    static let recvZoom: UInt8 = 0xDF
    static let recvAssistHost: UInt8 = 0xE5

    static func crc8(_ data: ArraySlice<UInt8>) -> UInt8 {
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

    static func crc16(_ data: ArraySlice<UInt8>) -> UInt16 {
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
        sender: UInt8,
        receiver: UInt8,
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
        out[3] = crc8(out[0..<3])
        out[4] = sender
        out[5] = receiver
        out[6] = UInt8(seq & 0xFF)
        out[7] = UInt8((seq >> 8) & 0xFF)
        out[8] = flags
        out[9] = cmdSet
        out[10] = cmdId
        for (i, b) in payload.enumerated() { out[11 + i] = b }
        let c16 = crc16(out[0..<(total - 2)])
        out[total - 2] = UInt8(c16 & 0xFF)
        out[total - 1] = UInt8(c16 >> 8)
        return out
    }

    /// Assist 스틱 04/01. payload tilt|roll|pan LE + 00 00 02. center=1024.
    static func stick(seq: UInt16, panDps: Double, pitchDps: Double, rollDps: Double = 0) -> [UInt8] {
        func axis(_ dps: Double) -> UInt16 {
            var t = dps / 45.0
            if t > 1 { t = 1 }
            if t < -1 { t = -1 }
            var v = Int((1024.0 + t * 660.0).rounded())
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
            0x00, 0x00, 0x02,
        ]
        return build(sender: senderApp, receiver: recvGimbal, seq: seq, flags: 0x40,
                     cmdSet: 0x04, cmdId: 0x01, payload: payload)
    }

    /// Assist 줌 04/2f → DF. 절대 pos ~20..4100.
    static func zoomPos(seq: UInt16, pos: UInt16) -> [UInt8] {
        var p = pos
        if p < 20 { p = 20 }
        if p > 4100 { p = 4100 }
        let payload: [UInt8] = [0x01, 0x00, 0x02, UInt8(p & 0xFF), UInt8(p >> 8)]
        return build(sender: senderApp, receiver: recvZoom, seq: seq, flags: 0x00,
                     cmdSet: 0x04, cmdId: 0x2F, payload: payload)
    }

    /// Assist 호스트비트 04/12 → E5.
    static func hostBeat(seq: UInt16) -> [UInt8] {
        let payload: [UInt8] = [
            0x66, 0x24, 0xC0, 0x1D, 0x00, 0x00, 0x1C, 0x10, 0x51, 0x01,
            0x00, 0x00, 0x00, 0x0C, 0x00, 0x00, 0x50, 0x00, 0xF1, 0x03,
        ]
        return build(sender: senderApp, receiver: recvAssistHost, seq: seq, flags: 0x00,
                     cmdSet: 0x04, cmdId: 0x12, payload: payload)
    }

    /// follow(1) — 잠금 해제. 0x04/0x4C payload mode,0.
    static func setMode(seq: UInt16, mode: UInt8) -> [UInt8] {
        build(sender: senderApp, receiver: recvGimbal, seq: seq, flags: 0x40,
              cmdSet: 0x04, cmdId: 0x4C, payload: [mode, 0])
    }

    /// Resume magic 0x2AB5.
    static func resume(seq: UInt16) -> [UInt8] {
        build(sender: senderApp, receiver: recvGimbal, seq: seq, flags: 0x40,
              cmdSet: 0x04, cmdId: 0x0D, payload: [0xB5, 0x2A])
    }
}
