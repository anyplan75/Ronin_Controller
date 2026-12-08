package com.anyplan75.ndimobilecontrol

import android.Manifest
import android.app.Activity
import android.app.AlertDialog
import android.app.Dialog
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.drawable.ColorDrawable
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.Window
import android.view.WindowManager
import android.widget.Button
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.GridLayout
import android.widget.HorizontalScrollView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import org.json.JSONArray
import kotlin.math.max
import kotlin.math.min

/**
 * NDI Mobile Control — iOS Control25/26 플랫 다크 · 목표 이미지와 동일 구조.
 * 헤더(호출/저장/삭제 · 전체원점/정지 · 미리보기 · 잠금) · 3칸 카드 · 레이더+줌.
 */
class MainActivity : Activity() {
    private enum class PresetMode { RECALL, SAVE, DELETE }

    private lateinit var browser: NdiSourceBrowser
    private lateinit var places: PlaceStore
    private lateinit var slots: List<SlotSession>
    private lateinit var slotViews: List<SlotUi>
    private lateinit var rootSlots: LinearLayout
    private lateinit var phoneTabs: LinearLayout
    private lateinit var headerScroll: HorizontalScrollView
    private var phoneSlot = 0
    private var presetMode = PresetMode.RECALL
    private var previewOn = true
    private var uiLocked = false

    private val canvas = 0xFF0D0F12.toInt()
    private val panel = 0xFF15181E.toInt()
    private val chip = 0xFF262B35.toInt()
    private val accent = 0xFF2F80ED.toInt()
    private val live = 0xFF22C55E.toInt()
    private val stop = 0xFFE5484D.toInt()
    private val ink = 0xFFEDEFF2.toInt()
    private val inkDim = 0xFF8A9099.toInt()

    private lateinit var recallBtn: TextView
    private lateinit var saveBtn: TextView
    private lateinit var deleteBtn: TextView
    private lateinit var previewToggle: View
    private lateinit var lockToggle: View

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        requestRuntimePerms()
        places = PlaceStore(this)
        slots = (0 until 3).map { i ->
            SlotSession(this, i) { refreshSlot(i) }.also { s ->
                s.onSettingsChanged = { persistPlaceQuiet() }
            }
        }
        slotViews = slots.map { SlotUi(it) }
        browser = NdiSourceBrowser(this) { runOnUiThread { } }

        phoneTabs = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            setPadding(dp(8), dp(4), dp(8), dp(4))
        }
        rootSlots = LinearLayout(this).apply {
            orientation = if (isWide()) LinearLayout.HORIZONTAL else LinearLayout.VERTICAL
            setBackgroundColor(canvas)
        }

        val body = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(canvas)
            addView(buildHeader(), LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
            if (!isWide()) addView(phoneTabs)
            addView(rootSlots, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f))
        }
        setContentView(body)
        applySystemInsets(body)

        applyCurrentPlace()
        rebuildPhoneTabs()
        rebuildSlotLayout()
        refreshHeaderChrome()
        browser.start()
        for (s in slots) {
            if (s.ndiName.isNotEmpty()) s.startReceiving(s.ndiName)
        }
    }

    private fun buildHeader(): View {
        val row = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(8), dp(6), dp(8), dp(6))
            setBackgroundColor(canvas)
        }

        row.addView(
            TextView(this).apply {
                text = "NDI · 오즈모 컨트롤"
                setTextColor(ink)
                textSize = 14f
                setTypeface(typeface, android.graphics.Typeface.BOLD)
                maxLines = 1
            },
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).also {
                it.rightMargin = dp(8)
            },
        )

        recallBtn = chromeSeg("호출") { presetMode = PresetMode.RECALL; refreshHeaderChrome() }
        saveBtn = chromeSeg("저장") { presetMode = PresetMode.SAVE; refreshHeaderChrome() }
        deleteBtn = chromeSeg("삭제") { presetMode = PresetMode.DELETE; refreshHeaderChrome() }
        val presetGroup = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            background = roundDrawable(chip, dp(6))
            addView(recallBtn)
            addView(saveBtn)
            addView(deleteBtn)
        }
        row.addView(presetGroup)

        row.addView(
            flatBtn("전체 원점", chip) {
                if (uiLocked) return@flatBtn
                for (s in slots) s.recenter()
            },
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).also {
                it.leftMargin = dp(8)
            },
        )
        row.addView(
            flatBtn("전체 정지", stop) {
                for (s in slots) s.panicStop()
            },
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).also {
                it.leftMargin = dp(6)
            },
        )

        row.addView(View(this), LinearLayout.LayoutParams(0, 1, 1f))

        row.addView(
            TextView(this).apply {
                text = "미리보기"
                setTextColor(ink)
                textSize = 12f
                setTypeface(typeface, android.graphics.Typeface.BOLD)
            },
        )
        previewToggle = flatToggle(previewOn, accent) {
            previewOn = !previewOn
            styleToggle(previewToggle, previewOn, accent)
            for (ui in slotViews) ui.bind()
        }
        row.addView(previewToggle, LinearLayout.LayoutParams(dp(46), dp(28)).also { it.leftMargin = dp(6); it.rightMargin = dp(8) })

        row.addView(
            TextView(this).apply {
                text = "⚙"
                gravity = Gravity.CENTER
                setTextColor(ink)
                textSize = 16f
                background = roundDrawable(chip, dp(6))
                setPadding(dp(10), dp(8), dp(10), dp(8))
                setOnClickListener {
                    if (uiLocked) return@setOnClickListener
                    showSettings()
                }
            },
        )

        row.addView(
            TextView(this).apply {
                text = "잠금"
                setTextColor(ink)
                textSize = 12f
                setTypeface(typeface, android.graphics.Typeface.BOLD)
                setPadding(dp(8), 0, 0, 0)
            },
        )
        lockToggle = flatToggle(uiLocked, accent) {
            uiLocked = !uiLocked
            styleToggle(lockToggle, uiLocked, accent)
            for (ui in slotViews) ui.bind()
        }
        row.addView(lockToggle, LinearLayout.LayoutParams(dp(46), dp(28)).also { it.leftMargin = dp(6) })

        headerScroll = HorizontalScrollView(this).apply {
            isHorizontalScrollBarEnabled = false
            addView(row)
        }
        return headerScroll
    }

    private fun refreshHeaderChrome() {
        styleSeg(recallBtn, presetMode == PresetMode.RECALL)
        styleSeg(saveBtn, presetMode == PresetMode.SAVE)
        styleSeg(deleteBtn, presetMode == PresetMode.DELETE)
        styleToggle(previewToggle, previewOn, accent)
        styleToggle(lockToggle, uiLocked, accent)
    }

    private fun showSettings() {
        val items = arrayOf("장소 저장", "장소 호출", "장소 삭제", "NDI 갱신")
        AlertDialog.Builder(this)
            .setTitle("설정")
            .setItems(items) { _, which ->
                when (which) {
                    0 -> savePlace()
                    1 -> pickPlace()
                    2 -> {
                        places.deletePlace(places.currentPlaceId)
                        applyCurrentPlace()
                    }
                    3 -> browser.start()
                }
            }
            .setNegativeButton("닫기", null)
            .show()
    }

    private fun applySystemInsets(target: View) {
        val baseL = target.paddingLeft
        val baseT = target.paddingTop
        val baseR = target.paddingRight
        val baseB = target.paddingBottom
        target.setOnApplyWindowInsetsListener { v, insets ->
            v.setPadding(
                baseL + insets.systemWindowInsetLeft,
                baseT + min(insets.systemWindowInsetTop, dp(6)),
                baseR + insets.systemWindowInsetRight,
                baseB + min(insets.systemWindowInsetBottom, dp(4)),
            )
            insets
        }
        target.requestApplyInsets()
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
                        it.setMargins(dp(2), dp(2), dp(2), dp(2))
                    },
                )
            }
        } else {
            rootSlots.addView(
                slotViews[phoneSlot].root,
                LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT),
            )
        }
        for (ui in slotViews) ui.bind()
    }

    private fun rebuildPhoneTabs() {
        phoneTabs.removeAllViews()
        for (i in 0 until 3) {
            val on = phoneSlot == i
            val b = TextView(this).apply {
                text = slots[i].tabTitleFor(i)
                textSize = 12f
                gravity = Gravity.CENTER
                setTextColor(ink)
                setPadding(dp(8), dp(8), dp(8), dp(8))
                background = roundDrawable(if (on) accent else chip, dp(6))
                setOnClickListener {
                    phoneSlot = i
                    rebuildPhoneTabs()
                    rebuildSlotLayout()
                }
            }
            phoneTabs.addView(b, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).also {
                it.setMargins(dp(2), 0, dp(2), 0)
            })
        }
    }

    private fun refreshSlot(index: Int) {
        runOnUiThread {
            if (index in slotViews.indices) slotViews[index].bind()
            if (!isWide()) rebuildPhoneTabs()
        }
    }

    private fun savePlace() {
        val name = places.currentName.ifEmpty { "장소" }
        val arr = JSONArray()
        for (s in slots) arr.put(s.snapshotJson())
        val json = arr.toString()
        if (places.places.any { it.id == places.currentPlaceId }) {
            places.saveCurrent(name, json)
        } else {
            places.saveAsNew(name, json)
        }
    }

    private fun persistPlaceQuiet() {
        val arr = JSONArray()
        for (s in slots) arr.put(s.snapshotJson())
        places.saveCurrent(null, arr.toString())
    }

    private fun pickPlace() {
        val list = places.places
        if (list.isEmpty()) {
            AlertDialog.Builder(this).setMessage("저장된 장소 없음").setPositiveButton("확인", null).show()
            return
        }
        AlertDialog.Builder(this)
            .setTitle("장소 호출")
            .setItems(list.map { it.name }.toTypedArray()) { _, which ->
                places.selectPlace(list[which].id)
                applyCurrentPlace()
            }
            .setNegativeButton("취소", null)
            .show()
    }

    private fun applyCurrentPlace() {
        val raw = places.currentPlace?.slotsJson ?: "[]"
        try {
            val arr = JSONArray(raw)
            for (i in 0 until minOf(3, arr.length())) {
                slots[i].applySnapshot(arr.getJSONObject(i))
            }
        } catch (_: Exception) {
        }
        rebuildPhoneTabs()
        rebuildSlotLayout()
    }

    private fun requestRuntimePerms() {
        val need = mutableListOf(
            Manifest.permission.ACCESS_FINE_LOCATION,
            Manifest.permission.ACCESS_COARSE_LOCATION,
        )
        if (Build.VERSION.SDK_INT >= 31) {
            need += Manifest.permission.BLUETOOTH_SCAN
            need += Manifest.permission.BLUETOOTH_CONNECT
        }
        val missing = need.filter {
            checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED
        }
        if (missing.isNotEmpty()) requestPermissions(missing.toTypedArray(), 41)
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        rebuildPhoneTabs()
        rebuildSlotLayout()
    }

    override fun onDestroy() {
        for (s in slots) s.dispose()
        browser.stop()
        super.onDestroy()
    }

    private fun dp(v: Int): Int = (v * resources.displayMetrics.density).toInt()

    private fun roundDrawable(color: Int, radius: Int): GradientDrawable =
        GradientDrawable().apply {
            setColor(color)
            cornerRadius = radius.toFloat()
        }

    private fun chromeSeg(title: String, click: () -> Unit): TextView =
        TextView(this).apply {
            text = title
            gravity = Gravity.CENTER
            setTextColor(ink)
            textSize = 13f
            setTypeface(typeface, android.graphics.Typeface.BOLD)
            setPadding(dp(12), dp(10), dp(12), dp(10))
            setOnClickListener { if (!uiLocked) click() }
        }

    private fun styleSeg(v: TextView, on: Boolean) {
        v.background = roundDrawable(if (on) accent else chip, dp(6))
    }

    private fun flatBtn(title: String, fill: Int, click: () -> Unit): TextView =
        TextView(this).apply {
            text = title
            gravity = Gravity.CENTER
            setTextColor(ink)
            textSize = 13f
            setTypeface(typeface, android.graphics.Typeface.BOLD)
            setPadding(dp(12), dp(10), dp(12), dp(10))
            background = roundDrawable(fill, dp(6))
            setOnClickListener { click() }
        }

    private fun flatToggle(on: Boolean, onColor: Int, click: () -> Unit): View {
        val v = View(this)
        styleToggle(v, on, onColor)
        v.setOnClickListener { click() }
        return v
    }

    private fun styleToggle(v: View, on: Boolean, onColor: Int) {
        v.background = GradientDrawable().apply {
            shape = GradientDrawable.RECTANGLE
            cornerRadius = dp(14).toFloat()
            setColor(if (on) onColor else chip)
        }
        v.alpha = 1f
    }

    private fun smallBtn(title: String, click: () -> Unit): Button =
        Button(this).apply {
            text = title
            textSize = 11f
            setPadding(dp(6), dp(4), dp(6), dp(4))
            minimumHeight = 0
            minHeight = 0
            minimumWidth = 0
            minWidth = 0
            setOnClickListener { click() }
        }

    private fun SlotSession.tabTitleFor(index: Int): String {
        val raw = ndiName.trim()
        if (raw.isEmpty()) return "CAM ${index + 1} · 대기 중"
        return "CAM ${index + 1} · ${SlotSession.displayCamName(raw)}"
    }

    private inner class SlotUi(val session: SlotSession) {
        val root = LinearLayout(this@MainActivity)
        private val camTitle = TextView(this@MainActivity)
        private val linkDot = View(this@MainActivity)
        private val heldLabel = TextView(this@MainActivity)
        private val preview = object : View(this@MainActivity) {
            private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
            private val grid = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = 0x2EFFFFFF
                strokeWidth = 1f
                style = Paint.Style.STROKE
            }
            private val dst = RectF()
            override fun onDraw(canvas: Canvas) {
                canvas.drawColor(Color.BLACK)
                val bmp = session.preview
                val hasSignal = bmp != null && !bmp.isRecycled
                if (previewOn && hasSignal) {
                    val aspect = bmp!!.width.toFloat() / max(bmp.height, 1).toFloat()
                    val byW = width / max(aspect, 0.01f)
                    val drawH = if (byW <= height) byW else height.toFloat()
                    val drawW = drawH * aspect
                    val left = (width - drawW) / 2f
                    val top = (height - drawH) / 2f
                    dst.set(left, top, left + drawW, top + drawH)
                    paint.isFilterBitmap = false
                    canvas.drawBitmap(bmp, null, dst, paint)
                }
                // 3×3 격자
                for (i in 1..2) {
                    val x = width * i / 3f
                    val y = height * i / 3f
                    canvas.drawLine(x, 0f, x, height.toFloat(), grid)
                    canvas.drawLine(0f, y, width.toFloat(), y, grid)
                }
            }
        }
        private val hudRes = TextView(this@MainActivity)
        private val hudLive = TextView(this@MainActivity)
        private val noSignal = TextView(this@MainActivity)
        private val pad = ControlPadView(this@MainActivity)
        private val zoom = ZoomFaderView(this@MainActivity)
        private val presetsGrid = GridLayout(this@MainActivity)
        private lateinit var bleChip: TextView
        private lateinit var wifiChip: TextView
        private val modeBtns = arrayOfNulls<TextView>(3)
        private val speedBtns = arrayOfNulls<TextView>(3)
        private lateinit var trackBtn: TextView
        private lateinit var homeBtn: TextView
        private lateinit var orientBtn: TextView
        private lateinit var panicBtn: TextView
        private lateinit var controlCard: LinearLayout
        private lateinit var monitorCard: LinearLayout
        private lateinit var previewFrame: FrameLayout
        private lateinit var previewLp: LinearLayout.LayoutParams
        private lateinit var controlLp: LinearLayout.LayoutParams

        init {
            root.orientation = LinearLayout.VERTICAL
            root.setBackgroundColor(canvas)

            camTitle.apply {
                setTextColor(ink)
                textSize = 13f
                setTypeface(typeface, android.graphics.Typeface.BOLD)
                maxLines = 1
            }
            linkDot.background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(inkDim)
            }
            heldLabel.apply {
                setTextColor(0xFFFF9800.toInt())
                textSize = 10f
                visibility = View.GONE
            }

            bleChip = linkChip("BLE") {
                if (uiLocked) return@linkChip
                session.setOsmoLink(SlotSession.DriveKind.OSMO)
                showOsmoSheet()
            }
            wifiChip = linkChip("WiFi") {
                if (uiLocked) return@linkChip
                session.setOsmoLink(SlotSession.DriveKind.TCP)
                showTcpSheet()
            }

            val camBar = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setPadding(dp(8), dp(6), dp(8), dp(6))
                minimumHeight = dp(44)
                setOnClickListener {
                    if (!uiLocked) showNdiSheet()
                }
                addView(linkDot, LinearLayout.LayoutParams(dp(8), dp(8)).also { it.rightMargin = dp(6) })
                addView(camTitle, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
                addView(TextView(this@MainActivity).apply {
                    text = "▾"
                    setTextColor(inkDim)
                    textSize = 12f
                })
                addView(heldLabel)
                addView(bleChip, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).also {
                    it.leftMargin = dp(6)
                })
                addView(wifiChip, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).also {
                    it.leftMargin = dp(4)
                })
            }

            hudRes.apply {
                text = "NDI"
                setTextColor(ink)
                textSize = 10f
                setTypeface(typeface, android.graphics.Typeface.BOLD)
                setPadding(dp(8), dp(4), dp(8), dp(4))
                background = roundDrawable(0xD90D0F12.toInt(), dp(4))
            }
            hudLive.apply {
                text = "● LIVE"
                setTextColor(live)
                textSize = 10f
                setTypeface(typeface, android.graphics.Typeface.BOLD)
                setPadding(dp(8), dp(4), dp(8), dp(4))
                background = roundDrawable(0xD90D0F12.toInt(), dp(4))
                visibility = View.GONE
            }
            noSignal.apply {
                text = "신호 대기 중\nNO SIGNAL"
                gravity = Gravity.CENTER
                setTextColor(inkDim)
                textSize = 12f
                visibility = View.GONE
            }
            previewFrame = FrameLayout(this@MainActivity).apply {
                background = roundDrawable(0xFF000000.toInt(), dp(6))
                addView(preview, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
                addView(
                    noSignal,
                    FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER),
                )
                addView(
                    hudRes,
                    FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.TOP or Gravity.START).also {
                        it.topMargin = dp(6)
                        it.leftMargin = dp(6)
                    },
                )
                addView(
                    hudLive,
                    FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.TOP or Gravity.END).also {
                        it.topMargin = dp(6)
                        it.rightMargin = dp(6)
                    },
                )
            }

            presetsGrid.columnCount = 4
            presetsGrid.useDefaultMargins = false

            monitorCard = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.VERTICAL
                background = roundDrawable(panel, dp(8))
                addView(camBar)
                previewLp = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(120)).also {
                    it.setMargins(dp(4), 0, dp(4), 0)
                }
                addView(previewFrame, previewLp)
                addView(
                    presetsGrid,
                    LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).also {
                        it.setMargins(dp(6), dp(4), dp(6), dp(4))
                    },
                )
            }

            // —— 컨트롤 카드 ——
            val modeRow = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setPadding(dp(8), dp(8), dp(8), 0)
            }
            val modeGroup = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.HORIZONTAL
                background = roundDrawable(chip, dp(6))
            }
            listOf("고정" to 0, "팔로우" to 1, "FPV" to 2).forEach { (t, m) ->
                val b = segBtn(t) {
                    if (uiLocked) return@segBtn
                    session.setMode(m)
                    bind()
                }
                modeBtns[m] = b
                modeGroup.addView(b)
            }
            trackBtn = flatLabel("피사체 추적", chip) {
                if (uiLocked) return@flatLabel
                session.toggleSubjectTracking()
                bind()
            }
            modeRow.addView(modeGroup)
            modeRow.addView(View(this@MainActivity), LinearLayout.LayoutParams(0, 1, 1f))
            modeRow.addView(trackBtn)

            pad.onAxes = { p, t ->
                if (!uiLocked) {
                    val sp = when (session.speedTier) {
                        0 -> 0.28f
                        2 -> 1f
                        else -> 0.55f
                    }
                    session.setAxes(p * sp, t * sp, 0f, 0f)
                }
            }
            pad.onDeadman = { session.deadman() }
            zoom.onFactor = { f ->
                if (!uiLocked) {
                    session.zoomFactor = f
                    session.applyZoomFactor()
                }
            }
            zoom.onNudge = { d ->
                if (!uiLocked) {
                    session.nudgeZoom(d)
                    zoom.factor = session.zoomFactor
                }
            }

            val padRow = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.HORIZONTAL
                setPadding(dp(8), dp(8), dp(8), dp(8))
                addView(pad, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.MATCH_PARENT, 1f))
                addView(
                    zoom,
                    LinearLayout.LayoutParams(dp(52), ViewGroup.LayoutParams.MATCH_PARENT).also {
                        it.leftMargin = dp(10)
                    },
                )
            }

            val bottom = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setPadding(dp(8), 0, dp(8), dp(8))
            }
            val speedGroup = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.HORIZONTAL
                background = roundDrawable(chip, dp(6))
            }
            listOf("느림" to 0, "보통" to 1, "빠름" to 2).forEach { (t, tier) ->
                val b = segBtn(t) {
                    if (uiLocked) return@segBtn
                    session.applySpeedTier(tier)
                    bind()
                }
                speedBtns[tier] = b
                speedGroup.addView(b)
            }
            homeBtn = flatLabel("원점", chip) {
                if (!uiLocked) session.recenter()
            }
            orientBtn = flatLabel("가로/세로", chip) {
                if (!uiLocked) {
                    session.togglePortrait()
                    bind()
                }
            }
            panicBtn = flatLabel("정지", stop) { session.panicStop() }
            bottom.addView(speedGroup)
            bottom.addView(View(this@MainActivity), LinearLayout.LayoutParams(0, 1, 1f))
            bottom.addView(homeBtn)
            bottom.addView(orientBtn, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).also {
                it.leftMargin = dp(4)
            })
            bottom.addView(panicBtn, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).also {
                it.leftMargin = dp(4)
            })

            controlCard = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.VERTICAL
                background = roundDrawable(panel, dp(8))
                addView(modeRow)
                addView(padRow, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f))
                addView(bottom)
            }

            controlLp = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f)
            root.addView(monitorCard, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
            root.addView(
                View(this@MainActivity),
                LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(4)),
            )
            root.addView(controlCard, controlLp)
            root.addOnLayoutChangeListener { _, _, top, _, bottomY, _, _, _, _ ->
                applyHeightBudget(bottomY - top)
            }
            bind()
        }

        private fun applyHeightBudget(totalH: Int) {
            if (totalH <= 0) return
            val tight = totalH < dp(520)
            val camH = dp(44)
            val presetsH = if (tight) dp(72) else dp(88)
            val minPad = if (tight) dp(168) else dp(210)
            val fixed = camH + presetsH + dp(12) + dp(4)
            val idealPreview = (root.width * 9f / 16f).toInt().coerceAtLeast(dp(64))
            val maxPreview = max(dp(64), totalH - fixed - minPad)
            val previewH = min(idealPreview, maxPreview)
            if (previewLp.height != previewH) {
                previewLp.height = previewH
                previewFrame.layoutParams = previewLp
            }
        }

        fun bind() {
            val idx = session.index
            camTitle.text = session.tabTitleFor(idx)
            linkDot.background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(pathDotColor())
            }
            styleLinkChip(bleChip, session.driveKind == SlotSession.DriveKind.OSMO)
            styleLinkChip(wifiChip, session.driveKind == SlotSession.DriveKind.TCP)

            val hasSignal = session.preview != null && !(session.preview?.isRecycled ?: true)
            hudRes.text = if (hasSignal) "1080p60 · NDI" else "NDI"
            hudLive.visibility = if (hasSignal && previewOn) View.VISIBLE else View.GONE
            noSignal.visibility = if (!hasSignal) View.VISIBLE else if (!previewOn) View.VISIBLE else View.GONE
            if (!hasSignal) {
                noSignal.text = "신호 대기 중\nNO SIGNAL"
            } else if (!previewOn) {
                noSignal.text = "미리보기 끔"
            }

            val osmoOn = session.osmoActionsEnabled && !uiLocked
            val alpha = if (osmoOn) 1f else 0.45f
            for (i in 0..2) {
                val on = session.selectedMode == i && !session.subjectTracking
                modeBtns[i]?.let {
                    it.isEnabled = osmoOn
                    it.alpha = alpha
                    it.background = roundDrawable(if (on) accent else chip, 0)
                }
            }
            trackBtn.alpha = alpha
            trackBtn.isEnabled = osmoOn
            trackBtn.background = roundDrawable(if (session.subjectTracking) live else chip, dp(6))

            for (i in 0..2) {
                speedBtns[i]?.background = roundDrawable(if (session.speedTier == i) accent else chip, 0)
                speedBtns[i]?.alpha = if (uiLocked) 0.45f else 1f
            }

            val driveOn = session.driveKind != SlotSession.DriveKind.PREVIEW && !uiLocked
            homeBtn.alpha = if (driveOn) 1f else 0.4f
            orientBtn.alpha = if (driveOn) 1f else 0.4f
            panicBtn.alpha = if (session.driveKind != SlotSession.DriveKind.PREVIEW) 1f else 0.4f
            pad.ready = session.driveStatusReady
            pad.isEnabled = driveOn
            zoom.factor = session.zoomFactor
            zoom.enabledUi = driveOn

            rebuildPresets()
            preview.invalidate()
            if (root.height > 0) applyHeightBudget(root.height)
        }

        private fun pathDotColor(): Int {
            val line = session.pathStatusLine
            return when {
                line.contains("연결됨") -> live
                line.contains("연결 중") || line.contains("스캔") || line.contains("목록") || line.contains("찾는") ->
                    0xFFF2C747.toInt()
                session.ndiName.isNotEmpty() -> live
                else -> inkDim
            }
        }

        private fun rebuildPresets() {
            presetsGrid.removeAllViews()
            session.ensurePresetCount(8)
            for (preset in session.presets.take(8)) {
                val saved = session.isPresetSaved(preset.id)
                val selected = session.selectedPresetId == preset.id
                val cell = TextView(this@MainActivity).apply {
                    text = preset.title
                    gravity = Gravity.CENTER
                    setTextColor(ink)
                    textSize = 13f
                    setTypeface(typeface, android.graphics.Typeface.BOLD)
                    setPadding(dp(4), dp(10), dp(4), dp(10))
                    background = roundDrawable(
                        when {
                            selected -> accent
                            saved -> 0xFF1C222C.toInt()
                            else -> chip
                        },
                        dp(6),
                    )
                    setOnClickListener {
                        if (uiLocked) return@setOnClickListener
                        when (presetMode) {
                            PresetMode.RECALL -> session.recallPreset(preset.id)
                            PresetMode.SAVE -> promptPresetName(preset)
                            PresetMode.DELETE -> {
                                session.clearPreset(preset.id)
                            }
                        }
                        bind()
                    }
                    setOnLongClickListener {
                        if (uiLocked) return@setOnLongClickListener true
                        beginPresetLong(preset)
                        true
                    }
                }
                val lp = GridLayout.LayoutParams().apply {
                    width = 0
                    height = ViewGroup.LayoutParams.WRAP_CONTENT
                    columnSpec = GridLayout.spec(GridLayout.UNDEFINED, 1f)
                    setMargins(dp(3), dp(3), dp(3), dp(3))
                }
                presetsGrid.addView(cell, lp)
            }
        }

        private fun beginPresetLong(preset: SlotSession.PosePreset) {
            if (session.isPresetSaved(preset.id)) {
                AlertDialog.Builder(this@MainActivity)
                    .setTitle(preset.title)
                    .setItems(arrayOf("저장(이름 입력)", "삭제")) { _, which ->
                        if (which == 0) promptPresetName(preset)
                        else {
                            session.clearPreset(preset.id)
                            bind()
                        }
                    }
                    .setNegativeButton("취소", null)
                    .show()
            } else {
                promptPresetName(preset)
            }
        }

        private fun promptPresetName(preset: SlotSession.PosePreset) {
            val input = EditText(this@MainActivity).apply {
                setText(preset.title)
                setSingleLine()
                hint = "프리셋 이름"
            }
            AlertDialog.Builder(this@MainActivity)
                .setTitle("이름 입력 후 저장")
                .setMessage("이름을 넣고 저장. 기기 본체 프리셋은 안 건드림.")
                .setView(input)
                .setPositiveButton("저장") { _, _ ->
                    val name = input.text?.toString()?.trim().orEmpty()
                    if (name.isNotEmpty()) {
                        session.capturePreset(preset.id, name)
                        bind()
                    }
                }
                .setNegativeButton("취소", null)
                .show()
        }

        private fun showNdiSheet() {
            browser.start()
            val items = browser.items.filter { !SlotSession.isLoopback(it.name) }
            val labels = if (items.isEmpty()) {
                arrayOf(browser.note.ifEmpty { "소스 없음 · 설정에서 NDI 갱신" })
            } else {
                items.map { SlotSession.displayCamName(it.name) }.toTypedArray()
            }
            AlertDialog.Builder(this@MainActivity)
                .setTitle("카메라")
                .setItems(labels) { _, which ->
                    if (items.isEmpty()) return@setItems
                    session.selectNdi(items[which].name)
                    rebuildPhoneTabs()
                    bind()
                }
                .setNeutralButton("갱신") { _, _ ->
                    browser.start()
                    showNdiSheet()
                }
                .setNegativeButton("해제") { _, _ ->
                    session.clearNdi()
                    rebuildPhoneTabs()
                    bind()
                }
                .setPositiveButton("닫기", null)
                .show()
        }

        private fun showTcpSheet() {
            session.setOsmoLink(SlotSession.DriveKind.TCP)
            val ip = EditText(this@MainActivity).apply {
                hint = "TCP IP"
                setText(session.ipDraft)
                setTextColor(ink)
                setHintTextColor(inkDim)
                setSingleLine()
                textSize = 13f
            }
            val box = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.VERTICAL
                setPadding(dp(16), dp(8), dp(16), dp(4))
                addView(TextView(this@MainActivity).apply {
                    text = session.wifiOsmoLine
                    setTextColor(ink)
                    textSize = 14f
                    setPadding(0, 0, 0, dp(8))
                })
                addView(ip)
            }
            AlertDialog.Builder(this@MainActivity)
                .setTitle("WiFi · 폰 경유")
                .setView(box)
                .setPositiveButton("연결") { _, _ ->
                    session.ipDraft = SlotSession.scrubHost(ip.text?.toString().orEmpty())
                    session.connectFromDraft()
                    bind()
                }
                .setNegativeButton("닫기", null)
                .show()
            bind()
        }

        private fun showOsmoSheet() {
            session.setOsmoLink(SlotSession.DriveKind.OSMO)
            bind()
            val dlg = Dialog(this@MainActivity)
            dlg.requestWindowFeature(Window.FEATURE_NO_TITLE)
            val box = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.VERTICAL
                setBackgroundColor(panel)
                setPadding(dp(16), dp(12), dp(16), dp(12))
            }
            val title = TextView(this@MainActivity).apply {
                text = "Osmo 페어 · 직접 BLE"
                setTextColor(ink)
                textSize = 15f
                setTypeface(typeface, android.graphics.Typeface.BOLD)
                setPadding(0, 0, 0, dp(8))
            }
            val status = TextView(this@MainActivity).apply {
                text = session.osmoPairLine
                setTextColor(ink)
                textSize = 16f
                setTypeface(typeface, android.graphics.Typeface.BOLD)
            }
            val listBox = LinearLayout(this@MainActivity).apply { orientation = LinearLayout.VERTICAL }
            val actions = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
            }
            val scanBtn = smallBtn(if (session.ble.phase == BleGimbal.Phase.SCANNING) "스캔 중…" else "스캔") {}
            val closeBtn = smallBtn("닫기") { dlg.dismiss() }
            fun refreshList() {
                status.text = session.osmoPairLine
                scanBtn.text = if (session.ble.phase == BleGimbal.Phase.SCANNING) "스캔 중…" else "스캔"
                listBox.removeAllViews()
                if (session.ble.seen.isEmpty()) {
                    listBox.addView(TextView(this@MainActivity).apply {
                        text = if (session.ble.phase == BleGimbal.Phase.SCANNING) "찾는 중…" else "스캔을 누르세요"
                        setTextColor(inkDim)
                        setPadding(0, dp(8), 0, dp(8))
                    })
                } else {
                    for (item in session.ble.seen) {
                        listBox.addView(Button(this@MainActivity).apply {
                            text = item.name.ifEmpty { item.kind.title }
                            setOnClickListener {
                                session.ble.connect(item)
                                session.gimbalName = item.name
                                bind()
                            }
                        })
                    }
                }
                actions.removeAllViews()
                actions.addView(scanBtn, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
                if (session.ble.isDriveReady || session.ble.phase == BleGimbal.Phase.CONNECTING) {
                    actions.addView(
                        smallBtn("끊기") {
                            session.ble.disconnect()
                            session.gimbalName = ""
                            refreshList()
                        },
                        LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f),
                    )
                }
                actions.addView(closeBtn, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
                bind()
            }
            scanBtn.setOnClickListener {
                session.ble.startScan()
                refreshList()
            }
            box.addView(title)
            box.addView(status)
            box.addView(TextView(this@MainActivity).apply {
                text = "직접 BLE · 스캔 → 목록 탭 → 연결됨 · 근거리. 멀면 WiFi(폰경유)."
                setTextColor(inkDim)
                textSize = 11f
                setPadding(0, dp(6), 0, dp(6))
            })
            box.addView(actions)
            box.addView(
                ScrollView(this@MainActivity).apply { addView(listBox) },
                LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f),
            )
            dlg.setContentView(box, ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
            dlg.window?.apply {
                setBackgroundDrawable(ColorDrawable(0xE60D0F12.toInt()))
                val sheetH = min(
                    (resources.displayMetrics.heightPixels * 0.62f).toInt(),
                    resources.displayMetrics.heightPixels - systemNavBottom() - dp(48),
                )
                setLayout(ViewGroup.LayoutParams.MATCH_PARENT, max(dp(280), sheetH))
                setGravity(Gravity.BOTTOM)
                clearFlags(WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE)
                decorView.setPadding(0, 0, 0, systemNavBottom())
            }
            dlg.setOnDismissListener {
                session.ble.onChange = {
                    if (session.ble.isDriveReady &&
                        session.driveKind != SlotSession.DriveKind.OSMO &&
                        session.driveKind != SlotSession.DriveKind.TCP
                    ) {
                        session.applyDriveKind(SlotSession.DriveKind.OSMO)
                    }
                    runOnUiThread { bind() }
                }
            }
            session.ble.onChange = {
                runOnUiThread {
                    refreshList()
                    bind()
                    if (session.ble.isDriveReady) dlg.dismiss()
                }
            }
            dlg.show()
            if (!session.ble.isDriveReady &&
                session.ble.phase != BleGimbal.Phase.SCANNING &&
                session.ble.phase != BleGimbal.Phase.CONNECTING
            ) {
                session.ble.startScan()
            }
            refreshList()
        }

        private fun systemNavBottom(): Int {
            val resId = resources.getIdentifier("navigation_bar_height", "dimen", "android")
            return if (resId > 0) resources.getDimensionPixelSize(resId) else dp(8)
        }

        private fun linkChip(title: String, click: () -> Unit): TextView =
            TextView(this@MainActivity).apply {
                text = title
                gravity = Gravity.CENTER
                setTextColor(ink)
                textSize = 12f
                setTypeface(typeface, android.graphics.Typeface.BOLD)
                setPadding(dp(12), dp(8), dp(12), dp(8))
                background = roundDrawable(chip, dp(6))
                setOnClickListener { click(); bind() }
            }

        private fun styleLinkChip(v: TextView, on: Boolean) {
            v.background = roundDrawable(if (on) accent else chip, dp(6))
            v.alpha = if (on) 1f else 0.85f
        }

        private fun segBtn(title: String, click: () -> Unit): TextView =
            TextView(this@MainActivity).apply {
                text = title
                gravity = Gravity.CENTER
                setTextColor(ink)
                textSize = 13f
                setTypeface(typeface, android.graphics.Typeface.BOLD)
                setPadding(dp(12), dp(10), dp(12), dp(10))
                setOnClickListener { click() }
            }

        private fun flatLabel(title: String, fill: Int, click: () -> Unit): TextView =
            TextView(this@MainActivity).apply {
                text = title
                gravity = Gravity.CENTER
                setTextColor(ink)
                textSize = 13f
                setTypeface(typeface, android.graphics.Typeface.BOLD)
                setPadding(dp(12), dp(10), dp(12), dp(10))
                background = roundDrawable(fill, dp(6))
                setOnClickListener { click() }
            }
    }
}
