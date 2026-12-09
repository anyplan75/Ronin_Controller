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
import android.widget.GridLayout
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import org.json.JSONArray
import kotlin.math.max
import kotlin.math.min

/**
 * NDI Mobile Control — iOS TF17 의도 동일.
 * 탭=카메라명 · NDI 시트 · 16:9 미리보기 · 프리셋 2열(탭실행/길게이름저장) ·
 * 남는사각 원·모서리 줌/요 · Osmo 즉시표시 · 장소 · TCP 고급 숨김 · LOCALHOST 없음.
 * Osmo 선택(칩·페어·시트)은 하단 패드와 겹치지 않음 · 시스템 inset 반영.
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
    private var showTcpAdvanced = false

    private val ink = 0xFFEEEFF0.toInt()
    private val board = 0xFF1E2124.toInt()
    private val panel = 0xFF0F1113.toInt()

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
        browser = NdiSourceBrowser(this) { runOnUiThread { /* sheet refreshes on open */ } }

        placeInput = EditText(this).apply {
            setText(places.currentName)
            setTextColor(ink)
            setHintTextColor(0xFF888888.toInt())
            setSingleLine()
            hint = "장소"
            background = null
            textSize = 14f
        }
        val saveBtn = smallBtn("저장") { savePlace() }
        val pickBtn = smallBtn("선택") { pickPlace() }
        val delBtn = smallBtn("지우기") {
            places.deletePlace(places.currentPlaceId)
            applyCurrentPlace()
        }
        val ndiBtn = smallBtn("NDI") { browser.start() }
        val header = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            setBackgroundColor(0xFF000000.toInt())
            setPadding(dp(10), dp(6), dp(10), dp(6))
            gravity = Gravity.CENTER_VERTICAL
            addView(placeInput, LinearLayout.LayoutParams(dp(140), ViewGroup.LayoutParams.WRAP_CONTENT))
            addView(saveBtn)
            addView(pickBtn)
            addView(delBtn)
            addView(View(this@MainActivity), LinearLayout.LayoutParams(0, 1, 1f))
            addView(ndiBtn)
        }

        phoneTabs = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            setPadding(dp(10), dp(6), dp(10), dp(6))
        }
        rootSlots = LinearLayout(this).apply {
            orientation = if (isWide()) LinearLayout.HORIZONTAL else LinearLayout.VERTICAL
            setBackgroundColor(panel)
        }

        val body = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(panel)
            addView(header)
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

    /** 상태바·내비 제스처 영역이 헤더/패드와 겹치지 않게. */
    private fun applySystemInsets(target: View) {
        val baseL = target.paddingLeft
        val baseT = target.paddingTop
        val baseR = target.paddingRight
        val baseB = target.paddingBottom
        target.setOnApplyWindowInsetsListener { v, insets ->
            val top = insets.systemWindowInsetTop
            val bottom = insets.systemWindowInsetBottom
            val left = insets.systemWindowInsetLeft
            val right = insets.systemWindowInsetRight
            v.setPadding(
                baseL + left,
                baseT + min(top, dp(10)),
                baseR + right,
                baseB + min(bottom, dp(12)),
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
                rootSlots.addView(ui.root, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.MATCH_PARENT, 1f).also {
                    it.setMargins(2, 2, 2, 2)
                })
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
            val title = slots[i].tabTitle()
            val b = Button(this).apply {
                text = title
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
        val names = places.places.map { it.name }.toTypedArray()
        AlertDialog.Builder(this)
            .setTitle("장소")
            .setItems(names) { _, which ->
                places.selectPlace(places.places[which].id)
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
        val need = mutableListOf<String>()
        if (Build.VERSION.SDK_INT >= 31) {
            need += Manifest.permission.BLUETOOTH_SCAN
            need += Manifest.permission.BLUETOOTH_CONNECT
        }
        if (Build.VERSION.SDK_INT >= 33) {
            need += Manifest.permission.NEARBY_WIFI_DEVICES
        } else {
            need += Manifest.permission.ACCESS_FINE_LOCATION
        }
        val missing = need.filter { checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }
        if (missing.isNotEmpty()) requestPermissions(missing.toTypedArray(), 2001)
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        // 가로/세로·폴드 전환 시 패드 높이·칸 배치 다시
        rebuildPhoneTabs()
        rebuildSlotLayout()
    }

    override fun onDestroy() {
        browser.stop()
        for (s in slots) s.dispose()
        super.onDestroy()
    }

    private fun smallBtn(title: String, click: () -> Unit): Button =
        Button(this).apply {
            text = title
            textSize = 11f
            setOnClickListener { click() }
            minimumWidth = 0
            minWidth = 0
        }

    /** Osmo Lock/Follow/FPV — TF 한 줄 유지, 살짝만 키움. */
    private fun modeBtn(title: String, click: () -> Unit): Button =
        Button(this).apply {
            text = title
            textSize = 12f
            setOnClickListener { click() }
            minimumWidth = 0
            minWidth = 0
            minHeight = dp(36)
            setPadding(dp(6), dp(6), dp(6), dp(6))
        }

    private fun dp(v: Int): Int = (v * resources.displayMetrics.density).toInt()

    /** 한 칸 UI — TF17. */
    private inner class SlotUi(val session: SlotSession) {
        val root = LinearLayout(this@MainActivity)
        private val camTitle = TextView(this@MainActivity)
        private val linkDot = View(this@MainActivity)
        private val heldLabel = TextView(this@MainActivity)
        private val preview = object : View(this@MainActivity) {
            private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
            private val dst = RectF()
            override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
                val w = MeasureSpec.getSize(widthMeasureSpec)
                val h = (w * 9f / 16f).toInt()
                setMeasuredDimension(w, h)
            }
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
        private val driveStatus = TextView(this@MainActivity)
        private val osmoLine = TextView(this@MainActivity)
        private val osmoDot = View(this@MainActivity)
        private val pad = ControlPadView(this@MainActivity)
        private val zoomFader = ZoomFaderView(this@MainActivity)
        private val presetsGrid = GridLayout(this@MainActivity)
        private val tcpBox = LinearLayout(this@MainActivity)
        private val ptzBox = LinearLayout(this@MainActivity)
        private val speedLabel = arrayOfNulls<Button>(3)
        private lateinit var osmoChip: Button
        private lateinit var ptzChip: Button
        private lateinit var osmoRow: LinearLayout
        private lateinit var trackBtn: Button

        init {
            root.orientation = LinearLayout.VERTICAL
            root.setBackgroundColor(board)

            camTitle.apply {
                setTextColor(ink)
                textSize = 14f
                setTypeface(typeface, android.graphics.Typeface.BOLD)
            }
            linkDot.setBackgroundColor(0xFF888888.toInt())
            heldLabel.apply {
                setTextColor(0xFFFF9800.toInt())
                textSize = 11f
                visibility = View.GONE
            }
            val camBar = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.HORIZONTAL
                setBackgroundColor(0x59000000)
                setPadding(dp(10), dp(8), dp(10), dp(8))
                gravity = Gravity.CENTER_VERTICAL
                setOnClickListener { showNdiSheet() }
                addView(linkDot, LinearLayout.LayoutParams(dp(8), dp(8)).also { it.rightMargin = dp(6) })
                addView(camTitle, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
                addView(TextView(this@MainActivity).apply {
                    text = "▾"
                    setTextColor(0xFFAAAAAA.toInt())
                })
                addView(heldLabel)
            }

            osmoChip = chip("Osmo") {
                session.applyDriveKind(SlotSession.DriveKind.OSMO)
                showOsmoSheet()
            }
            ptzChip = chip("PTZ") {
                session.applyDriveKind(SlotSession.DriveKind.PTZ)
                bind()
            }
            val moreBtn = Button(this@MainActivity).apply {
                text = "···"
                textSize = 14f
                setOnClickListener { showDriveMore() }
            }
            driveStatus.apply {
                setTextColor(0xFFAAAAAA.toInt())
                textSize = 11f
                setSingleLine()
            }
            osmoDot.setBackgroundColor(0xFF888888.toInt())
            osmoLine.apply {
                setTextColor(ink)
                textSize = 11f
                setSingleLine()
            }
            // Osmo|PTZ|…|끊김/페어 — 한 줄. 상태 칸 고정 폭(플레이스홀더) → 아래 안 밀림.
            osmoRow = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setPadding(dp(8), dp(4), dp(8), dp(4))
                setBackgroundColor(0x14FFFFFF)
                minimumWidth = dp(120)
                setOnClickListener { showOsmoSheet() }
                addView(osmoDot, LinearLayout.LayoutParams(dp(8), dp(8)).also { it.rightMargin = dp(5) })
                addView(osmoLine, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
                addView(TextView(this@MainActivity).apply {
                    text = "페어"
                    setTextColor(0xFF888888.toInt())
                    textSize = 11f
                })
            }
            // Osmo|PTZ|…|상태 — 상태 칸이 남는 가로를 채움(높이 고정, 「경유」와 동일).
            val driveRow = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.HORIZONTAL
                setPadding(dp(6), dp(4), dp(6), dp(4))
                gravity = Gravity.CENTER_VERTICAL
                addView(osmoChip)
                addView(ptzChip)
                addView(moreBtn)
                addView(
                    osmoRow,
                    LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f),
                )
            }

            presetsGrid.apply {
                // Control25 비율 · 공간 좁아 3×3=9.
                columnCount = 3
                useDefaultMargins = true
            }
            rebuildPresets()

            // Control25: 모드 위 · 레이더+줌 · 하단 속도/홈/정지
            // Osmo 상태 줄이 옆 고정으로 빠진 높이만큼 하단 버튼 키움.
            val homeBtn = Button(this@MainActivity).apply {
                text = "홈"
                textSize = 13f
                setTypeface(typeface, android.graphics.Typeface.BOLD)
                minHeight = dp(44)
                setPadding(dp(12), dp(10), dp(12), dp(10))
                setOnClickListener { session.recenter() }
            }
            val stopBtn = Button(this@MainActivity).apply {
                text = "정지"
                textSize = 13f
                setTypeface(typeface, android.graphics.Typeface.BOLD)
                minHeight = dp(44)
                setPadding(dp(14), dp(10), dp(14), dp(10))
                setOnClickListener { session.panicStop() }
            }
            // 피사체 추적: 속도|추적|홈|정지 가운데(원과 겹치지 않음).
            trackBtn = Button(this@MainActivity).apply {
                text = "피사체 추적"
                textSize = 12f
                setTypeface(typeface, android.graphics.Typeface.BOLD)
                minHeight = dp(44)
                setPadding(dp(8), dp(10), dp(8), dp(10))
                setOnClickListener {
                    session.toggleSubjectTracking()
                    bind()
                }
            }
            val speedBar = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.HORIZONTAL
                setBackgroundColor(0x14FFFFFF)
                listOf("느림" to 0, "보통" to 1, "빠름" to 2).forEach { (t, tier) ->
                    val b = Button(this@MainActivity).apply {
                        text = t
                        textSize = 13f
                        setTypeface(typeface, android.graphics.Typeface.BOLD)
                        minHeight = dp(44)
                        setPadding(dp(8), dp(10), dp(8), dp(10))
                        setOnClickListener { session.applySpeedTier(tier); bind() }
                    }
                    speedLabel[tier] = b
                    addView(b, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
                }
            }
            driveStatus.setPadding(dp(6), 0, 0, 0)
            val bottomBar = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.HORIZONTAL
                setPadding(dp(6), dp(6), dp(6), dp(8))
                gravity = Gravity.CENTER_VERTICAL
                addView(speedBar, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
                addView(trackBtn)
                addView(homeBtn)
                addView(stopBtn)
            }
            // driveStatus는 모드 줄 등 다른 곳에 쓰이거나 숨김 — 하단은 속도|추적|홈|정지.
            driveStatus.visibility = View.GONE
            pad.onAxes = { p, t, y, z ->
                val sp = when (session.speedTier) {
                    0 -> 0.28f
                    2 -> 1f
                    else -> 0.55f
                }
                session.setAxes(p * sp, t * sp, y * sp, z * sp)
            }
            pad.onDeadman = { session.deadman() }
            pad.onTrackTap = null
            pad.showTrackButton = false
            zoomFader.onNudge = { d -> session.nudgeZoom(d); zoomFader.factor = session.zoomFactor }
            // 세로 드래그 슬라이더(올리고 내리기) — +/- 버튼만이 아님.
            zoomFader.onFactor = { f ->
                session.applyZoom(f)
                zoomFader.factor = session.zoomFactor
            }
            zoomFader.factor = session.zoomFactor

            val modeRow = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.HORIZONTAL
                setPadding(dp(6), dp(6), dp(6), dp(4))
                listOf("Lock" to 0, "Follow" to 1, "FPV" to 2).forEach { (t, m) ->
                    addView(
                        modeBtn(t) { session.setMode(m); bind() },
                        LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).also {
                            it.setMargins(dp(3), 0, dp(3), 0)
                        },
                    )
                }
            }

            // TCP advanced (hidden by default)
            val ip = EditText(this@MainActivity).apply {
                hint = "TCP IP"
                setText(session.ipDraft)
                setTextColor(ink)
                setHintTextColor(0xFF666666.toInt())
                setSingleLine()
                textSize = 12f
                tag = "tcpIp"
            }
            tcpBox.apply {
                orientation = LinearLayout.VERTICAL
                visibility = View.GONE
                setPadding(dp(8), dp(4), dp(8), dp(4))
                addView(
                    LinearLayout(this@MainActivity).apply {
                        orientation = LinearLayout.HORIZONTAL
                        addView(ip, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
                        addView(smallBtn("연결") {
                            session.ipDraft = SlotSession.scrubHost(ip.text?.toString().orEmpty())
                            ip.setText(session.ipDraft)
                            session.applyDriveKind(SlotSession.DriveKind.TCP)
                            session.connectFromDraft()
                        })
                    },
                )
            }

            val ptzIp = EditText(this@MainActivity).apply {
                hint = "PTZ IP"
                setText(session.ptzHostDraft)
                setTextColor(ink)
                setHintTextColor(0xFF666666.toInt())
                setSingleLine()
                textSize = 12f
                tag = "ptzIp"
            }
            val ptzPort = EditText(this@MainActivity).apply {
                hint = "포트"
                setText(session.ptzViscaPort.toString())
                setTextColor(ink)
                inputType = InputType.TYPE_CLASS_NUMBER
                setSingleLine()
                textSize = 12f
                tag = "ptzPort"
            }
            ptzBox.apply {
                orientation = LinearLayout.HORIZONTAL
                visibility = View.GONE
                setPadding(dp(8), dp(4), dp(8), dp(4))
                addView(ptzIp, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
                addView(ptzPort, LinearLayout.LayoutParams(dp(72), ViewGroup.LayoutParams.WRAP_CONTENT))
            }
            ptzIp.setOnFocusChangeListener { _, has ->
                if (!has) {
                    session.ptzHostDraft = ptzIp.text?.toString().orEmpty()
                    session.saveDrive()
                }
            }
            ptzPort.setOnFocusChangeListener { _, has ->
                if (!has) {
                    session.ptzViscaPort = ptzPort.text?.toString()?.toIntOrNull()?.takeIf { it > 0 } ?: 1259
                    session.saveDrive()
                }
            }

            // 위: 캠·미리보기·Osmo(항상 패드 위, 가림 금지)
            // 가운데: 프리셋·TCP/PTZ 스크롤
            // 아래: 패드(남은 사각만) — 위에 겹치지 않음
            val midScroll = ScrollView(this@MainActivity).apply {
                isFillViewport = false
                overScrollMode = View.OVER_SCROLL_IF_CONTENT_SCROLLS
                addView(
                    LinearLayout(this@MainActivity).apply {
                        orientation = LinearLayout.VERTICAL
                        addView(presetsGrid, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
                        addView(tcpBox)
                        addView(ptzBox)
                    },
                    ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT),
                )
            }
            val padBlock = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.VERTICAL
                setBackgroundColor(board)
                addView(modeRow)
                val padH = padHeightPx()
                val padRow = LinearLayout(this@MainActivity).apply {
                    orientation = LinearLayout.HORIZONTAL
                    setPadding(dp(6), 0, dp(6), 0)
                    addView(pad, LinearLayout.LayoutParams(0, padH, 1f))
                    addView(zoomFader, LinearLayout.LayoutParams(dp(44), padH).also {
                        it.leftMargin = dp(6)
                    })
                }
                addView(padRow)
                addView(bottomBar)
            }

            root.addView(camBar)
            root.addView(preview, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
            root.addView(driveRow)
            root.addView(midScroll, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f))
            root.addView(padBlock, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
            bind()
        }

        /** 폰 세로에서 패드가 Osmo 줄을 덮지 않도록 고정 높이. */
        private fun padHeightPx(): Int {
            val dm = resources.displayMetrics
            val byScreen = (dm.heightPixels * 0.32f).toInt()
            val byWidth = (dm.widthPixels * 0.55f).toInt()
            return max(dp(180), min(byScreen, byWidth))
        }

        fun bind() {
            camTitle.text = session.tabTitle()
            driveStatus.text = session.driveStatusTitle
            driveStatus.setTextColor(
                if (session.driveStatusReady) 0xFF59D173.toInt() else 0xFF888888.toInt(),
            )
            osmoLine.text = session.osmoPairLine
            val line = session.osmoPairLine
            osmoDot.setBackgroundColor(
                when {
                    line.startsWith("연결됨") -> 0xFF59D173.toInt()
                    line.startsWith("실패") || line == "끊김" -> 0x8C888888.toInt()
                    line == "스캔 중" || line == "목록 탭" || line == "연결 중" -> 0xFFF2C747.toInt()
                    else -> 0x8C888888.toInt()
                },
            )
            osmoChip.alpha = if (session.driveKind == SlotSession.DriveKind.OSMO) 1f else 0.7f
            ptzChip.alpha = if (session.driveKind == SlotSession.DriveKind.PTZ) 1f else 0.7f
            // 상태 칸은 항상 자리 유지(투명). GONE 금지 → 아래 레이아웃 안 흔들림.
            val osmoOn = session.driveKind == SlotSession.DriveKind.OSMO
            osmoRow.alpha = if (osmoOn) 1f else 0f
            osmoRow.isEnabled = osmoOn
            osmoRow.isClickable = osmoOn
            ptzBox.visibility = if (session.driveKind == SlotSession.DriveKind.PTZ) View.VISIBLE else View.GONE
            tcpBox.visibility = if (showTcpAdvanced) View.VISIBLE else View.GONE
            for (i in 0..2) {
                speedLabel[i]?.alpha = if (session.speedTier == i) 1f else 0.55f
            }
            rebuildPresets()
            val h = padHeightPx()
            (pad.layoutParams as? LinearLayout.LayoutParams)?.let { lp ->
                if (lp.height != h) {
                    lp.height = h
                    pad.layoutParams = lp
                }
            }
            (zoomFader.layoutParams as? LinearLayout.LayoutParams)?.let { lp ->
                if (lp.height != h) {
                    lp.height = h
                    zoomFader.layoutParams = lp
                }
            }
            zoomFader.factor = session.zoomFactor
            zoomFader.enabledUi = session.driveKind != SlotSession.DriveKind.PREVIEW
            pad.trackingOn = session.subjectTracking
            pad.trackEnabled =
                session.driveKind == SlotSession.DriveKind.OSMO || session.driveKind == SlotSession.DriveKind.TCP
            if (::trackBtn.isInitialized) {
                val on = session.subjectTracking
                trackBtn.setBackgroundColor(if (on) 0xFF2E9E61.toInt() else 0x14FFFFFF)
                trackBtn.alpha =
                    if (session.driveKind == SlotSession.DriveKind.OSMO ||
                        session.driveKind == SlotSession.DriveKind.TCP
                    ) 1f else 0.4f
                trackBtn.isEnabled =
                    session.driveKind == SlotSession.DriveKind.OSMO ||
                        session.driveKind == SlotSession.DriveKind.TCP
            }
            preview.invalidate()
            pad.invalidate()
            zoomFader.invalidate()
        }

        private fun rebuildPresets() {
            presetsGrid.removeAllViews()
            session.ensurePresetCount(9)
            for (preset in session.presets.take(9)) {
                val saved = session.isPresetSaved(preset.id)
                val selected = session.selectedPresetId == preset.id
                val cell = TextView(this@MainActivity).apply {
                    text = preset.title
                    gravity = Gravity.CENTER
                    setTextColor(ink)
                    textSize = 12f
                    // 컴팩트 3×4 — 가로 3칸에서 미리보기·패드를 안 먹음.
                    setPadding(dp(4), dp(7), dp(4), dp(7))
                    setBackgroundColor(
                        when {
                            selected -> 0x38FFFFFF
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

        private fun showDriveMore() {
            AlertDialog.Builder(this@MainActivity)
                .setTitle("조종")
                .setItems(
                    arrayOf(
                        if (session.driveKind == SlotSession.DriveKind.PREVIEW) "✓ 미리보기만" else "미리보기만",
                        if (showTcpAdvanced) "TCP 숨기기" else "TCP 고급…",
                    ),
                ) { _, which ->
                    when (which) {
                        0 -> {
                            session.applyDriveKind(SlotSession.DriveKind.PREVIEW)
                            showTcpAdvanced = false
                        }
                        1 -> {
                            showTcpAdvanced = !showTcpAdvanced
                            if (showTcpAdvanced) session.applyDriveKind(SlotSession.DriveKind.TCP)
                        }
                    }
                    bind()
                }
                .setNegativeButton("닫기", null)
                .show()
        }

        private fun showOsmoSheet() {
            session.applyDriveKind(SlotSession.DriveKind.OSMO)
            bind()
            // 이미 경유·로컬 연결이면 시트 없이 즉시 조종.
            if (session.ble.isDriveReady || session.isRelayDriveReady) {
                if (session.isPhoneCamNdi()) session.bindPhoneCamControl()
                return
            }
            val dlg = Dialog(this@MainActivity)
            dlg.requestWindowFeature(Window.FEATURE_NO_TITLE)
            val box = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.VERTICAL
                setBackgroundColor(board)
                setPadding(dp(16), dp(12), dp(16), dp(12))
            }
            val title = TextView(this@MainActivity).apply {
                text = "Osmo 페어"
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
            val phoneCam = session.isPhoneCamNdi()
            val primaryBtn = smallBtn(
                when {
                    phoneCam && session.client.online -> "경유 TCP 유지 · Osmo 확인"
                    phoneCam -> "경유 TCP 다시 연결"
                    session.ble.isDriveReady -> "이미 연결됨"
                    session.ble.phase == BleGimbal.Phase.SCANNING -> "스캔 중…"
                    else -> "Osmo만 스캔"
                },
            ) {}
            val closeBtn = smallBtn("닫기") { dlg.dismiss() }
            fun refreshList() {
                status.text = session.osmoPairLine
                primaryBtn.text = when {
                    phoneCam && session.client.online -> "경유 TCP 유지 · Osmo 확인"
                    phoneCam -> "경유 TCP 다시 연결"
                    session.ble.isDriveReady -> "이미 연결됨"
                    session.ble.phase == BleGimbal.Phase.SCANNING -> "스캔 중…"
                    session.ble.hasSavedDevice -> "이전 기기 연결"
                    else -> "Osmo만 스캔"
                }
                listBox.removeAllViews()
                if (session.ble.seen.isEmpty()) {
                    listBox.addView(TextView(this@MainActivity).apply {
                        text = when {
                            phoneCam -> "폰캠은 Camera BLE 경유 · 이 기기 스캔은 선택"
                            session.ble.phase == BleGimbal.Phase.SCANNING -> "찾는 중…"
                            else -> "스캔을 누르세요"
                        }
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
                actions.addView(primaryBtn, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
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
                if (session.ble.isDriveReady || session.isRelayDriveReady) {
                    dlg.dismiss()
                }
            }
            primaryBtn.setOnClickListener {
                if (phoneCam) {
                    session.bindPhoneCamControl(force = true)
                } else {
                    session.ble.startSmartConnect()
                }
                refreshList()
            }
            box.addView(title)
            box.addView(status)
            box.addView(TextView(this@MainActivity).apply {
                text = if (phoneCam) {
                    "폰캠 · Camera Osmo 경유(이미 연결이면 즉시 사용)"
                } else {
                    "스캔 → 목록 탭 → 연결됨"
                }
                setTextColor(0xFF888888.toInt())
                textSize = 11f
                setPadding(0, dp(6), 0, dp(6))
            })
            box.addView(actions)
            if (!phoneCam || session.ble.seen.isNotEmpty()) {
                box.addView(
                    ScrollView(this@MainActivity).apply {
                        addView(listBox)
                    },
                    LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f),
                )
            } else {
                // 폰캠: 이 기기 직접 스캔 버튼(선택)
                box.addView(smallBtn("이 기기에서 Osmo만 스캔") {
                    session.ble.startSmartConnect()
                    refreshList()
                })
                box.addView(
                    ScrollView(this@MainActivity).apply {
                        addView(listBox)
                    },
                    LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f),
                )
            }
            dlg.setContentView(
                box,
                ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT),
            )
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
                    if (session.ble.isDriveReady && session.driveKind != SlotSession.DriveKind.OSMO) {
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
            if (phoneCam) {
                session.bindPhoneCamControl()
            } else if (!session.ble.isDriveReady &&
                session.ble.phase != BleGimbal.Phase.SCANNING &&
                session.ble.phase != BleGimbal.Phase.CONNECTING
            ) {
                session.ble.startSmartConnect()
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
                setOnClickListener { click(); bind() }
            }
    }
}
