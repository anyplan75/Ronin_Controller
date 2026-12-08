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
import android.os.Build
import android.os.Bundle
import android.text.InputType
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.Window
import android.view.WindowManager
import android.widget.Button
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.GridLayout
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import org.json.JSONArray
import kotlin.math.max
import kotlin.math.min

/**
 * NDI Mobile Control — iOS Control24 의도 동일.
 * 얇은 헤더 · 3칸 · BLE/WiFi 명시 · P8(2열) · 원 2/3·남은사각 모드/줌 · 가림 금지.
 */
class MainActivity : Activity() {
    private lateinit var browser: NdiSourceBrowser
    private lateinit var places: PlaceStore
    private lateinit var slots: List<SlotSession>
    private lateinit var slotViews: List<SlotUi>
    private lateinit var rootSlots: LinearLayout
    private lateinit var placeInput: EditText
    private lateinit var phoneTabs: LinearLayout
    private var phoneSlot = 0

    private val ink = 0xFFEEEFF0.toInt()
    private val board = 0xFF1E2124.toInt()
    private val panel = 0xFF0F1113.toInt()
    private val accentOn = 0x38FFFFFF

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

        placeInput = EditText(this).apply {
            setText(places.currentName)
            setTextColor(ink)
            setHintTextColor(0xFF888888.toInt())
            setSingleLine()
            hint = "장소"
            background = null
            textSize = 12f
            minHeight = 0
            setPadding(dp(4), dp(2), dp(4), dp(2))
        }
        val saveBtn = miniBtn("저장") { savePlace() }
        val pickBtn = miniBtn("선택") { pickPlace() }
        val delBtn = miniBtn("지우기") {
            places.deletePlace(places.currentPlaceId)
            applyCurrentPlace()
        }
        val ndiBtn = miniBtn("NDI") { browser.start() }
        val header = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            setBackgroundColor(0xB3000000.toInt())
            setPadding(dp(8), dp(3), dp(8), dp(3))
            gravity = Gravity.CENTER_VERTICAL
            minimumHeight = dp(30)
            addView(placeInput, LinearLayout.LayoutParams(dp(120), ViewGroup.LayoutParams.WRAP_CONTENT))
            addView(saveBtn)
            addView(pickBtn)
            addView(delBtn)
            addView(View(this@MainActivity), LinearLayout.LayoutParams(0, 1, 1f))
            addView(ndiBtn)
        }

        phoneTabs = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            setPadding(dp(8), dp(4), dp(8), dp(4))
        }
        rootSlots = LinearLayout(this).apply {
            orientation = if (isWide()) LinearLayout.HORIZONTAL else LinearLayout.VERTICAL
            setBackgroundColor(panel)
        }

        val body = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(panel)
            addView(header, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
            if (!isWide()) addView(phoneTabs)
            addView(rootSlots, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f))
        }
        setContentView(body)
        applySystemInsets(body)

        applyCurrentPlace()
        rebuildPhoneTabs()
        rebuildSlotLayout()
        browser.start()
        for (s in slots) {
            if (s.ndiName.isNotEmpty()) s.startReceiving(s.ndiName)
        }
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
                        it.setMargins(2, 2, 2, 2)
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
            val b = Button(this).apply {
                text = slots[i].tabTitle()
                textSize = 12f
                isEnabled = phoneSlot != i
                setOnClickListener {
                    phoneSlot = i
                    rebuildPhoneTabs()
                    rebuildSlotLayout()
                }
            }
            phoneTabs.addView(b, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        }
    }

    private fun refreshSlot(index: Int) {
        runOnUiThread {
            if (index in slotViews.indices) slotViews[index].bind()
            if (!isWide()) rebuildPhoneTabs()
        }
    }

    private fun savePlace() {
        val name = placeInput.text?.toString()?.trim().orEmpty()
        val arr = JSONArray()
        for (s in slots) arr.put(s.snapshotJson())
        val json = arr.toString()
        if (places.places.any { it.id == places.currentPlaceId }) {
            places.saveCurrent(name.ifEmpty { places.currentName }, json)
        } else {
            places.saveAsNew(name.ifEmpty { "장소" }, json)
        }
        placeInput.setText(places.currentName)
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
            .setTitle("장소")
            .setItems(list.map { it.name }.toTypedArray()) { _, which ->
                places.selectPlace(list[which].id)
                applyCurrentPlace()
            }
            .setNegativeButton("취소", null)
            .show()
    }

    private fun applyCurrentPlace() {
        placeInput.setText(places.currentName)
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

    private fun miniBtn(title: String, click: () -> Unit): Button =
        Button(this).apply {
            text = title
            textSize = 11f
            setPadding(dp(8), dp(2), dp(8), dp(2))
            minimumHeight = 0
            minHeight = 0
            minimumWidth = 0
            minWidth = 0
            setOnClickListener { click() }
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

    private fun dp(v: Int): Int = (v * resources.displayMetrics.density).toInt()

    private inner class SlotUi(val session: SlotSession) {
        val root = LinearLayout(this@MainActivity)
        private val camTitle = TextView(this@MainActivity)
        private val linkDot = View(this@MainActivity)
        private val heldLabel = TextView(this@MainActivity)
        private val preview = object : View(this@MainActivity) {
            private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
            private val dst = RectF()
            override fun onDraw(canvas: Canvas) {
                canvas.drawColor(Color.BLACK)
                val bmp = session.preview
                if (bmp == null || bmp.isRecycled) return
                val aspect = bmp.width.toFloat() / max(bmp.height, 1).toFloat()
                val byW = width / max(aspect, 0.01f)
                val drawH = if (byW <= height) byW else height.toFloat()
                val drawW = drawH * aspect
                val left = (width - drawW) / 2f
                val top = (height - drawH) / 2f
                dst.set(left, top, left + drawW, top + drawH)
                paint.isFilterBitmap = false
                canvas.drawBitmap(bmp, null, dst, paint)
            }
        }
        private val pathStatus = TextView(this@MainActivity)
        private val pathDot = View(this@MainActivity)
        private val pathAction = TextView(this@MainActivity)
        private val pad = ControlPadView(this@MainActivity)
        private val presetsGrid = GridLayout(this@MainActivity)
        private lateinit var bleChip: Button
        private lateinit var wifiChip: Button
        private lateinit var ptzChip: TextView
        private val modeBtns = arrayOfNulls<Button>(3)
        private val speedBtns = arrayOfNulls<Button>(3)
        private lateinit var trackBtn: Button
        private lateinit var stillBtn: Button
        private lateinit var homeBtn: Button
        private lateinit var panicBtn: Button
        private lateinit var padFrame: FrameLayout
        private lateinit var previewLp: LinearLayout.LayoutParams
        private lateinit var padLp: LinearLayout.LayoutParams

        init {
            root.orientation = LinearLayout.VERTICAL
            root.setBackgroundColor(board)

            camTitle.apply {
                setTextColor(ink)
                textSize = 13f
                setTypeface(typeface, android.graphics.Typeface.BOLD)
                maxLines = 1
            }
            linkDot.setBackgroundColor(0xFF888888.toInt())
            heldLabel.apply {
                setTextColor(0xFFFF9800.toInt())
                textSize = 10f
                visibility = View.GONE
            }
            val camBar = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.HORIZONTAL
                setBackgroundColor(0x59000000)
                setPadding(dp(8), dp(6), dp(8), dp(6))
                gravity = Gravity.CENTER_VERTICAL
                minimumHeight = dp(36)
                setOnClickListener { showNdiSheet() }
                addView(linkDot, LinearLayout.LayoutParams(dp(8), dp(8)).also { it.rightMargin = dp(6) })
                addView(camTitle, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
                addView(TextView(this@MainActivity).apply {
                    text = "▾"
                    setTextColor(0xFFAAAAAA.toInt())
                })
                addView(heldLabel)
            }

            bleChip = chip("BLE") {
                session.setOsmoLink(SlotSession.DriveKind.OSMO)
                showOsmoSheet()
            }
            wifiChip = chip("WiFi") {
                session.setOsmoLink(SlotSession.DriveKind.TCP)
                showTcpSheet()
            }
            ptzChip = TextView(this@MainActivity).apply {
                text = "PTZ"
                setTextColor(ink)
                textSize = 12f
                setPadding(dp(10), dp(6), dp(10), dp(6))
                setBackgroundColor(0x14FFFFFF)
                visibility = View.GONE
                setOnClickListener {
                    session.applyDriveKind(SlotSession.DriveKind.PTZ)
                    showPtzSheet()
                    bind()
                }
            }
            pathDot.setBackgroundColor(0xFF888888.toInt())
            pathStatus.apply {
                setTextColor(ink)
                textSize = 12f
                setTypeface(typeface, android.graphics.Typeface.BOLD)
                maxLines = 1
            }
            pathAction.apply {
                setTextColor(0xFF888888.toInt())
                textSize = 11f
            }
            val pathRow = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                minimumHeight = dp(22)
                setOnClickListener { openPathSheet() }
                addView(pathDot, LinearLayout.LayoutParams(dp(8), dp(8)).also { it.rightMargin = dp(6) })
                addView(pathStatus, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
                addView(pathAction)
            }
            val chipRow = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                addView(bleChip)
                addView(wifiChip)
                addView(ptzChip)
                addView(View(this@MainActivity), LinearLayout.LayoutParams(0, 1, 1f))
            }
            val driveBar = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.VERTICAL
                setPadding(dp(6), dp(4), dp(6), dp(4))
                minimumHeight = dp(48)
                addView(chipRow)
                addView(pathRow)
            }

            presetsGrid.columnCount = 2
            presetsGrid.useDefaultMargins = false

            pad.onAxes = { p, t, y, z ->
                val sp = when (session.speedTier) {
                    0 -> 0.28f
                    2 -> 1f
                    else -> 0.55f
                }
                session.setAxes(p * sp, t * sp, y * sp, z * sp)
            }
            pad.onDeadman = { session.deadman() }

            homeBtn = leftoverBtn("홈") { session.recenter() }
            panicBtn = leftoverBtn("패닉") { session.panicStop() }
            trackBtn = leftoverBtn("추적") { session.toggleSubjectTracking(); bind() }
            stillBtn = leftoverBtn("스틸") { session.captureStill() }

            val modeRow = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.HORIZONTAL
                listOf("L" to 0, "F" to 1, "P" to 2).forEach { (t, m) ->
                    val b = leftoverBtn(t) { session.setMode(m); bind() }
                    modeBtns[m] = b
                    addView(b, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).also {
                        it.setMargins(dp(2), 0, dp(2), 0)
                    })
                }
            }
            val speedRow = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.HORIZONTAL
                setBackgroundColor(0x73000000)
                listOf("느림" to 0, "보통" to 1, "빠름" to 2).forEach { (t, tier) ->
                    val b = leftoverBtn(t) { session.applySpeedTier(tier); bind() }
                    speedBtns[tier] = b
                    addView(b, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT))
                }
            }
            val leftCol = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.VERTICAL
                addView(homeBtn)
                addView(panicBtn)
            }
            val rightCol = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.VERTICAL
                addView(trackBtn)
                addView(stillBtn)
            }

            padFrame = FrameLayout(this@MainActivity).apply {
                addView(pad, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
                addView(
                    modeRow,
                    FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.TOP or Gravity.CENTER_HORIZONTAL).also {
                        it.topMargin = dp(4)
                    },
                )
                addView(
                    leftCol,
                    FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.START or Gravity.CENTER_VERTICAL).also {
                        it.leftMargin = dp(4)
                    },
                )
                addView(
                    rightCol,
                    FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.END or Gravity.CENTER_VERTICAL).also {
                        it.rightMargin = dp(4)
                    },
                )
                addView(
                    speedRow,
                    FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL).also {
                        it.bottomMargin = dp(4)
                    },
                )
            }

            previewLp = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(120))
            padLp = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f)

            root.addView(camBar)
            root.addView(preview, previewLp)
            root.addView(divider())
            root.addView(driveBar)
            root.addView(divider())
            root.addView(
                presetsGrid,
                LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).also {
                    it.setMargins(dp(4), dp(2), dp(4), dp(2))
                },
            )
            root.addView(divider())
            root.addView(padFrame, padLp)
            root.addOnLayoutChangeListener { _, _, top, _, bottom, _, _, _, _ ->
                applyHeightBudget(bottom - top)
            }
            bind()
        }

        private fun divider(): View =
            View(this@MainActivity).apply {
                setBackgroundColor(0x1FFFFFFF)
                layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 1)
            }

        private fun applyHeightBudget(totalH: Int) {
            if (totalH <= 0) return
            val tight = totalH < dp(520)
            val camH = dp(36)
            val driveH = dp(48)
            val presetsH = if (tight) dp(100) else dp(132)
            val fixed = camH + driveH + presetsH + 3
            val minPad = if (tight) dp(88) else dp(124)
            val idealPreview = (root.width * 9f / 16f).toInt().coerceAtLeast(dp(72))
            val maxPreview = max(dp(72), totalH - fixed - minPad)
            val previewH = min(idealPreview, maxPreview)
            val padH = max(minPad, totalH - fixed - previewH)
            if (previewLp.height != previewH) {
                previewLp.height = previewH
                preview.layoutParams = previewLp
            }
            if (padLp.height != padH || padLp.weight != 0f) {
                padLp.height = padH
                padLp.weight = 0f
                padFrame.layoutParams = padLp
            }
        }

        fun bind() {
            camTitle.text = session.tabTitle()
            pathStatus.text = session.pathStatusLine
            pathAction.text = session.pathActionLabel
            pathDot.setBackgroundColor(pathDotColor())
            styleChip(bleChip, session.driveKind == SlotSession.DriveKind.OSMO)
            styleChip(wifiChip, session.driveKind == SlotSession.DriveKind.TCP)
            val showPtz = session.isCertainPtzNdi() || session.driveKind == SlotSession.DriveKind.PTZ
            ptzChip.visibility = if (showPtz) View.VISIBLE else View.GONE
            ptzChip.setBackgroundColor(if (session.driveKind == SlotSession.DriveKind.PTZ) accentOn else 0x14FFFFFF)
            val osmoOn = session.osmoActionsEnabled
            val alpha = if (osmoOn) 1f else 0.35f
            trackBtn.alpha = alpha
            stillBtn.alpha = alpha
            trackBtn.isEnabled = osmoOn
            stillBtn.isEnabled = osmoOn
            trackBtn.text = if (session.subjectTracking) "추적ON" else "추적"
            for (i in 0..2) {
                modeBtns[i]?.isEnabled = osmoOn
                modeBtns[i]?.alpha = if (session.selectedMode == i && osmoOn) 1f else alpha * 0.7f
            }
            for (i in 0..2) {
                speedBtns[i]?.alpha = if (session.speedTier == i) 1f else 0.55f
            }
            homeBtn.isEnabled = session.driveKind != SlotSession.DriveKind.PREVIEW
            panicBtn.isEnabled = session.driveKind != SlotSession.DriveKind.PREVIEW
            rebuildPresets()
            preview.invalidate()
            pad.invalidate()
            if (root.height > 0) applyHeightBudget(root.height)
        }

        private fun pathDotColor(): Int {
            val line = session.pathStatusLine
            return when {
                line.contains("연결됨") -> 0xFF59D173.toInt()
                line.contains("연결 중") || line.contains("스캔") || line.contains("목록") || line.contains("찾는") ->
                    0xFFF2C747.toInt()
                else -> 0x8C888888.toInt()
            }
        }

        private fun styleChip(b: Button, on: Boolean) {
            b.setBackgroundColor(if (on) accentOn else 0x14FFFFFF)
            b.alpha = if (on) 1f else 0.85f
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
                    setPadding(dp(6), dp(10), dp(6), dp(10))
                    setBackgroundColor(
                        when {
                            selected -> accentOn
                            saved -> 0x1FFFFFFF
                            else -> 0x0FFFFFFF
                        },
                    )
                    setOnClickListener { session.recallPreset(preset.id); bind() }
                    setOnLongClickListener {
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

        private fun openPathSheet() {
            when (session.driveKind) {
                SlotSession.DriveKind.OSMO -> showOsmoSheet()
                SlotSession.DriveKind.TCP -> showTcpSheet()
                SlotSession.DriveKind.PTZ -> showPtzSheet()
                SlotSession.DriveKind.PREVIEW -> {
                    session.setOsmoLink(SlotSession.DriveKind.TCP)
                    showTcpSheet()
                }
            }
        }

        private fun showNdiSheet() {
            browser.start()
            val items = browser.items.filter { !SlotSession.isLoopback(it.name) }
            val labels = if (items.isEmpty()) {
                arrayOf(browser.note.ifEmpty { "소스 없음 · 헤더에서 NDI 갱신" })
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
                setHintTextColor(0xFF666666.toInt())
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

        private fun showPtzSheet() {
            val ptzIp = EditText(this@MainActivity).apply {
                hint = "PTZ IP"
                setText(session.ptzHostDraft)
                setTextColor(ink)
                setSingleLine()
            }
            val ptzPort = EditText(this@MainActivity).apply {
                hint = "포트"
                setText(session.ptzViscaPort.toString())
                inputType = InputType.TYPE_CLASS_NUMBER
                setSingleLine()
            }
            val box = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.VERTICAL
                setPadding(dp(16), dp(8), dp(16), dp(4))
                addView(ptzIp)
                addView(ptzPort)
            }
            AlertDialog.Builder(this@MainActivity)
                .setTitle("PTZ IP")
                .setView(box)
                .setPositiveButton("저장") { _, _ ->
                    session.ptzHostDraft = ptzIp.text?.toString().orEmpty()
                    session.ptzViscaPort = ptzPort.text?.toString()?.toIntOrNull()?.takeIf { it > 0 } ?: 1259
                    session.applyDriveKind(SlotSession.DriveKind.PTZ)
                    session.saveDrive()
                    bind()
                }
                .setNegativeButton("닫기", null)
                .show()
        }

        private fun showOsmoSheet() {
            session.setOsmoLink(SlotSession.DriveKind.OSMO)
            bind()
            val dlg = Dialog(this@MainActivity)
            dlg.requestWindowFeature(Window.FEATURE_NO_TITLE)
            val box = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.VERTICAL
                setBackgroundColor(board)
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
                        setTextColor(0xFF888888.toInt())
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
                setTextColor(0xFF888888.toInt())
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
                setBackgroundDrawable(ColorDrawable(0xE6101214.toInt()))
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

        private fun chip(title: String, click: () -> Unit): Button =
            Button(this@MainActivity).apply {
                text = title
                textSize = 12f
                setPadding(dp(12), dp(6), dp(12), dp(6))
                minimumHeight = 0
                minHeight = 0
                minimumWidth = 0
                minWidth = 0
                setOnClickListener { click(); bind() }
            }

        private fun leftoverBtn(title: String, click: () -> Unit): Button =
            Button(this@MainActivity).apply {
                text = title
                textSize = 11f
                setPadding(dp(8), dp(4), dp(8), dp(4))
                minimumHeight = 0
                minHeight = 0
                minimumWidth = 0
                minWidth = 0
                setOnClickListener { click() }
            }
    }
}
