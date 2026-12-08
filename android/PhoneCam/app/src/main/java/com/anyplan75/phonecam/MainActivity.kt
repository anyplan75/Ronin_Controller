package com.anyplan75.phonecam

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import android.graphics.Color
import android.os.Build
import android.os.Bundle
import android.view.Gravity
import android.view.TextureView
import android.view.ViewGroup
import android.widget.Button
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import android.widget.Toast

/**
 * NDI Mobile Camera 호스트 UI.
 * 카메라 미리보기 + TCP 9091 + OM BLE + WakeLock 오버레이.
 * 화면은 portrait 고정 · NDI 송출 가로/세로만 토글.
 */
class MainActivity : Activity() {
    private lateinit var deviceId: String
    private lateinit var host: ControlHost
    private lateinit var ble: BleGimbal
    private lateinit var wake: WakeLockHelper
    private lateinit var ndi: NdiBridge
    private lateinit var statusView: TextView
    private lateinit var preview: TextureView
    private lateinit var orientBtn: Button
    private lateinit var nameInput: EditText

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
        statusView = TextView(this).apply {
            setTextColor(Color.WHITE)
            setBackgroundColor(0x99000000.toInt())
            textSize = 13f
            setPadding(24, 24, 24, 24)
        }

        nameInput = EditText(this).apply {
            setText(ndi.customNameDraft)
            setHint("커스텀 NDI 이름(비우면 기본)")
            setTextColor(Color.WHITE)
            setHintTextColor(0xFF888888.toInt())
            setBackgroundColor(0x66000000.toInt())
            setSingleLine()
            textSize = 13f
        }
        val applyNameBtn = Button(this).apply { text = "이름적용" }
        applyNameBtn.setOnClickListener {
            ndi.customNameDraft = nameInput.text?.toString().orEmpty()
            ndi.applyCustomNameFromDraft()
            nameInput.setText(ndi.customNameDraft)
            refreshStatus()
        }

        orientBtn = Button(this).apply {
            text = if (ndi.sendPortrait) "가로 송출" else "세로 송출"
        }
        orientBtn.setOnClickListener {
            // UI 화면이 아니라 NDI 송출 가로/세로(1280×720 ↔ 720×1280).
            ndi.toggleSendOrientation()
            orientBtn.text = if (ndi.sendPortrait) "가로 송출" else "세로 송출"
            refreshStatus()
        }

        val scanBtn = Button(this).apply { text = "OM 스캔" }
        val loopBtn = Button(this).apply { text = "루프백" }
        val wakeBtn = Button(this).apply { text = "화면유지" }
        val blackBtn = Button(this).apply { text = "블랙아웃" }

        scanBtn.setOnClickListener {
            ensureBlePerms()
            ble.startScan()
            refreshStatus()
        }
        loopBtn.setOnClickListener {
            ble.enableLoopback(OsmoMobileKind.OM5)
            refreshStatus()
        }
        wakeBtn.setOnClickListener {
            wake.setWake(!wake.awake)
            refreshStatus()
        }
        blackBtn.setOnClickListener {
            wake.setBlackout(!wake.blackout)
            refreshStatus()
        }

        val nameRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            setBackgroundColor(0xCC000000.toInt())
            addView(nameInput, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            addView(applyNameBtn, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT))
            addView(orientBtn, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        }

        val buttons = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            setBackgroundColor(0xCC000000.toInt())
            addView(scanBtn, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            addView(loopBtn, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            addView(wakeBtn, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            addView(blackBtn, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        }

        val bottomStack = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            addView(nameRow)
            addView(buttons)
        }

        val seenBox = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(0x88000000.toInt())
            setPadding(16, 8, 16, 8)
        }
        val seenScroll = ScrollView(this).apply {
            addView(seenBox)
            layoutParams = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                280,
                Gravity.BOTTOM,
            ).also { it.bottomMargin = 200 }
        }

        ble.onChange = {
            seenBox.removeAllViews()
            for (item in ble.seen) {
                val row = Button(this).apply {
                    text = "${item.kind.title} · ${item.name} · ${item.rssi}dBm"
                    setOnClickListener {
                        ble.connect(item)
                        refreshStatus()
                    }
                }
                seenBox.addView(row)
            }
            refreshStatus()
        }
        ndi.onChange = { refreshStatus() }
        host.onLog = { refreshStatus() }

        // 송출 기본 가로(1280×720). 화면 방향은 Manifest portrait 유지.
        ndi.setSendPortrait(false)

        val root = FrameLayout(this)
        root.addView(
            preview,
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            ),
        )
        root.addView(
            statusView,
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
                Gravity.TOP,
            ),
        )
        root.addView(seenScroll)
        root.addView(
            bottomStack,
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
                Gravity.BOTTOM,
            ),
        )
        setContentView(root)

        requestRuntimePerms()
        wake.setWake(true)
        host.start()
        ndi.start(preview)
        refreshStatus()
    }

    private fun refreshStatus() {
        runOnUiThread {
            orientBtn.text = if (ndi.sendPortrait) "가로 송출" else "세로 송출"
            val res = ndi.resolutionText ?: "-"
            val fps = ndi.fpsText ?: "-"
            statusView.text = buildString {
                appendLine(PhoneCamProto.APP_DISPLAY_NAME)
                appendLine("TCP :${PhoneCamProto.CONTROL_PORT} · 클라 ${host.clientCount} · ${host.lastLog}")
                appendLine("BLE ${ble.bleStatusText} · ${ble.linkedKind.title} · ${ble.note}")
                appendLine("NDI ${if (ndi.sending) "송출" else "대기"} · ${ndi.sourceName}")
                appendLine("$res · $fps · ${ndi.note}")
                appendLine("Wake ${if (wake.awake) "ON" else "OFF"} · ${wake.note}")
            }
        }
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
            refreshStatus()
        }
    }

    override fun onDestroy() {
        host.stop()
        ble.disconnect()
        ndi.stop()
        wake.release()
        super.onDestroy()
    }
}
