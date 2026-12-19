package com.anyplan75.ndimobilecontrol

/** Osmo Mobile 기종. soft/hard °는 실측 전 null(빈 자리). */
enum class OsmoMobileKind(val title: String) {
    OM4("OM4"),
    OM5("OM5"),
    OM6("OM6"),
    OM7("OM7"),
    OSMO_OTHER("Osmo"),
    UNKNOWN("?");

    companion object {
        private fun compact(name: String): String =
            name.uppercase().replace(Regex("[\\s\\-_]+"), "")

        /** BLE 광고 이름 → 기종. OM4/5/6/7 · HG/DS 코드. */
        fun detect(name: String): OsmoMobileKind? {
            val t = name.uppercase().trim()
            if (t.isEmpty()) return null
            val n = compact(t)
            if (n.contains("OM7") || n.contains("MOBILE7") || t.contains("MOBILE 7")) return OM7
            if (n.contains("OM6") || n.contains("MOBILE6") || t.contains("MOBILE 6")) return OM6
            if (n.contains("OM5") || n.contains("MOBILE5") || t.contains("MOBILE 5")) return OM5
            if (n.contains("OM4") || n.contains("MOBILE4") || t.contains("MOBILE 4")) return OM4
            if (n.contains("HG210") || n.contains("HG203")) return OM4
            if (n.contains("HG211")) return OM5
            if (n.contains("HG212") || n.contains("HG214")) return OM6
            if (n.contains("DS307") || n.contains("DS507")) return OM7
            if (n.contains("OSMO") || n.contains("HG2")) return OSMO_OTHER
            if (n.contains("DJI") && (n.contains("MOBILE") || n.contains("GIMBAL") || n.contains("OM"))) {
                return OSMO_OTHER
            }
            if (Regex("""^DJI[-_]?[A-Z0-9]{2,8}$""").containsMatchIn(t)) return OSMO_OTHER
            return null
        }

        fun isCandidate(name: String, hasFff0: Boolean, looksLikeDji: Boolean = false): Boolean {
            if (hasFff0 || looksLikeDji) return true
            return detect(name) != null
        }

        fun isCandidate(name: String): Boolean = isCandidate(name, hasFff0 = false, looksLikeDji = false)

        fun detect(name: String, hasFff0: Boolean, looksLikeDji: Boolean = false): OsmoMobileKind? {
            detect(name)?.let { return it }
            if (hasFff0 || looksLikeDji) return OSMO_OTHER
            return null
        }

        fun looksLikeDjiManufacturer(data: ByteArray?): Boolean {
            if (data == null || data.isEmpty()) return false
            if (data.size >= 2) {
                val companyId = (data[0].toInt() and 0xff) or ((data[1].toInt() and 0xff) shl 8)
                if (companyId == 0x08A6) return true
            }
            if (data.size < 5) return false
            var i = 0
            while (i <= data.size - 5) {
                if (data[i] == 0xAA.toByte() && data[i + 1] == 0x08.toByte() && data[i + 4] == 0xFA.toByte()) {
                    return true
                }
                i++
            }
            return false
        }
    }
}

/** 앱→짐벌 이동 명령 종류. JOYSTICK = 04/01 축값 · SPEED = 04/0C °/s. */
enum class OsmoStickCommand { JOYSTICK, SPEED }

/**
 * 기종별 한계·핸드셰이크·축 매핑. 프레임은 DumlFrame 공통.
 * softPanDeg / softTiltDeg / hard* 는 실측 전 null — 추측 숫자 금지.
 * 줌은 Osmo BLE가 아니라 Camera 디지털 줌(TCP zoom 키).
 */
interface GimbalProtocolAdapter {
    val kind: OsmoMobileKind
    /** Assist Force 피크와 같은 기본 stick °/s 상한. */
    val maxStickDps: Float get() = 27f
    /** Assist 풀 Δ660 — 체감 축 스케일(매핑·부호는 각 Adapter). */
    val stickAxisPeakDelta: Float get() = 660f
    val softPanDeg: Float? get() = null
    val softTiltDeg: Float? get() = null
    val hardPanDeg: Float? get() = null
    val hardTiltDeg: Float? get() = null
    /** 앱 이동 명령. 기본 04/01(OM4 기준). */
    val stickCommand: OsmoStickCommand get() = OsmoStickCommand.JOYSTICK
    /** SPEED에서 입력 1.0의 °/s(OM 공개 상한 120). */
    val speedPeakDps: Float get() = 120f
    /** stick 프레임 최소 간격(ms). 0 = 공통 BLE 간격. */
    val stickMinIntervalMs: Long get() = 0L
    /** 연결 직후 04/4C 모드. 2 = FPV(OM4 기준: 요=roll 개방) · 1 = Follow. */
    val driveMode: Int get() = 2
    /** 손 뗀 뒤 정지 프레임을 몇 장 연속 보낼지(stick 간격마다). */
    val stopBurstCount: Int get() = if (stickCommand == OsmoStickCommand.SPEED) 8 else 0

    fun stickFrame(seq: Int, pan: Float, tilt: Float, roll: Float): ByteArray {
        val (p, t, r) = clampStick(pan, tilt, roll)
        return when (stickCommand) {
            OsmoStickCommand.JOYSTICK -> DumlFrame.stick(seq, p, t, r, maxStickDps, stickAxisPeakDelta)
            OsmoStickCommand.SPEED -> {
                val k = speedPeakDps / maxStickDps
                DumlFrame.speed(seq, p * k, t * k, r * k)
            }
        }
    }

    /** 손을 뗄 때 한 번 보낼 정지 프레임. 04/01 기종은 null. */
    fun stopFrame(seq: Int): ByteArray? =
        if (stickCommand == OsmoStickCommand.SPEED) DumlFrame.speed(seq, 0f, 0f, 0f, 1) else null

    /** 상태→깨우기→keepalive→Follow(1)=잠금 해제. */
    fun handshakeFrames(startSeq: Int): Pair<List<ByteArray>, Int> {
        var seq = startSeq
        val frames = listOf(
            DumlFrame.statusQuery(seq++),
            DumlFrame.wake(seq++),
            DumlFrame.keepalive(seq++),
            DumlFrame.mode(seq++, driveMode), // 기본 FPV — Follow면 OM 요(roll) 잠금
        )
        return frames to seq
    }

    /** 기본(OM6 기준): 축 그대로. 기종 보정은 각 Adapter. */
    fun clampStick(pan: Float, tilt: Float, roll: Float): Triple<Float, Float, Float> {
        fun u(v: Float) = v.coerceIn(-1f, 1f)
        val m = maxStickDps
        return Triple(u(pan) * m, u(tilt) * m, u(roll) * m)
    }
}

/** OM4 · 04/0C(Assist 04/01 체감 상한 부족). 틸트−·요=roll 유지. */
class OM4Adapter : GimbalProtocolAdapter {
    override val kind = OsmoMobileKind.OM4
    override val maxStickDps: Float get() = 27f
    override val stickAxisPeakDelta: Float get() = 660f
    override val stickCommand get() = OsmoStickCommand.SPEED
    override val stickMinIntervalMs get() = 40L
    override val driveMode get() = 2
    override fun clampStick(pan: Float, tilt: Float, roll: Float): Triple<Float, Float, Float> {
        fun u(v: Float) = if (kotlin.math.abs(v) < 0.02f) 0f else v.coerceIn(-1f, 1f)
        val m = maxStickDps
        return Triple(u(pan) * m, u(-tilt) * m, u(roll) * m)
    }
}

/**
 * OM5. 준 2026-12-19: 줌만·스틱 무반응 → OM6와 같이 04/0C.
 * Control 직접 BLE에는 Mimo 프레임 묶음이 없음(Camera 경유와 동일 속도 명령만).
 * 축 매핑·부호는 바꾸지 않음.
 */
class OM5Adapter : GimbalProtocolAdapter {
    override val kind = OsmoMobileKind.OM5
    override val stickCommand get() = OsmoStickCommand.SPEED
    override val stickMinIntervalMs get() = 40L
    override val driveMode get() = 2
    override fun clampStick(pan: Float, tilt: Float, roll: Float): Triple<Float, Float, Float> {
        fun u(v: Float) = if (kotlin.math.abs(v) < 0.02f) 0f else v.coerceIn(-1f, 1f)
        val m = maxStickDps
        return Triple(u(pan) * m, u(tilt) * m, u(roll) * m)
    }
}

/** OM6는 04/01을 ACK 00으로 받고도 안 움직임 → 속도 04/0C. 요=롤 칸만(팬에 안 섞음). */
class OM6Adapter : GimbalProtocolAdapter {
    override val kind = OsmoMobileKind.OM6
    override val stickCommand get() = OsmoStickCommand.SPEED
    override val stickMinIntervalMs get() = 40L
    /** FPV(2)=롤 개방·홈/팬 정상(TF64). Follow(1)은 롤 잠금·홈 위쪽. 손 뗌은 정지 8장·2% 0. */
    override val driveMode get() = 2
    /**
     * 요는 롤 칸에만. TF64·67·69 합산 = 요가 팬과 같이 돎(준). 롤 부호는 TF68(−roll, 「요 반대」)의 반대.
     * 팬·틸트 TF64. 2% 미만 0. 홈 뒤 수평 맞춤은 Camera 경유(04/05 자세 알림)에서만.
     */
    override fun clampStick(pan: Float, tilt: Float, roll: Float): Triple<Float, Float, Float> {
        fun u(v: Float) = if (kotlin.math.abs(v) < 0.02f) 0f else v.coerceIn(-1f, 1f)
        val m = maxStickDps
        return Triple(u(pan) * m, u(tilt) * m, u(roll) * m)
    }
}

class OM7Adapter : GimbalProtocolAdapter {
    override val kind = OsmoMobileKind.OM7
    /** OM6와 동일: 04/01은 본체 미미 → 속도 04/0C(준 TF88). */
    override val stickCommand get() = OsmoStickCommand.SPEED
    override val stickMinIntervalMs get() = 40L
    override val driveMode get() = 2
    /** OM7: 축 그대로. pan+=tilt는 틸트만 줘도 팬이 같이 나가 요가 도는 것처럼 보임. */
    override fun clampStick(pan: Float, tilt: Float, roll: Float): Triple<Float, Float, Float> {
        fun u(v: Float) = if (kotlin.math.abs(v) < 0.02f) 0f else v.coerceIn(-1f, 1f)
        val m = maxStickDps
        // 속도 3단은 Control `OsmoStickSpeed` 넓힘 표(짐벌 조이스틱 「빠름」 전제). 여기서 √ 등 곡선을 더하면 단 차이가 다시 줄어듦.
        return Triple(u(pan) * m, u(tilt) * m, u(roll) * m)
    }
}

class OsmoOtherAdapter : GimbalProtocolAdapter {
    override val kind = OsmoMobileKind.OSMO_OTHER
    override fun clampStick(pan: Float, tilt: Float, roll: Float): Triple<Float, Float, Float> {
        fun u(v: Float) = v.coerceIn(-1f, 1f)
        val m = maxStickDps
        return Triple(u(pan) * m, u(-tilt) * m, u(roll) * m)
    }
}

object GimbalProtocolAdapters {
    fun make(kind: OsmoMobileKind): GimbalProtocolAdapter = when (kind) {
        OsmoMobileKind.OM4 -> OM4Adapter()
        OsmoMobileKind.OM5 -> OM5Adapter()
        OsmoMobileKind.OM6 -> OM6Adapter()
        OsmoMobileKind.OM7 -> OM7Adapter()
        OsmoMobileKind.OSMO_OTHER, OsmoMobileKind.UNKNOWN -> OsmoOtherAdapter()
    }
}
