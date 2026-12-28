package com.anyplan75.smartcontrolgopro

import android.content.Context
import android.content.res.ColorStateList
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.os.Build
import android.text.TextUtils
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.Window
import android.view.WindowInsets
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView
import kotlin.math.roundToInt

const val MATCH = ViewGroup.LayoutParams.MATCH_PARENT
const val WRAP = ViewGroup.LayoutParams.WRAP_CONTENT

fun Context.dp(value: Int) = (value * resources.displayMetrics.density).roundToInt()

fun Context.shape(fill: Int, radius: Int, line: Int = 0, width: Int = 1) = GradientDrawable().apply {
    setColor(fill)
    cornerRadius = dp(radius).toFloat()
    if (line != 0) setStroke(dp(width), line)
}

fun Context.pressable(fill: Int, radius: Int, line: Int = 0) =
    RippleDrawable(ColorStateList.valueOf(Theme.idle), shape(fill, radius, line), null)

fun Context.label(text: String, size: Float, color: Int = Theme.ink, bold: Boolean = false) = TextView(this).apply {
    this.text = text
    textSize = size
    setTextColor(color)
    if (bold) typeface = Typeface.DEFAULT_BOLD
}

fun TextView.oneLine(end: TextUtils.TruncateAt = TextUtils.TruncateAt.END) = apply {
    maxLines = 1
    isSingleLine = true
    ellipsize = end
}

fun Context.row(gap: Int = 0) = LinearLayout(this).apply {
    gravity = Gravity.CENTER_VERTICAL
    spaced(gap)
}

fun Context.column(gap: Int = 0) = LinearLayout(this).apply {
    orientation = LinearLayout.VERTICAL
    spaced(gap)
}

private fun LinearLayout.spaced(gap: Int) {
    if (gap == 0) return
    dividerDrawable = GradientDrawable().apply { setSize(context.dp(gap), context.dp(gap)) }
    showDividers = LinearLayout.SHOW_DIVIDER_MIDDLE
}

fun wide(height: Int = WRAP) = LinearLayout.LayoutParams(MATCH, height)
fun share(height: Int = WRAP) = LinearLayout.LayoutParams(0, height, 1f)

fun View.pad(side: Int, top: Int, bottom: Int = top) =
    setPadding(context.dp(side), context.dp(top), context.dp(side), context.dp(bottom))

/** 네모 버튼. 고른 칸은 파랑입니다. */
class ChoiceView(context: Context, title: String, height: Int = 44, action: () -> Unit) : TextView(context) {
    init {
        text = title
        textSize = 15f
        typeface = Typeface.DEFAULT_BOLD
        gravity = Gravity.CENTER
        pad(8, 4)
        oneLine()
        // 한 줄로 정하면 최소 높이가 지워지므로 맨 뒤에 둡니다.
        minHeight = context.dp(height)
        setOnClickListener { action() }
        choose(false)
    }

    fun choose(on: Boolean) {
        isSelected = on
        setTextColor(if (on) -1 else Theme.ink)
        background = context.pressable(if (on) Theme.accent else Theme.box, 6, Theme.line)
    }
}

/** 녹화·정지 큰 버튼. 보내고 답을 기다리는 동안에는 돌아가는 표시를 보여 줍니다. */
class ShutterView(context: Context, start: Boolean, height: Int, action: () -> Unit) : LinearLayout(context) {
    private val spinner = ProgressBar(context).apply { indeterminateTintList = ColorStateList.valueOf(-1) }
    private val icon = View(context)

    init {
        gravity = Gravity.CENTER
        minimumHeight = context.dp(height)
        background = context.pressable(if (start) Theme.record else Theme.stop, 8)
        val gap = LayoutParams(context.dp(14), context.dp(14)).apply { marginEnd = context.dp(8) }
        icon.background = context.shape(-1, if (start) 7 else 2)
        addView(icon, gap)
        addView(spinner, LayoutParams(context.dp(20), context.dp(20)).apply { marginEnd = context.dp(8) })
        addView(context.label(if (start) "녹화" else "정지", 20f, -1, true))
        setOnClickListener { action() }
        bind(waiting = false, enabled = false, label = "")
    }

    fun bind(waiting: Boolean, enabled: Boolean, label: String) {
        spinner.visibility = if (waiting) View.VISIBLE else View.GONE
        icon.visibility = if (waiting) View.GONE else View.VISIBLE
        isEnabled = enabled
        alpha = if (enabled || waiting) 1f else 0.35f
        contentDescription = if (waiting) "$label, 보내는 중" else label
    }
}

class DotView(context: Context, private val size: Int) : View(context) {
    fun paint(color: Int) {
        background = context.shape(color, size)
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) =
        setMeasuredDimension(context.dp(size), context.dp(size))
}

class BadgeView(context: Context) : TextView(context) {
    init {
        textSize = 13f
        typeface = Typeface.DEFAULT_BOLD
        pad(9, 4)
        oneLine()
    }

    fun bind(record: HubState.Record) {
        val unknown = record == HubState.Record.UNKNOWN
        text = if (record == HubState.Record.RECORDING) "● 녹화 중" else Labels.record(record)
        contentDescription = Labels.record(record)
        setTextColor(if (unknown) Theme.waiting else -1)
        background = when (record) {
            HubState.Record.RECORDING -> context.shape(Theme.record, 14)
            HubState.Record.STOPPED -> context.shape(Theme.stop, 14)
            HubState.Record.UNKNOWN -> context.shape(0, 14, Theme.waiting)
        }
    }
}

/** 상태 막대·내비게이션 막대·키보드에 가리지 않게 위아래를 띄웁니다. */
@Suppress("DEPRECATION")
fun edgeToEdge(window: Window, top: View, bottom: View) {
    if (Build.VERSION.SDK_INT >= 30) {
        window.setDecorFitsSystemWindows(false)
    } else {
        window.decorView.systemUiVisibility = View.SYSTEM_UI_FLAG_LAYOUT_STABLE or
            View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN or View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
    }
    val topPad = top.paddingTop
    val bottomPad = bottom.paddingBottom
    window.decorView.setOnApplyWindowInsetsListener { _, insets ->
        val up: Int
        val down: Int
        if (Build.VERSION.SDK_INT >= 30) {
            val kinds = WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout() or WindowInsets.Type.ime()
            up = insets.getInsets(kinds).top
            down = insets.getInsets(kinds).bottom
        } else {
            up = insets.systemWindowInsetTop
            down = insets.systemWindowInsetBottom
        }
        top.setPadding(top.paddingLeft, topPad + up, top.paddingRight, top.paddingBottom)
        bottom.setPadding(bottom.paddingLeft, bottom.paddingTop, bottom.paddingRight, bottomPad + down)
        insets
    }
    window.decorView.requestApplyInsets()
}
