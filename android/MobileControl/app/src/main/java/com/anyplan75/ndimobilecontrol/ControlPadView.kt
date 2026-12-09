package com.anyplan75.ndimobilecontrol

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.util.AttributeSet
import android.view.MotionEvent
import android.view.View
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min

/**
 * Control25 레이더 원 + leftover.
 * 원 안=팬/틸트 · 모서리 줌±/요 L/R · 원 밖 위 띠=요 · 아래 띠=팬.
 * 세로 줌 페이더는 ZoomFaderView(옆).
 */
class ControlPadView @JvmOverloads constructor(
    context: Context,
    attrs: AttributeSet? = null,
) : View(context, attrs) {
    enum class Corner { ZOOM_IN, ZOOM_OUT, YAW_LEFT, YAW_RIGHT }
    enum class Strip { YAW, PAN }

    var onAxes: ((pan: Float, tilt: Float, yaw: Float, zoom: Float) -> Unit)? = null
    var onDeadman: (() -> Unit)? = null

    private var pan = 0f
    private var tilt = 0f
    private var yaw = 0f
    private var zoom = 0f
    private var cornerHold: Corner? = null
    private var stripHold: Strip? = null
    private var inCircleGesture = false

    private val bg = Paint().apply { color = 0x73000000 }
    private val ring = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = 2f
        color = 0x24FFFFFF
    }
    private val ringOuter = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = 3f
        color = 0x4DFFFFFF
    }
    private val cross = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = 2f
        color = 0x2EFFFFFF
    }
    private val knob = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = 0xEBFFFFFF.toInt() }
    private val mark = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        textAlign = Paint.Align.CENTER
        textSize = 28f
        isFakeBoldText = true
    }
    private val stripPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        textAlign = Paint.Align.CENTER
        textSize = 26f
        isFakeBoldText = true
    }

    override fun onDraw(canvas: Canvas) {
        val w = width.toFloat()
        val h = height.toFloat()
        canvas.drawRoundRect(0f, 0f, w, h, 20f, 20f, bg)
        // Control25: 원 = min×0.46 → leftover 띠 공간 확보.
        val r = min(w, h) * 0.46f
        val cx = w / 2f
        val cy = h / 2f
        val reach = r * 0.78f
        for (t in floatArrayOf(0.33f, 0.66f, 1f)) {
            canvas.drawCircle(cx, cy, r * t, if (t == 1f) ringOuter else ring)
        }
        canvas.drawLine(cx - reach, cy, cx + reach, cy, cross)
        canvas.drawLine(cx, cy - reach, cx, cy + reach, cross)

        fun markAt(text: String, x: Float, y: Float, active: Boolean) {
            mark.color = if (active) Color.CYAN else 0x66FFFFFF
            canvas.drawText(text, x, y, mark)
        }
        markAt("＋", w * 0.07f, h * 0.12f, cornerHold == Corner.ZOOM_IN)
        markAt("−", w * 0.93f, h * 0.12f, cornerHold == Corner.ZOOM_OUT)
        markAt("◀", w * 0.07f, h * 0.94f, cornerHold == Corner.YAW_LEFT)
        markAt("▶", w * 0.93f, h * 0.94f, cornerHold == Corner.YAW_RIGHT)

        val topLeftover = max(0f, cy - r)
        val botLeftover = max(0f, h - (cy + r))
        stripPaint.color = if (stripHold == Strip.YAW) Color.CYAN else 0x59FFFFFF
        canvas.drawText("요", cx, max(28f, topLeftover * 0.65f), stripPaint)
        stripPaint.color = if (stripHold == Strip.PAN) Color.CYAN else 0x59FFFFFF
        canvas.drawText("팬", cx, min(h - 12f, cy + r + max(24f, botLeftover * 0.55f)), stripPaint)

        canvas.drawCircle(cx + pan * reach, cy - tilt * reach, 22f, knob)
    }

    override fun onTouchEvent(event: MotionEvent): Boolean {
        val w = width.toFloat()
        val h = height.toFloat()
        val cx = w / 2f
        val cy = h / 2f
        val r = min(w, h) * 0.46f
        val reach = max(1f, r * 0.78f)
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                val dx = event.x - cx
                val dy = event.y - cy
                inCircleGesture = hypot(dx.toDouble(), dy.toDouble()) <= r
                if (inCircleGesture) {
                    cornerHold = null
                    stripHold = null
                    yaw = 0f
                    zoom = 0f
                    pan = (dx / reach).coerceIn(-1f, 1f)
                    tilt = (-dy / reach).coerceIn(-1f, 1f)
                } else {
                    applyOutside(event.x, event.y, w, h, cx, cy, r)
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
                    stripHold = null
                } else {
                    applyOutside(event.x, event.y, w, h, cx, cy, r)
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
                stripHold = null
                inCircleGesture = false
                onDeadman?.invoke()
                invalidate()
                return true
            }
        }
        return super.onTouchEvent(event)
    }

    private fun applyOutside(x: Float, y: Float, w: Float, h: Float, cx: Float, cy: Float, r: Float) {
        val hit = cornerAt(x, y, w, h, cx, cy, r)
        if (hit != null) {
            stripHold = null
            pan = 0f
            tilt = 0f
            applyCorner(hit)
            return
        }
        cornerHold = null
        zoom = 0f
        tilt = 0f
        val nx = ((x - cx) / max(w * 0.5f, 1f)).coerceIn(-1f, 1f)
        if (y < cy) {
            stripHold = Strip.YAW
            yaw = nx
            pan = 0f
        } else {
            stripHold = Strip.PAN
            pan = nx
            yaw = 0f
        }
    }

    /** 원 밖·모서리 inset만 줌/요. 가운데 위·아래 띠는 leftover. */
    private fun cornerAt(x: Float, y: Float, w: Float, h: Float, cx: Float, cy: Float, r: Float): Corner? {
        val dx = x - cx
        val dy = y - cy
        if (hypot(dx.toDouble(), dy.toDouble()) <= r) return null
        val insetX = w * 0.22f
        val insetY = h * 0.22f
        val left = x <= insetX
        val right = x >= w - insetX
        val top = y <= insetY
        val bottom = y >= h - insetY
        return when {
            top && left -> Corner.ZOOM_IN
            top && right -> Corner.ZOOM_OUT
            bottom && left -> Corner.YAW_LEFT
            bottom && right -> Corner.YAW_RIGHT
            else -> null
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
