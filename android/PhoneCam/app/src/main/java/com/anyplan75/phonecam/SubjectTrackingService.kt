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
    /** 탭으로 잠그기 전엔 stick 금지(ON만으로 위를 보던 문제 · 준 TF75). */
    @Volatile private var stickArmed = false
    @Volatile private var lastInferMs = 0L
    private var lastProcessMs = 0L

    private var ble: BleGimbal? = null
    private var ndi: NdiBridge? = null
    var onUi: (() -> Unit)? = null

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
            controller.settings = settings
            controller.start(hunting = true)
            vision.clearLock()
            // 모드 바꾸지 않음. Follow(1)은 OM6/OM7에서 홈이 위로 감(준 2026-12-13).
            // 핸드셰이크 기본 FPV(2) 유지 — stick만으로 추적.
            ble?.setStick(0f, 0f, 0f)
            // ON 직후 탭 유도용 주황 박스(준 TF80: 박스 하나도 안 보임).
            val guide = SubjectTrackRegionBox.seed(0.5f, 0.42f, settings.region)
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

    fun applyRemote(on: Boolean) = setEnabled(on)

    fun tap(nx: Float, ny: Float) {
        if (!enabled) return
        stickArmed = true
        vision.region = settings.region
        vision.tapToTrack(nx, ny)
        // 탭마다 컨트롤러 재시작 — STOPPING/유실 잔여 상태 제거.
        controller.start(hunting = false)
        // 탭 즉시 구역 박스 표시(다음 프레임 감지 전).
        val seed = SubjectTrackRegionBox.seed(nx, ny, settings.region)
        output = SubjectTrackOutput(
            0f,
            0f,
            SubjectTrackPhase.LOCKED,
            SubjectTrackTarget(seed.left, seed.top, seed.right, seed.bottom, true),
            0f,
            0f,
        )
        ble?.setStick(0f, 0f, 0f)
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
        val seed = SubjectTrackRegionBox.seed(0.5f, 0.42f, region)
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
        vision.clearLock()
        output = controller.requestStopBurst(SubjectTrackingController.STOP_PACKET_COUNT)
        ble?.setStick(0f, 0f, 0f)
        ble?.requestTrackingStopBurst(SubjectTrackingController.STOP_PACKET_COUNT)
        finishTrackingRestore()
    }

    /** 추적 종료 공통 — FPV 복구 + OM6/OM7 수평(추적 중 위로 밀린 틸트). */
    private fun finishTrackingRestore() {
        ble?.restoreDriveMode()
        ble?.restoreLevelAfterTrack()
    }

    /**
     * ImageReader 콜백에서 호출(닫기 전). 바쁨/쓰로틀이면 즉시 return.
     * ML Kit는 별도 스레드 — Image는 여기서 닫히므로 Bitmap 스냅샷 대신
     * MediaImage를 동기 짧은 타임아웃으로 처리(사양 ≤18fps).
     */
    fun onCameraFrame(image: Image, rotationDegrees: Int, portrait: Boolean) {
        if (!enabled || manualOverride) return
        val now = System.currentTimeMillis()
        if (now - lastInferMs < 55L) return // ~18fps
        if (!inferBusy.compareAndSet(false, true)) return
        lastInferMs = now
        try {
            settings.portraitSwapAxes = portrait
            settings.frontCamera = false
            settings.zoomFactor = max(1f, ndi?.currentDigitalZoom ?: 1f)
            controller.settings = settings
            vision.region = settings.region

            val det = vision.process(image, rotationDegrees)
            val dt = if (lastProcessMs == 0L) 1.0 / 18.0 else (now - lastProcessMs) / 1000.0
            lastProcessMs = now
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
                ble?.setStick(0f, 0f, 0f)
            } else {
                ble?.setStick(out.yaw, out.pitch, 0f)
            }
            main.post { onUi?.invoke() }
        } finally {
            inferBusy.set(false)
        }
    }

    fun close() {
        vision.close()
        inferExec.shutdownNow()
    }
}
