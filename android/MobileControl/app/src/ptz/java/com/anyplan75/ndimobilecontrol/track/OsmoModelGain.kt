package com.anyplan75.ndimobilecontrol.track

/** PTZ 추적용 자리. Osmo 기종 배율은 1 고정(Visca 경로). */
object OsmoModelGain {
    @Suppress("UNUSED_PARAMETER")
    fun trackMultiplier(kind: OsmoMobileKind): Float = 1f
}
