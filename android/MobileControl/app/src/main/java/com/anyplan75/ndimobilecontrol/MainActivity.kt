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
import android.os.Handler
import android.os.Looper
import android.text.InputType
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.Window
import android.view.WindowManager
import android.widget.ArrayAdapter
import android.widget.Button
import android.widget.CheckBox
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.GridLayout
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.Spinner
import android.widget.TextView
import android.widget.Toast
import com.anyplan75.ndimobilecontrol.intercom.IntercomInviteLink
import com.anyplan75.ndimobilecontrol.intercom.IntercomSession
import com.anyplan75.ndimobilecontrol.intercom.IntercomSettings
import com.anyplan75.ndimobilecontrol.intercom.IntercomStore
import org.json.JSONArray
import kotlin.math.max
import kotlin.math.min

/**
 * Smart Control - OZMO(예전 이름 NDI Mobile Control) — iOS TF17 의도 동일.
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
    private lateinit var placeBtn: TextView
    private lateinit var allRecBtn: TextView
    private lateinit var allSleepBtn: TextView
    private lateinit var allGroup: LinearLayout
    private lateinit var header: LinearLayout
    private lateinit var allBar: LinearLayout
    private lateinit var headerTitle: TextView
    private lateinit var headerNdiBtn: Button
    private lateinit var headerSettingsBtn: Button
    private lateinit var intercom: IntercomSession
    private lateinit var intercomBanner: LinearLayout
    private lateinit var intercomTally: TextView
    private lateinit var intercomMsg: TextView
    /** 설정 창이 열려 있으면 다른 앱이 바꾼 표시 위치를 바로 보여 줌. */
    private var intercomDisplaySpin: android.widget.Spinner? = null
    private lateinit var phoneTabs: LinearLayout
    private lateinit var wifiSsidLabel: TextView
    private var phoneSlot = 0
    private var showTcpAdvanced = false
    private val wifiSsidHandler = Handler(Looper.getMainLooper())
    private val wifiSsidTick = object : Runnable {
        override fun run() {
            refreshWifiSsid()
            wifiSsidHandler.postDelayed(this, 4000L)
        }
    }

    private val ink = 0xFFEEEFF0.toInt()
    private val board = 0xFF1E2124.toInt()
    private val panel = 0xFF0F1113.toInt()
    /** REC 대기 색(#EF4444). */
    private val recRed = 0xFFEF4444.toInt()
    private val recStop = 0xFFC73838.toInt()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // 시스템 제목줄은 기본이 아이콘 밑 이름이라 앱 제목으로 맞춘다.
        title = getString(R.string.app_title)
        // 미리보기·조종 중 화면 꺼짐 방지(Cam·Ctrl 상시).
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        requestRuntimePerms()
        places = PlaceStore(this)
        slots = (0 until 3).map { i ->
            SlotSession(this, i) { refreshSlot(i) }.also { s ->
                s.onSettingsChanged = { persistPlaceQuiet() }
                s.sourceListed = { n -> ::browser.isInitialized && browser.items.any { it.name == n } }
            }
        }
        slotViews = slots.map { SlotUi(it) }
        browser = NdiSourceBrowser(this) { runOnUiThread { /* sheet refreshes on open */ } }

        val titleLabel = TextView(this).apply {
            text = getString(R.string.app_title)
            setTextColor(ink)
            textSize = if (isWide()) 15f else 16f
            setTypeface(typeface, android.graphics.Typeface.BOLD)
            setSingleLine()
        }
        // 칸 위 카메라 이름처럼: 현재 장소 이름 + ▾. 탭 → 목록·저장·새로 저장·지우기.
        placeBtn = TextView(this).apply {
            setTextColor(ink)
            textSize = 14f
            setTypeface(typeface, android.graphics.Typeface.BOLD)
            setSingleLine()
            setPadding(dp(10), dp(8), dp(10), dp(8))
            background = android.graphics.drawable.GradientDrawable().apply {
                cornerRadius = dp(6).toFloat()
                setColor(0x0FFFFFFF)
                setStroke(dp(1), 0x1FFFFFFF)
            }
            setOnClickListener { showPlaceMenu() }
        }
        headerTitle = titleLabel
        headerNdiBtn = smallBtn("NDI") { browser.start() }
        headerSettingsBtn = smallBtn("설정") { showAppSettings() }
        // 전체녹화·전체사진·전체절전: 셋 다 장소 버튼과 같은 네모·색·크기. 상태는 글자로만.
        allRecBtn = headerBox("전체녹화") { allRecToggle(); refreshAllButtons() }
        val allPhotoBtn = headerBox("전체사진") { allPhoto() }
        allSleepBtn = headerBox("전체절전") { allSleepToggle(); refreshAllButtons() }
        allGroup = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            addView(allRecBtn)
            for (b in listOf(allPhotoBtn, allSleepBtn)) {
                addView(b, LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                ).also { it.leftMargin = dp(6) })
            }
        }
        wifiSsidLabel = TextView(this).apply {
            setTextColor(ink)
            textSize = 11f
            setTypeface(typeface, android.graphics.Typeface.BOLD)
            setSingleLine()
            maxWidth = dp(120)
        }
        refreshWifiSsid()
        header = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            setBackgroundColor(0xFF000000.toInt())
            setPadding(if (isWide()) dp(14) else dp(12), dp(6), if (isWide()) dp(14) else dp(12), dp(6))
            gravity = Gravity.CENTER_VERTICAL
        }
        allBar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            setBackgroundColor(0xFF000000.toInt())
            setPadding(dp(12), dp(2), dp(12), dp(6))
            gravity = Gravity.CENTER_VERTICAL
        }
        layoutHeader()
        refreshPlaceLabel()
        refreshAllButtons()

        phoneTabs = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            setPadding(dp(12), dp(6), dp(12), dp(6))
        }
        rootSlots = LinearLayout(this).apply {
            orientation = if (isWide()) LinearLayout.HORIZONTAL else LinearLayout.VERTICAL
            setBackgroundColor(panel)
            // 와이드: 좌우 14px · 폰: 12px — 창/화면 가로 100%.
            val side = if (isWide()) dp(14) else dp(12)
            setPadding(side, dp(4), side, dp(4))
        }

        intercom = IntercomSession(this, IntercomSession.Surface.CONTROL) { refreshIntercomUi() }
        intercomTally = TextView(this).apply {
            setTextColor(Color.WHITE)
            textSize = 11f
            setTypeface(typeface, android.graphics.Typeface.BOLD)
            setPadding(dp(8), dp(4), dp(8), dp(4))
        }
        intercomMsg = TextView(this).apply {
            setTextColor(Color.WHITE)
            textSize = 14f
            setTypeface(typeface, android.graphics.Typeface.BOLD)
            maxLines = 3
        }
        intercomBanner = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(10), dp(8), dp(10), dp(8))
            setBackgroundColor(0xCC15181E.toInt())
            visibility = View.GONE
            addView(intercomTally)
            addView(
                intercomMsg,
                LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).also {
                    it.leftMargin = dp(8)
                },
            )
        }

        val body = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(panel)
            addView(header)
            // 폰은 1줄 헤더에 전체 메뉴를 넣으므로 allBar 숨김.
            if (isWide()) addView(allBar)
            if (!isWide()) addView(phoneTabs)
            addView(intercomBanner, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
            addView(rootSlots, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f))
        }
        setContentView(body)
        applySystemInsets(body)
        // 앱 머리줄과 같은 이름을 두 번 보이는 시스템 제목 줄을 숨겨 높이를 번다.
        // 폰은 높이가 모자라고, 안드로이드 15 태블릿은 머리줄이 제자리로 내려온 만큼 프리셋이 밀려 사라진다.
        if (!isWide() || Build.VERSION.SDK_INT >= 35) actionBar?.hide()

        applyCurrentPlace()
        // 앱 재시작: 장소 세팅은 읽되 지난 NDI/TCP/Osmo 잔존은 전부 비움(새 기기만 붙게).
        for (s in slots) s.clearStaleConnection("앱 시작")
        rebuildPhoneTabs()
        rebuildSlotLayout()
        browser.start()
        wifiSsidHandler.post(wifiSsidTick)
        intercom.startIfNeeded()
    }

    override fun onResume() {
        super.onResume()
        refreshWifiSsid()
        wifiSsidHandler.removeCallbacks(wifiSsidTick)
        wifiSsidHandler.postDelayed(wifiSsidTick, 4000L)
    }

    override fun onPause() {
        wifiSsidHandler.removeCallbacks(wifiSsidTick)
        super.onPause()
    }

    private fun refreshWifiSsid() {
        if (!::wifiSsidLabel.isInitialized) return
        val ssid = ControlWifiSsid.current(this)
        wifiSsidLabel.text = ssid
        wifiSsidLabel.visibility = if (ssid.isEmpty()) View.GONE else View.VISIBLE
        wifiSsidLabel.contentDescription = if (ssid.isEmpty()) null else "Wi‑Fi $ssid"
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

    /** 큰 화면(sw≥600, 태블릿)=3칸. 폰=항상 1칸+탭(가로여도). */
    private fun isWide(): Boolean {
        return resources.configuration.smallestScreenWidthDp >= 600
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
            val selected = phoneSlot == i
            val online = slots[i].client.online
            val row = LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER
                setPadding(dp(4), dp(8), dp(4), dp(8))
                setBackgroundColor(if (selected) 0x2EFFFFFF else 0x0FFFFFFF)
                isClickable = true
                isFocusable = true
                setOnClickListener {
                    if (phoneSlot == i) {
                        // 같은 탭 재탭 → NDI 시트(중복 camBar 대체)
                        slotViews.getOrNull(i)?.openNdiSheet()
                    } else {
                        phoneSlot = i
                        rebuildPhoneTabs()
                        rebuildSlotLayout()
                    }
                }
                val dot = View(this@MainActivity).apply {
                    setBackgroundColor(
                        when {
                            online -> 0xFF59D173.toInt()
                            else -> 0x8C888888.toInt()
                        },
                    )
                }
                addView(dot, LinearLayout.LayoutParams(dp(7), dp(7)).also { it.rightMargin = dp(5) })
                addView(TextView(this@MainActivity).apply {
                    text = slots[i].tabTitle()
                    setTextColor(ink)
                    textSize = 11f
                    setTypeface(typeface, android.graphics.Typeface.BOLD)
                    setSingleLine()
                    maxLines = 1
                }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT))
            }
            phoneTabs.addView(row, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).also {
                it.leftMargin = if (i == 0) 0 else dp(4)
            })
        }
    }

    private fun refreshSlot(index: Int) {
        runOnUiThread {
            if (index in slotViews.indices) slotViews[index].bind()
            if (!isWide()) rebuildPhoneTabs()
            refreshAllButtons()
        }
    }

    private fun slotsJson(): String {
        val arr = JSONArray()
        for (s in slots) arr.put(s.snapshotJson())
        return arr.toString()
    }

    private fun refreshPlaceLabel() {
        placeBtn.text = "${places.currentName} ▾"
        placeBtn.contentDescription = "장소 ${places.currentName}"
    }

    /** 상태는 글자로만(색은 셋 다 같게): 녹화 중 「전체정지」 · 전부 절전이면 「절전해제」. */
    private fun refreshAllButtons() {
        if (!::allRecBtn.isInitialized) return
        val live = livePhoneSlots()
        allRecBtn.text = if (live.any { it.remoteRecording }) "전체정지" else "전체녹화"
        val allAsleep = live.isNotEmpty() && live.all { it.remoteBlackout }
        allSleepBtn.text = if (allAsleep) "절전해제" else "전체절전"
        allGroup.alpha = if (live.isEmpty()) 0.45f else 1f
    }

    /** 장소 버튼과 같은 네모(글자 14 굵게 · 여백 10/8 · 옅은 배경+테두리). */
    private fun headerBox(title: String, click: () -> Unit): TextView =
        TextView(this).apply {
            text = title
            setTextColor(ink)
            textSize = 14f
            setTypeface(typeface, android.graphics.Typeface.BOLD)
            setSingleLine()
            setPadding(dp(10), dp(8), dp(10), dp(8))
            background = android.graphics.drawable.GradientDrawable().apply {
                cornerRadius = dp(6).toFloat()
                setColor(0x0FFFFFFF)
                setStroke(dp(1), 0x1FFFFFFF)
            }
            setOnClickListener { click() }
        }

    /**
     * 와이드(맥·태블릿): 한 줄 풀폭 — 제목·장소 | 전체 버튼 | Wi‑Fi·NDI·설정.
     * 폰: 한 줄 압축 — 제목 | 전체 메뉴 | NDI | 설정 (장소는 전체 메뉴 안).
     */
    private fun layoutHeader() {
        for (v in listOf(headerTitle, placeBtn, allGroup, wifiSsidLabel, headerNdiBtn, headerSettingsBtn)) {
            (v.parent as? ViewGroup)?.removeView(v)
        }
        header.removeAllViews()
        allBar.removeAllViews()
        fun wrap(left: Int = 0, right: Int = 0) = LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.WRAP_CONTENT,
            ViewGroup.LayoutParams.WRAP_CONTENT,
        ).also { it.leftMargin = left; it.rightMargin = right }
        fun gap(weight: Float) = View(this).also {
            it.layoutParams = LinearLayout.LayoutParams(0, 1, weight)
        }
        header.addView(headerTitle)
        if (isWide()) {
            header.addView(placeBtn, wrap(left = dp(10)))
            header.addView(gap(1.3f))
            header.addView(allGroup)
            header.addView(gap(0.7f))
            allBar.visibility = View.GONE
            header.addView(wifiSsidLabel, wrap(right = dp(8)))
            header.addView(headerNdiBtn)
            header.addView(headerSettingsBtn)
        } else {
            allBar.visibility = View.GONE
            header.addView(gap(1f))
            val allMenu = headerBox("전체") { showPhoneAllMenu() }
            header.addView(allMenu, wrap(right = dp(6)))
            header.addView(headerNdiBtn)
            header.addView(headerSettingsBtn)
        }
    }

    /** 아이폰형: 장소 + 전체녹화/사진/절전을 한 메뉴로. */
    private fun showPhoneAllMenu() {
        val live = livePhoneSlots()
        val anyRec = live.any { it.remoteRecording }
        val allAsleep = live.isNotEmpty() && live.all { it.remoteBlackout }
        val items = arrayOf(
            "장소: ${places.currentName}",
            if (anyRec) "전체정지" else "전체녹화",
            "전체사진",
            if (allAsleep) "절전해제" else "전체절전",
        )
        AlertDialog.Builder(this)
            .setTitle("전체 제어")
            .setItems(items) { _, which ->
                when (which) {
                    0 -> showPlaceMenu()
                    1 -> { allRecToggle(); refreshAllButtons() }
                    2 -> allPhoto()
                    3 -> { allSleepToggle(); refreshAllButtons() }
                }
            }
            .setNegativeButton("닫기", null)
            .show()
    }

    /** 장소 목록(✓ 현재) + 저장 · 새로 저장 · 지우기. */
    private fun showPlaceMenu() {
        val list = places.places.toList()
        val items = list.map { (if (it.id == places.currentPlaceId) "✓ " else "    ") + it.name } +
            listOf("저장 (지금 장소에 덮어쓰기)", "새로 저장…", "지우기…")
        AlertDialog.Builder(this)
            .setTitle("장소")
            .setItems(items.toTypedArray()) { _, which ->
                when (which - list.size) {
                    0 -> saveCurrentPlace()
                    1 -> askNewPlace()
                    2 -> confirmDeletePlace()
                    else -> {
                        val p = list[which]
                        if (p.id != places.currentPlaceId) {
                            places.selectPlace(p.id)
                            applyCurrentPlace()
                        }
                    }
                }
            }
            .setNegativeButton("닫기", null)
            .show()
    }

    private fun saveCurrentPlace() {
        if (places.currentPlace == null) {
            askNewPlace()
            return
        }
        places.saveCurrent(null, slotsJson())
        Toast.makeText(this, "「${places.currentName}」 저장됨", Toast.LENGTH_SHORT).show()
    }

    private fun askNewPlace() {
        val input = EditText(this).apply {
            hint = "장소 이름(예: 사무실)"
            setSingleLine()
        }
        AlertDialog.Builder(this)
            .setTitle("새 장소로 저장")
            .setMessage("지금 세 칸의 카메라·조종 설정을 새 장소로 저장합니다.")
            .setView(input)
            .setNegativeButton("취소", null)
            .setPositiveButton("저장") { _, _ ->
                places.saveAsNew(input.text?.toString()?.trim().orEmpty(), slotsJson())
                refreshPlaceLabel()
                Toast.makeText(this, "「${places.currentName}」 새로 저장됨", Toast.LENGTH_SHORT).show()
            }
            .show()
    }

    private fun confirmDeletePlace() {
        if (places.places.size <= 1) {
            Toast.makeText(this, "장소가 하나뿐이라 지울 수 없음", Toast.LENGTH_SHORT).show()
            return
        }
        AlertDialog.Builder(this)
            .setTitle("「${places.currentName}」 지우기")
            .setMessage("이 장소 저장분만 지웁니다. 지금 연결된 카메라는 그대로입니다.")
            .setNegativeButton("취소", null)
            .setPositiveButton("지우기") { _, _ ->
                places.deletePlace(places.currentPlaceId)
                applyCurrentPlace()
            }
            .show()
    }

    /** 온라인인 폰캠 칸만. */
    private fun livePhoneSlots(): List<SlotSession> =
        slots.filter { it.isPhoneCamNdi() && it.client.online }

    /** 하나라도 REC 중이면 전부 정지, 아니면 전부 시작. */
    private fun allRecToggle() {
        val live = livePhoneSlots()
        if (live.isEmpty()) return
        val anyRec = live.any { it.remoteRecording }
        for (s in live) {
            if (anyRec) {
                if (s.remoteRecording) s.toggleRemoteRecord()
            } else if (!s.remoteRecording) {
                s.toggleRemoteRecord()
            }
        }
        for (i in slots.indices) refreshSlot(i)
    }

    private fun allPhoto() {
        for (s in livePhoneSlots()) s.captureStill()
    }

    /** 하나라도 깨어 있으면 전부 절전, 전부 절전이면 전부 해제. */
    private fun allSleepToggle() {
        val live = livePhoneSlots()
        if (live.isEmpty()) return
        val sleepOn = live.any { !it.remoteBlackout }
        for (s in live) s.setRemoteBlackout(sleepOn)
        for (i in slots.indices) refreshSlot(i)
    }

    private fun persistPlaceQuiet() {
        val arr = JSONArray()
        for (s in slots) arr.put(s.snapshotJson())
        places.saveCurrent(null, arr.toString())
    }

    /** Control 설정. 셔터음 기본 ON · 저장(조용한 행사 OFF). 스마트인터컴 연동. */
    private fun showAppSettings() {
        val session = slots.firstOrNull() ?: return
        val soundOn = session.shutterSoundEnabled()
        val box = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(20), dp(12), dp(20), dp(8))
        }
        box.addView(Button(this).apply {
            text = if (soundOn) "셔터음 ON(기본) → OFF · 조용한 행사용" else "셔터음 OFF → ON(기본)"
            setOnClickListener {
                session.setShutterSoundEnabled(!session.shutterSoundEnabled())
                text = if (session.shutterSoundEnabled()) {
                    "셔터음 ON(기본) → OFF · 조용한 행사용"
                } else {
                    "셔터음 OFF → ON(기본)"
                }
            }
        })
        addIntercomSettings(box)
        AlertDialog.Builder(this)
            .setTitle("설정")
            .setView(ScrollView(this).apply { addView(box) })
            .setNegativeButton("닫기", null)
            .show()
    }

    private fun addIntercomSettings(box: LinearLayout) {
        val draft = IntercomStore.load(this)
        box.addView(TextView(this).apply {
            text = "스마트인터컴"
            setTextColor(ink)
            setTypeface(typeface, android.graphics.Typeface.BOLD)
            setPadding(0, dp(12), 0, dp(4))
        })
        box.addView(TextView(this).apply {
            text = "각자 이름·전화번호·비밀번호로 로그인합니다. 처음이면 계정이 만들어집니다. 역할·채널은 선택."
            setTextColor(0xFF888888.toInt())
            textSize = 12f
        })
        val enable = CheckBox(this).apply {
            text = "연동 켜기"
            isChecked = draft.enabled
            setTextColor(ink)
        }
        box.addView(enable)
        val nick = EditText(this).apply {
            hint = "이름"
            setText(draft.nickname)
            setSingleLine()
        }
        box.addView(nick)
        val phone = EditText(this).apply {
            hint = "전화번호"
            setText(draft.phone)
            inputType = InputType.TYPE_CLASS_PHONE
            setSingleLine()
        }
        box.addView(phone)
        val password = EditText(this).apply {
            hint = "비밀번호"
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD
            setSingleLine()
        }
        box.addView(password)
        val roomSpin = Spinner(this)
        val roomIds = intercom.overlapRooms
        if (roomIds.isNotEmpty()) {
            val labels = roomIds.mapIndexed { index, _ -> "방 ${index + 1}" }.toTypedArray()
            roomSpin.adapter = ArrayAdapter(this, android.R.layout.simple_spinner_dropdown_item, labels)
            val picked = roomIds.indexOf(draft.roomId).coerceAtLeast(0)
            roomSpin.setSelection(picked)
            box.addView(roomSpin)
        }
        val roleSpin = Spinner(this)
        val roles = arrayOf("부서감독", "팀원")
        val roleIds = arrayOf("mid", "crew")
        roleSpin.adapter = ArrayAdapter(this, android.R.layout.simple_spinner_dropdown_item, roles)
        roleSpin.setSelection(if (draft.role == "crew") 1 else 0)
        box.addView(roleSpin)
        val chSpin = Spinner(this)
        val channels = arrayOf("전체", "영상", "음향", "조명", "무대")
        val channelIds = arrayOf("ALL", "VIDEO", "AUDIO", "LIGHT", "FLOOR")
        chSpin.adapter = ArrayAdapter(this, android.R.layout.simple_spinner_dropdown_item, channels)
        chSpin.setSelection(channelIds.indexOf(draft.channel).coerceAtLeast(0))
        box.addView(chSpin)
        val displaySpin = Spinner(this)
        val displays = arrayOf("컨트롤만", "카메라에도")
        val displayIds = arrayOf(IntercomStore.DISPLAY_CONTROL_ONLY, IntercomStore.DISPLAY_ALSO_CAMERA)
        displaySpin.adapter = ArrayAdapter(this, android.R.layout.simple_spinner_dropdown_item, displays)
        displaySpin.setSelection(if (draft.display == IntercomStore.DISPLAY_CONTROL_ONLY) 0 else 1)
        intercomDisplaySpin = displaySpin
        box.addView(displaySpin)
        box.addView(TextView(this).apply {
            text = "컨트롤만: 카메라 화면에는 안 띄움. 카메라에도: 탈리와 지시가 같이 보임. 같은 인터컴 방이면 다른 앱 설정도 같이 바뀝니다."
            setTextColor(0xFF888888.toInt())
            textSize = 12f
        })
        val paste = EditText(this).apply {
            hint = "연결 링크 붙여넣기"
            setSingleLine()
        }
        box.addView(paste)
        box.addView(Button(this).apply {
            text = "연결 링크 적용"
            setOnClickListener {
                val parsed = IntercomInviteLink.parse(paste.text?.toString().orEmpty())
                parsed.second?.let { IntercomStore.persistUrl(this@MainActivity, it) }
            }
        })
        box.addView(Button(this).apply {
            text = "저장·입장"
            setOnClickListener {
                val saved = IntercomStore.load(this@MainActivity)
                val pickedRoom = if (roomIds.isNotEmpty()) {
                    roomIds[roomSpin.selectedItemPosition.coerceIn(0, roomIds.lastIndex)]
                } else {
                    saved.roomId
                }
                val next = IntercomSettings(
                    enabled = enable.isChecked,
                    nickname = nick.text?.toString().orEmpty(),
                    phone = phone.text?.toString().orEmpty(),
                    password = password.text?.toString().orEmpty(),
                    loginToken = saved.loginToken,
                    loginExp = saved.loginExp,
                    role = roleIds[roleSpin.selectedItemPosition.coerceIn(0, 1)],
                    channel = channelIds[chSpin.selectedItemPosition.coerceIn(0, 4)],
                    roomId = pickedRoom,
                    display = displayIds[displaySpin.selectedItemPosition.coerceIn(0, 1)],
                    signalingUrl = saved.signalingUrl,
                )
                intercom.applySettings(next)
                refreshIntercomUi()
            }
        })
        if (intercom.status.isNotEmpty()) {
            box.addView(TextView(this).apply {
                text = intercom.status
                setTextColor(0xFF888888.toInt())
                textSize = 12f
            })
        }
    }

    private fun refreshIntercomUi() {
        if (!::intercom.isInitialized || !::intercomBanner.isInitialized) return
        val show = intercom.settings.enabled && intercom.showsOnThisSurface()
        intercomDisplaySpin?.setSelection(
            if (intercom.settings.display == IntercomStore.DISPLAY_CONTROL_ONLY) 0 else 1
        )
        intercomBanner.visibility = if (show) View.VISIBLE else View.GONE
        // 칸 배경은 원래 패널색. 탈리는 배너 칩·테두리로만 표시해 미리보기를 가리지 않음.
        rootSlots.setBackgroundColor(panel)
        if (!show) {
            rootSlots.foreground = null
            return
        }
        intercomTally.text = when (intercom.tally) {
            "preview" -> "PVW"
            "program" -> "PGM"
            else -> if (intercom.joined) "탈리" else "인터컴"
        }
        val tallyBg = when (intercom.tally) {
            "preview" -> 0xFF22C55E.toInt()
            "program" -> 0xFFEF4444.toInt()
            else -> 0x38FFFFFF
        }
        intercomTally.setBackgroundColor(tallyBg)
        intercomMsg.text = intercom.floatText ?: if (!intercom.joined) intercom.status else ""
        val border = when (intercom.tally) {
            "preview" -> 0xFF22C55E.toInt()
            "program" -> 0xFFEF4444.toInt()
            else -> Color.TRANSPARENT
        }
        rootSlots.foreground = if (border == Color.TRANSPARENT) {
            null
        } else {
            android.graphics.drawable.GradientDrawable().apply {
                setColor(Color.TRANSPARENT)
                setStroke(dp(6), border)
            }
        }
    }

    private fun applyCurrentPlace() {
        refreshPlaceLabel()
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
        // 첫 실행에 카메라·앨범도 선요청 — 이후 LIVE/REC·스틸에서 막히지 않게.
        need += Manifest.permission.CAMERA
        if (Build.VERSION.SDK_INT >= 31) {
            need += Manifest.permission.BLUETOOTH_SCAN
            need += Manifest.permission.BLUETOOTH_CONNECT
        }
        if (Build.VERSION.SDK_INT >= 33) {
            need += Manifest.permission.NEARBY_WIFI_DEVICES
            need += Manifest.permission.READ_MEDIA_IMAGES
            need += Manifest.permission.READ_MEDIA_VIDEO
        } else {
            need += Manifest.permission.ACCESS_FINE_LOCATION
            if (Build.VERSION.SDK_INT <= 28) {
                need += Manifest.permission.WRITE_EXTERNAL_STORAGE
            }
        }
        val missing = need.filter { checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }
        if (missing.isNotEmpty()) requestPermissions(missing.toTypedArray(), 2001)
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        // 가로/세로·폴드 전환 시 패드 높이·칸 배치 다시
        layoutHeader()
        rebuildPhoneTabs()
        rebuildSlotLayout()
    }

    override fun onDestroy() {
        browser.stop()
        for (s in slots) s.dispose()
        if (::intercom.isInitialized) intercom.stop()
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
        private val camBar = LinearLayout(this@MainActivity)
        private val preview = object : View(this@MainActivity) {
            private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
            private val boxPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                style = Paint.Style.STROKE
                strokeWidth = 2.5f * resources.displayMetrics.density
            }
            private val chipPaint = Paint(Paint.ANTI_ALIAS_FLAG)
            private val dst = RectF()
            private val regionKeys = arrayOf("head", "upperBody", "fullBody")
            private val regionLabels = arrayOf("머리", "상반신", "몸전체")
            private val chipRects = Array(3) { RectF() }

            override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
                val w = MeasureSpec.getSize(widthMeasureSpec)
                val h = (w * 9f / 16f).toInt()
                val room = MeasureSpec.getSize(heightMeasureSpec)
                if (!isWide() && h > room) {
                    setMeasuredDimension((room * 16f / 9f).toInt(), room)
                } else {
                    setMeasuredDimension(w, h)
                }
            }
            override fun onDraw(canvas: Canvas) {
                canvas.drawColor(Color.BLACK)
                val bmp = session.preview
                if (bmp == null || bmp.isRecycled) {
                    dst.set(0f, 0f, 0f, 0f)
                    if (session.ndiName.isNotBlank()) {
                        paint.color = 0x8CFFFFFF.toInt()
                        paint.textAlign = Paint.Align.CENTER
                        paint.textSize = 13f * resources.displayMetrics.density
                        canvas.drawText("오프라인 · 카메라 신호 없음", width / 2f, height / 2f, paint)
                    }
                } else {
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
                // 추적 박스·구역 칩(미리보기 안 오버레이 · 아래 패드 레이아웃 유지).
                if (!session.subjectTracking) return
                if (session.trackHasBox && session.trackPhase != "idle" && dst.width() > 1f) {
                    boxPaint.color = if (session.trackLocked) 0xFF22C55E.toInt() else 0xFFFF9800.toInt()
                    // 레터박스 dst 기준 — 뷰 전체 비율이면 박스·탭이 어긋남(준 TF90).
                    val l = dst.left + session.trackL * dst.width()
                    val t = dst.top + session.trackT * dst.height()
                    val r = dst.left + session.trackR * dst.width()
                    val b = dst.top + session.trackB * dst.height()
                    canvas.drawRoundRect(l, t, r, b, 4f * density, 4f * density, boxPaint)
                }
                val dens = resources.displayMetrics.density
                val chipH = 22f * dens
                val chipPad = 4f * dens
                val totalW = width * 0.72f
                val chipW = (totalW - chipPad * 2) / 3f
                val startX = (width - totalW) / 2f
                val chipTop = height - chipH - 6f * dens
                paint.textAlign = Paint.Align.CENTER
                paint.textSize = 11f * dens
                for (i in 0..2) {
                    val left = startX + i * (chipW + chipPad)
                    chipRects[i].set(left, chipTop, left + chipW, chipTop + chipH)
                    val on = session.trackRegion == regionKeys[i]
                    chipPaint.color = if (on) 0xFF2E9E61.toInt() else 0x8C000000.toInt()
                    canvas.drawRoundRect(chipRects[i], 6f * dens, 6f * dens, chipPaint)
                    paint.color = Color.WHITE
                    canvas.drawText(
                        regionLabels[i],
                        chipRects[i].centerX(),
                        chipRects[i].centerY() + 4f * dens,
                        paint,
                    )
                }
            }

            override fun onTouchEvent(event: MotionEvent): Boolean {
                if (!session.subjectTracking) return false
                if (event.action != MotionEvent.ACTION_UP) return true
                for (i in chipRects.indices) {
                    if (chipRects[i].contains(event.x, event.y)) {
                        session.setSubjectTrackRegion(regionKeys[i])
                        invalidate()
                        return true
                    }
                }
                // 비트맵 레터박스(dst) 기준 정규화 — 탭이 다른 곳에 잡히던 문제(준 TF90).
                if (dst.width() <= 1f || dst.height() <= 1f) return true
                val nx = ((event.x - dst.left) / dst.width()).coerceIn(0f, 1f)
                val ny = ((event.y - dst.top) / dst.height()).coerceIn(0f, 1f)
                session.subjectTrackTap(nx, ny)
                invalidate()
                return true
            }

            private val density get() = resources.displayMetrics.density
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
        private lateinit var recBtn: Button
        /** 카메라 이름 줄 오른쪽 끝 — Camera 송출 가로/세로(Osmo도 같이). */
        private val orientBtn = camBarToggle { session.toggleRemoteSendPortrait() }
        /** 카메라 이름 줄 오른쪽 끝 — Camera 화면절전. */
        private val blackoutBtn = camBarToggle { session.toggleRemoteBlackout() }

        private fun camBarToggle(click: () -> Unit): Button =
            Button(this@MainActivity).apply {
                textSize = 11f
                isAllCaps = false
                minWidth = 0
                minimumWidth = 0
                minHeight = 0
                minimumHeight = 0
                setPadding(dp(10), 0, dp(10), 0)
                setTextColor(Color.WHITE)
                visibility = View.GONE
                setOnClickListener { click() }
            }

        private fun bindCamBarToggles() {
            val phone = session.isPhoneCamNdi() && session.client.online
            orientBtn.visibility = if (phone) View.VISIBLE else View.GONE
            blackoutBtn.visibility = if (phone) View.VISIBLE else View.GONE
            if (!isWide()) camBar.visibility = if (phone) View.VISIBLE else View.GONE
            if (!phone) return
            orientBtn.text = if (session.remoteSendPortrait) "세로 송출" else "가로 송출"
            orientBtn.setBackgroundColor(0x33FFFFFF)
            val dark = session.remoteBlackout
            blackoutBtn.text = if (dark) "절전 중" else "절전"
            blackoutBtn.setBackgroundColor(if (dark) 0xFFFF9800.toInt() else 0x33FFFFFF)
        }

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
            // 폰: 탭에 이름·점 → 중복「카메라 ∨」숨김. 송출/절전만.
            val camChevron = TextView(this@MainActivity).apply {
                text = "▾"
                setTextColor(0xFFAAAAAA.toInt())
            }
            camBar.apply {
                orientation = LinearLayout.HORIZONTAL
                setBackgroundColor(0x59000000)
                setPadding(dp(10), if (isWide()) dp(8) else dp(4), dp(10), if (isWide()) dp(8) else dp(4))
                gravity = Gravity.CENTER_VERTICAL
                if (isWide()) {
                    setOnClickListener { showNdiSheet() }
                    addView(linkDot, LinearLayout.LayoutParams(dp(8), dp(8)).also { it.rightMargin = dp(6) })
                    addView(camTitle, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
                    addView(camChevron)
                } else {
                    // 폰 utility 줄 — 이름 없음
                    addView(View(this@MainActivity), LinearLayout.LayoutParams(0, 1, 1f))
                }
                addView(heldLabel)
                addView(orientBtn, LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.WRAP_CONTENT, dp(30),
                ).also { it.leftMargin = dp(6) })
                addView(blackoutBtn, LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.WRAP_CONTENT, dp(30),
                ).also { it.leftMargin = dp(6) })
            }

            osmoChip = chip("Osmo") {
                session.applyDriveKind(SlotSession.DriveKind.OSMO)
                showOsmoSheet()
            }
            ptzChip = chip("PTZ") {
                session.applyDriveKind(SlotSession.DriveKind.PTZ)
                bind()
            }
            // 미리보기만·TCP — 「···」만이면 역할 불명·히트 작음 → 「기타」+최소 터치.
            val moreBtn = Button(this@MainActivity).apply {
                text = "기타"
                textSize = 13f
                setTypeface(typeface, android.graphics.Typeface.BOLD)
                minWidth = dp(56)
                minHeight = dp(44)
                setPadding(dp(10), dp(8), dp(10), dp(8))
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
                // Control25 비율 · 공간 좁아 3×3=9. 가로 폰은 높이가 모자라 5열 2줄.
                columnCount = if (isWide()) 3 else 5
                useDefaultMargins = true
            }
            rebuildPresets()

            // 하단: 속도 | 피사체추적 | 홈(큼) | REC·PHOTO — 정지 없음·겹침 없음
            val homeBtn = Button(this@MainActivity).apply {
                text = "홈"
                textSize = 18f
                setTypeface(typeface, android.graphics.Typeface.BOLD)
                minHeight = dp(56)
                minWidth = dp(72)
                setPadding(dp(20), dp(14), dp(20), dp(14))
                setOnClickListener { session.recenter() }
            }
            trackBtn = Button(this@MainActivity).apply {
                text = "피사체 추적"
                textSize = 14f
                setTypeface(typeface, android.graphics.Typeface.BOLD)
                minHeight = dp(52)
                setPadding(dp(14), dp(12), dp(14), dp(12))
                setOnClickListener {
                    session.toggleSubjectTracking()
                    bind()
                }
            }
            // 버튼 글자는 한 줄 고정(「느림」「PHOTO」가 두 줄·잘림 금지). 기본 Button minWidth 88dp 해제.
            fun oneLine(b: Button) {
                b.isAllCaps = false
                b.isSingleLine = true
                b.minWidth = 0
                b.minimumWidth = 0
            }
            oneLine(homeBtn)
            oneLine(trackBtn)
            recBtn = Button(this@MainActivity).apply {
                text = if (session.remoteRecording) "STOP" else "REC"
                textSize = 12f
                setTypeface(typeface, android.graphics.Typeface.BOLD)
                minHeight = dp(44)
                setPadding(dp(12), dp(10), dp(12), dp(10))
                setTextColor(0xFFFFFFFF.toInt())
                setBackgroundColor(if (session.remoteRecording) recStop else recRed)
                setOnClickListener { session.toggleRemoteRecord(); bind() }
            }
            oneLine(recBtn)
            val stillBtn = Button(this@MainActivity).apply {
                text = "PHOTO"
                textSize = 12f
                setTypeface(typeface, android.graphics.Typeface.BOLD)
                minHeight = dp(44)
                setPadding(dp(12), dp(10), dp(12), dp(10))
                setOnClickListener { session.captureStill(); bind() }
            }
            oneLine(stillBtn)
            // REC|PHOTO 한 묶음(Camera와 같은 순서).
            val recPhoto = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                addView(recBtn)
                addView(stillBtn, LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                ).also { it.leftMargin = dp(2) })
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
                        setPadding(dp(10), dp(10), dp(10), dp(10))
                        setOnClickListener {
                            session.applySpeedTier(tier)
                            bind()
                        }
                    }
                    oneLine(b)
                    speedLabel[tier] = b
                    addView(b, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
                }
            }
            driveStatus.setPadding(dp(6), 0, 0, 0)
            // 한 줄 고정: 속도(왼) | 피사체추적·홈(가운데) | REC|PHOTO(오른).
            // 자리가 모자라면 두 줄이 아니라 글자·여백을 줄인 한 줄(단계 0→1→2). 줄바꿈·잘림 없음.
            val wrap = ViewGroup.LayoutParams.WRAP_CONTENT
            val gap = dp(6)
            val leftBox = FrameLayout(this@MainActivity).apply {
                addView(speedBar, FrameLayout.LayoutParams(wrap, wrap, Gravity.START or Gravity.CENTER_VERTICAL))
            }
            val centerBox = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                addView(trackBtn, LinearLayout.LayoutParams(wrap, wrap))
                addView(homeBtn, LinearLayout.LayoutParams(wrap, wrap).also { it.leftMargin = gap })
            }
            val rightBox = FrameLayout(this@MainActivity).apply {
                addView(recPhoto, FrameLayout.LayoutParams(wrap, wrap, Gravity.END or Gravity.CENTER_VERTICAL))
            }
            // 폰·태블릿 모두 이 1줄만 쓴다. 같은 버튼을 다른 줄에 또 넣으면 앱이 켜지자마자 꺼진다.
            val bottomBar = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setPadding(dp(6), dp(6), dp(6), dp(8))
                addView(leftBox, LinearLayout.LayoutParams(0, wrap, 1f))
                addView(centerBox, LinearLayout.LayoutParams(wrap, wrap).also {
                    it.leftMargin = gap
                    it.rightMargin = gap
                })
                addView(rightBox, LinearLayout.LayoutParams(0, wrap, 1f))
            }
            val speedBtns = (0..2).mapNotNull { speedLabel[it] }
            fun applyLevel(level: Int) {
                val sp = intArrayOf(10, 7, 5)[level]
                speedBtns.forEach {
                    it.textSize = if (level == 0) 13f else 12f
                    it.setPadding(dp(sp), dp(10), dp(sp), dp(10))
                }
                trackBtn.text = if (level == 2) "추적" else "피사체 추적"
                trackBtn.textSize = if (level == 0) 14f else 12f
                val tp = intArrayOf(14, 9, 6)[level]
                trackBtn.setPadding(dp(tp), dp(12), dp(tp), dp(12))
                homeBtn.textSize = if (level == 0) 18f else 16f
                val hp = intArrayOf(20, 12, 8)[level]
                homeBtn.setPadding(dp(hp), dp(14), dp(hp), dp(14))
                val rp = intArrayOf(12, 8, 6)[level]
                listOf(recBtn, stillBtn).forEach {
                    it.textSize = if (level == 0) 12f else 11f
                    it.setPadding(dp(rp), dp(10), dp(rp), dp(10))
                }
            }
            fun needWidth(): Int {
                val free = View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED)
                speedBar.measure(free, free)
                centerBox.measure(free, free)
                recPhoto.measure(free, free)
                return 2 * max(speedBar.measuredWidth, recPhoto.measuredWidth) + centerBox.measuredWidth + gap * 2
            }
            var level = 0
            var lastAvail = -1
            applyLevel(0)
            bottomBar.addOnLayoutChangeListener { v, l, _, r, _, _, _, _, _ ->
                val avail = (r - l) - v.paddingLeft - v.paddingRight
                if (avail <= 0 || avail == lastAvail) return@addOnLayoutChangeListener
                lastAvail = avail
                v.post {
                    var pick = 2
                    for (lv in 0..2) {
                        applyLevel(lv)
                        if (needWidth() <= avail) {
                            pick = lv
                            break
                        }
                    }
                    applyLevel(pick)
                    if (pick != level) {
                        level = pick
                        v.requestLayout()
                    }
                }
            }
            driveStatus.visibility = View.GONE
            pad.onAxes = { p, t, y, z ->
                // Osmo: 편향 곡선×단 천장(OsmoStickSpeed). 그 외 0.35/0.65/1.
                val osmo = session.driveKind == SlotSession.DriveKind.OSMO ||
                    session.driveKind == SlotSession.DriveKind.TCP
                if (osmo) {
                    val tier = session.speedTier
                    val kind = session.osmoKind()
                    // 줌은 Camera 디지털 — 기종 무관 기본 표.
                    session.setAxes(
                        OsmoStickSpeed.scale(tier, p, kind),
                        OsmoStickSpeed.scale(tier, t, kind),
                        OsmoStickSpeed.scaleYaw(tier, y, kind),
                        OsmoStickSpeed.scaleZoom(tier, z),
                    )
                } else {
                    val sp = when (session.speedTier) {
                        0 -> 0.35f
                        2 -> 1f
                        else -> 0.65f
                    }
                    session.setAxes(p * sp, t * sp, y * sp, z * sp)
                }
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

            // Lock/Follow/FPV 모드 줄 제거 — Osmo는 검색→선택→기종명만.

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
                val padH = padHeightPx()
                // 폰: 조이스틱 ~82% + 줌 ~18%. 와이드: 열 너비 비율(줌 ~14%).
                val padRow = LinearLayout(this@MainActivity).apply {
                    orientation = LinearLayout.HORIZONTAL
                    setPadding(if (isWide()) dp(6) else 0, 0, if (isWide()) dp(6) else 0, 0)
                    val zoomWeight = if (isWide()) 0.14f else 0.18f
                    val padWeight = 1f - zoomWeight
                    addView(pad, LinearLayout.LayoutParams(0, padH, padWeight))
                    addView(zoomFader, LinearLayout.LayoutParams(0, padH, zoomWeight).also {
                        it.leftMargin = dp(6)
                    })
                }
                if (isWide()) {
                    addView(padRow)
                } else {
                    addView(padRow, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f))
                }
                addView(bottomBar)
            }

            val fill = ViewGroup.LayoutParams.MATCH_PARENT
            if (isWide()) {
                root.addView(camBar)
                root.addView(preview, LinearLayout.LayoutParams(fill, wrap))
                root.addView(driveRow)
                root.addView(midScroll, LinearLayout.LayoutParams(fill, 0, 1f))
                root.addView(padBlock, LinearLayout.LayoutParams(fill, wrap))
            } else {
                // 폰은 가로 전용이라 세로로 쌓으면 미리보기가 패드를 화면 밖으로 민다 → 왼쪽 화면, 오른쪽 조종.
                root.orientation = LinearLayout.HORIZONTAL
                val left = LinearLayout(this@MainActivity).apply {
                    orientation = LinearLayout.VERTICAL
                    addView(preview, LinearLayout.LayoutParams(fill, 0, 1f).also {
                        it.gravity = Gravity.CENTER_HORIZONTAL
                    })
                    addView(driveRow)
                    addView(midScroll, LinearLayout.LayoutParams(fill, dp(78)))
                }
                val right = LinearLayout(this@MainActivity).apply {
                    orientation = LinearLayout.VERTICAL
                    addView(camBar)
                    addView(padBlock, LinearLayout.LayoutParams(fill, 0, 1f))
                }
                root.addView(left, LinearLayout.LayoutParams(0, fill, 0.45f))
                root.addView(right, LinearLayout.LayoutParams(0, fill, 0.55f).also { it.leftMargin = dp(8) })
            }
            bind()
        }

        /** 와이드: 열 높이에 맞게. 폰: 오른쪽 칸에서 하단 바를 뺀 나머지 전부. */
        private fun padHeightPx(): Int {
            if (!isWide()) return ViewGroup.LayoutParams.MATCH_PARENT
            val dm = resources.displayMetrics
            val byScreen = (dm.heightPixels * 0.28f).toInt()
            val byWidth = ((dm.widthPixels / 3f) * 0.55f).toInt()
            return max(dp(160), min(byScreen, byWidth))
        }

        fun openNdiSheet() = showNdiSheet()

        fun bind() {
            camTitle.text = session.tabTitle()
            bindCamBarToggles()
            driveStatus.text = session.driveStatusTitle
            driveStatus.setTextColor(
                if (session.driveStatusReady) 0xFF59D173.toInt() else 0xFF888888.toInt(),
            )
            osmoLine.text = session.osmoPairLine
            osmoDot.setBackgroundColor(
                when {
                    session.isRelayDriveReady -> 0xFF59D173.toInt()
                    session.client.online && session.client.remoteBle.lowercase() == "linking" ->
                        0xFFF2C747.toInt()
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
            if (::recBtn.isInitialized) {
                recBtn.text = if (session.remoteRecording) "STOP" else "REC"
                recBtn.setTextColor(0xFFFFFFFF.toInt())
                recBtn.setBackgroundColor(if (session.remoteRecording) recStop else recRed)
            }
            preview.invalidate()
            pad.invalidate()
            zoomFader.invalidate()
        }

        /** 뮤뱅 프리셋 9칸. 폰=높이 ~34·글자 축소. 와이드=기존. */
        private fun rebuildPresets() {
            presetsGrid.removeAllViews()
            val phone = !isWide()
            for (combo in MusicBankCombo.all) {
                val armed = session.armedComboId == combo.id
                val running = session.runningComboId == combo.id
                val cell = TextView(this@MainActivity).apply {
                    text = combo.title
                    gravity = Gravity.CENTER
                    setTextColor(ink)
                    textSize = if (phone) 10f else 12f
                    if (phone) {
                        // 좁은 폰에서 「푸시인아웃」이 두 줄로 잘리지 않게 글자만 줄인다.
                        maxLines = 1
                        setAutoSizeTextTypeUniformWithConfiguration(7, 10, 1, TypedValue.COMPLEX_UNIT_SP)
                    }
                    setPadding(dp(if (phone) 2 else 4), dp(if (phone) 0 else 7), dp(if (phone) 2 else 4), dp(if (phone) 0 else 7))
                    setBackgroundColor(
                        when {
                            armed -> 0x66FFFFFF
                            running -> 0x38FFFFFF
                            else -> 0x1FFFFFFF
                        },
                    )
                    setOnClickListener { session.tapCombo(combo.id); bind() }
                }
                val lp = GridLayout.LayoutParams().apply {
                    width = 0
                    height = if (phone) dp(34) else ViewGroup.LayoutParams.WRAP_CONTENT
                    columnSpec = GridLayout.spec(GridLayout.UNDEFINED, 1f)
                    if (phone) rowSpec = GridLayout.spec(GridLayout.UNDEFINED, GridLayout.TOP)
                    setMargins(dp(if (phone) 2 else 3), dp(if (phone) 2 else 3), dp(if (phone) 2 else 3), dp(if (phone) 2 else 3))
                }
                presetsGrid.addView(cell, lp)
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

        /** Control→WiFi→폰→BLE→Osmo. 연결되면 기종명만. */
        private fun showOsmoSheet() {
            session.ble.disconnect()
            session.applyDriveKind(SlotSession.DriveKind.OSMO)
            bind()
            // 이미 연결된 채로 열면 캘리브레이션 쓰려고 연 것 → 자동으로 닫지 않음.
            val openedReady = session.isRelayDriveReady
            val dlg = Dialog(this@MainActivity)
            dlg.requestWindowFeature(Window.FEATURE_NO_TITLE)
            val box = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.VERTICAL
                setBackgroundColor(board)
                setPadding(dp(16), dp(12), dp(16), dp(12) + systemNavBottom())
            }
            val status = TextView(this@MainActivity).apply {
                text = session.osmoPairLine
                setTextColor(ink)
                textSize = 16f
                setTypeface(typeface, android.graphics.Typeface.BOLD)
            }
            val phoneCam = session.isPhoneCamNdi()
            val hint = TextView(this@MainActivity).apply {
                text = "Camera에서 Osmo 목록 선택·점유 후 여기에 기종 표시"
                setTextColor(0xFF888888.toInt())
                textSize = 12f
                setPadding(0, 0, 0, dp(8))
            }
            val primaryBtn = smallBtn(
                when {
                    !phoneCam -> "폰캠 고르기"
                    session.isRelayDriveReady -> session.osmoPairLine
                    else -> "다시 확인"
                },
            ) {}
            val closeBtn = smallBtn("닫기") { dlg.dismiss() }
            val calibStatus = TextView(this@MainActivity).apply {
                textSize = 14f
                setTypeface(typeface, android.graphics.Typeface.BOLD)
                setPadding(0, dp(4), 0, 0)
            }
            var calibNote = ""
            fun calibSent(ok: Boolean, what: String) {
                calibNote = if (ok) "$what 보냄" else "Camera 연결이 끊겨 못 보냄"
                if (session.calibrationText == null) calibStatus.text = calibNote
            }
            val calibAutoBtn = Button(this@MainActivity).apply {
                text = "자동 캘리브레이션"
                setOnClickListener {
                    AlertDialog.Builder(this@MainActivity)
                        .setTitle("자동 캘리브레이션")
                        .setMessage("Osmo를 평평한 곳에 내려놓았나요? 끝날 때까지 손대지 마세요.")
                        .setPositiveButton("시작") { _, _ -> calibSent(session.autoCalibrate(), "자동 캘리브레이션") }
                        .setNegativeButton("취소", null)
                        .show()
                }
            }
            val calibBox = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.VERTICAL
                setPadding(0, dp(10), 0, 0)
                addView(TextView(this@MainActivity).apply {
                    text = "캘리브레이션"
                    setTextColor(ink)
                    textSize = 13f
                    setTypeface(typeface, android.graphics.Typeface.BOLD)
                })
                val row = LinearLayout(this@MainActivity).apply { orientation = LinearLayout.HORIZONTAL }
                row.addView(Button(this@MainActivity).apply {
                    text = "◀ 수평"
                    setOnClickListener { calibSent(session.adjustRoll(-1), "수평 조정 ◀") }
                }, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
                row.addView(Button(this@MainActivity).apply {
                    text = "수평 ▶"
                    setOnClickListener { calibSent(session.adjustRoll(1), "수평 조정 ▶") }
                }, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
                addView(row)
                addView(calibAutoBtn)
                addView(calibStatus)
            }
            fun refreshCalibration() {
                calibBox.visibility = if (session.isRelayDriveReady) View.VISIBLE else View.GONE
                val text = session.calibrationText
                calibStatus.text = text ?: calibNote.ifEmpty { "수평 조정은 누를 때마다 한 칸" }
                calibStatus.setTextColor(
                    when {
                        text == null -> 0xFF888888.toInt()
                        session.calibState == 0 -> 0xFF22C55E.toInt()
                        session.calibState == 1 -> 0xFF22D3EE.toInt()
                        else -> 0xFFF59E0B.toInt()
                    },
                )
                calibAutoBtn.isEnabled = session.calibState != 1
            }
            fun refreshSheet() {
                status.text = session.osmoPairLine
                primaryBtn.text = when {
                    !phoneCam -> "폰캠 고르기"
                    session.isRelayDriveReady -> session.osmoPairLine
                    else -> "다시 확인"
                }
                hint.visibility = if (session.isRelayDriveReady) View.GONE else View.VISIBLE
                refreshCalibration()
                bind()
                if (!openedReady && session.isRelayDriveReady) dlg.dismiss()
            }
            var lastReady = session.isRelayDriveReady
            val ticker = object : Runnable {
                override fun run() {
                    if (!dlg.isShowing) return
                    if (session.isRelayDriveReady != lastReady) {
                        lastReady = session.isRelayDriveReady
                        refreshSheet()
                    } else {
                        refreshCalibration()
                    }
                    box.postDelayed(this, 500L)
                }
            }
            primaryBtn.setOnClickListener {
                if (!phoneCam) {
                    dlg.dismiss()
                    return@setOnClickListener
                }
                session.bindPhoneCamControl(force = true)
                refreshSheet()
            }
            box.addView(status)
            box.addView(hint)
            box.addView(
                LinearLayout(this@MainActivity).apply {
                    orientation = LinearLayout.HORIZONTAL
                    addView(primaryBtn, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
                    addView(closeBtn, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
                },
            )
            box.addView(calibBox)
            dlg.setContentView(
                box,
                ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT),
            )
            dlg.window?.apply {
                setBackgroundDrawable(ColorDrawable(0xE6101214.toInt()))
                setLayout(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
                setGravity(Gravity.BOTTOM)
                clearFlags(WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE)
            }
            dlg.show()
            if (phoneCam) session.bindPhoneCamControl()
            refreshSheet()
            box.postDelayed(ticker, 500L)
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
