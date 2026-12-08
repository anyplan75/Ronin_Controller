package com.anyplan75.ndimobilecontrol

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.os.Build
import android.os.Bundle
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.HorizontalScrollView
import android.widget.LinearLayout
import android.widget.TextView
import kotlin.math.max
import kotlin.math.min

/**
 * NDI Mobile Control.
 * 칸마다 카메라 직접 선택 · 미리보기(크게·fit·위정렬) · 패드.
 * 전역 리스트 UX 금지 · LOCALHOST·중복 문구 제거.
 */
class MainActivity : Activity() {
    private lateinit var browser: NdiSourceBrowser
    private lateinit var slots: List<SlotSession>
    private lateinit var slotViews: List<SlotUi>
    private lateinit var headerSub: TextView
    private lateinit var rootSlots: LinearLayout
    private var phoneSlot = 0
    private var phoneTabs: LinearLayout? = null

    private val ink = 0xFFEEEFF0.toInt()
    private val board = 0xFF1E2124.toInt()
    private val panel = 0xFF0F1113.toInt()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        requestRuntimePerms()

        slots = (0 until 3).map { SlotSession(this, it) { refreshSlot(it) } }
        slotViews = slots.map { SlotUi(it) }
        browser = NdiSourceBrowser(this) { refreshSourceChips() }

        headerSub = TextView(this).apply {
            setTextColor(0xFFAAAAAA.toInt())
            textSize = 11f
            text = "칸마다 카메라 선택"
        }
        val headerTitle = TextView(this).apply {
            text = "NDI Mobile Control"
            setTextColor(ink)
            textSize = 18f
            setTypeface(typeface, android.graphics.Typeface.BOLD)
        }
        val refreshBtn = Button(this).apply {
            text = "NDI 다시"
            setOnClickListener { browser.start() }
        }
        val header = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            setBackgroundColor(0xFF000000.toInt())
            setPadding(24, 16, 16, 16)
            gravity = Gravity.CENTER_VERTICAL
            val titles = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.VERTICAL
                addView(headerTitle)
                addView(headerSub)
            }
            addView(titles, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            addView(refreshBtn)
        }

        rootSlots = LinearLayout(this).apply {
            orientation = if (isWide()) LinearLayout.HORIZONTAL else LinearLayout.VERTICAL
            setBackgroundColor(panel)
        }

        val body = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(panel)
            addView(header, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
            if (!isWide()) {
                phoneTabs = LinearLayout(this@MainActivity).apply {
                    orientation = LinearLayout.HORIZONTAL
                    setPadding(12, 8, 12, 8)
                }
                rebuildPhoneTabs()
                addView(phoneTabs, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
            }
            addView(rootSlots, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f))
        }
        setContentView(body)
        rebuildSlotLayout()
        browser.start()
        // 저장된 커스텀/선택 NDI 이름이 있으면 미리보기 재개
        for (s in slots) {
            if (s.ndiName.isNotEmpty()) s.startReceiving(s.ndiName)
        }
    }

    private fun isWide(): Boolean {
        val sw = resources.configuration.smallestScreenWidthDp
        val land = resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE
        return sw >= 600 || land
    }

    private fun rebuildSlotLayout() {
        rootSlots.removeAllViews()
        rootSlots.orientation = if (isWide()) LinearLayout.HORIZONTAL else LinearLayout.VERTICAL
        if (isWide()) {
            for (ui in slotViews) {
                rootSlots.addView(
                    ui.root,
                    LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.MATCH_PARENT, 1f).also {
                        it.setMargins(2, 2, 2, 2)
                    },
                )
            }
        } else {
            val ui = slotViews[phoneSlot]
            rootSlots.addView(
                ui.root,
                LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT),
            )
        }
        refreshSourceChips()
    }

    private fun rebuildPhoneTabs() {
        val tabs = phoneTabs ?: return
        tabs.removeAllViews()
        for (i in 0 until 3) {
            val label = slots[i].selectedLabel.ifEmpty { "Cam ${i + 1}" }
            val btn = Button(this).apply {
                text = if (slots[i].selectedLabel.isEmpty()) "Cam ${i + 1}" else "Cam${i + 1}·$label"
                textSize = 11f
                isEnabled = phoneSlot != i
                setOnClickListener {
                    phoneSlot = i
                    rebuildPhoneTabs()
                    rebuildSlotLayout()
                }
            }
            tabs.addView(btn, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        }
    }

    private fun refreshSlot(index: Int) {
        runOnUiThread {
            if (index in slotViews.indices) {
                slotViews[index].bind()
            }
            if (!isWide()) rebuildPhoneTabs()
        }
    }

    private fun refreshSourceChips() {
        runOnUiThread {
            headerSub.text = "칸마다 카메라 선택 · ${browser.note}"
            for (ui in slotViews) ui.refreshChips(browser.items)
        }
    }

    private fun requestRuntimePerms() {
        val need = mutableListOf<String>()
        if (Build.VERSION.SDK_INT >= 33) {
            need += Manifest.permission.NEARBY_WIFI_DEVICES
        } else {
            need += Manifest.permission.ACCESS_FINE_LOCATION
        }
        val missing = need.filter {
            checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED
        }
        if (missing.isNotEmpty()) {
            requestPermissions(missing.toTypedArray(), 2001)
        }
    }

    override fun onDestroy() {
        browser.stop()
        for (s in slots) s.dispose()
        super.onDestroy()
    }

    /** 한 칸 UI: 선택바 · fit 미리보기(위정렬) · 프리셋 · 패드 · IP. */
    private inner class SlotUi(val session: SlotSession) {
        val root = LinearLayout(this@MainActivity)
        private val title = TextView(this@MainActivity)
        private val selected = TextView(this@MainActivity)
        private val chipRow = LinearLayout(this@MainActivity)
        private val previewHost = FrameLayout(this@MainActivity)
        private val previewImage = object : View(this@MainActivity) {
            private val paint = Paint(Paint.FILTER_BITMAP_FLAG or Paint.ANTI_ALIAS_FLAG)
            private val dst = RectF()
            override fun onDraw(canvas: Canvas) {
                canvas.drawColor(Color.BLACK)
                val bmp = session.preview
                if (bmp == null || bmp.isRecycled) {
                    val label = session.selectedLabel.ifEmpty { "카메라 선택" }
                    paint.color = 0xB0EEEFF0.toInt()
                    paint.textSize = 36f
                    paint.textAlign = Paint.Align.CENTER
                    canvas.drawText(label, width / 2f, height / 2f, paint)
                    return
                }
                // 비율 fit · 위정렬 · 아래 잘림 금지(레터박스)
                val aspect = bmp.width.toFloat() / max(bmp.height, 1).toFloat()
                val byWidth = width / max(aspect, 0.01f)
                val drawH = if (byWidth <= height) byWidth else height.toFloat()
                val drawW = drawH * aspect
                val left = (width - drawW) / 2f
                dst.set(left, 0f, left + drawW, drawH)
                paint.isFilterBitmap = false // low interpolation
                canvas.drawBitmap(bmp, null, dst, paint)
                if (session.selectedLabel.isNotEmpty()) {
                    paint.color = 0x73000000
                    canvas.drawRect(0f, 0f, width.toFloat(), 48f, paint)
                    paint.color = Color.WHITE
                    paint.textSize = 28f
                    paint.textAlign = Paint.Align.LEFT
                    canvas.drawText(session.selectedLabel, 16f, 34f, paint)
                }
            }
        }
        private val ipInput = EditText(this@MainActivity)
        private val linkDot = View(this@MainActivity)
        private val padArea = FrameLayout(this@MainActivity)
        private val padKnob = View(this@MainActivity)

        init {
            root.orientation = LinearLayout.VERTICAL
            root.setBackgroundColor(board)
            root.setPadding(0, 0, 0, 0)

            title.apply {
                text = "Cam ${session.index + 1}"
                setTextColor(ink)
                textSize = 12f
                setTypeface(typeface, android.graphics.Typeface.BOLD)
            }
            selected.apply {
                setTextColor(0xFF888888.toInt())
                textSize = 11f
                setSingleLine()
            }
            val pickBtn = Button(this@MainActivity).apply {
                text = "선택"
                textSize = 11f
                setOnClickListener { showPickMenu() }
            }
            chipRow.orientation = LinearLayout.HORIZONTAL
            val chipScroll = HorizontalScrollView(this@MainActivity).apply {
                isHorizontalScrollBarEnabled = false
                addView(chipRow)
            }
            val camBar = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.HORIZONTAL
                setBackgroundColor(0x59000000)
                setPadding(12, 8, 12, 8)
                gravity = Gravity.CENTER_VERTICAL
                addView(title)
                addView(selected, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).also {
                    it.leftMargin = 8
                })
                addView(chipScroll, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 2f))
                addView(pickBtn)
            }

            previewHost.setBackgroundColor(Color.BLACK)
            previewHost.addView(
                previewImage,
                FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT),
            )

            val presets = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.HORIZONTAL
                setPadding(8, 4, 8, 4)
                for (p in 1..3) {
                    val b = Button(this@MainActivity).apply {
                        text = "P$p"
                        textSize = 11f
                        // 자리 — TCP 프리셋 저장은 후속
                        setOnClickListener { }
                    }
                    addView(b, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
                }
            }

            padKnob.setBackgroundColor(0xFFDDE0E5.toInt())
            padArea.setBackgroundColor(0xFF0A0B0C.toInt())
            padArea.addView(
                padKnob,
                FrameLayout.LayoutParams(dp(36), dp(36), Gravity.CENTER),
            )
            wirePad(padArea, padKnob, session)

            ipInput.apply {
                hint = "IP"
                setText(session.ipDraft)
                setTextColor(ink)
                setHintTextColor(0xFF666666.toInt())
                setSingleLine()
                textSize = 12f
            }
            val connectBtn = Button(this@MainActivity).apply {
                text = "연결"
                textSize = 11f
                setOnClickListener {
                    session.ipDraft = SlotSession.scrubHost(ipInput.text?.toString().orEmpty())
                    ipInput.setText(session.ipDraft)
                    session.connectFromDraft()
                }
            }
            linkDot.setBackgroundColor(0xFF888888.toInt())
            val connectBar = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.HORIZONTAL
                setPadding(8, 4, 8, 8)
                gravity = Gravity.CENTER_VERTICAL
                addView(ipInput, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
                addView(connectBtn)
                addView(linkDot, LinearLayout.LayoutParams(dp(10), dp(10)).also { it.leftMargin = 8 })
            }

            // 미리보기에 layout weight 크게 · 패드는 높이 제한
            root.addView(camBar, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
            root.addView(previewHost, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 5f))
            root.addView(presets, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
            root.addView(padArea, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(168)))
            root.addView(connectBar, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
            bind()
        }

        fun bind() {
            selected.text = session.selectedLabel
            if (SlotSession.scrubHost(ipInput.text?.toString().orEmpty()) != session.ipDraft &&
                session.ipDraft.isNotEmpty()
            ) {
                ipInput.setText(session.ipDraft)
            }
            val online = session.linkNote.contains("온라인")
            linkDot.setBackgroundColor(
                when {
                    online -> 0xFF59D173.toInt()
                    session.linkNote.contains("연결") -> 0xFFF2C747.toInt()
                    else -> 0xFF888888.toInt()
                },
            )
            previewImage.invalidate()
        }

        fun refreshChips(items: List<NdiSourceBrowser.Item>) {
            chipRow.removeAllViews()
            for (item in items) {
                val on = session.ndiName == item.name
                val b = Button(this@MainActivity).apply {
                    text = NdiSourceBrowser.shortName(item.name).ifEmpty { item.name.take(12) }
                    textSize = 10f
                    setOnClickListener {
                        session.selectNdi(item.name)
                        // TCP 호스트는 IP 칸에 수동/저장값 사용(전역 강제 없음)
                    }
                    alpha = if (on) 1f else 0.75f
                }
                chipRow.addView(b)
            }
        }

        private fun showPickMenu() {
            val names = browser.items.map { it.name }
            val builder = android.app.AlertDialog.Builder(this@MainActivity)
            builder.setTitle("Cam ${session.index + 1} 카메라")
            val labels = if (names.isEmpty()) arrayOf("소스 없음") else names.toTypedArray()
            builder.setItems(labels) { _, which ->
                if (names.isEmpty()) return@setItems
                session.selectNdi(names[which])
            }
            builder.setNegativeButton("해제") { _, _ -> session.clearSelection() }
            builder.setNeutralButton("닫기", null)
            builder.show()
        }
    }

    private fun wirePad(area: FrameLayout, knob: View, session: SlotSession) {
        area.setOnTouchListener { v, ev ->
            val cx = v.width / 2f
            val cy = v.height / 2f
            val maxR = min(cx, cy) * 0.85f
            when (ev.actionMasked) {
                MotionEvent.ACTION_DOWN, MotionEvent.ACTION_MOVE -> {
                    var dx = ev.x - cx
                    var dy = ev.y - cy
                    val len = kotlin.math.sqrt(dx * dx + dy * dy)
                    if (len > maxR && len > 0.001f) {
                        dx *= maxR / len
                        dy *= maxR / len
                    }
                    knob.translationX = dx
                    knob.translationY = dy
                    val pan = (dx / maxR).coerceIn(-1f, 1f)
                    val tilt = (-dy / maxR).coerceIn(-1f, 1f)
                    session.client.setStick(pan, tilt, 0f)
                    true
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    knob.translationX = 0f
                    knob.translationY = 0f
                    session.client.deadman()
                    true
                }
                else -> false
            }
        }
    }

    private fun dp(v: Int): Int = (v * resources.displayMetrics.density).toInt()
}
