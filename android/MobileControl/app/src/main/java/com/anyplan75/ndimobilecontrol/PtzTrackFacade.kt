package com.anyplan75.ndimobilecontrol

import android.graphics.Bitmap

/** PTZ 로컬 추적 파사드(Osmo 빌드는 null). */
interface PtzTrackFacade {
    val enabled: Boolean
    val stickArmed: Boolean
    val phaseName: String
    val targetBox: FloatArray? // left,top,right,bottom,locked(1/0)
    var onUi: (() -> Unit)?
    fun armOrDisable(): Boolean
    fun setEnabled(on: Boolean)
    fun tap(nx: Float, ny: Float)
    fun applyRegionKey(key: String)
    fun noteManualStick(pan: Float, tilt: Float, roll: Float)
    fun ingestPreview(bitmap: Bitmap?, portrait: Boolean)
    fun close()
}
