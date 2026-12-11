package com.anyplan75.ndimobilecontrol

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.util.AttributeSet
import android.view.MotionEvent
import android.view.View
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min

/**
 * Control25 레이더 원 + leftover.
 * 원 안=팬/틸트 · 위 모서리=요 회전 · 아래 모서리=팬 화살표(큼).
 * 피사체 추적은 하단 바(속도|추적|홈|REC·PHOTO) — 원과 겹치지 않음.
 * 세로 줌은 ZoomFaderView.
 */
class ControlPadView @JvmOverloads constructor(
    context: Context,
    attrs: AttributeSet? = null,
) : View(context, attrs) {
    enum class Corner { YAW_LEFT, YAW_RIGHT, PAN_LEFT, PAN_RIGHT }
    enum class Strip { YAW }

    var onAxes: ((pan: Float, tilt: Float, yaw: Float, zoom: Float) -> Unit)? = null
    var onDeadman: (() -> Unit)? = null
    var onTrackTap: (() -> Unit)? = null
    /** false면 원 아래 추적 버튼을 그리지 않음(하단 바로 이동). */
    var showTrackButton: Boolean = false
        set(value) {
            field = value
            invalidate()
        }
    var trackingOn: Boolean = false
        set(value) {
            field = value
            invalidate()
        }
    var trackEnabled: Boolean = true
        set(value) {
            field = value
            invalidate()
        }

    private var pan = 0f
    private var tilt = 0f
    private var yaw = 0f
    private var zoom = 0f
    private var cornerHold: Corner? = null
    private var stripHold: Strip? = null
    private var inCircleGesture = false
    private val trackRect = RectF()

    private val dens = resources.displayMetrics.density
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
        isFakeBoldText = true
        textSize = 19f * dens // 28의 ⅔ ≈ 19
    }
    private val stripPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        textAlign = Paint.Align.CENTER
        textSize = 26f
        isFakeBoldText = true
    }
    private val trackBg = Paint(Paint.ANTI_ALIAS_FLAG)
    private val trackText = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        textAlign = Paint.Align.CENTER
        textSize = 12f * dens
        isFakeBoldText = true
    }

    override fun onDraw(canvas: Canvas) {
        val w = width.toFloat()
        val h = height.toFloat()
        canvas.drawRoundRect(0f, 0f, w, h, 20f, 20f, bg)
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
            mark.color = if (active) Color.CYAN else 0x8CFFFFFF.toInt()
            canvas.drawText(text, x, y, mark)
        }
        // 요: 돌리는 아이콘(↺/↻). 팬: 큰 화살표. 같은 textSize.
        markAt("↺", w * 0.08f, h * 0.12f, cornerHold == Corner.YAW_LEFT)
        markAt("↻", w * 0.92f, h * 0.12f, cornerHold == Corner.YAW_RIGHT)
        markAt("◀", w * 0.08f, h * 0.94f, cornerHold == Corner.PAN_LEFT)
        markAt("▶", w * 0.92f, h * 0.94f, cornerHold == Corner.PAN_RIGHT)

        val topLeftover = max(0f, cy - r)
        stripPaint.color = if (stripHold == Strip.YAW) Color.CYAN else 0x59FFFFFF
        canvas.drawText("요", cx, max(28f, topLeftover * 0.65f), stripPaint)

        if (showTrackButton) {
            val trackY = min(h - 18f * dens, cy + r + max(16f * dens, (h - cy - r) * 0.45f))
            val tw = 110f * dens
            val th = 26f * dens
            trackRect.set(cx - tw / 2, trackY - th / 2, cx + tw / 2, trackY + th / 2)
            trackBg.color = if (trackingOn) 0xFF2E9E61.toInt() else 0x1AFFFFFF
            trackBg.alpha = if (trackEnabled) 255 else 102
            canvas.drawRoundRect(trackRect, 8f * dens, 8f * dens, trackBg)
            trackText.color = if (trackingOn) Color.WHITE else 0xEDEFF2
            trackText.alpha = if (trackEnabled) 255 else 102
            canvas.drawText("피사체 추적", cx, trackY + 4f * dens, trackText)
        } else {
            trackRect.setEmpty()
        }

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
                if (trackEnabled && trackRect.contains(event.x, event.y)) {
                    onTrackTap?.invoke()
                    invalidate()
                    return true
                }
                val dx = event.x - cx
                val dy = event.y - cy
                inCircleGesture = hypot(dx.toDouble(), dy.toDouble()) <= r
                if (inCircleGesture) {
                    cornerHold = null
                    stripHold = null
                    yaw = 0f
                    zoom = 0f
                    // 원 안으로 정규화 — 대각에서 한 축만 포화되지 않게(iOS stickReach와 동일).
                    val dist = hypot(dx.toDouble(), dy.toDouble()).toFloat()
                    val scale = if (dist > reach && reach > 0f) reach / dist else 1f
                    pan = ((dx * scale) / reach).coerceIn(-1f, 1f)
                    tilt = ((-dy * scale) / reach).coerceIn(-1f, 1f)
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
                    val dist = hypot(dx.toDouble(), dy.toDouble()).toFloat()
                    val scale = if (dist > reach && reach > 0f) reach / dist else 1f
                    pan = ((dx * scale) / reach).coerceIn(-1f, 1f)
                    tilt = ((-dy * scale) / reach).coerceIn(-1f, 1f)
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
            tilt = 0f
            applyCorner(hit)
            return
        }
        // 아래 leftover = 추적 버튼 영역
        if (y >= cy) {
            cornerHold = null
            stripHold = null
            return
        }
        cornerHold = null
        zoom = 0f
        tilt = 0f
        val nx = ((x - cx) / max(w * 0.5f, 1f)).coerceIn(-1f, 1f)
        stripHold = Strip.YAW
        yaw = nx
        pan = 0f
    }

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
            top && left -> Corner.YAW_LEFT
            top && right -> Corner.YAW_RIGHT
            bottom && left -> Corner.PAN_LEFT
            bottom && right -> Corner.PAN_RIGHT
            else -> null
        }
    }

    private fun applyCorner(hit: Corner?) {
        cornerHold = hit
        when (hit) {
            Corner.YAW_LEFT -> { yaw = -1f; pan = 0f; zoom = 0f }
            Corner.YAW_RIGHT -> { yaw = 1f; pan = 0f; zoom = 0f }
            Corner.PAN_LEFT -> { pan = -1f; yaw = 0f; zoom = 0f }
            Corner.PAN_RIGHT -> { pan = 1f; yaw = 0f; zoom = 0f }
            null -> { yaw = 0f; pan = 0f; zoom = 0f }
        }
    }

    private fun emit() {
        onAxes?.invoke(pan, tilt, yaw, zoom)
    }
}
