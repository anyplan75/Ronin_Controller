package com.anyplan75.phonecam

import android.graphics.Bitmap
import android.graphics.RectF
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.face.FaceDetection
import com.google.mlkit.vision.face.FaceDetectorOptions
import com.google.mlkit.vision.pose.Pose
import com.google.mlkit.vision.pose.PoseDetection
import com.google.mlkit.vision.pose.PoseLandmark
import com.google.mlkit.vision.pose.defaults.PoseDetectorOptions
import java.util.concurrent.TimeUnit
import kotlin.math.max
import kotlin.math.min

/**
 * 2단 인식(하드웨어 독립).
 * 1) ML Kit Face ACCURATE → FACE
 * 2) 얼굴 0건일 때만 ML Kit Pose(Lite/STREAM) → POSE
 *    잠금 뒤 얼굴이 120ms 안에 빠지면 자세 인식 없이 HOLD로 두고 다음 장에서 얼굴을 다시 본다.
 * 둘 다 유실 → HOLD(holdMs) → NONE
 * 2차는 폴백 전용. 예외 시 크래시 없이 HOLD/NONE.
 */
class SubjectDetectPipeline {
    var region: SubjectTrackRegion = SubjectTrackRegion.UPPER_BODY
    var holdMs: Long = DEFAULT_HOLD_MS

    private val faceDetector = FaceDetection.getClient(
        FaceDetectorOptions.Builder()
            .setPerformanceMode(FaceDetectorOptions.PERFORMANCE_MODE_ACCURATE)
            .setLandmarkMode(FaceDetectorOptions.LANDMARK_MODE_NONE)
            .setClassificationMode(FaceDetectorOptions.CLASSIFICATION_MODE_NONE)
            .setMinFaceSize(0.03f)
            .enableTracking()
            .build(),
    )

    private val poseDetector = PoseDetection.getClient(
        PoseDetectorOptions.Builder()
            .setDetectorMode(PoseDetectorOptions.STREAM_MODE)
            .build(),
    )

    @Volatile private var lastGood: TargetState? = null
    @Volatile private var lastDebug = TrackInferDebug()
    /** 탭 시드(정규화). 다음 프레임에서 가까운 FACE/POSE에 붙임. */
    @Volatile private var tapX: Float? = null
    @Volatile private var tapY: Float? = null
    /** 잠금 뒤엔 가장 큰 얼굴로 바꾸지 않고, 처음 잡은 대상만 유지. */
    @Volatile var holdLock: Boolean = false
    @Volatile private var lockedFaceId: Int? = null

    val debug: TrackInferDebug get() = lastDebug

    fun clearLock() {
        tapX = null
        tapY = null
        lastGood = null
        holdLock = false
        lockedFaceId = null
    }

    fun tapSeed(nx: Float, ny: Float) {
        tapX = nx.coerceIn(0f, 1f)
        tapY = ny.coerceIn(0f, 1f)
        holdLock = true
        lockedFaceId = null
    }

    /**
     * @return 프레임 정규화 TargetState. 제어기는 이것만 구독.
     */
    fun process(input: TrackingFrameInput): TargetState {
        val t0 = System.currentTimeMillis()
        var letter: LetterboxResult? = null
        return try {
            val cropped = applyRoi(input.bitmap, input.roiNorm)
            letter = TrackingLetterbox.pack(cropped, TrackingLetterbox.DEFAULT_SIZE)
            if (cropped !== input.bitmap && !cropped.isRecycled) cropped.recycle()

            val faceBox = detectFace(letter)
            val last = lastGood
            // 얼굴이 한 장 빠졌다고 바로 자세 인식까지 돌리면 다음 얼굴 확인이 늦다.
            val recentFace = holdLock && last != null && last.source == TargetSource.FACE &&
                input.timestampMs - last.timestampMs <= FACE_RETRY_MS
            val raw = if (faceBox != null) {
                faceBox to TargetSource.FACE
            } else if (recentFace) {
                null
            } else {
                val poseBox = detectPoseSafe(letter)
                val poseOk = poseBox != null && poseNearLock(poseBox)
                if (poseOk) poseBox!! to TargetSource.POSE else null
            }

            val picked = pickWithTap(raw, letter)
            val now = input.timestampMs
            val state = when {
                picked != null -> {
                    val (box, src, conf) = picked
                    val regionBox = toRegionBox(box, src)
                    TargetState(
                        cx = regionBox.centerX(),
                        cy = regionBox.centerY(),
                        width = regionBox.width().coerceAtLeast(0.02f),
                        height = regionBox.height().coerceAtLeast(0.02f),
                        source = src,
                        confidence = conf,
                        timestampMs = now,
                    ).also { lastGood = it }
                }
                else -> holdOrNone(now)
            }
            lastDebug = TrackInferDebug(
                source = state.source,
                confidence = state.confidence,
                inputWidth = input.width,
                inputHeight = input.height,
                inferMs = System.currentTimeMillis() - t0,
            )
            state
        } catch (_: Exception) {
            val now = input.timestampMs
            val held = holdOrNone(now)
            lastDebug = TrackInferDebug(
                source = held.source,
                confidence = held.confidence,
                inputWidth = input.width,
                inputHeight = input.height,
                inferMs = System.currentTimeMillis() - t0,
            )
            held
        } finally {
            letter?.bitmap?.takeIf { !it.isRecycled }?.recycle()
        }
    }

    private fun holdOrNone(now: Long): TargetState {
        val g = lastGood
        return if (g != null && now - g.timestampMs <= holdMs) {
            g.copy(source = TargetSource.HOLD, timestampMs = now)
        } else {
            lastGood = null
            TargetState.none(now)
        }
    }

    private data class RawBox(
        val left: Float,
        val top: Float,
        val right: Float,
        val bottom: Float,
        val conf: Float,
        val trackId: Int? = null,
    ) {
        val cx: Float get() = (left + right) * 0.5f
        val cy: Float get() = (top + bottom) * 0.5f
    }

    private fun detectFace(letter: LetterboxResult): RawBox? {
        val input = InputImage.fromBitmap(letter.bitmap, 0)
        val faces = try {
            Tasks.await(faceDetector.process(input), FACE_TIMEOUT_MS, TimeUnit.MILLISECONDS)
        } catch (_: Exception) {
            emptyList()
        }
        val boxes = faces.mapNotNull { f ->
            val r = f.boundingBox ?: return@mapNotNull null
            val norm = letter.toFrameNorm(r.left.toFloat(), r.top.toFloat(), r.right.toFloat(), r.bottom.toFloat())
            RawBox(norm.left, norm.top, norm.right, norm.bottom, 0.85f, f.trackingId)
        }
        if (boxes.isEmpty()) return null
        val lock = lastGood
        val chosen = if (holdLock && lock != null) {
            val sameId = lockedFaceId?.let { id -> boxes.firstOrNull { it.trackId == id } }
                ?.takeIf {
                    SubjectTrackLock.nearLock(it.cx, it.cy, lock.cx, lock.cy, lock.width, lock.height)
                }
            val near = boxes.filter {
                SubjectTrackLock.nearLock(it.cx, it.cy, lock.cx, lock.cy, lock.width, lock.height)
            }
            sameId ?: near.minByOrNull {
                SubjectTrackLock.centerDistance(it.cx, it.cy, lock.cx, lock.cy)
            }
        } else {
            boxes.maxByOrNull { (it.right - it.left) * (it.bottom - it.top) }
        } ?: return null
        if (holdLock) {
            chosen.trackId?.let { lockedFaceId = it }
        }
        return chosen
    }

    private fun poseNearLock(pose: RawBox): Boolean {
        if (!holdLock) return true
        val lock = lastGood ?: return true
        return SubjectTrackLock.nearLock(pose.cx, pose.cy, lock.cx, lock.cy, lock.width, lock.height)
    }

    /** 폴백 전용. 실패해도 null. */
    private fun detectPoseSafe(letter: LetterboxResult): RawBox? {
        return try {
            val input = InputImage.fromBitmap(letter.bitmap, 0)
            val pose = Tasks.await(poseDetector.process(input), POSE_TIMEOUT_MS, TimeUnit.MILLISECONDS)
            poseToBox(pose, letter)
        } catch (_: Exception) {
            null
        }
    }

    private fun poseToBox(pose: Pose, letter: LetterboxResult): RawBox? {
        val lms = pose.allPoseLandmarks
        if (lms.isEmpty()) return null
        var minX = Float.MAX_VALUE
        var minY = Float.MAX_VALUE
        var maxX = Float.MIN_VALUE
        var maxY = Float.MIN_VALUE
        var n = 0
        var confSum = 0f
        for (lm in lms) {
            if (lm.inFrameLikelihood < 0.35f) continue
            // 얼굴 랜드마크만으로 전신을 잡지 않음 — 몸통·어깨 위주.
            when (lm.landmarkType) {
                PoseLandmark.NOSE,
                PoseLandmark.LEFT_EYE, PoseLandmark.RIGHT_EYE,
                PoseLandmark.LEFT_EAR, PoseLandmark.RIGHT_EAR,
                PoseLandmark.LEFT_MOUTH, PoseLandmark.RIGHT_MOUTH,
                -> continue
            }
            val x = lm.position.x
            val y = lm.position.y
            minX = min(minX, x)
            minY = min(minY, y)
            maxX = max(maxX, x)
            maxY = max(maxY, y)
            confSum += lm.inFrameLikelihood
            n++
        }
        if (n < 4 || maxX <= minX || maxY <= minY) return null
        val norm = letter.toFrameNorm(minX, minY, maxX, maxY)
        // 너무 작은 박스(노이즈) 버림.
        if (norm.width() < 0.04f || norm.height() < 0.06f) return null
        return RawBox(norm.left, norm.top, norm.right, norm.bottom, (confSum / n).coerceIn(0.2f, 0.95f))
    }

    private fun pickWithTap(
        raw: Pair<RawBox, TargetSource>?,
        letter: LetterboxResult,
    ): Triple<RawBox, TargetSource, Float>? {
        val tx = tapX
        val ty = tapY
        if (tx != null && ty != null) {
            tapX = null
            tapY = null
            if (raw != null) {
                val (box, src) = raw
                val cx = (box.left + box.right) * 0.5f
                val cy = (box.top + box.bottom) * 0.5f
                val dist = kotlin.math.sqrt((cx - tx) * (cx - tx) + (cy - ty) * (cy - ty))
                if (dist < 0.45f) {
                    return Triple(box, src, max(box.conf, 0.8f))
                }
            }
            // 탭 근처 시드 — HOLD 시드로 잠금 유지에 쓰임.
            val seed = SubjectTrackRegionBox.seed(tx, ty, region, androidBoost = true, frameAspect = letter.srcW.toFloat() / letter.srcH)
            val seedBox = RawBox(seed.left, seed.top, seed.right, seed.bottom, 0.45f)
            return Triple(seedBox, TargetSource.HOLD, 0.45f)
        }
        return raw?.let { Triple(it.first, it.second, it.first.conf) }
    }

    private fun toRegionBox(box: RawBox, src: TargetSource): RectF {
        return when {
            src == TargetSource.FACE || src == TargetSource.HOLD -> {
                val r = SubjectTrackRegionBox.fromDetection(
                    box.left, box.top, box.right, box.bottom, region,
                )
                RectF(r.left, r.top, r.right, r.bottom)
            }
            else -> {
                // POSE: 이미 몸/상반신에 가깝다 — 얼굴 expand 금지.
                when (region) {
                    SubjectTrackRegion.HEAD -> {
                        val h = SubjectTrackRegionBox.headCrop(
                            box.left, box.top, box.right - box.left, box.bottom - box.top,
                        )
                        RectF(h.left, h.top, h.right, h.bottom)
                    }
                    SubjectTrackRegion.FULL_BODY -> {
                        val r = SubjectTrackRegionBox.withFrameMargin(
                            SubjectTrackRegionBox.Rect(box.left, box.top, box.right, box.bottom),
                        )
                        RectF(r.left, r.top, r.right, r.bottom)
                    }
                    SubjectTrackRegion.UPPER_BODY -> {
                        // 살짝만 패딩.
                        val cx = (box.left + box.right) * 0.5f
                        val cy = (box.top + box.bottom) * 0.5f
                        val w = (box.right - box.left) * 1.12f
                        val h = (box.bottom - box.top) * 1.18f
                        RectF(
                            (cx - w * 0.5f).coerceIn(0f, 1f),
                            (cy - h * 0.5f).coerceIn(0f, 1f),
                            (cx + w * 0.5f).coerceIn(0f, 1f),
                            (cy + h * 0.5f).coerceIn(0f, 1f),
                        )
                    }
                }
            }
        }
    }

    private fun applyRoi(src: Bitmap, roi: RectF?): Bitmap {
        if (roi == null) return src
        val l = (roi.left.coerceIn(0f, 1f) * src.width).roundToIntSafe()
        val t = (roi.top.coerceIn(0f, 1f) * src.height).roundToIntSafe()
        val r = (roi.right.coerceIn(0f, 1f) * src.width).roundToIntSafe()
        val b = (roi.bottom.coerceIn(0f, 1f) * src.height).roundToIntSafe()
        val w = (r - l).coerceAtLeast(2)
        val h = (b - t).coerceAtLeast(2)
        if (w >= src.width - 1 && h >= src.height - 1) return src
        return Bitmap.createBitmap(src, l.coerceAtMost(src.width - 2), t.coerceAtMost(src.height - 2), w, h)
    }

    private fun Float.roundToIntSafe(): Int = (this + 0.5f).toInt()

    fun close() {
        try {
            faceDetector.close()
        } catch (_: Exception) {
        }
        try {
            poseDetector.close()
        } catch (_: Exception) {
        }
    }

    companion object {
        /** 유실 HOLD — 인식↑(350~500). */
        const val DEFAULT_HOLD_MS = 480L
        const val FACE_TIMEOUT_MS = 350L
        const val POSE_TIMEOUT_MS = 280L
        /// 잠금 뒤 얼굴을 잠깐 놓치면 이 시간 동안은 자세 인식 없이 얼굴을 다시 본다.
        const val FACE_RETRY_MS = 120L
    }
}
