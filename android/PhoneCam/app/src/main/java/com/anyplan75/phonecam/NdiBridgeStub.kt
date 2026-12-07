package com.anyplan75.phonecam

/**
 * NDI 송출 자리. 제어 TCP/BLE·Heartbeat와 스레드·소켓 공유 금지.
 * SDK 미연동 — 이름만 보관. soft/hard·「된다」 금지.
 */
class NdiBridgeStub(deviceId: String) {
    companion object {
        const val isolationNote = "NDI≠control/Heartbeat · queue/socket 분리"
    }

    val sourceName: String = "RoninPhoneCam-$deviceId"
    var sending: Boolean = false
        private set
    var note: String = "NDI SDK 미연동 · 자리만"
        private set

    fun startPlaceholder() {
        sending = false
        note = "NDI SDK 미연동 · 이름만 $sourceName · $isolationNote"
    }

    fun stop() {
        sending = false
        note = "NDI 중지(자리) · 제어 소켓과 무관"
    }
}
