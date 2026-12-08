package com.anyplan75.phonecam

import android.Manifest
import android.app.Activity
import android.app.AlertDialog
import android.content.pm.PackageManager
import android.graphics.Color
import android.graphics.Typeface
import android.os.Build
import android.os.Bundle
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

/**
 * NDI Mobile Camera 호스트 UI — iOS TF8 의도 동일.
 * 큰 미리보기 · LIVE · 가로송출 기본/세로송출 버튼 · 이름·IP · 더보기(설정·연결).
 * 화면 방향은 기기 돌림. NDI 송출 가로/세로는 별개.
 */
class MainActivity : Activity() {
    private lateinit var deviceId: String
    private lateinit var host: ControlHost
    private lateinit var ble: BleGimbal
    private lateinit var wake: WakeLockHelper
    private lateinit var ndi: NdiBridge

    private lateinit var preview: TextureView
    private lateinit var titleView: TextView
    private lateinit var statusLine: TextView
    private lateinit var liveDot: View
    private lateinit var liveLabel: TextView
    private lateinit var orientBtn: Button
    private lateinit var sendBtn: Button
    private lateinit var ipLine: TextView
    private lateinit var bleNote: TextView
    private lateinit var blackoutLayer: FrameLayout
    private lateinit var seenBox: LinearLayout

    private val ink = 0xFFEEEFF0.toInt()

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

        titleView = TextView(this).apply {
            text = PhoneCamProto.APP_DISPLAY_NAME
            setTextColor(ink)
            textSize = 17f
            setTypeface(typeface, Typeface.BOLD)
        }
        statusLine = TextView(this).apply {
            setTextColor(0xFF59D173.toInt())
            textSize = 11f
            setSingleLine()
        }
        liveDot = View(this).apply { setBackgroundColor(0xFF888888.toInt()) }
        liveLabel = TextView(this).apply {
            text = "OFF"
            setTextColor(ink)
            textSize = 11f
            setTypeface(typeface, Typeface.BOLD)
        }
        orientBtn = Button(this).apply {
            text = "세로 송출"
            textSize = 12f
            setOnClickListener {
                ndi.toggleSendOrientation()
                refreshUi()
            }
        }
        val moreBtn = Button(this).apply {
            text = "더보기"
            textSize = 12f
            setOnClickListener { showMoreSheet() }
        }

        val titleCol = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            addView(titleView)
            addView(statusLine)
        }
        val liveChip = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            setPadding(dp(8), dp(4), dp(8), dp(4))
            setBackgroundColor(0x1FFFFFFF)
            gravity = Gravity.CENTER_VERTICAL
            addView(liveDot, LinearLayout.LayoutParams(dp(8), dp(8)).also { it.rightMargin = dp(4) })
            addView(liveLabel)
        }
        val topBar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            setBackgroundColor(0x73000000)
            setPadding(dp(12), dp(8), dp(12), dp(8))
            gravity = Gravity.CENTER_VERTICAL
            addView(titleCol, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            addView(liveChip)
            addView(orientBtn)
            addView(moreBtn)
        }

        ipLine = TextView(this).apply {
            setTextColor(0xFFAAAAAA.toInt())
            textSize = 11f
            setSingleLine()
        }
        val ipBtn = Button(this).apply {
            text = "IP"
            textSize = 11f
            setOnClickListener {
                ipLine.text = LocalAddress.summaryLine()
            }
        }
        val ipRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            addView(ipLine, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            addView(ipBtn)
        }

        sendBtn = Button(this).apply {
            text = "송출 시작"
            textSize = 13f
            setOnClickListener {
                ndi.start(preview)
                refreshUi()
            }
        }
        val stopBtn = Button(this).apply {
            text = "중지"
            textSize = 13f
            setOnClickListener {
                ndi.stop()
                refreshUi()
            }
        }
        val stillBtn = Button(this).apply {
            text = "스틸"
            textSize = 13f
            setOnClickListener {
                Toast.makeText(this@MainActivity, "스틸은 앨범 연동 자리", Toast.LENGTH_SHORT).show()
            }
        }
        val omBtn = Button(this).apply {
            text = "OM 스캔"
            textSize = 13f
            setOnClickListener {
                ensureBlePerms()
                ble.startScan()
                refreshUi()
            }
        }
        val actionRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            addView(sendBtn, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            addView(stopBtn, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            addView(stillBtn, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            addView(omBtn, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        }

        bleNote = TextView(this).apply {
            setTextColor(0xFFAAAAAA.toInt())
            textSize = 11f
            setSingleLine()
            visibility = View.GONE
        }
        seenBox = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
        }
        val seenScroll = ScrollView(this).apply {
            addView(seenBox)
            layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(120))
            visibility = View.GONE
        }

        val bottomBar = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(0x8C000000.toInt())
            setPadding(dp(12), dp(10), dp(12), dp(10))
            addView(ipRow)
            addView(actionRow)
            addView(bleNote)
            addView(seenScroll)
        }

        val blackoutBg = View(this).apply { setBackgroundColor(Color.BLACK) }
        val blackoutHint = TextView(this).apply {
            text = "블랙아웃 · 길게 눌러 해제"
            setTextColor(0x80FFFFFF.toInt())
            gravity = Gravity.CENTER
        }
        blackoutLayer = FrameLayout(this).apply {
            visibility = View.GONE
            addView(blackoutBg, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
            addView(
                blackoutHint,
                FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT, Gravity.CENTER),
            )
            setOnLongClickListener {
                wake.setBlackout(false)
                refreshUi()
                true
            }
        }

        val root = FrameLayout(this)
        root.setBackgroundColor(Color.BLACK)
        root.addView(
            preview,
            FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT),
        )
        root.addView(
            topBar,
            FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.TOP),
        )
        root.addView(
            bottomBar,
            FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM),
        )
        root.addView(
            blackoutLayer,
            FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT),
        )
        setContentView(root)

        ble.onChange = {
            seenBox.removeAllViews()
            if (ble.seen.isEmpty()) {
                seenScroll.visibility = View.GONE
            } else {
                seenScroll.visibility = View.VISIBLE
                for (item in ble.seen) {
                    seenBox.addView(Button(this).apply {
                        text = "${item.kind.title} · ${item.name} · ${item.rssi}dBm"
                        setOnClickListener {
                            ble.connect(item)
                            refreshUi()
                        }
                    })
                }
            }
            refreshUi()
        }
        ndi.onChange = { refreshUi() }
        host.onLog = { refreshUi() }

        // 송출 기본 가로(1280×720). 화면 방향은 기기 돌림.
        ndi.setSendPortrait(false)
        requestRuntimePerms()
        wake.setWake(true)
        host.start()
        ndi.start(preview)
        ipLine.text = LocalAddress.summaryLine()
        refreshUi()
    }

    private fun refreshUi() {
        runOnUiThread {
            orientBtn.text = if (ndi.sendPortrait) "가로 송출" else "세로 송출"
            val res = ndi.resolutionText ?: "—"
            val fps = ndi.fpsText ?: "—"
            statusLine.text = "${ndi.sourceName} · $res · $fps"
            statusLine.setTextColor(
                if (ndi.sending) 0xFF59D173.toInt() else 0xFF888888.toInt(),
            )
            liveDot.setBackgroundColor(if (ndi.sending) 0xFFE53935.toInt() else 0xFF888888.toInt())
            liveLabel.text = if (ndi.sending) "LIVE" else "OFF"
            sendBtn.text = if (ndi.sending) "송출 중" else "송출 시작"
            sendBtn.isEnabled = !ndi.sending

            val bleText = when {
                ble.linkedName.isNotEmpty() -> "오즈모 ${ble.linkedName}"
                ble.phase == BleGimbal.Phase.SCANNING -> ble.note
                else -> ""
            }
            if (bleText.isEmpty()) {
                bleNote.visibility = View.GONE
            } else {
                bleNote.visibility = View.VISIBLE
                bleNote.text = bleText
            }

            blackoutLayer.visibility = if (wake.blackout) View.VISIBLE else View.GONE
        }
    }

    private fun showMoreSheet() {
        val box = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(20), dp(12), dp(20), dp(8))
        }

        box.addView(section("NDI 이름"))
        val nameInput = EditText(this).apply {
            setText(ndi.customNameDraft)
            hint = "예: 무대왼쪽 / Cam1"
            setSingleLine()
        }
        box.addView(nameInput)
        box.addView(Button(this).apply {
            text = "이름 저장·적용"
            setOnClickListener {
                ndi.customNameDraft = nameInput.text?.toString().orEmpty()
                ndi.applyCustomNameFromDraft()
                nameInput.setText(ndi.customNameDraft)
                // 이름 바뀌면 송출 재시작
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

        box.addView(section("연결"))
        box.addView(TextView(this).apply {
            text = "제어 호스트 TCP :${PhoneCamProto.CONTROL_PORT} · 클라 ${host.clientCount}"
            setTextColor(ink)
        })
        box.addView(Button(this).apply {
            text = if (host.clientCount >= 0) "호스트 유지 중" else "호스트"
            isEnabled = false
        })
        box.addView(Button(this).apply {
            text = "IP 새로고침"
            setOnClickListener {
                ipLine.text = LocalAddress.summaryLine()
                Toast.makeText(this@MainActivity, ipLine.text, Toast.LENGTH_SHORT).show()
            }
        })
        box.addView(TextView(this).apply {
            text = "같은 Wi‑Fi · Multicast · Bonjour(_ndi._tcp) 확인"
            setTextColor(0xFF888888.toInt())
            textSize = 11f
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
        box.addView(Button(this).apply {
            text = "루프백"
            setOnClickListener {
                ble.enableLoopback(OsmoMobileKind.OM5)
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
        box.addView(TextView(this).apply {
            text = "해상도 ${ndi.resolutionText ?: "—"} · ${ndi.fpsText ?: "—"}"
            setTextColor(ink)
        })
        box.addView(TextView(this).apply {
            text = wake.note
            setTextColor(0xFF888888.toInt())
            textSize = 11f
        })
        box.addView(Button(this).apply {
            text = if (wake.awake) "화면유지 ON" else "화면유지 OFF"
            setOnClickListener {
                wake.setWake(!wake.awake)
                text = if (wake.awake) "화면유지 ON" else "화면유지 OFF"
            }
        })
        box.addView(Button(this).apply {
            text = if (wake.blackout) "블랙아웃 해제" else "블랙아웃"
            setOnClickListener {
                wake.setBlackout(!wake.blackout)
                refreshUi()
            }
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

    private fun requestRuntimePerms() {
        val need = mutableListOf(Manifest.permission.CAMERA)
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
            refreshUi()
        }
    }

    override fun onDestroy() {
        host.stop()
        ble.disconnect()
        ndi.stop()
        wake.release()
        super.onDestroy()
    }

    private fun dp(v: Int): Int = (v * resources.displayMetrics.density).toInt()
}
