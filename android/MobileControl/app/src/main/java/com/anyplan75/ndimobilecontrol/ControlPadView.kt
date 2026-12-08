package com.anyplan75.ndimobilecontrol

import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.util.AttributeSet
import android.view.MotionEvent
import android.view.View
import kotlin.math.hypot
import kotlin.math.min

/**
 * iOS Control25 레이더 패드: 동심원 눈금 + 스틱. 팬/틸트만(줌은 ZoomFaderView).
 */
class ControlPadView @JvmOverloads constructor(
    context: Context,
    attrs: AttributeSet? = null,
) : View(context, attrs) {
    var onAxes: ((pan: Float, tilt: Float) -> Unit)? = null
    var onDeadman: (() -> Unit)? = null
    var ready: Boolean = false
        set(value) {
            field = value
            invalidate()
        }

    private var pan = 0f
    private var tilt = 0f

    private val bg = Paint().apply { color = 0xFF0D0F12.toInt() }
    private val ring = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = 2f
        color = 0x24FFFFFF
    }
    private val ringOuter = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = 2f
        color = 0x4DFFFFFF
    }
    private val cross = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = 2f
        color = 0x2EFFFFFF
    }
    private val knob = Paint(Paint.ANTI_ALIAS_FLAG)

    override fun onDraw(canvas: Canvas) {
        val w = width.toFloat()
        val h = height.toFloat()
        val r = 16f * resources.displayMetrics.density
        canvas.drawRoundRect(0f, 0f, w, h, r, r, bg)
        val side = min(w, h)
        val circleR = side * 0.46f
        val reach = circleR * 0.78f
        val cx = w / 2f
        val cy = h / 2f
        for (t in floatArrayOf(0.34f, 0.67f, 1f)) {
            canvas.drawCircle(cx, cy, circleR * t, if (t == 1f) ringOuter else ring)
        }
        canvas.drawLine(cx - reach, cy, cx + reach, cy, cross)
        canvas.drawLine(cx, cy - reach, cx, cy + reach, cross)
        knob.color = if (ready) 0xFFEDEFF2.toInt() else 0xFF8A9099.toInt()
        canvas.drawCircle(cx + pan * reach, cy - tilt * reach, 14f, knob)
    }

    override fun onTouchEvent(event: MotionEvent): Boolean {
        val w = width.toFloat()
        val h = height.toFloat()
        val cx = w / 2f
        val cy = h / 2f
        val side = min(w, h)
        val reach = maxOf(1f, side * 0.46f * 0.78f)
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN, MotionEvent.ACTION_MOVE -> {
                val dx = event.x - cx
                val dy = event.y - cy
                val dist = hypot(dx.toDouble(), dy.toDouble()).toFloat()
                val scale = if (dist > reach) reach / dist else 1f
                pan = ((dx * scale) / reach).coerceIn(-1f, 1f)
                tilt = ((-dy * scale) / reach).coerceIn(-1f, 1f)
                onAxes?.invoke(pan, tilt)
                invalidate()
                return true
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                pan = 0f
                tilt = 0f
                onDeadman?.invoke()
                invalidate()
                return true
            }
        }
        return super.onTouchEvent(event)
    }
}
