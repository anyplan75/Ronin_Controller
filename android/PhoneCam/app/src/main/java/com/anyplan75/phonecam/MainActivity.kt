package com.anyplan75.phonecam

import android.app.Activity
import android.os.Bundle
import android.widget.LinearLayout
import android.widget.TextView

/**
 * 카메라 폰 스텁 진입 화면. 표시명 NDI Mobile Camera.
 * NDI/BLE/TCP 실연동은 자리만 두고, APK 설치·표시명 확인용.
 */
class MainActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        val deviceId = android.provider.Settings.Secure.getString(
            contentResolver,
            android.provider.Settings.Secure.ANDROID_ID,
        ) ?: "unknown"
        val shortId = deviceId.takeLast(6)
        val displayName = "${NdiBridgeStub.APP_DISPLAY_NAME}-$shortId"

        val host = ControlHostStub(deviceId = shortId, displayName = displayName)
        host.startPlaceholder()
        val wake = WakeLockStub()
        wake.setWake(true)
        val ndi = NdiBridgeStub(deviceId = shortId)
        ndi.startPlaceholder()

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(48, 96, 48, 48)
        }
        root.addView(
            TextView(this).apply {
                text = getString(R.string.app_name)
                textSize = 24f
            },
        )
        root.addView(
            TextView(this).apply {
                text = getString(R.string.stub_status)
                textSize = 16f
                setPadding(0, 24, 0, 0)
            },
        )
        root.addView(
            TextView(this).apply {
                text = host.lastLog + "\n" + ndi.note + "\n" + wake.note
                textSize = 14f
                setPadding(0, 32, 0, 0)
            },
        )
        setContentView(root)
    }
}
