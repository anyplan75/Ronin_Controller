package com.anyplan75.phonecam

/** Osmo Mobile 기종. soft/hard °는 실측 전 null(빈 자리). */
enum class OsmoMobileKind(val title: String) {
    OM4("OM4"),
    OM5("OM5"),
    OM6("OM6"),
    OSMO_OTHER("Osmo"),
    UNKNOWN("?");

    companion object {
        /** 공백·하이픈 제거 후 비교(「OM 4」「OM-4」→ OM4). */
        private fun compact(name: String): String =
            name.uppercase().replace(Regex("[\\s\\-_]+"), "")

        /** BLE 광고 이름 → 기종. OM4/5/6 · Osmo Mobile · HG2xx. */
        fun detect(name: String): OsmoMobileKind? {
            val t = name.uppercase().trim()
            if (t.isEmpty()) return null
            val n = compact(t)
            // OM 4 / OM-4 / OM4 / MOBILE4 / OSMOMOBILE4
            if (n.contains("OM6") || n.contains("MOBILE6") || t.contains("MOBILE 6")) return OM6
            if (n.contains("OM5") || n.contains("MOBILE5") || t.contains("MOBILE 5")) return OM5
            if (n.contains("OM4") || n.contains("MOBILE4") || t.contains("MOBILE 4")) return OM4
            // 모델코드: HG210=OM4, HG211=OM5, HG212/214=OM6
            if (n.contains("HG210") || n.contains("HG203")) return OM4
            if (n.contains("HG211")) return OM5
            if (n.contains("HG212") || n.contains("HG214")) return OM6
            if (n.contains("OSMO") || n.contains("HG2")) return OSMO_OTHER
            if (n.contains("DJI") && (n.contains("MOBILE") || n.contains("GIMBAL") || n.contains("OM"))) {
                return OSMO_OTHER
            }
            // 「DJI-XXXX」짧은 광고명(OM4가 이름만 DJI로 나오는 경우).
            if (Regex("""^DJI[-_]?[A-Z0-9]{2,8}$""").containsMatchIn(t)) return OSMO_OTHER
            return null
        }

        /** 이름 · FFF0 · DJI 제조사바이트면 후보. */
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

/**
 * 기종별 한계·핸드셰이크만 분리. 프레임은 DumlFrame 공통.
 * softPanDeg / softTiltDeg / hard* 는 실측 전 null — 추측 숫자 금지.
 */
interface GimbalProtocolAdapter {
    val kind: OsmoMobileKind
    /** Assist Force 피크와 같은 기본 stick °/s 상한. */
    val maxStickDps: Float get() = 27f
    val softPanDeg: Float? get() = null
    val softTiltDeg: Float? get() = null
    val hardPanDeg: Float? get() = null
    val hardTiltDeg: Float? get() = null

    fun handshakeFrames(startSeq: Int): Pair<List<ByteArray>, Int> {
        var seq = startSeq
        val frames = listOf(
            DumlFrame.statusQuery(seq++),
            DumlFrame.wake(seq++),
            DumlFrame.keepalive(seq++),
        )
        return frames to seq
    }

    fun clampStick(pan: Float, tilt: Float, roll: Float): Triple<Float, Float, Float> {
        fun u(v: Float) = v.coerceIn(-1f, 1f)
        val m = maxStickDps
        return Triple(u(pan) * m, u(tilt) * m, u(roll) * m)
    }
}

class OM4Adapter : GimbalProtocolAdapter {
    override val kind = OsmoMobileKind.OM4
}

class OM5Adapter : GimbalProtocolAdapter {
    override val kind = OsmoMobileKind.OM5
}

class OM6Adapter : GimbalProtocolAdapter {
    override val kind = OsmoMobileKind.OM6
}

class OsmoOtherAdapter : GimbalProtocolAdapter {
    override val kind = OsmoMobileKind.OSMO_OTHER
}

object GimbalProtocolAdapters {
    fun make(kind: OsmoMobileKind): GimbalProtocolAdapter = when (kind) {
        OsmoMobileKind.OM4 -> OM4Adapter()
        OsmoMobileKind.OM5 -> OM5Adapter()
        OsmoMobileKind.OM6 -> OM6Adapter()
        OsmoMobileKind.OSMO_OTHER, OsmoMobileKind.UNKNOWN -> OsmoOtherAdapter()
    }
}
