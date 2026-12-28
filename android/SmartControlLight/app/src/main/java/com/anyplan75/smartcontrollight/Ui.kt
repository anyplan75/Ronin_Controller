package com.anyplan75.smartcontrollight

import android.content.Context
import android.content.res.ColorStateList
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.os.Build
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.Window
import android.view.WindowInsets
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.SeekBar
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

/** 폰의 글씨를 크게 해도 정해진 폭 안에 들어가게 줄입니다. */
fun TextView.fitted(size: Int) = apply {
    maxLines = 1
    setAutoSizeTextTypeUniformWithConfiguration(8, size, 1, TypedValue.COMPLEX_UNIT_SP)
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

/** 켜기·끄기. 파란 칸은 보드가 받았다고 답한 상태입니다. */
class SwitchView(context: Context, height: Int, action: (Boolean) -> Unit) : LinearLayout(context) {
    private class Part(val on: Boolean, val box: LinearLayout, val spinner: ProgressBar, val text: TextView)

    private val parts = listOf(true, false).map { on ->
        val box = context.row(6).apply {
            gravity = Gravity.CENTER
            setOnClickListener { action(on) }
        }
        val spinner = ProgressBar(context).apply { indeterminateTintList = ColorStateList.valueOf(-1) }
        val text = context.label(if (on) "켜기" else "끄기", 15f, bold = true).oneLine()
        box.addView(spinner, LayoutParams(context.dp(18), context.dp(18)))
        box.addView(text)
        addView(box, share(context.dp(height)).apply { if (!on) marginStart = context.dp(6) })
        Part(on, box, spinner, text)
    }

    fun bind(on: Boolean?, waiting: Boolean?, enabled: Boolean, label: String) = parts.forEach {
        it.spinner.visibility = if (waiting == it.on) View.VISIBLE else View.GONE
        it.text.setTextColor(if (on == it.on) -1 else Theme.ink)
        it.box.isEnabled = enabled
        it.box.isSelected = on == it.on
        it.box.background = context.pressable(if (on == it.on) Theme.accent else Theme.box, 6, Theme.line)
        it.box.contentDescription = "$label ${if (it.on) "켜기" else "끄기"}"
    }
}

/** 손을 따라 끊김 없이 움직이는 막대입니다. 밖으로는 `step` 단위로 맞춘 값만 알립니다. */
class SliderView(
    context: Context, title: String, private val unit: String, private val range: IntRange, private val step: Int,
    private val action: (Int) -> Unit,
) : LinearLayout(context) {
    /** 값 하나를 여러 눈금으로 잘게 나눠, 막대가 칸칸이 튀지 않게 합니다. */
    private val fine = maxOf(1, 1000 / (range.last - range.first))
    private val number = context.label("", 15f, bold = true).fitted(15).apply {
        gravity = Gravity.END or Gravity.CENTER_VERTICAL
        fontFeatureSettings = "tnum"
    }
    private var touching = false
    private var value: Int? = null
    private var rest = range.first
    private val bar: SeekBar = SeekBar(context).apply {
        max = (range.last - range.first) * fine
        keyProgressIncrement = step * fine
        setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
            override fun onProgressChanged(bar: SeekBar, progress: Int, fromUser: Boolean) {
                if (!fromUser) return
                show(rounded())
                action(rounded())
            }

            override fun onStartTrackingTouch(bar: SeekBar) {
                touching = true
            }

            override fun onStopTrackingTouch(bar: SeekBar) {
                touching = false
                settle()
            }
        })
    }

    init {
        gravity = Gravity.CENTER_VERTICAL
        val name = context.label(title, 13f, Theme.dim).fitted(13).apply { gravity = Gravity.CENTER_VERTICAL }
        addView(name, LayoutParams(context.dp(44), context.dp(40)))
        addView(bar, share(context.dp(40)))
        addView(number, LayoutParams(context.dp(58), context.dp(40)))
    }

    /** `value` 가 비어 있으면 두 조명의 값이 서로 다릅니다. */
    fun bind(value: Int?, rest: Int, enabled: Boolean, label: String) {
        this.value = value
        this.rest = rest
        bar.isEnabled = enabled
        bar.contentDescription = label
        if (!touching) settle()
    }

    private fun settle() {
        bar.progress = ((value ?: rest) - range.first) * fine
        show(value)
    }

    private fun show(now: Int?) {
        number.text = if (now == null) "다름" else "$now$unit"
        if (Build.VERSION.SDK_INT >= 30) bar.stateDescription = number.text
    }

    private fun rounded(): Int = ((range.first + bar.progress.toDouble() / fine) / step).roundToInt() * step
}

class DotView(context: Context, private val size: Int) : View(context) {
    fun paint(color: Int) {
        background = context.shape(color, size)
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) =
        setMeasuredDimension(context.dp(size), context.dp(size))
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

fun TextView.show(text: String?, color: Int) {
    visibility = if (text.isNullOrEmpty()) View.GONE else View.VISIBLE
    this.text = text
    setTextColor(color)
}
