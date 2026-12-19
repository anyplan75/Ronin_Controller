package com.anyplan75.phonecam

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * 하드웨어·입력 소스 독립 추적 프레임.
 * Camera2 / NDI 크롭 / 향후 PTZ 영상 모두 이 형태로 넣는다.
 */
data class TrackingFrameInput(
    /** 세운(upright) BGRA/ARGB 비트맵. 호출측이 회전 맞춤. */
    val bitmap: Bitmap,
    /** 원본(세우기 전) 센서 가로. 디버그용. */
    val sourceWidth: Int,
    val sourceHeight: Int,
    /** 센서→화면 upright 회전(도). 이미 반영됐으면 0. */
    val rotationDegrees: Int = 0,
    /** 원본에서 쓸 영역(정규화 0~1). null=전체. 크롭/PTZ 자리. */
    val roiNorm: RectF? = null,
    val timestampMs: Long = System.currentTimeMillis(),
) {
    val width: Int get() = bitmap.width
    val height: Int get() = bitmap.height
    val aspect: Float get() = width.toFloat() / max(1, height).toFloat()
}

/** Letterbox 결과 — 모델 픽셀 ↔ 프레임 정규화 역변환용. */
data class LetterboxResult(
    val bitmap: Bitmap,
    val outSize: Int,
    val contentW: Int,
    val contentH: Int,
    val padX: Int,
    val padY: Int,
    val scale: Float,
    val srcW: Int,
    val srcH: Int,
) {
    /** Letterbox 픽셀 박스 → 원본 프레임 정규화 0~1. */
    fun toFrameNorm(left: Float, top: Float, right: Float, bottom: Float): RectF {
        fun mapX(x: Float): Float {
            val v = (x - padX) / scale / srcW.toFloat()
            return v.coerceIn(0f, 1f)
        }
        fun mapY(y: Float): Float {
            val v = (y - padY) / scale / srcH.toFloat()
            return v.coerceIn(0f, 1f)
        }
        val l = mapX(left)
        val t = mapY(top)
        val r = mapX(right)
        val b = mapY(bottom)
        return RectF(min(l, r), min(t, b), max(l, r), max(t, b))
    }
}

object TrackingLetterbox {
    const val DEFAULT_SIZE = 640

    /** 정사각 letterbox. 비율 유지·검정 패딩. */
    fun pack(src: Bitmap, outSize: Int = DEFAULT_SIZE): LetterboxResult {
        val sw = src.width.coerceAtLeast(1)
        val sh = src.height.coerceAtLeast(1)
        val scale = min(outSize.toFloat() / sw, outSize.toFloat() / sh)
        val cw = max(1, (sw * scale).roundToInt())
        val ch = max(1, (sh * scale).roundToInt())
        val padX = (outSize - cw) / 2
        val padY = (outSize - ch) / 2
        val out = Bitmap.createBitmap(outSize, outSize, Bitmap.Config.ARGB_8888)
        out.eraseColor(Color.BLACK)
        val scaled = Bitmap.createScaledBitmap(src, cw, ch, true)
        Canvas(out).drawBitmap(scaled, padX.toFloat(), padY.toFloat(), Paint(Paint.FILTER_BITMAP_FLAG))
        if (scaled !== src && !scaled.isRecycled) scaled.recycle()
        return LetterboxResult(out, outSize, cw, ch, padX, padY, scale, sw, sh)
    }
}
