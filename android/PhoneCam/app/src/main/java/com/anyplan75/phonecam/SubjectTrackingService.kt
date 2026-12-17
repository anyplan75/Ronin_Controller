package com.anyplan75.phonecam

import android.content.Context
import android.media.Image
import android.os.Handler
import android.os.Looper
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.abs
import kotlin.math.max

/** Camera Vision → TrackingController → BLE. */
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
    private val vision = SubjectVisionTracker()
    private val main = Handler(Looper.getMainLooper())
    private val inferExec = Executors.newSingleThreadExecutor { r ->
        Thread(r, "subject-track-infer").apply { isDaemon = true }
    }
    private val inferBusy = AtomicBoolean(false)

    @Volatile var enabled = false
        private set
    @Volatile var output = SubjectTrackOutput(0f, 0f, SubjectTrackPhase.IDLE, null, 0f, 0f)
        private set
    @Volatile var showDeadzoneGuide = false
    @Volatile var showDebugOverlay = true
    @Volatile private var manualOverride = false
    /** 탭/자동시드 잠금 전엔 stick 금지(ON만으로 위를 보던 문제 · 준 TF75). */
    @Volatile private var stickArmed = false
    @Volatile private var huntHitFrames = 0
    /** 자동 LOCKED 끔 — ON만으로 요·자세 움직이던 문제(준 TF89). */
    private val autoLockAfterHits = Int.MAX_VALUE
    @Volatile private var lastInferMs = 0L
    private var lastProcessMs = 0L
    /** 직전 추적 세우기 각도. 바뀌면 가로 잠금 좌표를 버림. */
    @Volatile private var lastTrackDeg = Int.MIN_VALUE

    private var ble: BleGimbal? = null
    private var ndi: NdiBridge? = null
    var onUi: (() -> Unit)? = null
    /** 세운 추적 영상 가로/세로. 오버레이 박스 비율. */
    val frameAspect: Float get() = vision.frameAspect

    /** Control TCP stick=0이 추적 aim을 덮어쓰지 않게 Host가 조회. */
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
            controller.settings = settings
            controller.start(hunting = true)
            vision.clearLock()
            // 모드 바꾸지 않음. Follow(1)은 OM6/OM7에서 홈이 위로 감(준 2026-12-13).
            // 핸드셰이크 기본 FPV(2) 유지 — stick만으로 추적.
            ble?.setTrackingStick(0f, 0f, 0f)
            // ON 직후 탭 유도용 주황 박스(준 TF80: 박스 하나도 안 보임).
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

    fun toggle() = setEnabled(!enabled)

    /** OFF→ON→LOCKED→OFF. 미잠금 ON이면 현재 박스로 stickArmed. */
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
        vision.region = settings.region
        vision.tapToTrack(x, y)
        controller.start(hunting = false)
        val seed = SubjectTrackRegionBox.seed(x, y, settings.region, androidBoost = true, frameAspect = vision.frameAspect)
        output = SubjectTrackOutput(
            0f,
            0f,
            SubjectTrackPhase.LOCKED,
            SubjectTrackTarget(seed.left, seed.top, seed.right, seed.bottom, true),
            0f,
            0f,
        )
        // 0 stick 먼저( yawFpv 플래그 리셋 ) → 그 다음 FPV(Follow면 roll 요 잠금).
        ble?.setTrackingStick(0f, 0f, 0f)
        ble?.ensureTrackingFpv()
        onUi?.invoke()
    }

    /** 튜닝에서 영역(머리/상반신/몸전체) 바꿀 때 중앙에 미리보기 박스. */
    fun applyRegion(region: SubjectTrackRegion) {
        settings = settings.copy(region = region)
        vision.region = region
        if (!enabled) {
            onUi?.invoke()
            return
        }
        val seed = SubjectTrackRegionBox.seed(0.5f, 0.42f, region, androidBoost = true, frameAspect = vision.frameAspect)
        output = SubjectTrackOutput(
            0f,
            0f,
            if (stickArmed) SubjectTrackPhase.LOCKED else SubjectTrackPhase.HUNTING,
            SubjectTrackTarget(seed.left, seed.top, seed.right, seed.bottom, stickArmed),
            0f,
            0f,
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
        vision.clearLock()
        output = controller.requestStopBurst(SubjectTrackingController.STOP_PACKET_COUNT)
        ble?.setTrackingStick(0f, 0f, 0f)
        ble?.requestTrackingStopBurst(SubjectTrackingController.STOP_PACKET_COUNT)
        finishTrackingRestore()
    }

    /** 추적 종료 공통 — FPV 복구 + OM6/OM7 수평(추적 중 위로 밀린 틸트). */
    private fun finishTrackingRestore() {
        ble?.restoreDriveMode()
        ble?.restoreLevelAfterTrack()
    }

    /**
     * ImageReader 콜백(닫기 전). Bitmap 스냅샷만 카메라 스레드에서 만들고
     * ML Kit는 infer 스레드 — 풀해상도 동기 await로 프레임을 놓치던 회귀 방지.
     */
    fun onCameraFrame(image: Image, rotationDegrees: Int, portrait: Boolean) {
        if (!enabled || manualOverride) return
        if (rotationDegrees != lastTrackDeg) {
            lastTrackDeg = rotationDegrees
            // 가로에서 잡은 박스를 세로에 그대로 두면 빈 곳을 따라감.
            vision.clearLock()
            huntHitFrames = 0
            output = output.copy(target = null)
        }
        val now = System.currentTimeMillis()
        // ~22fps(45ms). 640 다운스케일 후라 예전 18fps보다 여유.
        if (now - lastInferMs < 45L) return
        if (!inferBusy.compareAndSet(false, true)) return
        lastInferMs = now
        val swap = rotationDegrees % 180 != 0
        val uw = if (swap) image.height else image.width
        val uh = if (swap) image.width else image.height
        vision.frameAspect = uw.toFloat() / max(uh, 1).toFloat()
        val bmp = try {
            vision.snapshotForInfer(image, rotationDegrees)
        } catch (_: Exception) {
            null
        }
        if (bmp == null) {
            inferBusy.set(false)
            return
        }
        val zoom = max(1f, ndi?.currentDigitalZoom ?: 1f)
        val region = settings.region
        inferExec.execute {
            try {
                // Vision은 송출과 같은 uprightDeg로 세운 뒤 좌표. 축 스왑하면 세로 오차가 요로 감.
                settings.portraitSwapAxes = false
                settings.frontCamera = false
                @Suppress("UNUSED_VARIABLE")
                val unusedPortrait = portrait
                settings.zoomFactor = zoom
                controller.settings = settings
                vision.region = region
                val det = vision.processBitmap(bmp, rotationDegrees)
                val tNow = System.currentTimeMillis()
                val dt = if (lastProcessMs == 0L) 1.0 / 22.0 else (tNow - lastProcessMs) / 1000.0
                lastProcessMs = tNow
                applyDetection(det, dt, tNow)
            } finally {
                if (!bmp.isRecycled) bmp.recycle()
                inferBusy.set(false)
            }
        }
    }

    private fun applyDetection(det: SubjectVisionTracker.Detection?, dt: Double, now: Long) {
        if (!enabled || manualOverride) return
        // 탐색 중 인식이 이어지면 시드 자동 LOCKED(준 TF85: 주황만·초록 전환 실패).
        if (!stickArmed) {
            if (det != null) {
                huntHitFrames += 1
                if (huntHitFrames >= autoLockAfterHits) {
                    applyLockSeed(det.midX, det.midY)
                }
            } else {
                huntHitFrames = 0
            }
        }
        // 탭 잠금 후 얼굴 유실이어도 시드/잠금 박스로 조준(준: 박스만 있고 안 움직임).
        val lock = vision.lockedRect ?: output.target?.takeIf { stickArmed }
        val aimX = det?.midX ?: lock?.let { (it.left + it.right) * 0.5f }
        val aimY = det?.midY ?: lock?.let { (it.top + it.bottom) * 0.5f }
        val locked = stickArmed && (det != null || lock != null)
        val rect = when {
            det != null -> det.asTarget(locked)
            lock != null && stickArmed -> lock.copy(locked = true)
            else -> null
        }
        val out = controller.update(
            centerX = aimX,
            centerY = aimY,
            rect = rect,
            locked = locked,
            nowMs = now,
            dtSeconds = dt,
            modelKind = ble?.linkedKind ?: OsmoMobileKind.UNKNOWN,
        )
        // 잠금 중 타깃 유실해도 시드/직전 박스·위상 유지(준: 탭 후 박스 증발).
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
            // 추적 가로=팬, 세로=틸트. 요(roll)는 쓰지 않음. 패드 요는 그대로.
            // 요 명령은 −errX. 패드 +팬은 오른쪽이므로 팬 = −yaw(= +errX).
            ble?.setTrackingStick(-out.yaw, out.pitch, 0f)
        }
        main.post { onUi?.invoke() }
    }

    fun close() {
        vision.close()
        inferExec.shutdownNow()
    }
}
