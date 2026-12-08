package com.anyplan75.ndimobilecontrol

import android.app.Activity
import android.os.Bundle
import android.view.MotionEvent
import android.view.View
import android.widget.Button
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.TextView
import kotlin.math.max
import kotlin.math.min

/**
 * Android 컨트롤러(조작). 표시명 NDI Mobile Control.
 * 카메라 송출·OM BLE는 android/PhoneCam(NDI Mobile Camera).
 */
class MainActivity : Activity() {
    private lateinit var client: ControlClient
    private lateinit var statusText: TextView
    private lateinit var hostInput: EditText
    private lateinit var padArea: FrameLayout
    private lateinit var padKnob: View

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.activity_main)
        statusText = findViewById(R.id.statusText)
        hostInput = findViewById(R.id.hostInput)
        padArea = findViewById(R.id.padArea)
        padKnob = findViewById(R.id.padKnob)

        val prefs = getSharedPreferences("ndi_mobile_control", MODE_PRIVATE)
        hostInput.setText(prefs.getString("[로닌컨트롤]_ndi_ctrl_last_host", "") ?: "")

        client = ControlClient { msg ->
            runOnUiThread { statusText.text = msg }
        }

        findViewById<Button>(R.id.connectButton).setOnClickListener {
            val host = hostInput.text.toString().trim()
            if (host.isEmpty()) {
                statusText.text = "IP를 입력하세요"
                return@setOnClickListener
            }
            prefs.edit().putString("[로닌컨트롤]_ndi_ctrl_last_host", host).apply()
            client.connect(host)
        }
        findViewById<Button>(R.id.disconnectButton).setOnClickListener { client.disconnect() }
        findViewById<Button>(R.id.homeButton).setOnClickListener { client.recenter() }
        // 프리셋은 제자리 자리(자세 복원 프로토콜 전).
        listOf(R.id.preset1, R.id.preset2, R.id.preset3).forEach { id ->
            findViewById<Button>(id).setOnClickListener { client.recenter() }
        }

        padArea.setOnTouchListener { v, event ->
            val cx = v.width / 2f
            val cy = v.height / 2f
            val radius = min(cx, cy) * 0.7f
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN, MotionEvent.ACTION_MOVE -> {
                    var dx = event.x - cx
                    var dy = event.y - cy
                    val mag = kotlin.math.sqrt(dx * dx + dy * dy)
                    if (mag > radius && mag > 0f) {
                        dx = dx / mag * radius
                        dy = dy / mag * radius
                    }
                    padKnob.translationX = dx
                    padKnob.translationY = dy
                    val pan = max(-1f, min(1f, dx / radius))
                    val tilt = max(-1f, min(1f, -dy / radius))
                    client.setStick(pan, tilt, 0f)
                    true
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    padKnob.translationX = 0f
                    padKnob.translationY = 0f
                    client.deadman()
                    true
                }
                else -> false
            }
        }
    }

    override fun onDestroy() {
        client.disconnect()
        super.onDestroy()
    }
}
