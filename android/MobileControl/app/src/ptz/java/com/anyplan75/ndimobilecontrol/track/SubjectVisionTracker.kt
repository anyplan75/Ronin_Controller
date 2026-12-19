package com.anyplan75.ndimobilecontrol.track

import android.graphics.Bitmap
import android.graphics.ImageFormat
import android.graphics.Matrix
import android.graphics.Rect
import android.graphics.YuvImage
import android.media.Image
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.face.FaceDetection
import com.google.mlkit.vision.face.FaceDetectorOptions
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.util.concurrent.TimeUnit
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * ML Kit Face + Tap-to-Track.
 * 박스는 **세운(upright) 영상** 정규화 — 미리보기·탭과 같은 좌표계(준 TF90 탭 어긋남).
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
            // ACCURATE + 여유 타임아웃 — FAST는 iOS 대비 인식↓(준 TF90).
            .setPerformanceMode(FaceDetectorOptions.PERFORMANCE_MODE_ACCURATE)
            .setLandmarkMode(FaceDetectorOptions.LANDMARK_MODE_NONE)
            .setClassificationMode(FaceDetectorOptions.CLASSIFICATION_MODE_NONE)
            .setMinFaceSize(0.04f)
            .enableTracking()
            .build(),
    )

    @Volatile var region: SubjectTrackRegion = SubjectTrackRegion.UPPER_BODY
    /** 세운 추적 영상 가로/세로. 시드 박스 픽셀 비율용. */
    @Volatile var frameAspect: Float = SubjectTrackRegionBox.LANDSCAPE_ASPECT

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
        val seedRect = SubjectTrackRegionBox.seed(x, y, region, frameAspect = frameAspect)
        lockedRect = SubjectTrackTarget(seedRect.left, seedRect.top, seedRect.right, seedRect.bottom, true)
    }

    private fun toRegion(d: Detection): Detection {
        val r = SubjectTrackRegionBox.fromDetection(d.left, d.top, d.right, d.bottom, region, frameAspect)
        return Detection(r.left, r.top, r.right, r.bottom, d.confidence, d.locked)
    }

    /**
     * ImageReader 스레드에서 호출. Image는 반환 전에 닫히므로
     * 여기서 640 긴 변 Bitmap으로 복사한 뒤 [processBitmap]에 넘긴다.
     */
    fun snapshotForInfer(image: Image, rotationDegrees: Int): Bitmap? {
        return yuvToScaledBitmap(image, TARGET_LONG_EDGE) ?: return null
    }

    /** YUV_420_888 Image → 정규화 검출. 실패/없음이면 null. */
    fun process(image: Image, rotationDegrees: Int): Detection? {
        val bmp = snapshotForInfer(image, rotationDegrees) ?: return null
        return try {
            processBitmap(bmp, rotationDegrees)
        } finally {
            if (!bmp.isRecycled) bmp.recycle()
        }
    }

    /** 다운스케일 Bitmap 경로(비동기 infer·테스트). */
    fun processBitmap(bmp: Bitmap, rotationDegrees: Int = 0): Detection? {
        // 센서 버퍼를 세운 뒤 rotation=0으로 돌림 — 박스·탭·오버레이가 같은 UI 좌표.
        val upright = ensureUpright(bmp, rotationDegrees)
        val owned = upright !== bmp
        try {
            return processUpright(upright)
        } finally {
            if (owned && !upright.isRecycled) upright.recycle()
        }
    }

    private fun processUpright(bmp: Bitmap): Detection? {
        val input = InputImage.fromBitmap(bmp, 0)
        val faces = try {
            Tasks.await(detector.process(input), DETECT_TIMEOUT_MS, TimeUnit.MILLISECONDS)
        } catch (_: Exception) {
            emptyList()
        }
        val w = bmp.width.coerceAtLeast(1).toFloat()
        val h = bmp.height.coerceAtLeast(1).toFloat()
        val boxes = faces.mapNotNull { f ->
            val r = f.boundingBox ?: return@mapNotNull null
            Detection(
                left = (r.left / w).coerceIn(0f, 1f),
                top = (r.top / h).coerceIn(0f, 1f),
                right = (r.right / w).coerceIn(0f, 1f),
                bottom = (r.bottom / h).coerceIn(0f, 1f),
                confidence = 0.75f,
                locked = false,
            )
        }
        val pickerBoxes = boxes.map { it.asBox() }

        val tx = tapX
        val ty = tapY
        if (tx != null && ty != null) {
            tapX = null
            tapY = null
            // iOS 0.35보다 넓게(0.45) — Android 탭 히트·원거리 얼굴.
            val near = SubjectTrackPicker.nearest(pickerBoxes, tx, ty, maxDist = 0.45f)
            if (near != null) {
                val d = toRegion(Detection(near.left, near.top, near.right, near.bottom, 0.85f, true))
                lockedRect = d.asTarget(true)
                return d
            }
            // 얼굴 없으면 탭 주변 구역 시드(Android 시드는 iOS보다 한 단계 큼).
            val seedRect = SubjectTrackRegionBox.seed(tx, ty, region, androidBoost = true, frameAspect = frameAspect)
            val seed = Detection(seedRect.left, seedRect.top, seedRect.right, seedRect.bottom, 0.45f, true)
            lockedRect = seed.asTarget(true)
            return seed
        }

        lockedRect?.let { lock ->
            val match = pickerBoxes.maxByOrNull { iou(it, lock) }
            // iOS 0.05 → Android 0.03(재획득 완화).
            if (match != null && iou(match, lock) > 0.03f) {
                val d = toRegion(Detection(match.left, match.top, match.right, match.bottom, 0.8f, true))
                lockedRect = d.asTarget(true)
                return d
            }
        }

        val auto = SubjectTrackPicker.pickAuto(pickerBoxes) ?: return null
        return toRegion(
            Detection(auto.left, auto.top, auto.right, auto.bottom, auto.scoreHint, lockedRect != null),
        )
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

    companion object {
        /** Vision 입력 긴 변(iOS 480보다 약간 크게 — Android ML Kit 정밀도). */
        const val TARGET_LONG_EDGE = 640
        /** ACCURATE가 150ms에 자주 타임아웃 → 인식↓. */
        const val DETECT_TIMEOUT_MS = 350L

        /** 센서 버퍼 → 송출·화면과 같은 각도로 세운 Bitmap. rotationDegrees는 (센서−화면회전). */
        fun ensureUpright(src: Bitmap, rotationDegrees: Int): Bitmap {
            val deg = ((rotationDegrees % 360) + 360) % 360
            if (deg == 0) return src
            val m = Matrix().apply { postRotate(deg.toFloat()) }
            return Bitmap.createBitmap(src, 0, 0, src.width, src.height, m, true)
        }

        /** YUV_420_888 → JPEG → 스케일 Bitmap. 실패 시 null. */
        fun yuvToScaledBitmap(image: Image, longEdge: Int): Bitmap? {
            if (image.format != ImageFormat.YUV_420_888) return null
            val w = image.width
            val h = image.height
            if (w <= 0 || h <= 0) return null
            val nv21 = yuv420ToNv21(image) ?: return null
            val yuv = YuvImage(nv21, ImageFormat.NV21, w, h, null)
            val baos = ByteArrayOutputStream()
            if (!yuv.compressToJpeg(Rect(0, 0, w, h), 85, baos)) return null
            val full = android.graphics.BitmapFactory.decodeByteArray(baos.toByteArray(), 0, baos.size())
                ?: return null
            val long = max(full.width, full.height)
            if (long <= longEdge) return full
            val scale = longEdge.toFloat() / long.toFloat()
            val nw = max(2, (full.width * scale).roundToInt() / 2 * 2)
            val nh = max(2, (full.height * scale).roundToInt() / 2 * 2)
            val scaled = Bitmap.createScaledBitmap(full, nw, nh, true)
            if (scaled !== full) full.recycle()
            return scaled
        }

        private fun yuv420ToNv21(image: Image): ByteArray? {
            val yPlane = image.planes.getOrNull(0) ?: return null
            val uPlane = image.planes.getOrNull(1) ?: return null
            val vPlane = image.planes.getOrNull(2) ?: return null
            val width = image.width
            val height = image.height
            val ySize = width * height
            val out = ByteArray(ySize + ySize / 2)
            copyPlane(yPlane.buffer, yPlane.rowStride, yPlane.pixelStride, width, height, out, 0)
            // NV21 = YYYY + VUVU…
            val chromaHeight = height / 2
            val chromaWidth = width / 2
            var offset = ySize
            val vBuf = vPlane.buffer
            val uBuf = uPlane.buffer
            val vRow = vPlane.rowStride
            val uRow = uPlane.rowStride
            val vPix = vPlane.pixelStride
            val uPix = uPlane.pixelStride
            for (row in 0 until chromaHeight) {
                for (col in 0 until chromaWidth) {
                    val vIndex = row * vRow + col * vPix
                    val uIndex = row * uRow + col * uPix
                    out[offset++] = vBuf.get(vIndex)
                    out[offset++] = uBuf.get(uIndex)
                }
            }
            return out
        }

        private fun copyPlane(
            buf: ByteBuffer,
            rowStride: Int,
            pixelStride: Int,
            width: Int,
            height: Int,
            out: ByteArray,
            offset: Int,
        ) {
            val row = ByteArray(rowStride)
            var dst = offset
            for (y in 0 until height) {
                buf.position(y * rowStride)
                buf.get(row, 0, min(rowStride, buf.remaining()))
                if (pixelStride == 1) {
                    System.arraycopy(row, 0, out, dst, width)
                    dst += width
                } else {
                    var sx = 0
                    for (x in 0 until width) {
                        out[dst++] = row[sx]
                        sx += pixelStride
                    }
                }
            }
        }
    }
}
