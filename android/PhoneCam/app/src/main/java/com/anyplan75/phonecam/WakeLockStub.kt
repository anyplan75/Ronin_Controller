package com.anyplan75.phonecam

/**
 * 화면유지·라이브 딤/블랙아웃 스텁.
 * 실기기: FLAG_KEEP_SCREEN_ON + 최저 밝기. NDI 송출은 끄지 않음.
 * soft/hard·NDI SDK 추측 없음.
 */
class WakeLockStub {
    var awake: Boolean = false
        private set
    var blackout: Boolean = false
        private set
    var note: String = "화면잠금 대기"
        private set
    private var savedBrightness: Float? = null

    fun setWake(on: Boolean) {
        awake = on
        note = when {
            on && blackout -> "깨움 · 블랙아웃"
            on -> "깨움 · 화면유지"
            else -> "화면잠금 허용"
        }
    }

    /** 블랙아웃 = wake ON + 최저밝기 자리. 송출 유지. */
    fun setBlackout(on: Boolean) {
        if (on) {
            if (savedBrightness == null) savedBrightness = 0.5f // 자리: 실 Activity에서 읽음
            blackout = true
            setWake(true)
            note = "블랙아웃 · 최저밝기 · 송출유지"
        } else {
            blackout = false
            savedBrightness = null
            note = if (awake) "깨움 · 블랙아웃 해제" else "블랙아웃 해제"
        }
    }
}
