package com.anyplan75.phonecam

import android.app.Activity
import android.content.Context
import android.os.PowerManager
import android.provider.Settings
import android.view.WindowManager

/**
 * 화면유지·블랙아웃/딤. NDI 송출은 끄지 않음(화면만).
 */
class WakeLockHelper(private val activity: Activity) {
    @Volatile var awake: Boolean = false
        private set
    @Volatile var blackout: Boolean = false
        private set
    @Volatile var note: String = "화면잠금 대기"
        private set

    private var savedBrightness: Float? = null
    private var wakeLock: PowerManager.WakeLock? = null

    fun setWake(on: Boolean) {
        awake = on
        val win = activity.window
        activity.runOnUiThread {
            if (on) {
                win.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                acquireCpuWake()
                note = if (blackout) "깨움 · 블랙아웃" else "깨움 · 화면유지"
            } else {
                win.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                releaseCpuWake()
                if (!blackout) note = "화면잠금 허용"
            }
        }
    }

    fun setBlackout(on: Boolean) {
        activity.runOnUiThread {
            val lp = activity.window.attributes
            if (on) {
                if (savedBrightness == null) {
                    savedBrightness = try {
                        Settings.System.getInt(
                            activity.contentResolver,
                            Settings.System.SCREEN_BRIGHTNESS,
                        ) / 255f
                    } catch (_: Exception) {
                        lp.screenBrightness.takeIf { it >= 0f } ?: 0.5f
                    }
                }
                lp.screenBrightness = 0.01f
                activity.window.attributes = lp
                blackout = true
                setWake(true)
                note = "블랙아웃 · 최저밝기 · 송출유지"
            } else {
                blackout = false
                val restore = savedBrightness
                if (restore != null) {
                    lp.screenBrightness = restore
                    activity.window.attributes = lp
                } else {
                    lp.screenBrightness = WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                    activity.window.attributes = lp
                }
                savedBrightness = null
                note = if (awake) "깨움 · 블랙아웃 해제" else "블랙아웃 해제"
            }
        }
    }

    fun release() {
        setBlackout(false)
        setWake(false)
        releaseCpuWake()
    }

    @Suppress("DEPRECATION")
    private fun acquireCpuWake() {
        if (wakeLock?.isHeld == true) return
        val pm = activity.getSystemService(Context.POWER_SERVICE) as PowerManager
        wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "phonecam:live").apply {
            setReferenceCounted(false)
            acquire(10 * 60 * 60 * 1000L) // 최대 10시간 · 라이브용
        }
    }

    private fun releaseCpuWake() {
        try {
            if (wakeLock?.isHeld == true) wakeLock?.release()
        } catch (_: Exception) {
        }
        wakeLock = null
    }
}
