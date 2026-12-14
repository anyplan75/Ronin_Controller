package com.anyplan75.phonecam

import android.graphics.Bitmap
import android.graphics.Rect
import android.media.Image
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.face.FaceDetection
import com.google.mlkit.vision.face.FaceDetectorOptions
import java.util.concurrent.TimeUnit
import kotlin.math.max
import kotlin.math.min

/**
 * ML Kit Face + Tap-to-Track.
 * 호출측이 ≤480p·15~20fps로 샘플링. 송출 해상도와 분리.
 */
class SubjectVisionTracker {
    data class Detection(
        val left: Float,
        val top: Float,
        val right: Float,
        val bottom: Float,
        val confidence: Float,
        val locked: Boolean,
    ) {
        val midX: Float get() = (left + right) * 0.5f
        val midY: Float get() = (top + bottom) * 0.5f
        fun asTarget(locked: Boolean) = SubjectTrackTarget(left, top, right, bottom, locked)
        fun asBox() = SubjectTrackPicker.Box(left, top, right, bottom, confidence)
    }

    private val detector = FaceDetection.getClient(
        FaceDetectorOptions.Builder()
            .setPerformanceMode(FaceDetectorOptions.PERFORMANCE_MODE_FAST)
            .setLandmarkMode(FaceDetectorOptions.LANDMARK_MODE_NONE)
            .setClassificationMode(FaceDetectorOptions.CLASSIFICATION_MODE_NONE)
            .enableTracking()
            .build(),
    )

    @Volatile var region: SubjectTrackRegion = SubjectTrackRegion.UPPER_BODY

    @Volatile private var tapX: Float? = null
    @Volatile private var tapY: Float? = null
    @Volatile var lockedRect: SubjectTrackTarget? = null
        private set

    fun clearLock() {
        tapX = null
        tapY = null
        lockedRect = null
    }

    fun tapToTrack(nx: Float, ny: Float) {
        val x = nx.coerceIn(0f, 1f)
        val y = ny.coerceIn(0f, 1f)
        tapX = x
        tapY = y
        // 즉시 시드 잠금 — 다음 프레임 전에도 stick/박스가 동작(준: 탭 후 무반응).
        val seedRect = SubjectTrackRegionBox.seed(x, y, region)
        lockedRect = SubjectTrackTarget(seedRect.left, seedRect.top, seedRect.right, seedRect.bottom, true)
    }

    private fun toRegion(d: Detection): Detection {
        val r = SubjectTrackRegionBox.fromDetection(d.left, d.top, d.right, d.bottom, region)
        return Detection(r.left, r.top, r.right, r.bottom, d.confidence, d.locked)
    }

    /** YUV_420_888 Image → 정규화 검출. 실패/없음이면 null. */
    fun process(image: Image, rotationDegrees: Int): Detection? {
        val input = InputImage.fromMediaImage(image, rotationDegrees)
        val faces = try {
            Tasks.await(detector.process(input), 80, TimeUnit.MILLISECONDS)
        } catch (_: Exception) {
            emptyList()
        }
        val w = image.width.coerceAtLeast(1).toFloat()
        val h = image.height.coerceAtLeast(1).toFloat()
        val boxes = faces.mapNotNull { f ->
            val r = f.boundingBox ?: return@mapNotNull null
            Detection(
                left = (r.left / w).coerceIn(0f, 1f),
                top = (r.top / h).coerceIn(0f, 1f),
                right = (r.right / w).coerceIn(0f, 1f),
                bottom = (r.bottom / h).coerceIn(0f, 1f),
                confidence = 0.7f,
                locked = false,
            )
        }
        val pickerBoxes = boxes.map { it.asBox() }

        val tx = tapX
        val ty = tapY
        if (tx != null && ty != null) {
            tapX = null
            tapY = null
            val near = SubjectTrackPicker.nearest(pickerBoxes, tx, ty)
            if (near != null) {
                val d = toRegion(Detection(near.left, near.top, near.right, near.bottom, 0.8f, true))
                lockedRect = d.asTarget(true)
                return d
            }
            // 얼굴 없으면 탭 주변 구역 시드
            val seedRect = SubjectTrackRegionBox.seed(tx, ty, region)
            val seed = Detection(seedRect.left, seedRect.top, seedRect.right, seedRect.bottom, 0.4f, true)
            lockedRect = seed.asTarget(true)
            return seed
        }

        lockedRect?.let { lock ->
            val match = pickerBoxes.maxByOrNull { iou(it, lock) }
            if (match != null && iou(match, lock) > 0.05f) {
                val d = toRegion(Detection(match.left, match.top, match.right, match.bottom, 0.75f, true))
                lockedRect = d.asTarget(true)
                return d
            }
        }

        val auto = SubjectTrackPicker.pickAuto(pickerBoxes) ?: return null
        return toRegion(
            Detection(auto.left, auto.top, auto.right, auto.bottom, auto.scoreHint, lockedRect != null),
        )
    }

    /** 다운스케일 Bitmap 경로(테스트·폴백). */
    fun processBitmap(bmp: Bitmap, rotationDegrees: Int = 0): Detection? {
        val input = InputImage.fromBitmap(bmp, rotationDegrees)
        val faces = try {
            Tasks.await(detector.process(input), 80, TimeUnit.MILLISECONDS)
        } catch (_: Exception) {
            return null
        }
        val w = bmp.width.coerceAtLeast(1).toFloat()
        val h = bmp.height.coerceAtLeast(1).toFloat()
        val boxes = faces.mapNotNull { f ->
            val r: Rect = f.boundingBox ?: return@mapNotNull null
            SubjectTrackPicker.Box(r.left / w, r.top / h, r.right / w, r.bottom / h)
        }
        val pick = SubjectTrackPicker.pickAuto(boxes) ?: return null
        return toRegion(Detection(pick.left, pick.top, pick.right, pick.bottom, 0.7f, false))
    }

    fun close() {
        try {
            detector.close()
        } catch (_: Exception) {
        }
    }

    private fun iou(a: SubjectTrackPicker.Box, b: SubjectTrackTarget): Float {
        val left = max(a.left, b.left)
        val top = max(a.top, b.top)
        val right = min(a.right, b.right)
        val bottom = min(a.bottom, b.bottom)
        val iw = max(0f, right - left)
        val ih = max(0f, bottom - top)
        val inter = iw * ih
        val uni = a.area + (b.right - b.left) * (b.bottom - b.top) - inter
        return if (uni <= 0f) 0f else inter / uni
    }
}
