package com.anyplan75.phonecam

import android.Manifest
import android.app.Activity
import android.app.AlertDialog
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.DashPathEffect
import android.graphics.Paint
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.app.Dialog
import android.hardware.display.DisplayManager
import android.util.TypedValue
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.MotionEvent
import android.view.TextureView
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.WindowManager
import android.widget.ArrayAdapter
import android.widget.Button
import android.widget.CheckBox
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.Spinner
import android.widget.TextView
import android.widget.Toast
import com.anyplan75.phonecam.intercom.IntercomInviteLink
import com.anyplan75.phonecam.intercom.IntercomSession
import com.anyplan75.phonecam.intercom.IntercomSettings
import com.anyplan75.phonecam.intercom.IntercomStore
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

/**
 * NDI Mobile Camera — 미리보기 edge-to-edge 전체화면 + 투명 오버레이.
 * #0D0F12/#15181E/#262B35/#2F80ED/#E5484D/#22C55E · tabular-nums.
 * 세로·가로 모두 뷰파인더가 화면을 채우고, HUD·조작은 반투명 오버레이.
 * ActionBar·불투명 하단/사이드 패널·루트 인셋 패딩 금지(실기 잘림·검정 여백 원인).
 */
class MainActivity : Activity() {
    private lateinit var deviceId: String
    private lateinit var host: ControlHost
    private lateinit var ble: BleGimbal
    private lateinit var wake: WakeLockHelper
    private lateinit var ndi: NdiBridge
    private lateinit var subjectTracker: SubjectTrackingService
    private lateinit var intercom: IntercomSession
    private lateinit var intercomBanner: LinearLayout
    private lateinit var intercomTally: TextView
    private lateinit var intercomMsg: TextView
    /** 설정 창이 열려 있으면 다른 앱이 바꾼 표시 위치를 바로 보여 줌. */
    private var intercomDisplaySpin: android.widget.Spinner? = null
    /** ControlHost 클라 수(마지막 0 감지용). */
    private var lastHostClientCount = 0
    private lateinit var trackBtn: TextView
    private lateinit var trackTuneBtn: TextView
    private lateinit var trackBar: LinearLayout
    private lateinit var modelChip: TextView
    private lateinit var modelPickRow: LinearLayout
    private var showModelPick = false
    private lateinit var trackOverlay: SubjectTrackOverlayView

    private lateinit var root: FrameLayout
    /** 미리보기+격자 고정 호스트. 회전 때 detach 금지(Camera2 Surface 까맴 원인). */
    private lateinit var viewfinderHost: FrameLayout
    private lateinit var preview: TextureView
    private lateinit var overlay: FrameLayout
    private lateinit var liveLabel: TextView
    private lateinit var nameLabel: TextView
    private lateinit var techLabel: TextView
    private lateinit var liveChip: LinearLayout
    private lateinit var gearBtn: TextView
    private lateinit var gridView: GridOverlayView
    private lateinit var meterView: AudioMeterView
    private lateinit var controlHost: FrameLayout
    private lateinit var blackoutLayer: FrameLayout

    private lateinit var ipValue: TextView
    private lateinit var osmoValue: TextView
    private lateinit var osmoDot: View
    private lateinit var ipDot: View
    private lateinit var orientTile: IconTile
    private lateinit var stillTile: IconTile
    private lateinit var sleepTile: IconTile
    private lateinit var settingsTile: IconTile
    private lateinit var stopBtn: LinearLayout
    private lateinit var stopIcon: TextView
    private lateinit var stopLabel: TextView

    private var ipIndex = 0
    private var currentIp = "IP 없음"
    private var showGrid = true
    private var audioLeft = 0f
    private var audioRight = 0f
    private var audioThread: Thread? = null
    @Volatile private var audioRunning = false

    private val ink = 0xFFEBEEF2.toInt()
    private val bg = 0xFF0D0F12.toInt()
    private val panelBg = 0xFF15181E.toInt()
    private val cardBg = 0xFF262B35.toInt()
    private val accentBlue = 0xFF2F80ED.toInt()
    private val stopRed = 0xFFE5484D.toInt()
    private val green = 0xFF22C55E.toInt()
    private val muted = 0x8CFFFFFF.toInt()
    private val ui = Handler(Looper.getMainLooper())

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // edge-to-edge. 인셋은 오버레이에만 — 루트/뷰파인더 패딩 금지(검정 여백).
        if (Build.VERSION.SDK_INT >= 30) {
            window.setDecorFitsSystemWindows(false)
        } else {
            @Suppress("DEPRECATION")
            window.addFlags(WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS)
        }
        window.statusBarColor = Color.TRANSPARENT
        window.navigationBarColor = Color.TRANSPARENT
        // targetSdk 35: 3버튼 내비 뒤 반투명 검정 막(scrim)이 기본 — 가로 버튼 뒤 어두운 띠 원인.
        if (Build.VERSION.SDK_INT >= 29) {
            window.isNavigationBarContrastEnforced = false
            window.isStatusBarContrastEnforced = false
        }
        actionBar?.hide()

        val androidId = android.provider.Settings.Secure.getString(
            contentResolver,
            android.provider.Settings.Secure.ANDROID_ID,
        ) ?: "unknown"
        deviceId = androidId.takeLast(6)
        val displayName = "${PhoneCamProto.APP_DISPLAY_NAME}-$deviceId"

        ble = BleGimbal(this)
        wake = WakeLockHelper(this)
        ndi = NdiBridge(this, deviceId)
        subjectTracker = SubjectTrackingService(this)
        subjectTracker.attach(ble, ndi)
        intercom = IntercomSession(this, IntercomSession.Surface.CAMERA) { refreshIntercomUi() }
        subjectTracker.onUi = {
            ui.post {
                refreshTrackUi()
                pushTrackStateToControl(force = false)
            }
        }
        ndi.onTrackingFrame = { image, rot, portrait ->
            subjectTracker.onCameraFrame(image, rot, portrait)
        }
        host = ControlHost(this, deviceId, displayName)
        host.attach(ble, wake, ndi)
        host.trackingStickArmed = { subjectTracker.isStickArmed() }
        host.onClientCount = { n ->
            ui.post {
                val prev = lastHostClientCount
                lastHostClientCount = n
                // Control이 모두 끊기면 추적·스틱 강제 정지(해제 잔여 움직임 방지).
                if (prev > 0 && n == 0) {
                    subjectTracker.applyRemote(false)
                    subjectTracker.speedTier = SubjectTrackSpeed.NORMAL
                    ble.deadman()
                    refreshTrackUi()
                    pushTrackStateToControl(force = true)
                }
            }
        }
        host.onSubjectTrack = { on ->
            ui.post {
                subjectTracker.applyRemote(on)
                refreshTrackUi()
                pushTrackStateToControl(force = true)
            }
        }
        host.onSubjectTrackTap = { nx, ny ->
            ui.post {
                if (!subjectTracker.enabled) subjectTracker.applyRemote(true)
                subjectTracker.tap(nx, ny)
                refreshTrackUi()
                pushTrackStateToControl(force = true)
            }
        }
        host.onSubjectTrackSpeed = { tier -> ui.post { subjectTracker.speedTier = tier } }
        host.onSubjectTrackRegion = { raw ->
            ui.post {
                val region = SubjectTrackRegion.entries.find { it.key == raw } ?: SubjectTrackRegion.UPPER_BODY
                subjectTracker.applyRegion(region)
                refreshTrackUi()
                pushTrackStateToControl(force = true)
            }
        }
        host.onManualStick = { p, t, r ->
            subjectTracker.noteManualStick(p, t, r)
            ui.post {
                refreshTrackUi()
                pushTrackStateToControl(force = true)
            }
        }

        preview = TextureView(this)
        trackOverlay = SubjectTrackOverlayView(this)
        gridView = GridOverlayView(this)
        meterView = AudioMeterView(this)
        liveLabel = TextView(this).apply {
            text = "OFF"
            setTextColor(Color.WHITE)
            textSize = 12f
            setTypeface(typeface, Typeface.BOLD)
        }
        nameLabel = TextView(this).apply {
            setTextColor(Color.WHITE)
            textSize = 14f
            setTypeface(typeface, Typeface.BOLD)
            setSingleLine()
        }
        techLabel = TextView(this).apply {
            setTextColor(0xB3FFFFFF.toInt())
            textSize = 11f
            setSingleLine()
        }
        liveChip = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(9), dp(5), dp(9), dp(5))
            background = roundRect(cardBg, 6)
            val dot = View(this@MainActivity).apply { background = oval(Color.WHITE) }
            addView(dot, LinearLayout.LayoutParams(dp(6), dp(6)).also { it.rightMargin = dp(5) })
            addView(liveLabel)
        }
        gearBtn = TextView(this).apply {
            text = "⚙"
            setTextColor(ink)
            textSize = 15f
            gravity = Gravity.CENTER
            background = roundRect(cardBg, 10)
            setOnClickListener { showMoreSheet() }
            visibility = View.GONE
        }

        ipValue = TextView(this).apply {
            setTextColor(ink)
            textSize = 14f
            setTypeface(typeface, Typeface.BOLD)
            setSingleLine()
        }
        osmoValue = TextView(this).apply {
            setTextColor(ink)
            textSize = 14f
            setTypeface(typeface, Typeface.BOLD)
            setSingleLine()
        }
        ipDot = View(this).apply { background = oval(green) }
        osmoDot = View(this).apply { background = oval(muted) }
        orientTile = iconTile("▭", "가로 송출", accentBlue) {
            ndi.toggleSendOrientation()
            ble.setPhonePortrait(ndi.sendPortrait)
            refreshUi()
        }
        stillTile = iconTile("◎", "스틸", cardBg) {
            ndi.captureStillToGallery(shutterSoundEnabled())
            Toast.makeText(this, ndi.note, Toast.LENGTH_SHORT).show()
        }
        sleepTile = iconTile("☾", "화면 절전", cardBg) {
            wake.setBlackout(!wake.blackout)
            refreshUi()
        }
        settingsTile = iconTile("⚙", "설정", cardBg) { showMoreSheet() }
        stopIcon = TextView(this).apply {
            text = "■"
            setTextColor(Color.WHITE)
            textSize = 14f
            gravity = Gravity.CENTER
        }
        stopLabel = TextView(this).apply {
            text = "STOP"
            setTextColor(Color.WHITE)
            textSize = 14f
            setTypeface(typeface, Typeface.BOLD)
            gravity = Gravity.CENTER
        }
        stopLabel.includeFontPadding = true
        stopLabel.setPadding(0, 0, 0, dp(2))
        stopBtn = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            background = roundRect(stopRed, 12)
            setPadding(dp(8), dp(10), dp(8), dp(10))
            minimumHeight = dp(44)
            clipChildren = false
            clipToPadding = false
            addView(stopIcon, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).also {
                it.rightMargin = dp(8)
            })
            addView(stopLabel)
            setOnClickListener {
                // REC/STOP = 저장만. 송출 OFF 금지(Control 목록 유지).
                if (!ndi.sending) ndi.start(preview)
                ndi.toggleLocalRecording()
                refreshUi()
            }
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
        }

        overlay = FrameLayout(this)
        controlHost = FrameLayout(this)
        blackoutLayer = FrameLayout(this).apply {
            visibility = View.GONE
            setBackgroundColor(Color.BLACK)
            addView(
                TextView(this@MainActivity).apply {
                    text = "화면 절전 · 길게 눌러 해제"
                    setTextColor(0x8CFFFFFF.toInt())
                    gravity = Gravity.CENTER
                },
                FrameLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    Gravity.CENTER,
                ),
            )
            setOnLongClickListener {
                wake.setBlackout(false)
                refreshUi()
                true
            }
        }

        // TextureView는 창에서 절대 떼지 않음 — 회전 rebuild 때 Surface 유지.
        viewfinderHost = FrameLayout(this).apply {
            setBackgroundColor(Color.BLACK)
            clipChildren = false
            clipToPadding = false
        }
        viewfinderHost.addView(preview, matchParentFrame())
        viewfinderHost.addView(gridView, matchParentFrame())
        viewfinderHost.addView(trackOverlay, matchParentFrame())
        intercomTally = TextView(this).apply {
            setTextColor(Color.WHITE)
            textSize = 11f
            setTypeface(typeface, Typeface.BOLD)
            setPadding(dp(8), dp(4), dp(8), dp(4))
        }
        intercomMsg = TextView(this).apply {
            setTextColor(Color.WHITE)
            textSize = 14f
            setTypeface(typeface, Typeface.BOLD)
            maxLines = 3
        }
        intercomBanner = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(10), dp(8), dp(10), dp(8))
            background = roundRect(0x8C000000.toInt(), 12)
            visibility = View.GONE
            isClickable = false
            addView(intercomTally)
            addView(
                intercomMsg,
                LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).also {
                    it.leftMargin = dp(8)
                },
            )
        }
        trackBtn = TextView(this).apply {
            text = "추적"
            setTextColor(Color.WHITE)
            textSize = 12f
            setTypeface(typeface, Typeface.BOLD)
            setPadding(dp(12), dp(10), dp(12), dp(10))
            background = roundRect(0x73000000, 10)
            setOnClickListener {
                subjectTracker.armOrDisable()
                refreshTrackUi()
            }
        }
        trackTuneBtn = TextView(this).apply {
            text = "튜닝"
            contentDescription = "추적 튜닝"
            setTextColor(Color.WHITE)
            textSize = 12f
            setTypeface(typeface, Typeface.BOLD)
            gravity = Gravity.CENTER
            setPadding(dp(12), dp(10), dp(12), dp(10))
            background = roundRect(0x73000000, 10)
            setOnClickListener { showTrackTuneSheet() }
        }
        fun microModelBtn(label: String, kind: OsmoMobileKind): TextView = TextView(this).apply {
            text = label
            setTextColor(Color.WHITE)
            textSize = 10f
            setTypeface(typeface, Typeface.BOLD)
            setPadding(dp(8), dp(6), dp(8), dp(6))
            background = roundRect(0x66000000, 8)
            setOnClickListener {
                ble.forceKind(kind)
                showModelPick = false
                refreshTrackUi()
                refreshUi()
            }
        }
        // 현재 기종 하나만. 탭하면 4/5/6/7 수동 선택(검색·페어링 없음).
        modelChip = TextView(this).apply {
            text = "기종"
            setTextColor(Color.WHITE)
            textSize = 10f
            setTypeface(typeface, Typeface.BOLD)
            setPadding(dp(8), dp(6), dp(8), dp(6))
            background = roundRect(0x66000000, 8)
            setOnClickListener {
                showModelPick = !showModelPick
                refreshTrackUi()
            }
        }
        modelPickRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            visibility = View.GONE
            listOf(
                "OM4" to OsmoMobileKind.OM4,
                "OM5" to OsmoMobileKind.OM5,
                "OM6" to OsmoMobileKind.OM6,
                "OM7" to OsmoMobileKind.OM7,
            ).forEachIndexed { i, (label, kind) ->
                addView(
                    microModelBtn(label, kind),
                    LinearLayout.LayoutParams(
                        ViewGroup.LayoutParams.WRAP_CONTENT,
                        ViewGroup.LayoutParams.WRAP_CONTENT,
                    ).also { if (i > 0) it.leftMargin = dp(4) },
                )
            }
        }
        trackBar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            addView(trackBtn)
            addView(
                trackTuneBtn,
                LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                ).also { it.leftMargin = dp(8) },
            )
            addView(
                modelChip,
                LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                ).also { it.leftMargin = dp(6) },
            )
            addView(
                modelPickRow,
                LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                ).also { it.leftMargin = dp(4) },
            )
        }
        // 뷰파인더 위 박스 레이어에서도 탭 수신(크롬이 못 받을 때 대비 · 준 TF80).
        trackOverlay.isClickable = true
        trackOverlay.isFocusable = false
        trackOverlay.setOnTouchListener { v, e ->
            if (!subjectTracker.enabled) return@setOnTouchListener false
            when (e.actionMasked) {
                MotionEvent.ACTION_DOWN -> true
                MotionEvent.ACTION_UP -> {
                    val w = v.width.coerceAtLeast(1).toFloat()
                    val h = v.height.coerceAtLeast(1).toFloat()
                    // FILL(center-crop) 기준 — 뷰 전체 비율이면 탭이 어긋남(준 TF90).
                    val aspect = if (subjectTracker.enabled) subjectTracker.frameAspect else ndi.previewContentAspect()
                    val (nx, ny) = PreviewNorm.viewToNorm(e.x, e.y, w, h, aspect)
                    subjectTracker.tap(nx, ny)
                    refreshTrackUi()
                    true
                }
                MotionEvent.ACTION_CANCEL -> true
                else -> true
            }
        }

        root = FrameLayout(this).apply {
            setBackgroundColor(Color.BLACK)
            // 뷰파인더는 인셋 없이 전체 채움. 오버레이만 인셋.
            fitsSystemWindows = false
        }
        setContentView(root)
        root.addView(viewfinderHost, matchParentFrame())
        bindViewfinderTransform(viewfinderHost)
        rebuildChrome()
        // 가로↔반대 가로(180°)는 configuration 변경이 없어 onConfigurationChanged가 안 옴.
        (getSystemService(DISPLAY_SERVICE) as DisplayManager).registerDisplayListener(displayListener, ui)

        ble.onChange = {
            refreshUi()
            // Osmo 점유·끊김 즉시 Control TCP에 push(다음 ping 대기 금지).
            host.broadcastBleStatus()
            // 카메라가 이미 열려 있으면 다시 start() 하지 않음(stopCameraOnly로 화면이 끊김).
            if (ble.isDriveReady && !ndi.isCameraOpen) {
                ndi.start(preview)
            }
        }
        ndi.onChange = { refreshUi() }
        host.onLog = { refreshUi() }

        // 기기 방향에 맞춰 송출 기본값(세로 들고 가로로만 나가던 기본 가로 고정 해제).
        val devicePortrait =
            resources.configuration.orientation == Configuration.ORIENTATION_PORTRAIT
        ndi.noteDisplayRotation()
        ndi.setSendPortrait(devicePortrait)
        requestRuntimePerms()
        wake.setWake(true)
        host.start()
        ndi.start(preview)
        refreshIp()
        startAudioMeter()
        refreshUi()
        intercom.startIfNeeded()
        ui.post(object : Runnable {
            override fun run() {
                meterView.setLevels(audioLeft, audioRight)
                audioLeft *= 0.88f
                audioRight *= 0.88f
                ui.postDelayed(this, 50)
            }
        })
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        // viewfinderHost·TextureView는 창에 고정. 크롬만 갈아끼움(Surface 유지 → 가로 까맴 방지).
        try {
            rebuildChrome()
        } catch (e: Exception) {
            Toast.makeText(this, "레이아웃 ${e.javaClass.simpleName}: ${e.message}", Toast.LENGTH_LONG).show()
            android.util.Log.e("PhoneCam", "rebuildChrome on rotate", e)
        }
        preview.post {
            try {
                ndi.refreshPreviewTransform()
                syncSendOrientationToDevice()
                refreshUi()
            } catch (e: Exception) {
                android.util.Log.e("PhoneCam", "transform on rotate", e)
            }
        }
    }

    /**
     * 기기 가로/세로가 바뀌면 송출·Osmo도 같이 맞춤.
     * 미리보기 Matrix는 건드리지 않음. 추적 좌표는 화면 회전을 따르는데 송출만 시작 방향에 남으면
     * Control 그림은 가로, 박스는 세로가 되어 빈 곳을 돈다.
     */
    private fun syncSendOrientationToDevice() {
        ndi.noteDisplayRotation()
        val portrait = ndi.displayIsPortrait()
        if (ndi.sendPortrait == portrait) return
        ndi.setSendPortrait(portrait)
        ble.setPhonePortrait(portrait)
    }

    private fun rebuildChrome() {
        // viewfinderHost는 root에 상시 유지. 크롬·절전만 교체.
        val keep = linkedSetOf<View>(viewfinderHost)
        val doomed = ArrayList<View>()
        for (i in 0 until root.childCount) {
            val c = root.getChildAt(i)
            if (c !in keep) doomed.add(c)
        }
        doomed.forEach { root.removeView(it) }

        overlay.removeAllViews()
        controlHost.removeAllViews()
        detach(overlay)
        detach(controlHost)
        detach(blackoutLayer)
        detach(liveChip)
        detach(nameLabel)
        detach(techLabel)
        detach(gearBtn)
        detach(orientTile.root)
        detach(stillTile.root)
        detach(sleepTile.root)
        detach(settingsTile.root)
        detach(stopBtn)
        detach(meterView)
        detach(trackBtn)
        detach(trackTuneBtn)
        detach(trackBar)
        // statusCard 재사용 뷰 — parent 잔재 제거.
        detach(ipValue)
        detach(osmoValue)
        detach(ipDot)
        detach(osmoDot)

        val landscape = resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE
        gearBtn.visibility = View.VISIBLE
        gearBtn.text = "⚙"
        gearBtn.background = roundRect(cardBg, 10)

        overlay.addView(
            meterView,
            FrameLayout.LayoutParams(dp(16), dp(120), Gravity.END or Gravity.CENTER_VERTICAL).also {
                it.rightMargin = dp(10)
            },
        )
        // 가로: 왼쪽 IP와 겹침 → 오른쪽(준 TF88). 세로: 좌하단 유지.
        val trackBottom = if (landscape) dp(110) else dp(88)
        overlay.addView(
            trackBar,
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
                if (landscape) Gravity.END or Gravity.BOTTOM else Gravity.START or Gravity.BOTTOM,
            ).also {
                if (landscape) it.rightMargin = dp(12) else it.leftMargin = dp(12)
                it.bottomMargin = trackBottom
            },
        )

        val hudText = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            addView(nameLabel)
            addView(techLabel)
        }
        val hudInner = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(10), dp(8), dp(10), dp(8))
            background = roundRect(0x6B000000, 12)
            addView(liveChip)
            addView(hudText, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).also {
                it.leftMargin = dp(8)
            })
            if (!landscape) {
                addView(gearBtn, LinearLayout.LayoutParams(dp(36), dp(36)).also { it.leftMargin = dp(8) })
            }
        }
        val hudRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.TOP
            setPadding(dp(12), dp(8), dp(12), dp(8))
            addView(hudInner, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        }
        overlay.addView(
            hudRow,
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
                Gravity.TOP,
            ),
        )
        // 지시·탈리 플로팅. HUD 아래, 하단 조작 위. 미리보기를 자르지 않음.
        overlay.addView(
            intercomBanner,
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
                Gravity.TOP,
            ).also {
                it.leftMargin = dp(12)
                it.rightMargin = dp(12)
                it.topMargin = overlay.paddingTop + dp(64)
            },
        )

        val controls = if (landscape) buildLandscapePanel() else buildPortraitPanel()
        controlHost.addView(controls, matchParentFrame())
        controlHost.setBackgroundColor(Color.TRANSPARENT)
        controlHost.clipChildren = false
        controlHost.clipToPadding = false

        // 미리보기 전체화면 + HUD/조작은 투명 오버레이(세로·가로 동일).
        // 불투명 하단/사이드 슬랩·루트 패딩 금지 → 실기 잘림·검정 여백.
        overlay.clipChildren = false
        overlay.clipToPadding = false
        overlay.setBackgroundColor(Color.TRANSPARENT)
        applyOverlayInsets(overlay)

        // 세로·가로 모두 하단 바(WRAP). 가로는 아래 3열: IP/Osmo | REC/PHOTO | 송출·설정.
        overlay.addView(
            controlHost,
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
                Gravity.BOTTOM,
            ),
        )
        root.addView(overlay, matchParentFrame())
        root.addView(blackoutLayer, matchParentFrame())
        root.setBackgroundColor(Color.BLACK)
        // 자식 버튼(추적·설정 등)이 안 받으면 미리보기 탭으로 전달.
        overlay.isClickable = false
        overlay.setOnTouchListener { v, e ->
            if (!subjectTracker.enabled) return@setOnTouchListener false
            when (e.actionMasked) {
                MotionEvent.ACTION_DOWN -> true
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    // 보이는 FILL 픽셀 1:1(뷰 전체 stretch 금지 · 준 TF90/터치 1:1).
                    val w = (v.width - v.paddingLeft - v.paddingRight).coerceAtLeast(1).toFloat()
                    val h = (v.height - v.paddingTop - v.paddingBottom).coerceAtLeast(1).toFloat()
                    val aspect = if (subjectTracker.enabled) subjectTracker.frameAspect else ndi.previewContentAspect()
                    val (nx, ny) = PreviewNorm.viewToNorm(
                        e.x - v.paddingLeft, e.y - v.paddingTop, w, h, aspect,
                    )
                    if (e.actionMasked == MotionEvent.ACTION_UP) {
                        subjectTracker.tap(nx, ny)
                        refreshTrackUi()
                    }
                    true
                }
                else -> true
            }
        }
        overlay.requestApplyInsets()
        viewfinderHost.post { ndi.refreshPreviewTransform() }
    }

    private fun matchParentFrame(): FrameLayout.LayoutParams =
        FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)

    /** 레이아웃 크기 확정 후 TextureView 원비율 채움(균등·늘리기 금지) 변환 갱신. */
    private fun bindViewfinderTransform(host: FrameLayout) {
        val apply = { ndi.refreshPreviewTransform() }
        host.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ -> apply() }
        host.post { apply() }
    }

    /** 오버레이만 상태바·내비·cutout 패딩. 뷰파인더는 패딩 없음(edge-to-edge). */
    private fun applyOverlayInsets(target: View) {
        if (Build.VERSION.SDK_INT >= 30) {
            target.setOnApplyWindowInsetsListener { v, insets ->
                val bars = insets.getInsets(
                    WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout(),
                )
                v.setPadding(
                    bars.left,
                    max(bars.top, fallbackInset("status_bar_height")),
                    bars.right,
                    bottomInset(bars.bottom),
                )
                insets
            }
        } else {
            @Suppress("DEPRECATION")
            target.setOnApplyWindowInsetsListener { v, insets ->
                v.setPadding(
                    insets.systemWindowInsetLeft,
                    max(insets.systemWindowInsetTop, fallbackInset("status_bar_height")),
                    insets.systemWindowInsetRight,
                    bottomInset(insets.systemWindowInsetBottom),
                )
                insets
            }
        }
        target.requestApplyInsets()
    }

    /** 가로에서 3버튼 내비는 옆에 붙음 → 아래 0이 정상. 세로만 폴백(버튼이 내비에 가리지 않게). */
    private fun bottomInset(actual: Int): Int {
        val landscape = resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE
        return if (landscape) actual else max(actual, fallbackInset("navigation_bar_height"))
    }

    private fun fallbackInset(name: String): Int {
        val id = resources.getIdentifier(name, "dimen", "android")
        return if (id > 0) resources.getDimensionPixelSize(id) else dp(24)
    }

    private fun detach(v: View) {
        (v.parent as? ViewGroup)?.removeView(v)
    }

    private fun buildLandscapePanel(): View {
        // 투명 오버레이 — 사이드 슬랩/불투명 배경 금지(미리보기 비침).
        // FrameLayout: IP/Osmo 짧게 좌측 · REC|PHOTO 중앙 · 송출|설정 우측(서로 안 밀림).
        val box = FrameLayout(this).apply {
            setBackgroundColor(Color.TRANSPARENT)
            setPadding(dp(8), dp(4), dp(8), dp(6))
            clipChildren = false
            clipToPadding = false
        }
        // iPhone과 동일 68. 글자는 dp 고정(시스템 글꼴 크기로 정사각 밖으로 잘리지 않게).
        val sq = dp(68)
        val gap = dp(6)
        val groupW = sq * 2 + gap
        // 준: IP/Osmo 폭 ×2(156→312). 가운데 REC|PHOTO와 겹치면 그만큼만 줄임.
        val leftWant = dp(312)
        stillTile.label.text = "PHOTO"
        styleLandscapeSquareTile(stillTile, sq)
        styleLandscapeSquareTile(orientTile, sq)
        styleLandscapeSquareTile(settingsTile, sq)
        styleLandscapeSquareStop(sq)
        val left = compactStatusCard()
        val center = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            addView(stopBtn, LinearLayout.LayoutParams(sq, sq))
            addView(
                stillTile.root,
                LinearLayout.LayoutParams(sq, sq).also { it.leftMargin = gap },
            )
        }
        val right = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.END or Gravity.CENTER_VERTICAL
            addView(orientTile.root, LinearLayout.LayoutParams(sq, sq))
            addView(
                settingsTile.root,
                LinearLayout.LayoutParams(sq, sq).also { it.leftMargin = gap },
            )
        }
        val leftLp = FrameLayout.LayoutParams(leftWant, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.START or Gravity.BOTTOM)
        box.addView(left, leftLp)
        box.addView(
            center,
            FrameLayout.LayoutParams(groupW, sq, Gravity.CENTER_HORIZONTAL or Gravity.BOTTOM),
        )
        box.addView(
            right,
            FrameLayout.LayoutParams(groupW, sq, Gravity.END or Gravity.BOTTOM),
        )
        box.addOnLayoutChangeListener { v, l, _, r, _, _, _, _, _ ->
            val avail = (r - l) - v.paddingLeft - v.paddingRight
            if (avail <= 0) return@addOnLayoutChangeListener
            val fit = min(leftWant, (avail - groupW) / 2 - dp(8)).coerceAtLeast(dp(120))
            if (leftLp.width != fit) {
                leftLp.width = fit
                v.post { left.layoutParams = leftLp }
            }
        }
        return box
    }

    private fun setDp(view: TextView, sizeDp: Float) {
        view.setTextSize(TypedValue.COMPLEX_UNIT_DIP, sizeDp)
    }

    private fun styleLandscapeSquareTile(tile: IconTile, side: Int) {
        tile.root.orientation = LinearLayout.VERTICAL
        tile.root.gravity = Gravity.CENTER
        tile.root.minimumHeight = 0
        tile.root.minimumWidth = 0
        tile.root.setPadding(dp(3), dp(4), dp(3), dp(4))
        val bg = if (tile === orientTile) accentBlue else cardBg
        tile.root.background = roundRect(bg, 14)
        setDp(tile.icon, 16f)
        setDp(tile.label, 10f)
        tile.label.isSingleLine = true
        tile.label.ellipsize = null
        tile.root.layoutParams = LinearLayout.LayoutParams(side, side)
    }

    private fun styleLandscapeSquareStop(side: Int) {
        stopBtn.orientation = LinearLayout.VERTICAL
        stopBtn.gravity = Gravity.CENTER
        stopBtn.minimumHeight = 0
        stopBtn.setPadding(dp(3), dp(4), dp(3), dp(4))
        setDp(stopIcon, 16f)
        setDp(stopLabel, 10f)
        stopLabel.isSingleLine = true
        stopLabel.setPadding(0, 0, 0, 0)
        (stopIcon.layoutParams as? LinearLayout.LayoutParams)?.apply {
            width = ViewGroup.LayoutParams.WRAP_CONTENT
            height = ViewGroup.LayoutParams.WRAP_CONTENT
            rightMargin = 0
            bottomMargin = dp(2)
        }
        stopBtn.layoutParams = LinearLayout.LayoutParams(side, side)
    }

    private fun restorePortraitTile(tile: IconTile) {
        tile.root.orientation = LinearLayout.VERTICAL
        tile.root.gravity = Gravity.CENTER
        tile.root.minimumHeight = dp(56)
        tile.root.setPadding(dp(6), dp(8), dp(6), dp(8))
        tile.icon.textSize = 15f
        tile.label.textSize = 10f
        tile.label.isSingleLine = true
        tile.root.layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
    }

    private fun restorePortraitStop() {
        stopBtn.orientation = LinearLayout.HORIZONTAL
        stopBtn.gravity = Gravity.CENTER
        stopBtn.minimumHeight = dp(44)
        stopBtn.setPadding(dp(8), dp(10), dp(8), dp(10))
        stopIcon.textSize = 16f
        stopLabel.textSize = 15f
        stopLabel.setPadding(0, 0, 0, dp(2))
        (stopIcon.layoutParams as? LinearLayout.LayoutParams)?.apply {
            rightMargin = dp(8)
            bottomMargin = 0
        }
        stopBtn.layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
    }

    /** 가로 하단 IP/Osmo — 넓게·작은 글자·옅은 배경(iPhone 검정 45%와 같음). */
    private fun compactStatusCard(): View = statusCard(compact = true)

    private fun buildPortraitPanel(): View {
        // 반투명 카드만 — 전체 폭 불투명 패널 금지(미리보기 전체화면 유지).
        val box = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(Color.TRANSPARENT)
            setPadding(dp(12), dp(6), dp(12), dp(10))
            clipChildren = false
            clipToPadding = false
        }
        // 세로: IP/Osmo + 기본 버튼만(WRAP). Scroll 제거 — 여백·지연 탭 방지.
        // 가로에서 바꾼 정사각·세로 배치를 세로 UI용으로 복구.
        restorePortraitTile(stillTile)
        restorePortraitTile(orientTile)
        restorePortraitTile(settingsTile)
        restorePortraitStop()
        box.addView(statusCard())
        box.addView(
            rowOf(orientTile.root, stillTile.root, settingsTile.root),
            LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ).also { it.topMargin = dp(6) },
        )
        stopBtn.minimumHeight = dp(44)
        box.addView(
            stopBtn,
            LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ).also { it.topMargin = dp(6) },
        )
        return box
    }

    private fun statusCard(compact: Boolean = false): View {
        val card = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            // 반투명 — 미리보기가 비치도록(불투명 슬랩 금지).
            background = roundRect(if (compact) 0x73000000 else 0xCC262B35.toInt(), if (compact) 10 else 14)
        }
        card.addView(statusRow("IP", ipValue, ipDot, "↻", compact) { refreshIp() })
        card.addView(View(this).apply {
            setBackgroundColor(0x14FFFFFF)
            layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(1))
        })
        card.addView(statusRow(
            "Osmo",
            osmoValue,
            osmoDot,
            if (ble.isDriveReady) "기종" else "검색",
            compact,
        ) {
            ensureBlePerms()
            showOsmoSheet()
        })
        return card
    }

    private fun statusRow(
        title: String,
        value: TextView,
        dot: View,
        action: String,
        compact: Boolean,
        onClick: () -> Unit,
    ): View {
        detach(value)
        detach(dot)
        val col = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            addView(TextView(this@MainActivity).apply {
                text = title
                setTextColor(0xFF888888.toInt())
                if (compact) setDp(this, 9f) else textSize = 10f
            })
            val line = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                addView(dot, LinearLayout.LayoutParams(dp(6), dp(6)).also { it.rightMargin = dp(5) })
                addView(value, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            }
            addView(line)
        }
        if (compact) {
            setDp(value, 11f)
            value.isSingleLine = false
            value.maxLines = 2
        } else {
            value.textSize = 12f
            value.isSingleLine = true
        }
        val actionView = textAction(action, panelBg, onClick)
        if (compact) {
            setDp(actionView, 11f)
            actionView.setPadding(dp(9), dp(5), dp(9), dp(5))
        }
        val row = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            if (compact) setPadding(dp(10), dp(5), dp(8), dp(5)) else setPadding(dp(10), dp(7), dp(10), dp(7))
            addView(col, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            addView(actionView)
        }
        return row
    }

    private fun rowOf(vararg views: View): LinearLayout =
        LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            clipChildren = false
            clipToPadding = false
            for ((i, v) in views.withIndex()) {
                detach(v)
                val lp = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
                if (i > 0) lp.leftMargin = dp(10)
                addView(v, lp)
            }
        }

    /** iOS iconTile과 동일 — 아이콘 + 라벨. WRAP로 글자 하단 잘림 방지. */
    private fun iconTile(icon: String, title: String, bgColor: Int, onClick: () -> Unit): IconTile {
        val iconView = TextView(this).apply {
            text = icon
            setTextColor(Color.WHITE)
            textSize = 15f
            gravity = Gravity.CENTER
            includeFontPadding = true
        }
        val label = TextView(this).apply {
            text = title
            setTextColor(Color.WHITE)
            textSize = 10f
            gravity = Gravity.CENTER
            setTypeface(typeface, Typeface.BOLD)
            includeFontPadding = true
            setPadding(0, 0, 0, dp(1))
        }
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            background = roundRect(bgColor, 10)
            setPadding(dp(6), dp(8), dp(6), dp(8))
            minimumHeight = dp(56)
            clipChildren = false
            clipToPadding = false
            addView(iconView)
            addView(label, LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ).also { it.topMargin = dp(4) })
            setOnClickListener { onClick() }
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
        }
        return IconTile(root, iconView, label)
    }

    private fun textAction(title: String, bgColor: Int, onClick: () -> Unit): TextView =
        TextView(this).apply {
            text = title
            setTextColor(ink)
            textSize = 12f
            gravity = Gravity.CENTER
            setTypeface(typeface, Typeface.BOLD)
            background = roundRect(bgColor, 20)
            setPadding(dp(10), dp(8), dp(10), dp(8))
            setOnClickListener { onClick() }
        }

    private fun refreshTrackUi() {
        if (!::trackBtn.isInitialized || !::subjectTracker.isInitialized) return
        val on = subjectTracker.enabled
        val locked = subjectTracker.isStickArmed()
        trackBtn.text = when {
            locked -> "잠금"
            on -> "추적 ON"
            else -> "추적"
        }
        val bg = when {
            locked -> 0xFF22C55E.toInt()
            on -> 0xFFE67E22.toInt()
            else -> 0x73000000
        }
        trackBtn.setBackgroundColor(bg)
        trackBtn.background = roundRect(bg, 10)
        if (::modelChip.isInitialized) {
            val kind = ble.linkedKind
            modelChip.text = when (kind) {
                OsmoMobileKind.OM4, OsmoMobileKind.OM5, OsmoMobileKind.OM6, OsmoMobileKind.OM7 -> kind.title
                else -> "기종"
            }
        }
        if (::modelPickRow.isInitialized) {
            modelPickRow.visibility = if (showModelPick) View.VISIBLE else View.GONE
        }
        if (::trackOverlay.isInitialized) {
            // LIVE·1080p 헤더(~56dp) + 오버레이 상단 패딩 아래.
            val debugTop = overlay.paddingTop + dp(56)
            trackOverlay.bind(
                subjectTracker.output,
                subjectTracker.settings,
                subjectTracker.showDeadzoneGuide,
                subjectTracker.showDebugOverlay,
                debugTop,
                if (subjectTracker.enabled) subjectTracker.frameAspect else ndi.previewContentAspect(),
                bleName = ble.linkedName.ifBlank { "—" },
                model = ble.linkedKind.title,
                speedTierLabel = "—",
                modelMul = OsmoModelGain.trackMultiplier(ble.linkedKind),
                inferDebug = subjectTracker.lastInferDebug,
            )
        }
    }

    /** Camera Vision 박스 → Control `subjectTrackState`. */
    private fun pushTrackStateToControl(force: Boolean) {
        if (!::host.isInitialized || !::subjectTracker.isInitialized) return
        val out = subjectTracker.output
        val t = out.target
        host.broadcastSubjectTrackState(
            on = subjectTracker.enabled,
            phase = out.phase.name.lowercase(),
            locked = subjectTracker.isStickArmed() || t?.locked == true,
            left = t?.left,
            top = t?.top,
            right = t?.right,
            bottom = t?.bottom,
            region = subjectTracker.settings.region.key,
            force = force,
        )
    }

    private fun refreshUi() {
        // ble·ndi·host 콜백은 백그라운드 스레드에서 들어온다. 뷰는 UI 스레드에서만 만진다.
        runOnUiThread {
            refreshTrackUi()
            val portrait = ndi.sendPortrait
            orientTile.icon.text = if (portrait) "▮" else "▭"
            orientTile.label.text = if (portrait) "세로 송출" else "가로 송출"
            orientTile.root.background = roundRect(accentBlue, 14)
            stopIcon.text = if (ndi.recording) "■" else "●"
            stopLabel.text = if (ndi.recording) "STOP" else "REC"
            stopBtn.background = roundRect(if (ndi.recording) stopRed else accentBlue, 12)
            sleepTile.root.background = roundRect(if (wake.blackout) accentBlue else cardBg, 14)

            liveLabel.text = if (ndi.sending) "LIVE" else "OFF"
            liveChip.background = roundRect(if (ndi.sending) stopRed else cardBg, 6)
            nameLabel.text = displayCamName()
            techLabel.text = techLine()

            ipValue.text = currentIp
            osmoValue.text = osmoStatusLine()
            osmoDot.background = oval(if (ble.isDriveReady) accentBlue else muted)
            gridView.visibility = if (showGrid) View.VISIBLE else View.GONE
            blackoutLayer.visibility = if (wake.blackout) View.VISIBLE else View.GONE
            refreshIntercomUi()
        }
    }

    /** 탈리 칩과 지시 메시지를 한 줄에. 컨트롤만이면 카메라에는 숨김. */
    private fun refreshIntercomUi() {
        if (!::intercom.isInitialized || !::intercomBanner.isInitialized) return
        val show = intercom.settings.enabled && intercom.showsOnThisSurface()
        intercomDisplaySpin?.setSelection(
            if (intercom.settings.display == IntercomStore.DISPLAY_CONTROL_ONLY) 0 else 1
        )
        intercomBanner.visibility = if (show) View.VISIBLE else View.GONE
        if (!show) {
            viewfinderHost.foreground = null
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
        intercomTally.background = roundRect(tallyBg, 6)
        intercomMsg.text = intercom.floatText ?: if (!intercom.joined) intercom.status else ""
        val border = when (intercom.tally) {
            "preview" -> 0xFF22C55E.toInt()
            "program" -> 0xFFEF4444.toInt()
            else -> Color.TRANSPARENT
        }
        viewfinderHost.foreground = if (border == Color.TRANSPARENT) {
            null
        } else {
            GradientDrawable().apply {
                setColor(Color.TRANSPARENT)
                setStroke(dp(6), border)
            }
        }
    }

    /** 화면에는 저장 이름만. Ronin·Localhost 광고명은 숨김. */
    private fun displayCamName(): String {
        val draft = ndi.customNameDraft.trim()
        if (draft.isNotEmpty()) return NdiBridge.stripSourcePrefix(draft)
        return NdiBridge.displayLabel(ndi.sourceName, limit = 16)
    }

    private fun techLine(): String {
        val res = prettyRes(ndi.resolutionText)
        val fps = ndi.fpsText?.let { "${it}fps" } ?: "—fps"
        return "$res · $fps · NDI"
    }

    private fun prettyRes(raw: String?): String {
        val t = raw?.lowercase() ?: return "—"
        if (t.contains("1920") || t.contains("1080")) return "1080p"
        if (t.contains("1280") || t.contains("720")) return "720p"
        if (t.contains("3840") || t.contains("2160")) return "4K"
        return raw ?: "—"
    }

    /** 연결되면 기종·이름 명확. 그 전은 검색/연결 중/미연결. */
    private fun osmoStatusLine(): String {
        if (ble.isDriveReady) {
            val kind = ble.linkedKind.title
            val name = ble.linkedName.ifBlank { "" }
            return if (name.isEmpty()) "연결됨 · $kind" else "연결됨 · $kind · $name"
        }
        return when (ble.phase) {
            BleGimbal.Phase.SCANNING -> "검색 중…"
            BleGimbal.Phase.CONNECTING -> "연결 중…"
            else -> "미연결"
        }
    }

    /** 검색 → 목록 탭 → 연결. 선택 행 강조·기종명·연결됨 명확. */
    private fun showOsmoSheet() {
        val box = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(16), dp(8), dp(16), dp(8))
        }
        val status = TextView(this).apply {
            setTextColor(ink)
            textSize = 17f
            setTypeface(typeface, Typeface.BOLD)
            setPadding(0, 0, 0, dp(4))
        }
        val statusSub = TextView(this).apply {
            setTextColor(0xFF888888.toInt())
            textSize = 12f
            setPadding(0, 0, 0, dp(10))
        }
        val dumpView = TextView(this).apply {
            setTextColor(0xFF9AA3B2.toInt())
            textSize = 10f
            typeface = Typeface.MONOSPACE
            setPadding(0, 0, 0, dp(10))
            setTextIsSelectable(true)
        }
        val calibStatus = TextView(this).apply {
            textSize = 14f
            setTypeface(typeface, Typeface.BOLD)
            setPadding(0, dp(4), 0, dp(8))
        }
        var calibNote = ""
        val calibAutoBtn = Button(this).apply {
            text = "자동 캘리브레이션"
            setOnClickListener {
                AlertDialog.Builder(this@MainActivity)
                    .setTitle("자동 캘리브레이션")
                    .setMessage("Osmo를 평평한 곳에 내려놓았나요? 끝날 때까지 손대지 마세요.")
                    .setPositiveButton("시작") { _, _ -> ble.autoCalibrate() }
                    .setNegativeButton("취소", null)
                    .show()
            }
        }
        val calibBox = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(0, dp(6), 0, 0)
            addView(TextView(this@MainActivity).apply {
                text = "캘리브레이션"
                setTextColor(ink)
                setTypeface(typeface, Typeface.BOLD)
                textSize = 13f
            })
            val row = LinearLayout(this@MainActivity).apply { orientation = LinearLayout.HORIZONTAL }
            for ((label, step) in listOf("◀ 수평" to -1, "수평 ▶" to 1)) {
                row.addView(Button(this@MainActivity).apply {
                    text = label
                    setOnClickListener {
                        ble.adjustRoll(step)
                        calibNote = "수평 조정 ${if (step < 0) "◀" else "▶"} 보냄"
                        if (ble.calibrationText == null) calibStatus.text = calibNote
                    }
                }, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            }
            addView(row)
            addView(calibAutoBtn)
            addView(calibStatus)
        }
        fun refreshCalibration() {
            calibBox.visibility = if (ble.isDriveReady) View.VISIBLE else View.GONE
            val text = ble.calibrationText
            calibStatus.text = text ?: calibNote.ifEmpty { "수평 조정은 누를 때마다 한 칸" }
            calibStatus.setTextColor(
                when {
                    text == null -> 0xFF888888.toInt()
                    ble.calibState == 0 -> 0xFF22C55E.toInt()
                    ble.calibState == 1 -> 0xFF2F80ED.toInt()
                    else -> 0xFFF59E0B.toInt()
                },
            )
            calibAutoBtn.isEnabled = ble.calibState != 1
        }
        val listBox = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            // 자식이 탭을 가로채지 않게 — 행 전체가 클릭.
            descendantFocusability = ViewGroup.FOCUS_BLOCK_DESCENDANTS
        }
        // 스캔 RSSI마다 목록을 다시 그리면 탭이 씹힘 → 서명 바뀔 때만 rebuild.
        var lastListSig = ""
        var picking = false
        lateinit var refreshList: (Boolean) -> Unit
        fun isLinked(item: BleGimbal.Seen): Boolean {
            if (!ble.isDriveReady) return false
            val addr = ble.linkedAddress
            if (!addr.isNullOrBlank() && item.address.equals(addr, ignoreCase = true)) return true
            return item.name.isNotBlank() && item.name.equals(ble.linkedName, ignoreCase = true)
        }
        fun listSignature(): String {
            val ready = ble.isDriveReady
            val link = ble.linkedAddress ?: ble.linkedName
            val addrs = ble.seen.joinToString("|") { "${it.address}:${it.kind.title}:${it.name}" }
            return "${ble.phase}|$ready|$link|$addrs"
        }
        fun refreshHeaderOnly() {
            val ready = ble.isDriveReady
            val kindTitle = ble.linkedKind.title
            val name = ble.linkedName.ifBlank { "Osmo" }
            status.text = when {
                ready -> "연결됨 · $kindTitle"
                ble.phase == BleGimbal.Phase.CONNECTING -> "연결 중…"
                ble.phase == BleGimbal.Phase.SCANNING -> "검색 중…"
                else -> "미연결"
            }
            statusSub.text = when {
                ready -> name
                picking || ble.phase == BleGimbal.Phase.CONNECTING -> "선택함 · 점유 중…"
                ble.seen.isEmpty() -> "목록에서 기기를 선택하세요"
                else -> "아래 목록에서 하나를 탭"
            }
            dumpView.text = "덤프\n${ble.diagLine}"
            refreshCalibration()
        }
        fun pickOsmo(item: BleGimbal.Seen) {
            if (ble.isDriveReady || picking) return
            picking = true
            ensureBlePerms()
            ble.stopScan()
            ble.connect(item)
            refreshHeaderOnly()
            refreshUi()
            host.broadcastBleStatus()
            lastListSig = ""
            refreshList(true)
        }
        fun osmoRow(item: BleGimbal.Seen): View {
            val linked = isLinked(item)
            val connecting = ble.phase == BleGimbal.Phase.CONNECTING &&
                (item.address.equals(ble.linkedAddress, true) ||
                    item.name.equals(ble.linkedName, ignoreCase = true))
            val kind = item.kind.title
            val name = item.name.ifBlank { "Osmo" }
            return Button(this).apply {
                isAllCaps = false
                gravity = Gravity.START or Gravity.CENTER_VERTICAL
                setPadding(dp(12), dp(14), dp(12), dp(14))
                background = roundRect(
                    when {
                        linked -> 0xFF1B4332.toInt()
                        connecting -> 0xFF1E3A5F.toInt()
                        else -> cardBg
                    },
                    12,
                )
                setTextColor(if (linked) 0xFF22C55E.toInt() else ink)
                textSize = 15f
                text = buildString {
                    append(kind)
                    append("\n")
                    append(name)
                    append("   ")
                    append(
                        when {
                            linked -> "연결됨"
                            connecting -> "연결 중"
                            else -> "선택"
                        },
                    )
                }
                isEnabled = !ble.isDriveReady || linked
                alpha = if (ble.isDriveReady && !linked) 0.45f else 1f
                setOnClickListener {
                    if (!ble.isDriveReady) pickOsmo(item)
                }
            }
        }
        refreshList = { force ->
            // seed → notifyUi → onChange → refreshList 재호출 → 강제 갱신 때만(무한 갱신 방지).
            if (force) ble.seedConnectedOsmoIntoSeen()
            refreshHeaderOnly()
            val sig = listSignature()
            if (force || sig != lastListSig) {
                lastListSig = sig
                listBox.removeAllViews()
                if (ble.seen.isEmpty()) {
                    listBox.addView(TextView(this).apply {
                        text = if (ble.phase == BleGimbal.Phase.SCANNING) "찾는 중…" else "검색을 누르세요"
                        setTextColor(0xFF888888.toInt())
                        setPadding(0, dp(8), 0, dp(8))
                    })
                } else {
                    val ordered = ble.seen.sortedByDescending { isLinked(it) }
                    for (item in ordered) {
                        listBox.addView(
                            osmoRow(item),
                            LinearLayout.LayoutParams(
                                ViewGroup.LayoutParams.MATCH_PARENT,
                                ViewGroup.LayoutParams.WRAP_CONTENT,
                            ).also { it.bottomMargin = dp(8) },
                        )
                    }
                }
            }
            if (ble.isDriveReady) picking = false
        }
        val searchBtn = Button(this).apply {
            text = "검색"
            setOnClickListener {
                picking = false
                ensureBlePerms()
                ble.startScan()
                lastListSig = ""
                refreshUi()
                refreshList(true)
            }
        }
        val disconnectBtn = Button(this).apply {
            text = "끊기"
            setOnClickListener {
                picking = false
                ble.disconnect()
                lastListSig = ""
                refreshUi()
                refreshList(true)
            }
        }
        // 가로: 왼쪽=상태·버튼·덤프 / 오른쪽=목록(남은 높이 전부). 세로: 위=상태 / 아래=목록(남은 높이 전부).
        // 예전 AlertDialog+고정 높이 목록은 가로에서 아래가 잘림.
        val landscape = resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE
        val dlg = Dialog(this, android.R.style.Theme_DeviceDefault_NoActionBar)
        val closeBtn = Button(this).apply {
            text = "닫기"
            setOnClickListener { dlg.dismiss() }
        }
        val titleRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            addView(status, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            addView(closeBtn)
        }
        val buttons = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            addView(searchBtn, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            addView(disconnectBtn, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        }
        dumpView.maxLines = if (landscape) 4 else 6
        box.addView(titleRow)
        box.addView(statusSub)
        box.addView(buttons)
        box.addView(calibBox)
        box.addView(dumpView)
        val listCol = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            addView(TextView(this@MainActivity).apply {
                text = "목록"
                setTextColor(ink)
                setTypeface(typeface, Typeface.BOLD)
                textSize = 13f
                setPadding(0, dp(8), 0, dp(6))
            })
            addView(
                ScrollView(this@MainActivity).apply {
                    addView(listBox)
                },
                LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f),
            )
        }
        val sheet = LinearLayout(this).apply {
            setBackgroundColor(panelBg)
            orientation = if (landscape) LinearLayout.HORIZONTAL else LinearLayout.VERTICAL
            if (landscape) {
                addView(
                    ScrollView(this@MainActivity).apply { addView(box) },
                    LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.MATCH_PARENT, 1f),
                )
                addView(
                    listCol,
                    LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.MATCH_PARENT, 1.3f).also {
                        it.rightMargin = dp(12)
                    },
                )
            } else {
                addView(box)
                addView(
                    listCol,
                    LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f).also {
                        it.leftMargin = dp(16)
                        it.rightMargin = dp(16)
                    },
                )
            }
            setOnApplyWindowInsetsListener { v, insets ->
                @Suppress("DEPRECATION")
                v.setPadding(
                    insets.systemWindowInsetLeft,
                    insets.systemWindowInsetTop,
                    insets.systemWindowInsetRight,
                    insets.systemWindowInsetBottom,
                )
                insets
            }
        }
        dlg.setContentView(
            sheet,
            ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT),
        )
        val prev = ble.onChange
        ble.onChange = {
            runOnUiThread {
                // 점유 중·스캔 중: 헤더는 매번, 목록은 서명 변경 시에만.
                refreshList(false)
                refreshUi()
                host.broadcastBleStatus()
            }
        }
        dlg.setOnDismissListener {
            picking = false
            ble.onChange = prev ?: {
                refreshUi()
                host.broadcastBleStatus()
            }
        }
        dlg.show()
        dlg.window?.setLayout(
            ViewGroup.LayoutParams.MATCH_PARENT,
            ViewGroup.LayoutParams.MATCH_PARENT,
        )
        sheet.requestApplyInsets()
        ensureBlePerms()
        ble.seedConnectedOsmoIntoSeen()
        if (ble.phase != BleGimbal.Phase.SCANNING && !ble.isDriveReady) {
            ble.startScan()
        }
        refreshList(true)
    }

    /** 활성 Wi‑Fi IPv4 하나만. NIC 순환 없음. */
    private fun refreshIp() {
        currentIp = LocalAddress.preferredIpv4(this)
        ipValue.text = currentIp
        ipIndex = 0
    }

    private fun showMoreSheet() {
        val box = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(20), dp(12), dp(20), dp(8))
        }
        box.addView(section("NDI 이름"))
        val nameInput = EditText(this).apply {
            setText(ndi.customNameDraft)
            hint = "예: 아이폰 조준 / Cam1"
            setSingleLine()
        }
        box.addView(nameInput)
        box.addView(Button(this).apply {
            text = "이름 저장·적용"
            setOnClickListener {
                ndi.customNameDraft = nameInput.text?.toString().orEmpty()
                ndi.applyCustomNameFromDraft()
                nameInput.setText(ndi.customNameDraft)
                host.refreshNsd()
                if (ndi.sending) {
                    ndi.stop()
                    ndi.start(preview)
                }
                refreshUi()
            }
        })
        box.addView(TextView(this).apply {
            text = "이름 ${displayCamName()}"
            setTextColor(0xFF888888.toInt())
            textSize = 12f
        })
        box.addView(section("미리보기"))
        addIntercomSettings(box)
        box.addView(Button(this).apply {
            text = if (showGrid) "격자 끄기" else "격자 켜기"
            setOnClickListener {
                showGrid = !showGrid
                text = if (showGrid) "격자 끄기" else "격자 켜기"
                refreshUi()
            }
        })
        box.addView(section("피사체 추적"))
        box.addView(Button(this).apply {
            fun label() = when {
                subjectTracker.isStickArmed() -> "잠금"
                subjectTracker.enabled -> "추적 ON"
                else -> "추적 OFF"
            }
            text = label()
            setOnClickListener {
                subjectTracker.armOrDisable()
                text = label()
                refreshTrackUi()
            }
        })
        box.addView(TextView(this).apply {
            text = "추적 영역"
            setTextColor(ink)
            setPadding(0, dp(8), 0, dp(4))
        })
        box.addView(regionSegmentRow())
        box.addView(Button(this).apply {
            fun label() =
                if (subjectTracker.showDeadzoneGuide) "데드존 가이드 ON" else "데드존 가이드 OFF"
            text = label()
            setOnClickListener {
                subjectTracker.showDeadzoneGuide = !subjectTracker.showDeadzoneGuide
                text = label()
                refreshTrackUi()
            }
        })
        box.addView(Button(this).apply {
            fun label() =
                if (subjectTracker.showDebugOverlay) "디버그(Yaw/Pitch) ON" else "디버그 OFF"
            text = label()
            setOnClickListener {
                subjectTracker.showDebugOverlay = !subjectTracker.showDebugOverlay
                text = label()
                refreshTrackUi()
            }
        })
        box.addView(Button(this).apply {
            text = "튜닝…"
            setOnClickListener { showTrackTuneSheet() }
        })
        box.addView(section("저장 품질"))
        box.addView(Button(this).apply {
            text = if (ndi.editQuality) "편집용 최고품질 ON(기본)" else "편집용 최고품질 OFF"
            setOnClickListener {
                ndi.editQuality = !ndi.editQuality
                text = if (ndi.editQuality) "편집용 최고품질 ON(기본)" else "편집용 최고품질 OFF"
            }
        })
        box.addView(Button(this).apply {
            fun label() = if (prefsProResLike()) "ProRes급 ON" else "ProRes급 OFF"
            text = label()
            setOnClickListener {
                val on = !prefsProResLike()
                setPrefsProResLike(on)
                if (on) ndi.editQuality = true
                text = label()
            }
        })
        box.addView(section("소리"))
        box.addView(Button(this).apply {
            fun label() = if (shutterSoundEnabled()) "셔터음 ON(기본)" else "셔터음 OFF · 조용한 행사"
            text = label()
            setOnClickListener {
                setShutterSoundEnabled(!shutterSoundEnabled())
                text = label()
            }
        })
        box.addView(section("화면"))
        box.addView(Button(this).apply {
            text = if (wake.blackout) "화면 절전 해제" else "화면 절전"
            setOnClickListener {
                wake.setBlackout(!wake.blackout)
                text = if (wake.blackout) "화면 절전 해제" else "화면 절전"
                refreshUi()
            }
        })
        box.addView(section("연결"))
        box.addView(TextView(this).apply {
            text = "제어 호스트 TCP :${PhoneCamProto.CONTROL_PORT} · 클라 ${host.clientCount}"
            setTextColor(ink)
        })
        box.addView(section("오즈모"))
        box.addView(Button(this).apply {
            text = if (ble.isDriveReady) ble.linkedName.ifBlank { "Osmo" } else "Osmo 검색·연결"
            setOnClickListener { showOsmoSheet() }
        })
        box.addView(section("상태"))
        box.addView(TextView(this).apply {
            text = "NDI ${if (ndi.sending) "ON" else "OFF"} · ${displayCamName()}"
            setTextColor(ink)
        })
        AlertDialog.Builder(this)
            .setTitle("설정·연결")
            .setView(ScrollView(this).apply {
                addView(box)
                layoutParams = ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(480))
            })
            .setNegativeButton("닫기", null)
            .show()
    }

    private fun section(title: String): TextView =
        TextView(this).apply {
            text = title
            setTextColor(ink)
            setTypeface(typeface, Typeface.BOLD)
            textSize = 13f
            setPadding(0, dp(12), 0, dp(4))
        }

    /** 머리 / 상반신 / 몸전체 세그먼트. */
    private fun regionSegmentRow(): LinearLayout {
        val row = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            weightSum = 3f
        }
        fun refreshButtons() {
            for (i in 0 until row.childCount) {
                val b = row.getChildAt(i) as TextView
                val region = SubjectTrackRegion.entries[i]
                val on = subjectTracker.settings.region == region
                b.setBackgroundColor(if (on) green else 0xFFE8E8E8.toInt())
                b.setTextColor(if (on) Color.WHITE else ink)
            }
        }
        SubjectTrackRegion.entries.forEach { region ->
            val btn = TextView(this).apply {
                text = region.titleKo
                gravity = Gravity.CENTER
                textSize = 13f
                setTypeface(typeface, Typeface.BOLD)
                setPadding(dp(6), dp(10), dp(6), dp(10))
                setOnClickListener {
                    subjectTracker.applyRegion(region)
                    refreshButtons()
                    refreshTrackUi()
                }
                layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply {
                    marginEnd = dp(4)
                }
            }
            row.addView(btn)
        }
        refreshButtons()
        return row
    }

    private fun showTrackTuneSheet() {
        val box = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(20), dp(12), dp(20), dp(8))
        }
        box.addView(section("추적 영역"))
        box.addView(regionSegmentRow())
        box.addView(TextView(this).apply {
            text = "탭하면 선택한 구역 박스가 보입니다."
            setTextColor(0xFF888888.toInt())
            textSize = 12f
            setPadding(0, dp(4), 0, dp(8))
        })
        fun sliderRow(
            labelPrefix: String,
            lo: Float,
            hi: Float,
            value: Float,
            format: (Float) -> String,
            onChange: (Float) -> Unit,
        ): View {
            val wrap = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
            val title = TextView(this).apply {
                text = format(value)
                setTextColor(ink)
                textSize = 13f
            }
            val seek = android.widget.SeekBar(this).apply {
                max = 1000
                progress = (((value - lo) / (hi - lo)) * 1000f).toInt().coerceIn(0, 1000)
                setOnSeekBarChangeListener(object : android.widget.SeekBar.OnSeekBarChangeListener {
                    override fun onProgressChanged(
                        seekBar: android.widget.SeekBar?,
                        progress: Int,
                        fromUser: Boolean,
                    ) {
                        if (!fromUser) return
                        val v = lo + (hi - lo) * (progress / 1000f)
                        onChange(v)
                        title.text = format(v)
                    }
                    override fun onStartTrackingTouch(seekBar: android.widget.SeekBar?) {}
                    override fun onStopTrackingTouch(seekBar: android.widget.SeekBar?) {
                        subjectTracker.settings = subjectTracker.settings
                    }
                })
            }
            wrap.addView(title)
            wrap.addView(seek)
            return wrap
        }
        val st = subjectTracker.settings
        box.addView(
            sliderRow("P", 0.4f, 3.0f, st.pGain, { v -> "P ${"%.2f".format(v)}" }) { v ->
                subjectTracker.settings = subjectTracker.settings.copy(pGain = v)
            },
        )
        box.addView(
            sliderRow("데드존", 0.02f, 0.20f, st.deadzone, { v -> "데드존 ${(v * 100).toInt()}%" }) { v ->
                subjectTracker.settings = subjectTracker.settings.copy(deadzone = v)
                refreshTrackUi()
            },
        )
        box.addView(
            sliderRow("최대 속도", 0.15f, 1.0f, st.maxSpeed, { v -> "최대 속도 ${"%.2f".format(v)}" }) { v ->
                subjectTracker.settings = subjectTracker.settings.copy(maxSpeed = v)
            },
        )
        AlertDialog.Builder(this)
            .setTitle("추적 튜닝")
            .setView(ScrollView(this).apply { addView(box) })
            .setNegativeButton("닫기", null)
            .show()
    }

    private fun prefsProResLike(): Boolean =
        getSharedPreferences("phonecam", MODE_PRIVATE)
            .getBoolean("[로닌컨트롤]_cam_prores_like", false)

    private fun setPrefsProResLike(on: Boolean) {
        getSharedPreferences("phonecam", MODE_PRIVATE)
            .edit()
            .putBoolean("[로닌컨트롤]_cam_prores_like", on)
            .apply()
    }

    /** 스틸 셔터음. 기본 ON. 설정에서 OFF(조용한 행사). */
    private fun shutterSoundEnabled(): Boolean {
        val p = getSharedPreferences("phonecam", MODE_PRIVATE)
        return if (!p.contains(PhoneCamProto.SHUTTER_SOUND_KEY)) true
        else p.getBoolean(PhoneCamProto.SHUTTER_SOUND_KEY, true)
    }

    private fun setShutterSoundEnabled(on: Boolean) {
        getSharedPreferences("phonecam", MODE_PRIVATE)
            .edit()
            .putBoolean(PhoneCamProto.SHUTTER_SOUND_KEY, on)
            .apply()
    }

    private fun startAudioMeter() {
        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) return
        audioRunning = false
        audioThread?.join(200)
        audioRunning = true
        audioThread = Thread {
            val sr = 16000
            val minBuf = AudioRecord.getMinBufferSize(
                sr,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
            )
            if (minBuf <= 0) return@Thread
            val record = try {
                AudioRecord(
                    MediaRecorder.AudioSource.MIC,
                    sr,
                    AudioFormat.CHANNEL_IN_MONO,
                    AudioFormat.ENCODING_PCM_16BIT,
                    minBuf * 2,
                )
            } catch (_: Exception) {
                return@Thread
            }
            if (record.state != AudioRecord.STATE_INITIALIZED) {
                record.release()
                return@Thread
            }
            val buf = ShortArray(minBuf)
            try {
                record.startRecording()
                while (audioRunning) {
                    val n = record.read(buf, 0, buf.size)
                    if (n > 0) {
                        var sum = 0.0
                        for (i in 0 until n) {
                            val v = buf[i] / 32768.0
                            sum += v * v
                        }
                        val rms = min(1.0, sqrt(sum / n) * 8.0).toFloat()
                        audioLeft = maxOf(audioLeft * 0.7f, rms)
                        audioRight = maxOf(audioRight * 0.7f, rms * 0.92f)
                    }
                }
            } catch (_: Exception) {
            } finally {
                try { record.stop() } catch (_: Exception) {}
                record.release()
            }
        }.also { it.start() }
    }

    private fun requestRuntimePerms() {
        val need = mutableListOf(
            Manifest.permission.CAMERA,
            Manifest.permission.RECORD_AUDIO,
        )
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
        val missing = need.filter {
            checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED
        }
        if (missing.isNotEmpty()) {
            requestPermissions(missing.toTypedArray(), 1001)
        }
    }

    private fun ensureBlePerms() {
        if (Build.VERSION.SDK_INT >= 31) {
            val ok = checkSelfPermission(Manifest.permission.BLUETOOTH_SCAN) == PackageManager.PERMISSION_GRANTED &&
                checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED
            if (!ok) {
                Toast.makeText(this, "블루투스 권한 필요", Toast.LENGTH_SHORT).show()
                requestRuntimePerms()
            }
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == 1001 && grantResults.any { it == PackageManager.PERMISSION_GRANTED }) {
            ndi.start(preview)
            startAudioMeter()
            refreshUi()
        }
    }

    private val displayListener = object : DisplayManager.DisplayListener {
        override fun onDisplayAdded(displayId: Int) {}
        override fun onDisplayRemoved(displayId: Int) {}
        override fun onDisplayChanged(displayId: Int) {
            ndi.refreshPreviewTransform()
            syncSendOrientationToDevice()
        }
    }

    /** 설정: 스마트인터컴 이름·전화번호·비밀번호 로그인. 표시 위치도 여기서 고름. */
    private fun addIntercomSettings(box: LinearLayout) {
        val draft = IntercomStore.load(this)
        box.addView(section("스마트인터컴"))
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
            inputType = android.text.InputType.TYPE_CLASS_PHONE
            setSingleLine()
        }
        box.addView(phone)
        val password = EditText(this).apply {
            hint = "비밀번호"
            inputType = android.text.InputType.TYPE_CLASS_TEXT or android.text.InputType.TYPE_TEXT_VARIATION_PASSWORD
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
        roleSpin.setSelection(if (draft.role == "mid") 0 else 1)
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

    override fun onDestroy() {
        (getSystemService(DISPLAY_SERVICE) as DisplayManager).unregisterDisplayListener(displayListener)
        audioRunning = false
        audioThread = null
        host.stop()
        ble.disconnect()
        ndi.stop()
        if (::intercom.isInitialized) intercom.stop()
        if (::subjectTracker.isInitialized) subjectTracker.close()
        wake.release()
        super.onDestroy()
    }

    private fun dp(v: Int): Int = (v * resources.displayMetrics.density).toInt()

    private fun roundRect(color: Int, radiusDp: Int): GradientDrawable =
        GradientDrawable().apply {
            setColor(color)
            cornerRadius = dp(radiusDp).toFloat()
        }

    private fun oval(color: Int): GradientDrawable =
        GradientDrawable().apply {
            shape = GradientDrawable.OVAL
            setColor(color)
        }

    /** iOS iconTile 대응 — 아이콘·라벨을 따로 갱신. */
    private data class IconTile(
        val root: LinearLayout,
        val icon: TextView,
        val label: TextView,
    )
}

/** 바운딩 박스(잠금 초록 / 탐색 주황) + 데드존 + 진단 오버레이. */
private class SubjectTrackOverlayView(context: android.content.Context) : View(context) {
    private var output = SubjectTrackOutput(0f, 0f, SubjectTrackPhase.IDLE, null, 0f, 0f)
    private var settings = SubjectTrackingSettings()
    private var showDeadzone = false
    private var showDebug = true
    /** LIVE·해상도 헤더와 안 겹치게(px, 원점=뷰 상단). */
    private var debugTopPx = 120f
    /** FILL 매핑용 영상 종횡비(보이는 픽셀 1:1). */
    private var imgAspect = 16f / 9f
    private var bleName = "—"
    private var model = "?"
    private var speedTierLabel = "—"
    private var modelMul = 1f
    private var inferDebug = TrackInferDebug()
    private val boxPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = 3f
    }
    private val dzPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = 0x40FFFFFF
        style = Paint.Style.STROKE
        strokeWidth = 2f
        pathEffect = DashPathEffect(floatArrayOf(8f, 8f), 0f)
    }
    private val textPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.WHITE
        textSize = 22f
    }
    private val debugBgPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = 0x80000000.toInt()
        style = Paint.Style.FILL
    }

    fun bind(
        out: SubjectTrackOutput,
        st: SubjectTrackingSettings,
        deadzone: Boolean,
        debug: Boolean,
        debugTop: Int = 120,
        contentAspect: Float = 16f / 9f,
        bleName: String = "—",
        model: String = "?",
        speedTierLabel: String = "—",
        modelMul: Float = 1f,
        inferDebug: TrackInferDebug = TrackInferDebug(),
    ) {
        output = out
        settings = st
        showDeadzone = deadzone
        showDebug = debug
        debugTopPx = debugTop.toFloat()
        imgAspect = contentAspect.coerceAtLeast(0.01f)
        this.bleName = bleName
        this.model = model
        this.speedTierLabel = speedTierLabel
        this.modelMul = modelMul
        this.inferDebug = inferDebug
        invalidate()
    }

    override fun onDraw(canvas: Canvas) {
        val w = width.toFloat()
        val h = height.toFloat()
        if (w <= 0f || h <= 0f) return
        val content = PreviewNorm.contentRect(w, h, imgAspect)
        if (showDeadzone && output.phase != SubjectTrackPhase.IDLE) {
            val dz = settings.deadzone
            val bw = content.width() * dz * 2f
            val bh = content.height() * dz * 2f
            canvas.drawRect(
                content.centerX() - bw / 2,
                content.centerY() - bh / 2,
                content.centerX() + bw / 2,
                content.centerY() + bh / 2,
                dzPaint,
            )
        }
        output.target?.let { t ->
            boxPaint.color = if (t.locked) 0xFF22C55E.toInt() else 0xFFFFA500.toInt()
            val box = PreviewNorm.normToView(t.left, t.top, t.right, t.bottom, w, h, imgAspect)
            canvas.drawRect(box, boxPaint)
        }
        // STOPPING 글자는 화면에 그리지 않음. 정지 동작은 그대로.
        if (showDebug && output.phase != SubjectTrackPhase.IDLE && output.phase != SubjectTrackPhase.STOPPING) {
            val landscape = w > h
            val mul = if (output.modelMul != 1f) output.modelMul else modelMul
            val dbg = inferDebug
            val lines = listOf(
                "SRC ${dbg.source.name}",
                "신뢰 %.2f · %dx%d · %dms".format(
                    dbg.confidence, dbg.inputWidth, dbg.inputHeight, dbg.inferMs,
                ),
                output.phase.name,
                "BLE $bleName · $model",
                "단 $speedTierLabel · 배율 %.2f".format(mul),
                "중심 %.2f/%.2f".format(output.centerX, output.centerY),
                "dX %.3f dY %.3f".format(output.errX, output.errY),
                "yaw %.2f pitch %.2f".format(output.yaw, output.pitch),
            )
            val pad = 12f
            val lineH = 24f
            val textW = lines.maxOf { textPaint.measureText(it) }
            val boxH = pad * 2 + lineH * lines.size
            val top = if (landscape) max(12f, debugTopPx - 40f) else debugTopPx
            // 가로: LIVE(좌상)와 디버그가 겹침 → 우상단.
            val left = if (landscape) w - textW - pad * 2 - 16f else 16f
            canvas.drawRoundRect(
                left,
                top,
                left + textW + pad * 2,
                top + boxH,
                12f,
                12f,
                debugBgPaint,
            )
            lines.forEachIndexed { i, line ->
                canvas.drawText(line, left + pad, top + pad + lineH * (i + 0.75f), textPaint)
            }
        }
    }
}

/** 3×3 격자(점선). 부모(뷰파인더) bounds 안에서만 그림. */
private class GridOverlayView(context: android.content.Context) : View(context) {
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = 0x8CFFFFFF.toInt()
        style = Paint.Style.STROKE
        strokeWidth = 1.5f
        pathEffect = DashPathEffect(floatArrayOf(8f, 8f), 0f)
    }

    init {
        // 스트로크가 뷰 밖으로 새지 않게.
        setWillNotDraw(false)
        clipToOutline = true
    }

    override fun onDraw(canvas: Canvas) {
        val w = width.toFloat()
        val h = height.toFloat()
        if (w <= 0f || h <= 0f) return
        val save = canvas.save()
        canvas.clipRect(0f, 0f, w, h)
        // 가장자리 0.5px 안쪽 — stroke가 인접 패널로 번지지 않게.
        val inset = 1f
        canvas.drawLine(w / 3f, inset, w / 3f, h - inset, paint)
        canvas.drawLine(2f * w / 3f, inset, 2f * w / 3f, h - inset, paint)
        canvas.drawLine(inset, h / 3f, w - inset, h / 3f, paint)
        canvas.drawLine(inset, 2f * h / 3f, w - inset, 2f * h / 3f, paint)
        canvas.restoreToCount(save)
    }
}

/** 스테레오 VU. */
private class AudioMeterView(context: android.content.Context) : View(context) {
    private var left = 0f
    private var right = 0f
    private val track = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = 0x22FFFFFF }
    private val fill = Paint(Paint.ANTI_ALIAS_FLAG)

    fun setLevels(l: Float, r: Float) {
        left = l.coerceIn(0f, 1f)
        right = r.coerceIn(0f, 1f)
        invalidate()
    }

    override fun onDraw(canvas: Canvas) {
        val pad = width * 0.15f
        val barW = (width - pad * 3) / 2f
        drawBar(canvas, pad, barW, left)
        drawBar(canvas, pad * 2 + barW, barW, right)
    }

    private fun drawBar(canvas: Canvas, x: Float, w: Float, level: Float) {
        val h = height.toFloat()
        canvas.drawRoundRect(x, 0f, x + w, h, w / 2, w / 2, track)
        val filled = (h * level).coerceAtLeast(2f)
        fill.shader = android.graphics.LinearGradient(
            0f, h, 0f, 0f,
            intArrayOf(0xFF40D966.toInt(), 0xFFF2D93B.toInt(), 0xFFF23B3B.toInt()),
            floatArrayOf(0f, 0.7f, 1f),
            android.graphics.Shader.TileMode.CLAMP,
        )
        canvas.drawRoundRect(x, h - filled, x + w, h, w / 2, w / 2, fill)
    }
}
