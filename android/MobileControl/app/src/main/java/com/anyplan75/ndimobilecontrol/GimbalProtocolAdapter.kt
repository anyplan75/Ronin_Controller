package com.anyplan75.ndimobilecontrol

/** Osmo Mobile 기종. soft/hard °는 실측 전 null(빈 자리). */
enum class OsmoMobileKind(val title: String) {
    OM4("OM4"),
    OM5("OM5"),
    OM6("OM6"),
    OSMO_OTHER("Osmo"),
    UNKNOWN("?");

    companion object {
        /** BLE 광고 이름 → 기종. OM/Osmo/HG2xx/DJI Mobile. */
        fun detect(name: String): OsmoMobileKind? {
            val t = name.uppercase()
            if (t.isEmpty()) return null
            if (t.contains("OM6") || t.contains("MOBILE 6") || t.contains("MOBILE6")) return OM6
            if (t.contains("OM5") || t.contains("MOBILE 5") || t.contains("MOBILE5")) return OM5
            if (t.contains("OM4") || t.contains("MOBILE 4") || t.contains("MOBILE4")) return OM4
            if (t.contains("OSMO") || t.contains("HG210") || t.contains("HG211") || t.contains("HG212")) {
                return OSMO_OTHER
            }
            if (t.contains("DJI") && (t.contains("MOBILE") || t.contains("GIMBAL"))) {
                return OSMO_OTHER
            }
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

        /** RoninControl OsmoRadio와 동일 DJI 패턴(0xAA 0x08 … 0xFA). 광고 어디든 검색. */
        fun looksLikeDjiManufacturer(data: ByteArray?): Boolean {
            if (data == null || data.size < 5) return false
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
