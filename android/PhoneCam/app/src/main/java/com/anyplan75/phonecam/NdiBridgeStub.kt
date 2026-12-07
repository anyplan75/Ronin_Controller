package com.anyplan75.phonecam

/** NDI 자리. 제어/BLE Write와 분리. 표시앱명 NDI Mobile Camera. */
class NdiBridgeStub(deviceId: String) {
    companion object {
        const val isolationNote = "NDI≠control/Heartbeat/BLE Write · queue/socket 분리"
        const val queueLabel = "ronin.phonecam.ndi"
        const val APP_DISPLAY_NAME = "NDI Mobile Camera"
    }
    val sourceName: String = "NDIMobileCamera-$deviceId"
    var sending: Boolean = false; private set
    var note: String = "NDI SDK 미연동 · 자리만"; private set
    var resolutionText: String? = null; private set
    var fpsText: String? = null; private set
    fun startPlaceholder() {
        sending = false; resolutionText = null; fpsText = null
        note = "NDI SDK 미연동 · $sourceName · $isolationNote"
    }
    fun stop() { sending = false; resolutionText = null; fpsText = null; note = "NDI 중지(자리)" }
}
