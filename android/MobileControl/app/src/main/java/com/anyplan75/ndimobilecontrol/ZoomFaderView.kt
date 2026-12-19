package com.anyplan75.ndimobilecontrol

import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.util.AttributeSet
import android.view.MotionEvent
import android.view.View

/**
 * iOS Control25 줌 페이더: 위 + · 트랙 · 1.0x · 아래 −. 배율 1…6.
 */
class ZoomFaderView @JvmOverloads constructor(
    context: Context,
    attrs: AttributeSet? = null,
) : View(context, attrs) {
    var factor: Float = 1f
        set(value) {
            field = value.coerceIn(1f, 6f)
            invalidate()
        }
    var onFactor: ((Float) -> Unit)? = null
    var onNudge: ((Float) -> Unit)? = null
    /** 손 떼기(PTZ Visca 줌 정지). */
    var onRelease: (() -> Unit)? = null
    var enabledUi: Boolean = true
        set(value) {
            field = value
            invalidate()
        }

    private val dens = resources.displayMetrics.density
    private val canvasBg = Paint().apply { color = 0xFF0D0F12.toInt() }
    private val chip = Paint().apply { color = 0xFF262B35.toInt() }
    private val accent = Paint().apply { color = 0xFF2F80ED.toInt() }
    private val ink = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = 0xFFEDEFF2.toInt()
        textAlign = Paint.Align.CENTER
        isFakeBoldText = true
    }
    private val inkDim = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = 0xFF8A9099.toInt()
        textAlign = Paint.Align.CENTER
        isFakeBoldText = true
    }

    override fun onDraw(canvas: Canvas) {
        val w = width.toFloat()
        val h = height.toFloat()
        val r = 8f * dens
        canvas.drawRoundRect(0f, 0f, w, h, r, r, canvasBg)
        val alpha = if (enabledUi) 255 else 102
        ink.alpha = alpha
        inkDim.alpha = alpha
        accent.alpha = alpha
        chip.alpha = alpha

        inkDim.textSize = 11f * dens
        canvas.drawText("줌", w / 2f, 14f * dens, inkDim)
        ink.textSize = 16f * dens
        canvas.drawText("+", w / 2f, 34f * dens, ink)

        val trackTop = 42f * dens
        val trackBottom = h - 48f * dens
        val trackH = (trackBottom - trackTop).coerceAtLeast(1f)
        val cx = w / 2f
        val trackW = 10f * dens
        canvas.drawRoundRect(cx - trackW / 2, trackTop, cx + trackW / 2, trackBottom, 5f * dens, 5f * dens, chip)
        val t = ((factor - 1f) / 5f).coerceIn(0f, 1f)
        val fillTop = trackBottom - trackH * t
        canvas.drawRoundRect(cx - trackW / 2, fillTop, cx + trackW / 2, trackBottom, 5f * dens, 5f * dens, accent)
        val knob = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = 0xFFEDEFF2.toInt(); this.alpha = alpha }
        canvas.drawCircle(cx, trackTop + trackH * (1 - t), 9f * dens, knob)

        ink.textSize = 11f * dens
        canvas.drawText(String.format("%.1fx", factor), w / 2f, h - 28f * dens, ink)
        ink.textSize = 16f * dens
        canvas.drawText("−", w / 2f, h - 8f * dens, ink)
    }

    override fun onTouchEvent(event: MotionEvent): Boolean {
        if (!enabledUi) return true
        val h = height.toFloat()
        val dens = resources.displayMetrics.density
        val plusBottom = 40f * dens
        val minusTop = h - 40f * dens
        val trackTop = 42f * dens
        val trackBottom = h - 48f * dens
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                when {
                    event.y <= plusBottom -> onNudge?.invoke(0.1f)
                    event.y >= minusTop -> onNudge?.invoke(-0.1f)
                    else -> applyY(event.y, trackTop, trackBottom)
                }
                return true
            }
            MotionEvent.ACTION_MOVE -> {
                if (event.y > plusBottom && event.y < minusTop) {
                    applyY(event.y, trackTop, trackBottom)
                }
                return true
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                onRelease?.invoke()
                return true
            }
        }
        return super.onTouchEvent(event)
    }

    private fun applyY(y: Float, top: Float, bottom: Float) {
        val trackH = (bottom - top).coerceAtLeast(1f)
        val clamped = y.coerceIn(top, bottom)
        val ratio = 1f - (clamped - top) / trackH
        factor = 1f + ratio * 5f
        onFactor?.invoke(factor)
        invalidate()
    }
}
