package com.anyplan75.phonecam

/** Osmo Mobile 기종. soft/hard °는 실측 전 null(빈 자리). */
enum class OsmoMobileKind(val title: String) {
    OM4("OM4"),
    OM5("OM5"),
    OM6("OM6"),
    OM7("OM7"),
    OSMO_OTHER("Osmo"),
    UNKNOWN("?");

    companion object {
        /** 공백·하이픈 제거 후 비교(「OM 4」「OM-4」→ OM4). */
        private fun compact(name: String): String =
            name.uppercase().replace(Regex("[\\s\\-_]+"), "")

        /** BLE 광고 이름 → 기종. OM4/5/6/7 · Osmo Mobile · HG/DS 코드. */
        fun detect(name: String): OsmoMobileKind? {
            val t = name.uppercase().trim()
            if (t.isEmpty()) return null
            val n = compact(t)
            // 숫자 큰 쪽 먼저.
            if (n.contains("OM7") || n.contains("MOBILE7") || t.contains("MOBILE 7")) return OM7
            if (n.contains("OM6") || n.contains("MOBILE6") || t.contains("MOBILE 6")) return OM6
            if (n.contains("OM5") || n.contains("MOBILE5") || t.contains("MOBILE 5")) return OM5
            if (n.contains("OM4") || n.contains("MOBILE4") || t.contains("MOBILE 4")) return OM4
            // HG210=OM4, HG211=OM5, HG212/214=OM6 · DS307/DS507=OM7/7P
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

        /**
         * DJI 광고 판별:
         * 1) Company ID 0x08A6 (DJI)
         * 2) RoninControl 패턴 0xAA 0x08 … 0xFA
         */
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
 * 기종 배율 — 추적 PD·최종 stick에 **한 번만** 곱함(Control OsmoStickSpeed와 별개).
 * OM4↑ / OM6·7↓ (준 2026-12-15).
 */
object OsmoModelGain {
    fun trackMultiplier(kind: OsmoMobileKind): Float = when (kind) {
        /** OM4: 따라잡기 과감(준 TF111). 소폭 금지. OM5 유지. */
        OsmoMobileKind.OM4 -> 5.0f
        OsmoMobileKind.OM6, OsmoMobileKind.OM7 -> 0.35f
        /** OM5: 준 TF103 정상 — 유지. */
        OsmoMobileKind.OM5 -> 0.35f
        else -> 1.0f
    }

    /** SPEED 잔류 흐름 방지용 최소 입력(패드). 추적 데드존(5–7%)과 별개. */
    const val SPEED_EPS = 0.02f
}

/** 짐벌이 알려 준 자세(04/05) — 방위·롤·틸트(°). 틸트 + = 위. */
data class OsmoAttitude(val yaw: Float, val roll: Float, val pitch: Float)

/**
 * 홈 뒤 수평 맞춤 계획(iOS `OsmoLevel`과 같은 수치). 자세 알림이 1초 간격이라
 * 「정해진 °/s로 몇 초」를 보내고 다시 읽음. 축마다 부호·배율을 실제 움직임으로 배움.
 */
object OsmoLevel {
    class Axis {
        /** +1: 속도 칸 + = 각도 +. */
        var sign = 1f
        /** 보낸 각도 대비 실제 움직임 보정(1 = 그대로). */
        var gain = 1f
        var alive = true
        var lastErr: Float? = null
        /** 지난 수에서 기대한 각도 변화(°, 부호 포함). 0 = 안 움직임. */
        var lastCmdDeg = 0f
        var deadMoves = 0
    }

    /** tilt·roll = 정규화 입력(1 = speedPeakDps). */
    data class Step(val tilt: Float, val roll: Float, val durationMs: Long)

    const val TOLERANCE_DEG = 1.5f
    const val CRUISE_DPS = 20f
    const val MIN_DPS = 3f
    const val MAX_DPS = 40f
    const val MAX_STEPS = 5
    const val SETTLE_AFTER_RECENTER_MS = 1800L
    const val SETTLE_AFTER_STOP_MS = 450L
    const val SAMPLE_TIMEOUT_MS = 2500L

    /** 지난 수의 결과로 부호·배율을 고침. */
    fun learn(axis: Axis, newErr: Float) {
        val old = axis.lastErr
        val cmd = axis.lastCmdDeg
        axis.lastErr = newErr
        axis.lastCmdDeg = 0f
        if (!axis.alive || old == null || cmd == 0f) return
        val moved = newErr - old
        if (kotlin.math.abs(moved) < 0.3f) {
            axis.deadMoves += 1
            if (axis.deadMoves >= 2) axis.alive = false
            return
        }
        axis.deadMoves = 0
        if (moved * cmd < 0f) {
            axis.sign = -axis.sign
            return
        }
        axis.gain = (axis.gain / (moved / cmd)).coerceIn(0.25f, 4f)
    }

    /** 남은 오차로 다음 한 수. 둘 다 허용 범위면 null. */
    fun plan(pitchErr: Float, rollErr: Float, pitch: Axis, roll: Axis, speedPeakDps: Float = 120f): Step? {
        val needP = pitch.alive && kotlin.math.abs(pitchErr) > TOLERANCE_DEG
        val needR = roll.alive && kotlin.math.abs(rollErr) > TOLERANCE_DEG
        if (!needP && !needR) return null
        val cmdP = if (needP) -pitchErr else 0f
        val cmdR = if (needR) -rollErr else 0f
        val big = maxOf(kotlin.math.abs(cmdP * pitch.gain), kotlin.math.abs(cmdR * roll.gain))
        var sec = (big / CRUISE_DPS).coerceIn(0.25f, 2.0f)
        if (sec * MIN_DPS > big) sec = maxOf(0.1f, big / MIN_DPS)
        fun norm(cmd: Float, axis: Axis): Float {
            if (cmd == 0f) return 0f
            var dps = (cmd * axis.gain / sec).coerceIn(-MAX_DPS, MAX_DPS)
            if (kotlin.math.abs(dps) < MIN_DPS) dps = if (dps < 0f) -MIN_DPS else MIN_DPS
            return axis.sign * dps / speedPeakDps
        }
        val step = Step(norm(cmdP, pitch), norm(cmdR, roll), (sec * 1000f).toLong())
        pitch.lastCmdDeg = cmdP
        roll.lastCmdDeg = cmdR
        return step
    }
}

/**
 * 기종별 한계·핸드셰이크·축 매핑. 프레임은 DumlFrame 공통.
 * softPanDeg / softTiltDeg / hard* 는 실측 전 null — 추측 숫자 금지.
 * 줌은 Osmo BLE가 아니라 Camera 디지털 줌(TCP zoom 키).
 */
interface GimbalProtocolAdapter {
    val kind: OsmoMobileKind
    /** Assist Force 피크와 같은 기본 stick °/s 상한. */
    val maxStickDps: Float get() = 27f
    /** DumlFrame peak: axis=1024+(dps/maxStickDps)*stickAxisPeakDelta. Assist 풀=660. */
    val stickAxisPeakDelta: Float get() = 660f
    val softPanDeg: Float? get() = null
    val softTiltDeg: Float? get() = null
    val hardPanDeg: Float? get() = null
    val hardTiltDeg: Float? get() = null
    /** 앱 이동 명령. 기본 04/01(OM4 기준). */
    val stickCommand: OsmoStickCommand get() = OsmoStickCommand.JOYSTICK
    /** 이번 입력을 실제로 보낼 명령. 기본은 `stickCommand`. OM4만 요가 있을 때 04/0C. */
    fun commandFor(roll: Float): OsmoStickCommand = stickCommand
    /** 04/0C로 보낼 때 축별 °/s(팬·틸트·롤). */
    fun speedDps(pan: Float, tilt: Float, roll: Float): Triple<Float, Float, Float> {
        val (p, t, r) = clampStick(pan, tilt, roll)
        val k = speedPeakDps / maxStickDps
        return Triple(p * k, t * k, r * k)
    }
    /** SPEED에서 입력 1.0의 °/s(OM 공개 상한 120). */
    val speedPeakDps: Float get() = 120f
    /** stick 프레임 최소 간격(ms). 0 = 공통 BLE 간격(~30Hz). */
    val stickMinIntervalMs: Long get() = 0L
    /** 손 조작 04/01의 전송 간격(ms). 기본은 공통 간격. */
    val padStickIntervalMs: Long get() = PhoneCamProto.BLE_WRITE_INTERVAL_MS
    /** 추적 04/01의 전송 간격(ms). 기본은 공통 간격. */
    val trackStickIntervalMs: Long get() = PhoneCamProto.BLE_WRITE_INTERVAL_MS
    /** 이번 stick에 쓸 전송 간격. 04/0C(°/s를 직접 지정)는 공통 간격 그대로. */
    fun stickIntervalMs(roll: Float, fromPad: Boolean): Long = when {
        commandFor(roll) != OsmoStickCommand.JOYSTICK ->
            maxOf(PhoneCamProto.BLE_WRITE_INTERVAL_MS, stickMinIntervalMs)
        fromPad -> padStickIntervalMs
        else -> trackStickIntervalMs
    }
    /** 연결 직후 04/4C 모드. 2 = FPV(OM4 기준: 요=roll 개방) · 1 = Follow. */
    val driveMode: Int get() = 2
    /** 손 뗀 뒤 정지 프레임을 몇 장 연속 보낼지(stick 간격마다). 한 장이 빠져도 잔여 속도가 남지 않게. */
    val stopBurstCount: Int get() = if (stickCommand == OsmoStickCommand.SPEED) 8 else 0
    /** 홈 뒤 자세(04/05)로 수평 맞춤. 기본은 홈 한 장 그대로(OM4 기준). */
    val levelsAfterRecenter: Boolean get() = false

    /** 정규화 입력 → 이 기종이 받는 이동 프레임 한 장. */
    fun stickFrame(seq: Int, pan: Float, tilt: Float, roll: Float): ByteArray =
        when (commandFor(roll)) {
            OsmoStickCommand.JOYSTICK -> {
                val (p, t, r) = clampStick(pan, tilt, roll)
                DumlFrame.stick(seq, p, t, r, maxStickDps, stickAxisPeakDelta)
            }
            OsmoStickCommand.SPEED -> {
                val (p, t, r) = speedDps(pan, tilt, roll)
                DumlFrame.speed(seq, p, t, r)
            }
        }

    /** 손을 뗄 때 한 번 보낼 정지 프레임. 04/01 기종은 짐벌 쪽 시간 초과로 멈춰 null. */
    fun stopFrame(seq: Int): ByteArray? =
        if (stickCommand == OsmoStickCommand.SPEED) DumlFrame.speed(seq, 0f, 0f, 0f, 1) else null

    /** 상태→깨우기→keepalive→Follow(1)=잠금 해제. Lock만내면 모터·본체 조작 정지. */
    fun handshakeFrames(startSeq: Int): Pair<List<ByteArray>, Int> {
        var seq = startSeq
        // FPV(2): Follow(1)는 OM 롤(요) 잠금 → Assist roll 무반응. 팬 합산 금지·요=roll.
        val frames = listOf(
            DumlFrame.statusQuery(seq++),
            DumlFrame.wake(seq++),
            DumlFrame.keepalive(seq++),
            DumlFrame.mode(seq++, driveMode),
        )
        return frames to seq
    }

    /** 연결 중 약 1초마다 보낼 추가 프레임. 기본 없음(OM4 기준 그대로). */
    fun heartbeatFrames(startSeq: Int): Pair<List<ByteArray>, Int> = emptyList<ByteArray>() to startSeq

    /** 기본(OM6 기준): 축 그대로. 기종 보정은 각 Adapter. */
    fun clampStick(pan: Float, tilt: Float, roll: Float): Triple<Float, Float, Float> {
        fun u(v: Float) = v.coerceIn(-1f, 1f)
        val m = maxStickDps
        return Triple(u(pan) * m, u(tilt) * m, u(roll) * m)
    }
}

/**
 * OM4 기준. 팬·틸트 **04/01 Assist** · 요만 **04/0C**. 준 TF103: 04/0C로 바꾸자 과속·틸트 반대·추적 급락 → 복구.
 */
class OM4Adapter : GimbalProtocolAdapter {
    override val kind = OsmoMobileKind.OM4
    override val maxStickDps: Float get() = 27f
    /** TF39 6600=조기포화 → Assist Δ660 전 패드 선형. */
    override val stickAxisPeakDelta: Float get() = 660f
    /** 아이폰 Camera가 쓰기 뒤 10ms마다 다시 보내는 것과 맞춤. 33ms에서는 같은 축값인데도 느렸음(준 12-28). */
    override val padStickIntervalMs: Long get() = 10L
    /** 아이폰 추적과 같은 간격이어야 같은 단이 같은 속도가 된다. 속도는 `SubjectTrackSpeed`가 정한다. */
    override val trackStickIntervalMs: Long get() = 10L
    /**
     * Assist `04/01` = tilt|roll|pan. 요=roll · 팬=pan 분리.
     * 요→팬 합산은 요가 팬처럼만 움직임=실패. 틸트− 유지.
     */
    override fun clampStick(pan: Float, tilt: Float, roll: Float): Triple<Float, Float, Float> {
        fun u(v: Float) = v.coerceIn(-1f, 1f)
        val m = maxStickDps
        return Triple(u(pan) * m, u(-tilt) * m, u(roll) * m)
    }

    /** 요 = 04/0C(04/01 roll 칸은 실기 무반응 · om-research도 roll은 속도 모드에서만). iOS `OM4Adapter`와 같은 값. */
    override fun commandFor(roll: Float): OsmoStickCommand =
        if (kotlin.math.abs(roll) >= 0.02f) OsmoStickCommand.SPEED else OsmoStickCommand.JOYSTICK

    /** 틸트 부호는 04/01과 반대(TF103에서 −를 그대로 써 위아래가 뒤집힘). */
    override fun speedDps(pan: Float, tilt: Float, roll: Float): Triple<Float, Float, Float> {
        fun u(v: Float) = if (kotlin.math.abs(v) < 0.02f) 0f else v.coerceIn(-1f, 1f)
        return Triple(u(pan) * MIXED_PEAK_DPS, u(tilt) * MIXED_PEAK_DPS, u(roll) * YAW_PEAK_DPS)
    }

    companion object {
        /** 요 입력 1.0의 °/s. TF103은 78~120이라 「요 과속」 → OM5 보통~빠름(24~42) 사이. */
        const val YAW_PEAK_DPS = 30f
        /** 요와 함께 누른 팬·틸트. 04/01 풀스틱 실측(약 15~19°/s)에 맞춤. */
        const val MIXED_PEAK_DPS = 18f
    }
}

/**
 * OM5. 광고명 OM5·HG211.
 * 준 2026-12-19: 줌(Camera 디지털)만 되고 팬·틸트·요 무반응.
 * 줌은 BLE stick이 아니라서 연결은 살아 있고 이동 명령만 막힌 상태.
 * OM6와 같음(04/01 ACK만·본체 무시) → 속도 04/0C + Mimo 준비.
 * 축 매핑·부호는 바꾸지 않음. 홈은 FE 01만(수평 맞춤 없음).
 */
class OM5Adapter : GimbalProtocolAdapter {
    override val kind = OsmoMobileKind.OM5
    override val stickCommand get() = OsmoStickCommand.SPEED
    override val stickMinIntervalMs get() = 0L
    override val driveMode get() = 2
    override val levelsAfterRecenter get() = false

    /** 요=roll 칸만 · 팬에 안 섞음. 잔류만 eps로 0. 틸트 부호 그대로. */
    override fun clampStick(pan: Float, tilt: Float, roll: Float): Triple<Float, Float, Float> {
        fun u(v: Float) = if (kotlin.math.abs(v) < OsmoModelGain.SPEED_EPS) 0f else v.coerceIn(-1f, 1f)
        val m = maxStickDps
        return Triple(u(pan) * m, u(tilt) * m, u(roll) * m)
    }

    override fun handshakeFrames(startSeq: Int): Pair<List<ByteArray>, Int> {
        val (setup, next) = DumlFrame.Mimo.setup(startSeq)
        val (common, end) = super.handshakeFrames(next)
        return (setup + common) to end
    }

    override fun heartbeatFrames(startSeq: Int): Pair<List<ByteArray>, Int> = DumlFrame.Mimo.heartbeat(startSeq)
}

class OM6Adapter : GimbalProtocolAdapter {
    override val kind = OsmoMobileKind.OM6

    /** OM6는 04/01을 ACK 00으로 받고도 안 움직임(2026-12-12 Galaxy·iPhone 둘 다). 속도 04/0C로 보냄. */
    override val stickCommand get() = OsmoStickCommand.SPEED
    /** 공통 BLE ~30Hz. 예전 40ms 이중 스로틀 제거. */
    override val stickMinIntervalMs get() = 0L

    /**
     * FPV(2)=롤(요) 개방 · 홈·팬이 TF64에서 정상이던 모드.
     * Follow(1)로 바꾸면 롤 잠금 + 홈이 위로 감(준 2026-12-13). 손 뗀 뒤 흐름은 정지 8장·eps 0으로 막음.
     */
    override val driveMode get() = 2

    /**
     * 홈(04/4C FE 01) 뒤 짐벌 자세(04/05)를 읽어 틸트·롤을 0으로 맞춤.
     * 준 TF67~69: 홈이 위를 봄(모드 Follow·FPV 모두). 위를 본 채면 렌즈축 회전(요)이 팬처럼 보임.
     */
    override val levelsAfterRecenter get() = true

    /**
     * 요(roll 입력)는 롤 칸에만 · 팬 칸에 섞지 않음. 축 매핑만(게인·단 배율 금지).
     * 잔류 속도만 eps로 0 — 추적 데드존(5–7%)·Control 속도표와 중복 클램프 없음.
     */
    override fun clampStick(pan: Float, tilt: Float, roll: Float): Triple<Float, Float, Float> {
        fun u(v: Float) = if (kotlin.math.abs(v) < OsmoModelGain.SPEED_EPS) 0f else v.coerceIn(-1f, 1f)
        val m = maxStickDps
        return Triple(u(pan) * m, u(tilt) * m, u(roll) * m)
    }

    /** OM6는 04/01을 ACK 00으로 받고도 안 움직임(2026-12-12 실측). Mimo 준비 순서를 공통 핸드셰이크 앞에 둠. */
    override fun handshakeFrames(startSeq: Int): Pair<List<ByteArray>, Int> {
        val (setup, next) = DumlFrame.Mimo.setup(startSeq)
        val (common, end) = super.handshakeFrames(next)
        return (setup + common) to end
    }

    override fun heartbeatFrames(startSeq: Int): Pair<List<ByteArray>, Int> = DumlFrame.Mimo.heartbeat(startSeq)
}

class OM7Adapter : GimbalProtocolAdapter {
    override val kind = OsmoMobileKind.OM7

    /** OM6와 동일: 04/01(joystick)는 본체 미미 → 속도 04/0C(준 TF88 아주 작게). */
    override val stickCommand get() = OsmoStickCommand.SPEED
    override val stickMinIntervalMs get() = 0L
    override val driveMode get() = 2

    /**
     * 홈(04/4C FE 01) 뒤 짐벌 자세(04/05)로 틸트·롤을 0에 맞춤(OM6와 같은 OsmoLevel).
     * 준 2026-12-13: OM7 홈이 아직 약간 위를 봄 → FE 01만으로는 부족.
     */
    override val levelsAfterRecenter get() = true

    /**
     * OM7: 축 그대로. 추적 pan=0일 때 pan+=tilt는 피치를 팬에도 실어 요가 돎.
     * 속도 3단·기종 배율은 Control/PD 한곳만.
     */
    override fun clampStick(pan: Float, tilt: Float, roll: Float): Triple<Float, Float, Float> {
        fun u(v: Float) = if (kotlin.math.abs(v) < OsmoModelGain.SPEED_EPS) 0f else v.coerceIn(-1f, 1f)
        val m = maxStickDps
        return Triple(u(pan) * m, u(tilt) * m, u(roll) * m)
    }

    override fun handshakeFrames(startSeq: Int): Pair<List<ByteArray>, Int> {
        val (setup, next) = DumlFrame.Mimo.setup(startSeq)
        val (common, end) = super.handshakeFrames(next)
        return (setup + common) to end
    }

    override fun heartbeatFrames(startSeq: Int): Pair<List<ByteArray>, Int> = DumlFrame.Mimo.heartbeat(startSeq)
}

class OsmoOtherAdapter : GimbalProtocolAdapter {
    override val kind = OsmoMobileKind.OSMO_OTHER
    /** 이름 미확정도 틸트 반전(OM7 미감지 대비). */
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
