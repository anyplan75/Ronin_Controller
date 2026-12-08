package com.anyplan75.ndimobilecontrol

/** Osmo Mobile 기종. soft/hard °는 실측 전 null(빈 자리). */
enum class OsmoMobileKind(val title: String) {
    OM4("OM4"),
    OM5("OM5"),
    OM6("OM6"),
    OSMO_OTHER("Osmo"),
    UNKNOWN("?");

    companion object {
        fun detect(name: String): OsmoMobileKind? {
            val t = name.uppercase()
            if (t.contains("OM6") || t.contains("MOBILE 6")) return OM6
            if (t.contains("OM5") || t.contains("MOBILE 5")) return OM5
            if (t.contains("OM4") || t.contains("MOBILE 4")) return OM4
            if (t.contains("OSMO")) return OSMO_OTHER
            return null
        }

        fun isCandidate(name: String): Boolean = detect(name) != null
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
