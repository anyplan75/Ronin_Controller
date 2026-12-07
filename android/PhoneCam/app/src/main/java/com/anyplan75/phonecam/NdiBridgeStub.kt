package com.anyplan75.phonecam

/** NDI 자리(Android). iOS는 SDK 실링크. 제어/BLE Write와 분리. soft/hard 추측 없음. */
class NdiBridgeStub(deviceId: String) {
    companion object {
        const val isolationNote = "NDI≠control/Heartbeat/BLE Write · queue/socket 분리"
        const val APP_DISPLAY_NAME = "NDI Mobile Camera"
        const val SOURCE_PREFIX = "RoninPhoneCam"
    }
    val sourceName: String = "$SOURCE_PREFIX-$deviceId"
    var sending: Boolean = false; private set
    var note: String = "NDI SDK Android 미연동 · 자리"; private set
    var resolutionText: String? = null; private set
    var fpsText: String? = null; private set

    fun startPlaceholder() {
        sending = false
        note = "NDI SDK Android 미연동 · $sourceName · $isolationNote"
    }
    fun stop() { sending = false; resolutionText = null; fpsText = null; note = "NDI 중지(자리)" }
}
