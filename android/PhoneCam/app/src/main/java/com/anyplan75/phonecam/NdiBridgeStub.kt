package com.anyplan75.phonecam

/**
 * NDI 송출 자리. 제어 TCP/BLE와 스레드·소켓 공유 금지.
 * SDK 미연동 — 이름만 보관. 「된다」로 쓰지 말 것.
 */
class NdiBridgeStub(deviceId: String) {
    val sourceName: String = "RoninPhoneCam-$deviceId"
    var sending: Boolean = false
        private set
    var note: String = "NDI SDK 미연동 · 자리만"
        private set

    fun startPlaceholder() {
        sending = false
        note = "NDI SDK 미연동 · 이름만 $sourceName"
    }

    fun stop() {
        sending = false
        note = "NDI 중지(자리)"
    }
}
