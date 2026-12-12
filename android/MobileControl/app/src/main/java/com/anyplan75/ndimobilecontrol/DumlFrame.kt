package com.anyplan75.ndimobilecontrol

/**
 * DJI DUML(SOF 0x55). esp32-c3/include/dji_duml.h · iOS DumlFrame.swift 와 동일.
 * CmdSet 0x04: stick 0x01 · recenter/mode 0x4C · wake 0x0F · keepalive 0x10.
 */
object DumlFrame {
    const val SENDER_APP: Int = 0x02
    const val RECV_GIMBAL: Int = 0x04

    fun crc8(data: ByteArray, len: Int = data.size): Int {
        var crc = 0x77
        for (i in 0 until len) {
            crc = crc xor (data[i].toInt() and 0xFF)
            repeat(8) {
                crc = if ((crc and 1) != 0) (crc ushr 1) xor 0x8C else crc ushr 1
                crc = crc and 0xFF
            }
        }
        return crc
    }

    fun crc16(data: ByteArray, len: Int = data.size): Int {
        var crc = 0x3692
        for (i in 0 until len) {
            crc = crc xor (data[i].toInt() and 0xFF)
            repeat(8) {
                crc = if ((crc and 1) != 0) (crc ushr 1) xor 0x8408 else crc ushr 1
                crc = crc and 0xFFFF
            }
        }
        return crc
    }

    fun build(
        seq: Int,
        flags: Int,
        cmdSet: Int,
        cmdId: Int,
        payload: ByteArray,
        sender: Int = SENDER_APP,
        receiver: Int = RECV_GIMBAL,
    ): ByteArray {
        val total = 13 + payload.size
        val out = ByteArray(total)
        out[0] = 0x55
        out[1] = (total and 0xFF).toByte()
        out[2] = (((total ushr 8) and 0x03) or (1 shl 2)).toByte()
        out[3] = crc8(out, 3).toByte()
        out[4] = sender.toByte()
        out[5] = receiver.toByte()
        out[6] = (seq and 0xFF).toByte()
        out[7] = ((seq ushr 8) and 0xFF).toByte()
        out[8] = flags.toByte()
        out[9] = cmdSet.toByte()
        out[10] = cmdId.toByte()
        System.arraycopy(payload, 0, out, 11, payload.size)
        val c16 = crc16(out, total - 2)
        out[total - 2] = (c16 and 0xFF).toByte()
        out[total - 1] = ((c16 ushr 8) and 0xFF).toByte()
        return out
    }

    /** 조이스틱 0x04/0x01. center=1024. Assist 축 364…1684 · peak≤660. */
    fun stick(
        seq: Int,
        panDps: Float,
        pitchDps: Float,
        rollDps: Float = 0f,
        refDps: Float = 27f,
        peakDelta: Float = 400f,
    ): ByteArray {
        val ref = if (refDps == 0f) 27f else refDps
        val peak = minOf(peakDelta, 660f)
        fun axis(dps: Float): Int {
            val t = (dps / ref).coerceIn(-1f, 1f)
            var v = Math.round(1024f + t * peak)
            if (v < 364) v = 364
            if (v > 1684) v = 1684
            return v
        }
        val tilt = axis(pitchDps)
        val roll = axis(rollDps)
        val pan = axis(panDps)
        val payload = byteArrayOf(
            (tilt and 0xFF).toByte(), (tilt ushr 8).toByte(),
            (roll and 0xFF).toByte(), (roll ushr 8).toByte(),
            (pan and 0xFF).toByte(), (pan ushr 8).toByte(),
            0x00, 0x00, 0x02,
        )
        return build(seq, 0x40, 0x04, 0x01, payload)
    }

    /** 속도 프레임 한 장이 유지되는 시간(0.1초 단위). Camera `DumlFrame`과 같음. */
    const val SPEED_HOLD_DECI: Int = 3

    /** 속도 0x04/0x0C. 팬·롤·틸트 int16 LE(0.1°/s) + 0x80 + 지속(0.1초). Camera와 같은 바이트. */
    fun speed(seq: Int, panDps: Float, pitchDps: Float, rollDps: Float = 0f, holdDeci: Int = SPEED_HOLD_DECI): ByteArray {
        fun d(v: Float) = Math.round(v * 10f).coerceIn(-1800, 1800)
        val p = d(panDps)
        val r = d(rollDps)
        val t = d(pitchDps)
        val payload = byteArrayOf(
            (p and 0xFF).toByte(), (p shr 8).toByte(),
            (r and 0xFF).toByte(), (r shr 8).toByte(),
            (t and 0xFF).toByte(), (t shr 8).toByte(),
            0x80.toByte(), holdDeci.coerceIn(1, 255).toByte(),
        )
        return build(seq, 0x40, 0x04, 0x0C, payload)
    }

    /** deadman: 세 축 0°/s. */
    fun deadman(seq: Int): ByteArray = stick(seq, 0f, 0f, 0f)

    fun recenter(seq: Int): ByteArray =
        build(seq, 0x40, 0x04, 0x4C, byteArrayOf(0xFE.toByte(), 0x01))

    /** Camera pong의 calibPct/calibState를 화면 문구로. state 01 = 진행 중 · 00 = 완료 · 그 밖 = 멈춤. */
    fun calibrationText(percent: Int, state: Int): String = when (state) {
        1 -> "캘리브레이션 진행 중 $percent%"
        0 -> "캘리브레이션 완료"
        else -> "캘리브레이션 멈춤(코드 %02x) · 평평하게 두고 다시".format(state)
    }

    /** 0x04/0x08 자동 캘리브레이션. 페이로드 없음. Mimo HCI(2026-12-12), 짐벌 응답 00(성공). */
    fun autoCalibrate(seq: Int): ByteArray = build(seq, 0x40, 0x04, 0x08, byteArrayOf())

    /** 0x04/0x07 수평(롤) 미세 조정 한 칸. 페이로드 = [칸 수 int8, 00]. -1 = 왼쪽(ff) · +1 = 오른쪽(01). */
    fun rollFinetune(seq: Int, step: Int): ByteArray =
        build(seq, 0x40, 0x04, 0x07, byteArrayOf(step.coerceIn(-1, 1).toByte(), 0))

    /** 0=lock 1=follow 2=fpv */
    fun mode(seq: Int, mode: Int): ByteArray =
        build(seq, 0x40, 0x04, 0x4C, byteArrayOf(mode.toByte(), 0x00))

    fun wake(seq: Int): ByteArray =
        build(seq, 0x40, 0x04, 0x0F, byteArrayOf(0x23, 0x01, 0x00))

    fun statusQuery(seq: Int, receiver: Int = RECV_GIMBAL): ByteArray =
        build(seq = seq, flags = 0x00, cmdSet = 0x00, cmdId = 0x01, payload = byteArrayOf(), receiver = receiver)

    fun keepalive(seq: Int): ByteArray =
        build(seq, 0x40, 0x04, 0x10, byteArrayOf(0x12))

    fun isValid(raw: ByteArray): Boolean {
        if (raw.size < 13 || raw[0] != 0x55.toByte()) return false
        val total = (raw[1].toInt() and 0xFF) or ((raw[2].toInt() and 0x03) shl 8)
        if (total != raw.size || total > 1024) return false
        if (crc8(raw, 3) != (raw[3].toInt() and 0xFF)) return false
        val expect = crc16(raw, total - 2)
        val got = (raw[total - 2].toInt() and 0xFF) or ((raw[total - 1].toInt() and 0xFF) shl 8)
        return expect == got
    }

    fun isKeepalive(raw: ByteArray): Boolean =
        isValid(raw) && raw.size >= 14 &&
            (raw[9].toInt() and 0xFF) == 0x04 && (raw[10].toInt() and 0xFF) == 0x10
}
