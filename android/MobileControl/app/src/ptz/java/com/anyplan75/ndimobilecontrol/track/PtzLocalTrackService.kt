package com.anyplan75.ndimobilecontrol.track

import android.content.Context
import android.graphics.Bitmap
import android.os.Handler
import android.os.Looper
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.abs
import kotlin.math.max

/**
 * PTZ Control 로컬 추적: NDI 미리보기 Bitmap → Vision → Visca stickOutput.
 * Osmo BLE·PhoneCam TCP 경로와 분리.
 */
class PtzLocalTrackService(
    context: Context,
    private val stickOutput: (pan: Float, tilt: Float) -> Unit,
) {
    private val appCtx = context.applicationContext
    private val controller = SubjectTrackingController()
    private val vision = SubjectVisionTracker()
    private val inferExec = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val busy = AtomicBoolean(false)

    @Volatile var enabled = false
        private set
    @Volatile var stickArmed = false
        private set
    @Volatile var output = SubjectTrackOutput(0f, 0f, SubjectTrackPhase.IDLE, null, 0f, 0f)
        private set
    @Volatile var settings = SubjectTrackingSettings.load(appCtx)
        private set
    @Volatile var onUi: (() -> Unit)? = null

    private var lastInferAt = 0L
    private var lastProcessAt = 0L
    private var huntHitFrames = 0
    private var manualOverride = false

    fun setEnabled(on: Boolean) {
        if (on == enabled) return
        if (on) {
            enabled = true
            manualOverride = false
            stickArmed = false
            huntHitFrames = 0
            controller.settings = settings
            controller.start(hunting = true)
            vision.clearLock()
            emitStick(0f, 0f)
            val guide = SubjectTrackRegionBox.seed(0.5f, 0.42f, settings.region, androidBoost = true, frameAspect = vision.frameAspect)
            output = SubjectTrackOutput(
                0f, 0f, SubjectTrackPhase.HUNTING,
                SubjectTrackTarget(guide.left, guide.top, guide.right, guide.bottom, false),
                0f, 0f,
            )
        } else {
            stopWithBurst()
        }
        onUi?.invoke()
    }

    /** OFF→ON→LOCKED→OFF */
    fun armOrDisable(): Boolean {
        if (!enabled) {
            setEnabled(true)
            return true
        }
        if (!stickArmed) {
            lockToCurrentOrCenter()
            return true
        }
        setEnabled(false)
        return false
    }

    fun tap(nx: Float, ny: Float) {
        if (!enabled) return
        val t = output.target
        if (t != null && (output.phase == SubjectTrackPhase.HUNTING || !t.locked)) {
            applyLockSeed(t.midX, t.midY)
        } else {
            applyLockSeed(nx.coerceIn(0f, 1f), ny.coerceIn(0f, 1f))
        }
        onUi?.invoke()
    }

    fun applyRegion(region: SubjectTrackRegion) {
        settings.region = region
        settings.save(appCtx.getSharedPreferences("ptz", Context.MODE_PRIVATE))
        vision.region = region
        if (!enabled) return
        val seed = SubjectTrackRegionBox.seed(0.5f, 0.42f, region, androidBoost = true, frameAspect = vision.frameAspect)
        output = SubjectTrackOutput(
            0f, 0f,
            if (stickArmed) SubjectTrackPhase.LOCKED else SubjectTrackPhase.HUNTING,
            SubjectTrackTarget(seed.left, seed.top, seed.right, seed.bottom, stickArmed),
            0f, 0f,
        )
        onUi?.invoke()
    }

    fun noteManualStick(pan: Float, tilt: Float, roll: Float) {
        val live = abs(pan) > 0.02f || abs(tilt) > 0.02f || abs(roll) > 0.02f
        if (!enabled || !live) return
        manualOverride = true
        stopWithBurst()
        onUi?.invoke()
    }

    /** NDI 수신 Bitmap(메인/수신 스레드) → 백그라운드 추론. */
    fun ingestPreview(bitmap: Bitmap?, portrait: Boolean) {
        if (!enabled || manualOverride || bitmap == null) return
        if (!busy.compareAndSet(false, true)) return
        val now = System.currentTimeMillis()
        if (now - lastInferAt < 45L) {
            busy.set(false)
            return
        }
        lastInferAt = now
        val copy = bitmap.copy(Bitmap.Config.ARGB_8888, false) ?: run {
            busy.set(false)
            return
        }
        inferExec.execute {
            try {
                processBitmap(copy, portrait, now)
            } finally {
                copy.recycle()
                busy.set(false)
            }
        }
    }

    private fun processBitmap(bmp: Bitmap, portrait: Boolean, now: Long) {
        vision.frameAspect = bmp.width.toFloat() / max(bmp.height, 1).toFloat()
        vision.region = settings.region
        settings.portraitSwapAxes = false
        settings.zoomFactor = 1f
        controller.settings = settings
        val det = vision.processBitmap(bmp, 0)
        if (!stickArmed) {
            if (det != null) {
                huntHitFrames += 1
            } else {
                huntHitFrames = 0
            }
        }
        val lock = vision.lockedRect ?: output.target?.takeIf { stickArmed }
        val aimX = det?.midX ?: lock?.let { (it.left + it.right) * 0.5f }
        val aimY = det?.midY ?: lock?.let { (it.top + it.bottom) * 0.5f }
        val locked = stickArmed && (det != null || lock != null)
        val rect = when {
            det != null -> det.asTarget(locked)
            lock != null && stickArmed -> lock.copy(locked = true)
            else -> null
        }
        val dt = ((now - lastProcessAt).coerceAtLeast(1)).toFloat() / 1000f
        lastProcessAt = now
        val out = controller.update(
            centerX = aimX,
            centerY = aimY,
            rect = rect,
            locked = locked,
            nowMs = now,
            dtSeconds = dt.toDouble(),
            modelKind = OsmoMobileKind.UNKNOWN,
        )
        if (stickArmed) {
            val keep = out.target ?: (output.target ?: lock)?.copy(locked = true)
            val phase =
                if (out.phase == SubjectTrackPhase.IDLE || out.phase == SubjectTrackPhase.STOPPING) out.phase
                else SubjectTrackPhase.LOCKED
            output = out.copy(target = keep, phase = phase)
        } else if (out.target == null && output.target != null) {
            output = out.copy(target = output.target, phase = SubjectTrackPhase.HUNTING)
        } else {
            output = out
        }
        when {
            out.phase == SubjectTrackPhase.IDLE -> {
                enabled = false
                stickArmed = false
            }
            out.phase == SubjectTrackPhase.STOPPING || !stickArmed -> emitStick(0f, 0f)
            else -> emitStick(-out.yaw, out.pitch)
        }
        main.post { onUi?.invoke() }
    }

    private fun lockToCurrentOrCenter() {
        val t = output.target
        if (t != null) applyLockSeed(t.midX, t.midY)
        else applyLockSeed(0.5f, 0.42f)
    }

    private fun applyLockSeed(x: Float, y: Float) {
        stickArmed = true
        huntHitFrames = 0
        vision.region = settings.region
        vision.tapToTrack(x, y)
        controller.start(hunting = false)
        val seed = SubjectTrackRegionBox.seed(x, y, settings.region, androidBoost = true, frameAspect = vision.frameAspect)
        output = SubjectTrackOutput(
            0f, 0f, SubjectTrackPhase.LOCKED,
            SubjectTrackTarget(seed.left, seed.top, seed.right, seed.bottom, true),
            0f, 0f,
        )
        emitStick(0f, 0f)
    }

    private fun stopWithBurst() {
        enabled = false
        stickArmed = false
        huntHitFrames = 0
        vision.clearLock()
        output = controller.requestStopBurst(SubjectTrackingController.STOP_PACKET_COUNT)
        repeat(SubjectTrackingController.STOP_PACKET_COUNT) { emitStick(0f, 0f) }
    }

    private fun emitStick(pan: Float, tilt: Float) {
        stickOutput(pan, tilt)
    }

    fun close() {
        vision.close()
        inferExec.shutdownNow()
    }
}
