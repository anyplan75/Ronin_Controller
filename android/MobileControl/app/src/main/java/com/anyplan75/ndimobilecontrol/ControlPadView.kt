package com.anyplan75.ndimobilecontrol

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.util.AttributeSet
import android.view.MotionEvent
import android.view.View
import kotlin.math.hypot
import kotlin.math.min

/**
 * iOS Control24 패드: 원 지름 = min(w,h)×2/3 (확대 금지).
 * 원 안=팬/틸트, 원 밖 모서리=줌/요. 남은 사각 버튼은 상위 FrameLayout이 선점.
 */
class ControlPadView @JvmOverloads constructor(
    context: Context,
    attrs: AttributeSet? = null,
) : View(context, attrs) {
    enum class Corner { ZOOM_IN, ZOOM_OUT, YAW_LEFT, YAW_RIGHT }

    var onAxes: ((pan: Float, tilt: Float, yaw: Float, zoom: Float) -> Unit)? = null
    var onDeadman: (() -> Unit)? = null

    private var pan = 0f
    private var tilt = 0f
    private var yaw = 0f
    private var zoom = 0f
    private var cornerHold: Corner? = null
    private var inCircleGesture = false

    private val bg = Paint().apply { color = 0x73000000 }
    private val ring = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = 3f
        color = 0x38FFFFFF
    }
    private val cross = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = 2f
        color = 0x1AFFFFFF
    }
    private val knob = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = 0xEBFFFFFF.toInt() }
    private val mark = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        textAlign = Paint.Align.CENTER
        textSize = 26f
        isFakeBoldText = true
    }
    private val markBg = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = 0x66000000 }

    override fun onDraw(canvas: Canvas) {
        val w = width.toFloat()
        val h = height.toFloat()
        canvas.drawRoundRect(0f, 0f, w, h, 16f, 16f, bg)
        val r = min(w, h) / 3f
        val cx = w / 2f
        val cy = h / 2f
        val reach = r * 0.82f
        canvas.drawCircle(cx, cy, r, ring)
        canvas.drawLine(cx - reach, cy, cx + reach, cy, cross)
        canvas.drawLine(cx, cy - reach, cx, cy + reach, cross)

        fun markAt(text: String, x: Float, y: Float, active: Boolean) {
            canvas.drawCircle(x, y, 18f, markBg)
            mark.color = if (active) Color.CYAN else 0xC7FFFFFF.toInt()
            canvas.drawText(text, x, y + 8f, mark)
        }
        markAt("＋", 24f, 22f, cornerHold == Corner.ZOOM_IN)
        markAt("−", w - 24f, 22f, cornerHold == Corner.ZOOM_OUT)
        markAt("↺", 24f, h - 22f, cornerHold == Corner.YAW_LEFT)
        markAt("↻", w - 24f, h - 22f, cornerHold == Corner.YAW_RIGHT)

        canvas.drawCircle(cx + pan * reach, cy - tilt * reach, 18f, knob)
    }

    override fun onTouchEvent(event: MotionEvent): Boolean {
        val w = width.toFloat()
        val h = height.toFloat()
        val cx = w / 2f
        val cy = h / 2f
        val r = min(w, h) / 3f
        val reach = r * 0.82f.coerceAtLeast(1f)
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                val dx = event.x - cx
                val dy = event.y - cy
                inCircleGesture = hypot(dx.toDouble(), dy.toDouble()) <= r
                if (inCircleGesture) {
                    cornerHold = null
                    yaw = 0f
                    zoom = 0f
                    pan = (dx / reach).coerceIn(-1f, 1f)
                    tilt = (-dy / reach).coerceIn(-1f, 1f)
                } else {
                    pan = 0f
                    tilt = 0f
                    applyCorner(cornerAt(event.x, event.y, cx, cy, r, w, h))
                }
                emit()
                invalidate()
                return true
            }
            MotionEvent.ACTION_MOVE -> {
                if (inCircleGesture) {
                    val dx = event.x - cx
                    val dy = event.y - cy
                    pan = (dx / reach).coerceIn(-1f, 1f)
                    tilt = (-dy / reach).coerceIn(-1f, 1f)
                    yaw = 0f
                    zoom = 0f
                    cornerHold = null
                } else {
                    pan = 0f
                    tilt = 0f
                    applyCorner(cornerAt(event.x, event.y, cx, cy, r, w, h) ?: cornerHold)
                }
                emit()
                invalidate()
                return true
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                pan = 0f
                tilt = 0f
                yaw = 0f
                zoom = 0f
                cornerHold = null
                inCircleGesture = false
                onDeadman?.invoke()
                invalidate()
                return true
            }
        }
        return super.onTouchEvent(event)
    }

    private fun cornerAt(
        x: Float,
        y: Float,
        cx: Float,
        cy: Float,
        r: Float,
        w: Float,
        h: Float,
    ): Corner? {
        val dx = x - cx
        val dy = y - cy
        if (hypot(dx.toDouble(), dy.toDouble()) <= r) return null
        val edgeX = min(x, w - x)
        val edgeY = min(y, h - y)
        if (edgeX > 56f && edgeY > 40f) return null
        val left = x < cx
        val top = y < cy
        return when {
            top && left -> Corner.ZOOM_IN
            top && !left -> Corner.ZOOM_OUT
            !top && left -> Corner.YAW_LEFT
            else -> Corner.YAW_RIGHT
        }
    }

    private fun applyCorner(hit: Corner?) {
        cornerHold = hit
        when (hit) {
            Corner.ZOOM_IN -> { zoom = 1f; yaw = 0f }
            Corner.ZOOM_OUT -> { zoom = -1f; yaw = 0f }
            Corner.YAW_LEFT -> { yaw = -1f; zoom = 0f }
            Corner.YAW_RIGHT -> { yaw = 1f; zoom = 0f }
            null -> { yaw = 0f; zoom = 0f }
        }
    }

    private fun emit() {
        onAxes?.invoke(pan, tilt, yaw, zoom)
    }
}
