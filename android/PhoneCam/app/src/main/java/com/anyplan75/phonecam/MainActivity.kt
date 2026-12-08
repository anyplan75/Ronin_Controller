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
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.TextureView
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import android.widget.Toast
import kotlin.math.min
import kotlin.math.sqrt

/**
 * NDI Mobile Camera — Control과 동일 플랫 다크.
 * #0D0F12/#15181E/#262B35/#2F80ED/#E5484D/#22C55E · tabular-nums.
 * 세로: LIVE+이름+해상도 · 16:9+격자+미터(영상 위 버튼 금지) · IP·OM · 송출/스틸/절전 · 중지+설정
 * 가로: 좌~68% 뷰파인더 · 우~32% 사이드바
 */
class MainActivity : Activity() {
    private lateinit var deviceId: String
    private lateinit var host: ControlHost
    private lateinit var ble: BleGimbal
    private lateinit var wake: WakeLockHelper
    private lateinit var ndi: NdiBridge

    private lateinit var root: FrameLayout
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
    private lateinit var orientBtn: TextView
    private lateinit var stopBtn: TextView
    private lateinit var sleepBtn: TextView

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

        val androidId = android.provider.Settings.Secure.getString(
            contentResolver,
            android.provider.Settings.Secure.ANDROID_ID,
        ) ?: "unknown"
        deviceId = androidId.takeLast(6)
        val displayName = "${PhoneCamProto.APP_DISPLAY_NAME}-$deviceId"

        ble = BleGimbal(this)
        wake = WakeLockHelper(this)
        ndi = NdiBridge(this, deviceId)
        host = ControlHost(this, deviceId, displayName)
        host.attach(ble, wake, ndi)

        preview = TextureView(this)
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
            setBackgroundColor(cardBg)
            val dot = View(this@MainActivity).apply { setBackgroundColor(Color.WHITE) }
            addView(dot, LinearLayout.LayoutParams(dp(7), dp(7)).also { it.rightMargin = dp(5) })
            addView(liveLabel)
        }
        gearBtn = textAction("⚙", cardBg) { showMoreSheet() }.apply {
            textSize = 16f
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
        ipDot = View(this).apply {
            setBackgroundColor(green)
        }
        osmoDot = View(this).apply {
            setBackgroundColor(muted)
        }
        orientBtn = tileButton("가로 송출", accentBlue) {
            ndi.toggleSendOrientation()
            refreshUi()
        }
        stopBtn = wideButton("송출 중지", stopRed) {
            if (ndi.sending) ndi.stop() else ndi.start(preview)
            refreshUi()
        }
        sleepBtn = tileButton("화면 절전", cardBg) {
            wake.setBlackout(!wake.blackout)
            refreshUi()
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

        root = FrameLayout(this).apply { setBackgroundColor(Color.BLACK) }
        setContentView(root)
        rebuildChrome()

        ble.onChange = { refreshUi() }
        ndi.onChange = { refreshUi() }
        host.onLog = { refreshUi() }

        ndi.setSendPortrait(false)
        requestRuntimePerms()
        wake.setWake(true)
        host.start()
        ndi.start(preview)
        refreshIp(advance = false)
        startAudioMeter()
        refreshUi()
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
        rebuildChrome()
        refreshUi()
    }

    private fun rebuildChrome() {
        root.removeAllViews()
        overlay.removeAllViews()
        controlHost.removeAllViews()
        detach(preview)
        detach(overlay)
        detach(controlHost)
        detach(blackoutLayer)
        detach(liveChip)
        detach(nameLabel)
        detach(techLabel)
        detach(gearBtn)
        detach(orientBtn)
        detach(stopBtn)
        detach(sleepBtn)
        detach(gridView)
        detach(meterView)

        val landscape = resources.configuration.orientation == Configuration.ORIENTATION_LANDSCAPE
        // 가로: 뷰파인더 HUD. 세로: 헤더 분리(미리보기 바로 아래).
        gearBtn.visibility = if (landscape) View.GONE else View.VISIBLE
        gearBtn.text = "⚙"

        overlay.addView(gridView, matchParentFrame())
        overlay.addView(
            meterView,
            FrameLayout.LayoutParams(dp(16), dp(120), Gravity.END or Gravity.CENTER_VERTICAL).also {
                it.rightMargin = dp(10)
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
            if (landscape) setBackgroundColor(0x6B000000)
            addView(liveChip)
            addView(hudText, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).also {
                it.leftMargin = dp(8)
            })
        }
        val hudRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.TOP
            setPadding(dp(12), if (landscape) dp(12) else statusPad(), dp(12), if (landscape) 0 else dp(10))
            addView(hudInner, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            if (!landscape) {
                addView(gearBtn, LinearLayout.LayoutParams(dp(36), dp(36)).also { it.leftMargin = dp(8) })
            }
        }
        if (landscape) {
            overlay.addView(
                hudRow,
                FrameLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                    Gravity.TOP,
                ),
            )
        }

        val controls = if (landscape) buildLandscapePanel() else buildPortraitPanel()
        controlHost.addView(controls, matchParentFrame())

        val previewStack = FrameLayout(this).apply { setBackgroundColor(Color.BLACK) }
        previewStack.addView(preview, matchParentFrame())
        previewStack.addView(overlay, matchParentFrame())

        if (landscape) {
            val side = (resources.displayMetrics.widthPixels * 0.32f).toInt()
            val row = LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL
                setBackgroundColor(bg)
            }
            row.addView(previewStack, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.MATCH_PARENT, 1f))
            row.addView(controlHost, LinearLayout.LayoutParams(side, ViewGroup.LayoutParams.MATCH_PARENT))
            root.addView(row, matchParentFrame())
        } else {
            val col = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                setBackgroundColor(bg)
            }
            // 세로 목업: 헤더 → 바로 16:9 미리보기 → 패널
            col.addView(
                hudRow,
                LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                ),
            )
            val vfHost = FrameLayout(this)
            vfHost.addView(previewStack, matchParentFrame())
            col.addView(vfHost, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(1)))
            vfHost.post {
                val w = resources.displayMetrics.widthPixels
                vfHost.layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, (w * 9 / 16))
                vfHost.requestLayout()
            }
            col.addView(
                controlHost,
                LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                ),
            )
            root.addView(col, matchParentFrame())
        }
        root.addView(blackoutLayer, matchParentFrame())
        root.setBackgroundColor(bg)
    }

    private fun matchParentFrame(): FrameLayout.LayoutParams =
        FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)

    private fun detach(v: View) {
        (v.parent as? ViewGroup)?.removeView(v)
    }

    private fun buildLandscapePanel(): View {
        val box = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(panelBg)
            setPadding(dp(14), dp(14), dp(14), dp(14))
        }
        box.addView(statusCard())
        val grid = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(0, dp(12), 0, dp(12))
        }
        grid.addView(rowOf(orientBtn, tileButton("스틸", cardBg) {
            Toast.makeText(this, "스틸은 앨범 연동 자리", Toast.LENGTH_SHORT).show()
        }))
        grid.addView(rowOf(sleepBtn, tileButton("설정", cardBg) { showMoreSheet() }), LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            ViewGroup.LayoutParams.WRAP_CONTENT,
        ).also { it.topMargin = dp(10) })
        box.addView(grid)
        box.addView(stopBtn)
        return box
    }

    private fun buildPortraitPanel(): View {
        val box = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(bg)
            setPadding(dp(14), dp(14), dp(14), dp(18))
        }
        box.addView(statusCard())
        box.addView(
            rowOf(orientBtn, tileButton("스틸", cardBg) {
                Toast.makeText(this, "스틸은 앨범 연동 자리", Toast.LENGTH_SHORT).show()
            }, sleepBtn),
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(88)).also { it.topMargin = dp(12) },
        )
        val settingsBtn = tileButton("설정", cardBg) { showMoreSheet() }
        settingsBtn.layoutParams = LinearLayout.LayoutParams(dp(88), ViewGroup.LayoutParams.MATCH_PARENT)
        box.addView(
            rowOf(stopBtn, settingsBtn),
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(56)).also { it.topMargin = dp(10) },
        )
        return box
    }

    private fun statusCard(): View {
        val card = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(cardBg)
        }
        card.addView(statusRow("네트워크 IP", ipValue, ipDot, "IP 전환") { refreshIp(advance = true) })
        card.addView(View(this).apply {
            setBackgroundColor(0x14FFFFFF)
            layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(1))
        })
        card.addView(statusRow("오즈모 짐벌", osmoValue, osmoDot, "OM 스캔") {
            ensureBlePerms()
            ble.startScan()
            refreshUi()
        })
        return card
    }

    private fun statusRow(
        title: String,
        value: TextView,
        dot: View,
        action: String,
        onClick: () -> Unit,
    ): View {
        val col = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            addView(TextView(this@MainActivity).apply {
                text = title
                setTextColor(0xFF888888.toInt())
                textSize = 11f
            })
            val line = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                addView(dot, LinearLayout.LayoutParams(dp(7), dp(7)).also { it.rightMargin = dp(6) })
                addView(value, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            }
            addView(line)
        }
        val row = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(12), dp(12), dp(12), dp(12))
            addView(col, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            addView(textAction(action, 0x14FFFFFF.toInt(), onClick))
        }
        return row
    }

    private fun rowOf(vararg views: View): LinearLayout =
        LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            for ((i, v) in views.withIndex()) {
                val lp = (v.layoutParams as? LinearLayout.LayoutParams)
                    ?: LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.MATCH_PARENT, 1f)
                if (lp.width == 0 && lp.weight == 0f) {
                    lp.width = 0
                    lp.weight = 1f
                    lp.height = ViewGroup.LayoutParams.MATCH_PARENT
                }
                if (i > 0) lp.leftMargin = dp(10)
                addView(v, lp)
            }
        }

    private fun tileButton(title: String, bg: Int, onClick: () -> Unit): TextView =
        TextView(this).apply {
            text = title
            setTextColor(Color.WHITE)
            textSize = 13f
            gravity = Gravity.CENTER
            setTypeface(typeface, Typeface.BOLD)
            setBackgroundColor(bg)
            setPadding(dp(8), dp(16), dp(8), dp(16))
            setOnClickListener { onClick() }
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.MATCH_PARENT, 1f)
        }

    private fun wideButton(title: String, bg: Int, onClick: () -> Unit): TextView =
        TextView(this).apply {
            text = title
            setTextColor(Color.WHITE)
            textSize = 16f
            gravity = Gravity.CENTER
            setTypeface(typeface, Typeface.BOLD)
            setBackgroundColor(bg)
            setPadding(dp(8), dp(14), dp(8), dp(14))
            setOnClickListener { onClick() }
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.MATCH_PARENT, 1f)
        }

    private fun textAction(title: String, bg: Int, onClick: () -> Unit): TextView =
        TextView(this).apply {
            text = title
            setTextColor(ink)
            textSize = 12f
            gravity = Gravity.CENTER
            setTypeface(typeface, Typeface.BOLD)
            setBackgroundColor(bg)
            setPadding(dp(10), dp(8), dp(10), dp(8))
            setOnClickListener { onClick() }
        }

    private fun refreshUi() {
        runOnUiThread {
            orientBtn.text = if (ndi.sendPortrait) "세로 송출" else "가로 송출"
            orientBtn.setBackgroundColor(accentBlue)
            stopBtn.text = if (ndi.sending) "송출 중지" else "송출 시작"
            stopBtn.setBackgroundColor(if (ndi.sending) stopRed else accentBlue)
            sleepBtn.setBackgroundColor(if (wake.blackout) accentBlue else cardBg)

            liveLabel.text = if (ndi.sending) "LIVE" else "OFF"
            liveChip.setBackgroundColor(if (ndi.sending) stopRed else cardBg)
            nameLabel.text = displayCamName()
            techLabel.text = techLine()

            ipValue.text = currentIp
            osmoValue.text = osmoStatusLine()
            osmoDot.setBackgroundColor(if (ble.isDriveReady) accentBlue else muted)
            gridView.visibility = if (showGrid) View.VISIBLE else View.GONE
            blackoutLayer.visibility = if (wake.blackout) View.VISIBLE else View.GONE
        }
    }

    private fun displayCamName(): String {
        val draft = ndi.customNameDraft.trim()
        if (draft.isNotEmpty()) return NdiBridge.stripSourcePrefix(draft)
        val stripped = NdiBridge.stripSourcePrefix(ndi.sourceName)
        return stripped.ifEmpty { ndi.sourceName }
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

    private fun osmoStatusLine(): String {
        if (ble.isDriveReady) {
            val name = ble.linkedName
            return if (name.isEmpty()) "연결됨" else "연결됨 · $name"
        }
        return when (ble.phase) {
            BleGimbal.Phase.SCANNING -> "스캔 중…"
            BleGimbal.Phase.CONNECTING -> "연결 중…"
            BleGimbal.Phase.FAILED -> "끊김"
            else -> if (ble.linkedName.isEmpty()) "끊김" else "끊김 · ${ble.linkedName}"
        }
    }

    private fun refreshIp(advance: Boolean) {
        val list = LocalAddress.ipv4List()
        if (list.isEmpty()) {
            currentIp = "IP 없음"
            ipValue.text = currentIp
            return
        }
        if (advance) ipIndex = (ipIndex + 1) % list.size
        if (ipIndex !in list.indices) ipIndex = 0
        currentIp = list[ipIndex]
        ipValue.text = currentIp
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
                if (ndi.sending) {
                    ndi.stop()
                    ndi.start(preview)
                }
                refreshUi()
            }
        })
        box.addView(TextView(this).apply {
            text = "지금 ${ndi.sourceName}"
            setTextColor(0xFF888888.toInt())
            textSize = 12f
        })
        box.addView(section("미리보기"))
        box.addView(Button(this).apply {
            text = if (showGrid) "격자 끄기" else "격자 켜기"
            setOnClickListener {
                showGrid = !showGrid
                text = if (showGrid) "격자 끄기" else "격자 켜기"
                refreshUi()
            }
        })
        box.addView(section("연결"))
        box.addView(TextView(this).apply {
            text = "제어 호스트 TCP :${PhoneCamProto.CONTROL_PORT} · 클라 ${host.clientCount}"
            setTextColor(ink)
        })
        box.addView(section("오즈모 BLE"))
        box.addView(Button(this).apply {
            text = "근처 스캔"
            setOnClickListener {
                ensureBlePerms()
                ble.startScan()
                refreshUi()
            }
        })
        box.addView(Button(this).apply {
            text = "BLE 끊기"
            setOnClickListener {
                ble.disconnect()
                refreshUi()
            }
        })
        box.addView(TextView(this).apply {
            text = ble.note
            setTextColor(0xFF888888.toInt())
            textSize = 11f
        })
        box.addView(section("상태"))
        box.addView(TextView(this).apply {
            text = "NDI ${if (ndi.sending) "ON" else "OFF"} · ${ndi.sourceName}"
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
        } else {
            need += Manifest.permission.ACCESS_FINE_LOCATION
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

    override fun onDestroy() {
        audioRunning = false
        audioThread = null
        host.stop()
        ble.disconnect()
        ndi.stop()
        wake.release()
        super.onDestroy()
    }

    private fun statusPad(): Int {
        val resId = resources.getIdentifier("status_bar_height", "dimen", "android")
        val status = if (resId > 0) resources.getDimensionPixelSize(resId) else dp(24)
        return status + dp(4)
    }

    private fun dp(v: Int): Int = (v * resources.displayMetrics.density).toInt()

    private fun roundRect(color: Int, radiusDp: Int): GradientDrawable =
        GradientDrawable().apply {
            setColor(color)
            // 플랫: 둥근 모서리 최소화
            cornerRadius = if (radiusDp <= 4) 0f else dp(2).toFloat()
        }

    private fun oval(color: Int): GradientDrawable =
        GradientDrawable().apply {
            shape = GradientDrawable.OVAL
            setColor(color)
        }
}

/** 3×3 격자(점선). */
private class GridOverlayView(context: android.content.Context) : View(context) {
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = 0x8CFFFFFF.toInt()
        style = Paint.Style.STROKE
        strokeWidth = 1.5f
        pathEffect = DashPathEffect(floatArrayOf(8f, 8f), 0f)
    }

    override fun onDraw(canvas: Canvas) {
        val w = width.toFloat()
        val h = height.toFloat()
        canvas.drawLine(w / 3f, 0f, w / 3f, h, paint)
        canvas.drawLine(2f * w / 3f, 0f, 2f * w / 3f, h, paint)
        canvas.drawLine(0f, h / 3f, w, h / 3f, paint)
        canvas.drawLine(0f, 2f * h / 3f, w, 2f * h / 3f, paint)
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
