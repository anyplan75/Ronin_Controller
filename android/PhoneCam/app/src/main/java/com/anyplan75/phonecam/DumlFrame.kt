package com.anyplan75.phonecam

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

    /** 조이스틱 0x04/0x01. center=1024. axis=1024+(dps/ref)*peak. Assist 364…1684. */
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

    /** 속도 프레임 한 장이 유지되는 시간(0.1초 단위). 손을 떼면 정지 프레임도 따로 보냄. */
    const val SPEED_HOLD_DECI: Int = 3

    /**
     * 속도 0x04/0x0C. 팬(yaw)·롤·틸트 int16 LE(0.1°/s, ±1800) + 0x80(속도 모드) + 지속(0.1초).
     * 순서·모드 바이트는 om-research(OM2~OM4 실기 회전) · esp32 `dumlSpeed`와 같음.
     */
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

    /** 0x04/0x0C 요청이면 [팬, 틸트, 롤] 0.1°/s. */
    fun speedValues(raw: ByteArray): IntArray? {
        if (!isValid(raw) || raw.size < 21) return null
        if ((raw[9].toInt() and 0xFF) != 0x04 || (raw[10].toInt() and 0xFF) != 0x0C) return null
        if ((raw[8].toInt() and 0x80) != 0) return null
        fun s16(i: Int) = ((raw[i].toInt() and 0xFF) or (raw[i + 1].toInt() shl 8)).toShort().toInt()
        return intArrayOf(s16(11), s16(15), s16(13))
    }

    /** deadman: 세 축 0°/s. */
    fun deadman(seq: Int): ByteArray = stick(seq, 0f, 0f, 0f)

    fun recenter(seq: Int): ByteArray =
        build(seq, 0x40, 0x04, 0x4C, byteArrayOf(0xFE.toByte(), 0x01))

    /** 0=lock 1=follow 2=fpv */
    fun mode(seq: Int, mode: Int): ByteArray =
        build(seq, 0x40, 0x04, 0x4C, byteArrayOf(mode.toByte(), 0x00))

    /**
     * 0x04/0x3A 클램프 방향. 페이로드 = 절대 각도 int16 LE(0.1° 단위) — 토글 아님.
     * Mimo HCI(2026-12-11)에서 세로 = `84 03`(+90.0°), 짐벌 응답 00(성공). 가로 = 0°.
     */
    const val PORTRAIT_DECI_DEG: Int = 900
    const val LANDSCAPE_DECI_DEG: Int = 0

    fun rotateCameraX(seq: Int, deciDeg: Int): ByteArray =
        build(seq, 0x40, 0x04, 0x3A, byteArrayOf((deciDeg and 0xFF).toByte(), ((deciDeg shr 8) and 0xFF).toByte()))

    /**
     * 짐벌 알림 0x04/0x30 = 자동 캘리브레이션 진행. 페이로드 [퍼센트, 상태].
     * Mimo HCI(2026-12-12): 상태 01 = 진행 중(0→5→…→90) · 00 = 완료(100) · 03 = 중간에 멈춤(40에서). 다른 프레임이면 null.
     */
    fun calibrationProgress(raw: ByteArray): Pair<Int, Int>? {
        if (raw.size < 15 || !isValid(raw)) return null
        if ((raw[9].toInt() and 0xFF) != 0x04 || (raw[10].toInt() and 0xFF) != 0x30) return null
        if ((raw[8].toInt() and 0x80) != 0) return null
        return Pair(raw[11].toInt() and 0xFF, raw[12].toInt() and 0xFF)
    }

    /** 04/30 진행을 화면 문구로. state 01 = 진행 중 · 00 = 완료 · 그 밖 = 멈춤. */
    fun calibrationText(percent: Int, state: Int): String = when (state) {
        1 -> "캘리브레이션 진행 중 $percent%"
        0 -> "캘리브레이션 완료"
        else -> "캘리브레이션 멈춤(코드 %02x) · 평평하게 두고 다시".format(state)
    }

    /** 0x04/0x08 자동 캘리브레이션. 페이로드 없음. Mimo HCI(2026-12-12), 짐벌 응답 00(성공). */
    fun autoCalibrate(seq: Int): ByteArray = build(seq, 0x40, 0x04, 0x08, byteArrayOf())

    /**
     * 0x04/0x07 수평(롤) 미세 조정 한 칸. 페이로드 = [칸 수 int8, 00]. -1 = 왼쪽(ff) · +1 = 오른쪽(01).
     * Mimo HCI(2026-12-12)에서 버튼 한 번에 한 프레임, 짐벌 응답 00 00(성공).
     */
    fun rollFinetune(seq: Int, step: Int): ByteArray =
        build(seq, 0x40, 0x04, 0x07, byteArrayOf(step.coerceIn(-1, 1).toByte(), 0))

    /** 짐벌 상태 알림 0x04/0x27의 세로 비트(페이로드 2번째 바이트 0x10). 다른 프레임이면 null. */
    fun portraitFromStatus(raw: ByteArray): Boolean? {
        if (!isValid(raw) || raw.size < 16) return null
        if ((raw[9].toInt() and 0xFF) != 0x04 || (raw[10].toInt() and 0xFF) != 0x27) return null
        if ((raw[8].toInt() and 0x80) != 0) return null
        return (raw[13].toInt() and 0x10) != 0
    }

    /**
     * 짐벌 자세 알림 0x04/0x05(약 1초마다). 페이로드 앞 int16 LE 셋 = 방위·롤·틸트(0.1°).
     * OM6 Mimo HCI(2026-12-12): 가만히 틸트 -0.7° · 조이스틱 위로 +28.5 → +83.2°(위를 봄) · 세로(04/27)에서도 롤 0.
     */
    fun attitude(raw: ByteArray): OsmoAttitude? {
        if (raw.size < 19 || !isValid(raw)) return null
        if ((raw[4].toInt() and 0xFF) != RECV_GIMBAL) return null
        if ((raw[9].toInt() and 0xFF) != 0x04 || (raw[10].toInt() and 0xFF) != 0x05) return null
        if ((raw[8].toInt() and 0x80) != 0) return null
        fun s16(i: Int) = ((raw[i].toInt() and 0xFF) or (raw[i + 1].toInt() shl 8)).toShort() / 10f
        return OsmoAttitude(yaw = s16(11), roll = s16(13), pitch = s16(15))
    }

    /** 0x04/0x3A 응답이면 결과 코드(0=성공), 아니면 null. */
    fun rotateAckResult(raw: ByteArray): Int? {
        if (!isValid(raw) || raw.size < 14) return null
        if ((raw[9].toInt() and 0xFF) != 0x04 || (raw[10].toInt() and 0xFF) != 0x3A) return null
        if ((raw[8].toInt() and 0x80) == 0) return null
        return raw[11].toInt() and 0xFF
    }

    /** 알림 한 덩어리 안의 완전한 DUML 프레임들(잘린 조각은 버림). */
    fun frames(bytes: ByteArray): List<ByteArray> {
        val out = ArrayList<ByteArray>()
        var i = 0
        while (i + 13 <= bytes.size) {
            if (bytes[i] == 0x55.toByte()) {
                val total = (bytes[i + 1].toInt() and 0xFF) or ((bytes[i + 2].toInt() and 0x03) shl 8)
                if (total >= 13 && i + total <= bytes.size) {
                    val f = bytes.copyOfRange(i, i + total)
                    if (isValid(f)) {
                        out.add(f)
                        i += total
                        continue
                    }
                }
            }
            i += 1
        }
        return out
    }

    fun wake(seq: Int): ByteArray =
        build(seq, 0x40, 0x04, 0x0F, byteArrayOf(0x23, 0x01, 0x00))

    fun statusQuery(seq: Int, receiver: Int = RECV_GIMBAL): ByteArray =
        build(seq = seq, flags = 0x00, cmdSet = 0x00, cmdId = 0x01, payload = byteArrayOf(), receiver = receiver)

    fun keepalive(seq: Int): ByteArray =
        build(seq, 0x40, 0x04, 0x10, byteArrayOf(0x12))

    /** Mimo↔OM6 HCI(2026-12-12)에서 그대로 옮긴 프레임. 의미는 미확정 — 바이트만 같게. iOS `DumlFrame.Mimo`와 동일. */
    object Mimo {
        const val HANDLE = 0x27

        private fun b(vararg v: Int) = ByteArray(v.size) { v[it].toByte() }

        /** 연결 직후·조이스틱 조작 전 Mimo 순서: 04/65 → 04/1e → 04/0f 85·22 → 04/6d. */
        fun setup(startSeq: Int): Pair<List<ByteArray>, Int> {
            var seq = startSeq
            val items = listOf(
                0x65 to b(0x01, 0x01, 0x00),
                0x1E to b(0x71, 0xFF, 0x04, 0x00),
                0x0F to b(0x85, 0x01, 0x00),
                0x0F to b(0x22, 0x01, 0x00),
                0x6D to b(0x03, 0x04, 0xC0, 0x00, 0x00, 0x00),
            )
            val out = items.map { (cmd, payload) -> build(seq++ and 0xFFFF, 0x40, 0x04, cmd, payload) }
            return out to seq
        }

        /** Mimo가 연결 내내 약 1초마다 보내는 묶음. */
        fun heartbeat(startSeq: Int): Pair<List<ByteArray>, Int> {
            var seq = startSeq
            val out = mutableListOf<ByteArray>()
            for (p in intArrayOf(0x22, 0x69, 0x85)) out += build(seq++ and 0xFFFF, 0x40, 0x04, 0x10, b(p))
            out += build(seq++ and 0xFFFF, 0x40, 0x04, 0x68, b(0x32, 0x08, 0x00, 0x00, 0x80, 0x00, 0x00, 0x00, 0x00, 0x00))
            out += build(seq++ and 0xFFFF, 0x40, 0x04, 0x50, b(0x01, 0x04, 0x05))
            val ee = b(0x25, 0x42, 0x00, 0x00, 0x80, 0x3F, 0x04)
            out += build(seq++ and 0xFFFF, 0x00, 0xEE, 0x02, ee)
            out += build(seq++ and 0xFFFF, 0x00, 0xEE, 0x02, ee, receiver = HANDLE)
            out += build(seq++ and 0xFFFF, 0x00, 0x00, 0x00, b(0x02, 0x00), receiver = HANDLE)
            return out to seq
        }
    }

    fun seq(raw: ByteArray): Int? =
        if (raw.size < 8) null else (raw[6].toInt() and 0xFF) or ((raw[7].toInt() and 0xFF) shl 8)

    /** 짐벌이 처리한 이동(04/01 stick · 04/0C 속도)의 응답 seq. 보낸 seq와의 차 = 짐벌 쪽 적체. */
    fun stickAckSeq(raw: ByteArray): Int? {
        if (!isValid(raw) || raw.size < 13) return null
        val id = raw[10].toInt() and 0xFF
        if ((raw[9].toInt() and 0xFF) != 0x04 || (id != 0x01 && id != 0x0C)) return null
        if ((raw[8].toInt() and 0x80) == 0) return null
        return seq(raw)
    }

    /** 이동 응답의 결과 코드(00=성공). 페이로드 없으면 null. */
    fun stickAckCode(raw: ByteArray): Int? =
        if (stickAckSeq(raw) == null || raw.size < 14) null else raw[11].toInt() and 0xFF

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

    fun isRecenter(raw: ByteArray): Boolean =
        isValid(raw) && raw.size >= 15 &&
            (raw[9].toInt() and 0xFF) == 0x04 && (raw[10].toInt() and 0xFF) == 0x4C &&
            (raw[11].toInt() and 0xFF) == 0xFE && (raw[12].toInt() and 0xFF) == 0x01

    /** 모드면 0/1/2, recenter·기타는 null. */
    fun modeValue(raw: ByteArray): Int? {
        if (!isValid(raw) || raw.size < 15) return null
        if ((raw[9].toInt() and 0xFF) != 0x04 || (raw[10].toInt() and 0xFF) != 0x4C) return null
        if ((raw[11].toInt() and 0xFF) == 0xFE) return null
        val m = raw[11].toInt() and 0xFF
        return if (m <= 2 && (raw[12].toInt() and 0xFF) == 0) m else null
    }

    /** stick 축 tilt/roll/pan (center=1024). */
    fun stickAxes(raw: ByteArray): IntArray? {
        if (!isValid(raw) || raw.size < 22) return null
        if ((raw[9].toInt() and 0xFF) != 0x04 || (raw[10].toInt() and 0xFF) != 0x01) return null
        fun u16(i: Int) = (raw[i].toInt() and 0xFF) or ((raw[i + 1].toInt() and 0xFF) shl 8)
        return intArrayOf(u16(11), u16(13), u16(15))
    }

    fun toHex(raw: ByteArray, max: Int = 48): String {
        val n = minOf(raw.size, max / 2)
        return buildString(n * 2) {
            for (i in 0 until n) append("%02x".format(raw[i].toInt() and 0xFF))
        }
    }
}
