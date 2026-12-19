package com.anyplan75.ndimobilecontrol

import android.content.Context

/** Osmo(Control) 빌드 — PTZ 로컬 추적 없음. */
object AppDeviceMode {
    const val IS_PTZ_APP = false
    const val PREFS_PREFIX = "ndi_ctrl"

    fun createPtzTrack(
        @Suppress("UNUSED_PARAMETER") context: Context,
        @Suppress("UNUSED_PARAMETER") stickOutput: (Float, Float) -> Unit,
    ): PtzTrackFacade? = null
}
