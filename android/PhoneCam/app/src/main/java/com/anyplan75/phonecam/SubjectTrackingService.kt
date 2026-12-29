package com.anyplan75.phonecam

import android.content.Context
import android.graphics.Bitmap
import android.media.Image
import android.os.Handler
import android.os.Looper
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.abs
import kotlin.math.max

/**
 * 인식(SubjectDetectPipeline → TargetState)과 제어(SubjectTrackingController → BLE) 분리.
 * Osmo 4/5/6/7 속도·PD·쓰로틀·정지 패킷은 어댑터/컨트롤러 유지. PTZ·크롭은 TrackingFrameInput.roi.
 */
class SubjectTrackingService(
    private val context: Context,
) {
    var settings: SubjectTrackingSettings = SubjectTrackingSettings.load(context)
        set(value) {
            field = value
            controller.settings = value
            value.save(context.getSharedPreferences("phonecam", Context.MODE_PRIVATE))
        }

    private val controller = SubjectTrackingController(settings)
    private val pipeline = SubjectDetectPipeline()
    /** YUV→Bitmap·upright 헬퍼만 사용(구 Face 경로). */
    private val frameHelper = SubjectVisionTracker()
    private val main = Handler(Looper.getMainLooper())
    private val inferExec = Executors.newSingleThreadExecutor { r ->
        Thread(r, "subject-track-infer").apply { isDaemon = true }
    }
    private val inferBusy = AtomicBoolean(false)
    /** [inferBusy]를 잡은 프레임만 쓴다. */
    private val nv21Scratch = SubjectVisionTracker.Nv21Scratch()

    @Volatile var enabled = false
        private set
    @Volatile var output = SubjectTrackOutput(0f, 0f, SubjectTrackPhase.IDLE, null, 0f, 0f)
        private set
    @Volatile var showDeadzoneGuide = false
    @Volatile var showDebugOverlay = true
    @Volatile var lastTargetState: TargetState = TargetState.none()
        private set
    @Volatile var lastInferDebug: TrackInferDebug = TrackInferDebug()
        private set
    @Volatile private var manualOverride = false
    @Volatile private var stickArmed = false
    @Volatile private var huntHitFrames = 0
    private val autoLockAfterHits = Int.MAX_VALUE
    @Volatile private var lastInferMs = 0L
    private var lastProcessMs = 0L
    @Volatile private var lastTrackDeg = Int.MIN_VALUE

    /** FACE↔POSE 박스 EMA. */
    private var emaCx = 0.5f
    private var emaCy = 0.5f
    private var emaW = 0f
    private var emaH = 0f
    private var emaReady = false
    @Volatile private var lastSource: TargetSource = TargetSource.NONE
    private val crossFadeAlpha = 0.15f
    /** OM4만 네모 크기 흔들림을 줄인다. */
    private val om4BoxSmooth = SubjectTrackBoxSmooth()

    private var ble: BleGimbal? = null
    private var ndi: NdiBridge? = null
    var onUi: (() -> Unit)? = null
    val frameAspect: Float get() = frameHelper.frameAspect

    /** Control에서 고른 느림·보통·빠름. Control이 없거나 옛 버전이면 보통. */
    var speedTier: Int
        get() = controller.speedTier
        set(v) { controller.speedTier = SubjectTrackSpeed.tier(v) }

    fun isStickArmed(): Boolean = stickArmed && enabled && !manualOverride

    fun attach(ble: BleGimbal, ndi: NdiBridge) {
        this.ble = ble
        this.ndi = ndi
    }

    fun setEnabled(on: Boolean) {
        if (on == enabled) return
        if (on) {
            enabled = true
            manualOverride = false
            stickArmed = false
            huntHitFrames = 0
            emaReady = false
            lastSource = TargetSource.NONE
            om4BoxSmooth.reset()
            controller.settings = settings
            controller.start(hunting = true)
            pipeline.clearLock()
            frameHelper.clearLock()
            ble?.setTrackingStick(0f, 0f, 0f)
            val guide = SubjectTrackRegionBox.seed(
                0.5f, 0.42f, settings.region, androidBoost = true, frameAspect = frameHelper.frameAspect,
            )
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

    fun toggle() = setEnabled(!enabled)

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

    fun applyRemote(on: Boolean) = setEnabled(on)

    fun tap(nx: Float, ny: Float) {
        if (!enabled) return
        val t = output.target
        if (t != null && (output.phase == SubjectTrackPhase.HUNTING || !t.locked)) {
            applyLockSeed((t.left + t.right) * 0.5f, (t.top + t.bottom) * 0.5f)
            return
        }
        applyLockSeed(nx, ny)
    }

    fun lockToCurrentOrCenter() {
        if (!enabled) return
        val t = output.target
        if (t != null) {
            applyLockSeed((t.left + t.right) * 0.5f, (t.top + t.bottom) * 0.5f)
        } else {
            applyLockSeed(0.5f, 0.42f)
        }
    }

    private fun applyLockSeed(nx: Float, ny: Float) {
        val x = nx.coerceIn(0f, 1f)
        val y = ny.coerceIn(0f, 1f)
        stickArmed = true
        huntHitFrames = 0
        om4BoxSmooth.reset()
        pipeline.region = settings.region
        pipeline.tapSeed(x, y)
        controller.start(hunting = false)
        val seed = SubjectTrackRegionBox.seed(x, y, settings.region, androidBoost = true, frameAspect = frameHelper.frameAspect)
        emaCx = (seed.left + seed.right) * 0.5f
        emaCy = (seed.top + seed.bottom) * 0.5f
        emaW = seed.right - seed.left
        emaH = seed.bottom - seed.top
        emaReady = true
        lastSource = TargetSource.HOLD
        output = SubjectTrackOutput(
            0f, 0f, SubjectTrackPhase.LOCKED,
            SubjectTrackTarget(seed.left, seed.top, seed.right, seed.bottom, true),
            0f, 0f,
        )
        ble?.setTrackingStick(0f, 0f, 0f)
        ble?.ensureTrackingFpv()
        onUi?.invoke()
    }

    fun applyRegion(region: SubjectTrackRegion) {
        settings = settings.copy(region = region)
        pipeline.region = region
        if (!enabled) {
            onUi?.invoke()
            return
        }
        val seed = SubjectTrackRegionBox.seed(0.5f, 0.42f, region, androidBoost = true, frameAspect = frameHelper.frameAspect)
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

    private fun stopWithBurst() {
        enabled = false
        stickArmed = false
        huntHitFrames = 0
        emaReady = false
        lastSource = TargetSource.NONE
        om4BoxSmooth.reset()
        pipeline.clearLock()
        frameHelper.clearLock()
        output = controller.requestStopBurst(SubjectTrackingController.STOP_PACKET_COUNT)
        ble?.setTrackingStick(0f, 0f, 0f)
        ble?.requestTrackingStopBurst(SubjectTrackingController.STOP_PACKET_COUNT)
        finishTrackingRestore()
    }

    private fun finishTrackingRestore() {
        ble?.restoreDriveMode()
        ble?.restoreLevelAfterTrack()
    }

    fun onCameraFrame(image: Image, rotationDegrees: Int, portrait: Boolean) {
        if (!enabled || manualOverride) return
        if (rotationDegrees != lastTrackDeg) {
            lastTrackDeg = rotationDegrees
            val keepLock = stickArmed
            val keep = output.target
            pipeline.clearLock()
            if (keepLock && keep != null) {
                pipeline.tapSeed((keep.left + keep.right) * 0.5f, (keep.top + keep.bottom) * 0.5f)
            }
            huntHitFrames = 0
            emaReady = false
            om4BoxSmooth.reset()
            output = output.copy(target = null)
        }
        val now = System.currentTimeMillis()
        if (now - lastInferMs < 33L) return
        if (!inferBusy.compareAndSet(false, true)) return
        lastInferMs = now
        val swap = rotationDegrees % 180 != 0
        val uw = if (swap) image.height else image.width
        val uh = if (swap) image.width else image.height
        frameHelper.frameAspect = uw.toFloat() / max(uh, 1).toFloat()
        // 여기는 카메라 스레드. Image가 닫히기 전에 복사만 하고, 무거운 JPEG 변환은 추적 스레드에서 해 송출을 막지 않는다.
        val srcW = image.width
        val srcH = image.height
        val nv21 = try {
            SubjectVisionTracker.copyNv21(image, nv21Scratch)
        } catch (_: Exception) {
            null
        }
        if (nv21 == null) {
            inferBusy.set(false)
            return
        }
        val zoom = max(1f, ndi?.currentDigitalZoom ?: 1f)
        val region = settings.region
        @Suppress("UNUSED_VARIABLE")
        val unusedPortrait = portrait
        inferExec.execute {
            var bmp: Bitmap? = null
            try {
                bmp = try {
                    SubjectVisionTracker.nv21ToScaledBitmap(nv21, srcW, srcH, SubjectVisionTracker.TARGET_LONG_EDGE)
                } catch (_: Exception) {
                    null
                }
                if (bmp == null) return@execute
                settings.portraitSwapAxes = false
                settings.frontCamera = false
                settings.zoomFactor = zoom
                controller.settings = settings
                pipeline.region = region
                val upright = SubjectVisionTracker.ensureUpright(bmp, rotationDegrees)
                val ownedUpright = upright !== bmp
                try {
                    val input = TrackingFrameInput(
                        bitmap = upright,
                        sourceWidth = srcW,
                        sourceHeight = srcH,
                        rotationDegrees = 0,
                        roiNorm = null,
                        timestampMs = System.currentTimeMillis(),
                    )
                    val rawState = pipeline.process(input)
                    lastInferDebug = pipeline.debug
                    val tNow = System.currentTimeMillis()
                    val dt = if (lastProcessMs == 0L) 1.0 / 30.0 else (tNow - lastProcessMs) / 1000.0
                    lastProcessMs = tNow
                    applyTargetState(rawState, dt, tNow)
                } finally {
                    if (ownedUpright && !upright.isRecycled) upright.recycle()
                }
            } finally {
                bmp?.let { if (!it.isRecycled) it.recycle() }
                inferBusy.set(false)
            }
        }
    }

    private fun applyTargetState(raw: TargetState, dt: Double, now: Long) {
        if (!enabled || manualOverride) return
        var smoothed = smoothAcrossSources(raw)
        if ((ble?.linkedKind ?: OsmoMobileKind.UNKNOWN) == OsmoMobileKind.OM4 &&
            smoothed.source != TargetSource.NONE && smoothed.width > 0.01f
        ) {
            om4BoxSmooth.apply(smoothed.cx, smoothed.cy, smoothed.width, smoothed.height)
            smoothed = smoothed.copy(
                cx = om4BoxSmooth.cx,
                cy = om4BoxSmooth.cy,
                width = om4BoxSmooth.w,
                height = om4BoxSmooth.h,
            )
        }
        lastTargetState = smoothed

        val hasBody = smoothed.source != TargetSource.NONE && smoothed.width > 0.01f
        if (!stickArmed) {
            if (hasBody && smoothed.source != TargetSource.HOLD) {
                huntHitFrames += 1
                if (huntHitFrames >= autoLockAfterHits) {
                    applyLockSeed(smoothed.cx, smoothed.cy)
                }
            } else {
                huntHitFrames = 0
            }
        }

        val lock = output.target?.takeIf { stickArmed }
        val aimX = if (hasBody) smoothed.cx else lock?.let { (it.left + it.right) * 0.5f }
        val aimY = if (hasBody) smoothed.cy else lock?.let { (it.top + it.bottom) * 0.5f }
        val locked = stickArmed && (hasBody || lock != null)
        val rect = when {
            hasBody -> smoothed.asTarget(locked)
            lock != null && stickArmed -> lock.copy(locked = true)
            else -> null
        }

        // 유실(NONE) 중에는 조준 null → 컨트롤러가 pitch 하강/역회전 없이 탐색·정지.
        val out = controller.update(
            centerX = if (smoothed.source == TargetSource.NONE && !stickArmed) null else aimX,
            centerY = if (smoothed.source == TargetSource.NONE && !stickArmed) null else aimY,
            rect = rect,
            locked = locked,
            nowMs = now,
            dtSeconds = dt,
            modelKind = ble?.linkedKind ?: OsmoMobileKind.UNKNOWN,
            // HOLD는 방금 놓친 마지막 자리다. 여기서 멈추면 얼굴이 한 장만 빠져도 따라가기가 끊긴다.
            fresh = smoothed.source == TargetSource.FACE ||
                smoothed.source == TargetSource.POSE ||
                smoothed.source == TargetSource.HOLD,
        )

        if (stickArmed) {
            val keep = out.target ?: (output.target ?: lock)?.copy(locked = true)
            val phase =
                if (out.phase == SubjectTrackPhase.IDLE || out.phase == SubjectTrackPhase.STOPPING) {
                    out.phase
                } else {
                    SubjectTrackPhase.LOCKED
                }
            output = out.copy(target = keep, phase = phase)
        } else if (out.target == null && output.target != null) {
            output = out.copy(target = output.target, phase = SubjectTrackPhase.HUNTING)
        } else {
            output = out
        }

        if (out.phase == SubjectTrackPhase.IDLE) {
            enabled = false
            stickArmed = false
            finishTrackingRestore()
        } else if (out.phase == SubjectTrackPhase.STOPPING || !stickArmed) {
            ble?.setTrackingStick(0f, 0f, 0f)
        } else {
            ble?.setTrackingStick(-out.yaw, out.pitch, 0f)
        }
        main.post { onUi?.invoke() }
    }

    /** FACE↔POSE EMA(0.35). 소스 전환 시 제어기 D 클램프. */
    private fun smoothAcrossSources(raw: TargetState): TargetState {
        if (raw.source == TargetSource.NONE) {
            lastSource = TargetSource.NONE
            return raw
        }
        val prev = lastSource
        val switched =
            prev != TargetSource.NONE &&
                prev != TargetSource.HOLD &&
                raw.source != TargetSource.HOLD &&
                prev != raw.source
        if (switched) {
            controller.noteSourceSwitch()
        }
        lastSource = raw.source

        if (!emaReady || raw.source == TargetSource.HOLD && !emaReady) {
            emaCx = raw.cx
            emaCy = raw.cy
            emaW = raw.width
            emaH = raw.height
            emaReady = true
            return raw
        }
        val a = crossFadeAlpha.coerceIn(0.10f, 0.30f)
        emaCx = a * emaCx + (1f - a) * raw.cx
        emaCy = a * emaCy + (1f - a) * raw.cy
        emaW = a * emaW + (1f - a) * raw.width
        emaH = a * emaH + (1f - a) * raw.height
        return raw.copy(cx = emaCx, cy = emaCy, width = emaW, height = emaH)
    }

    fun close() {
        pipeline.close()
        frameHelper.close()
        inferExec.shutdownNow()
    }
}
