package com.anyplan75.ndimobilecontrol

import android.content.Context
import android.graphics.Bitmap
import com.anyplan75.ndimobilecontrol.track.PtzLocalTrackService
import com.anyplan75.ndimobilecontrol.track.SubjectTrackRegion

/** Smart Control - PTZ(예전 이름 PTZ Mobile Control) 빌드 — NDI→Visca 로컬 추적. */
object AppDeviceMode {
    const val IS_PTZ_APP = true
    const val PREFS_PREFIX = "ptz_ctrl"

    fun createPtzTrack(
        context: Context,
        stickOutput: (Float, Float) -> Unit,
    ): PtzTrackFacade {
        val svc = PtzLocalTrackService(context, stickOutput)
        return object : PtzTrackFacade {
            override val enabled: Boolean get() = svc.enabled
            override val stickArmed: Boolean get() = svc.stickArmed
            override val phaseName: String get() = svc.output.phase.name
            override val targetBox: FloatArray?
                get() {
                    val t = svc.output.target ?: return null
                    return floatArrayOf(
                        t.left, t.top, t.right, t.bottom,
                        if (t.locked) 1f else 0f,
                    )
                }
            override var onUi: (() -> Unit)?
                get() = svc.onUi
                set(value) { svc.onUi = value }
            override fun armOrDisable() = svc.armOrDisable()
            override fun setEnabled(on: Boolean) = svc.setEnabled(on)
            override fun tap(nx: Float, ny: Float) = svc.tap(nx, ny)
            override fun applyRegionKey(key: String) = svc.applyRegion(SubjectTrackRegion.fromKey(key))
            override fun noteManualStick(pan: Float, tilt: Float, roll: Float) =
                svc.noteManualStick(pan, tilt, roll)
            override fun ingestPreview(bitmap: Bitmap?, portrait: Boolean) =
                svc.ingestPreview(bitmap, portrait)
            override fun close() = svc.close()
        }
    }
}
