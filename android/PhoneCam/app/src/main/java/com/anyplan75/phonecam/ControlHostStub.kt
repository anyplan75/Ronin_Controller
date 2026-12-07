package com.anyplan75.phonecam

/**
 * TCP 9091 제어 서버 스텁. 실 ServerSocket/mDNS는 다음 단계.
 * JSON 줄단위 · Latest-Wins · Heartbeat — iOS PhoneCamHost 와 동일 계약.
 * NDI 브릿지와 소켓/스레드 공유 금지. deadman=pan/tilt/roll 0×3.
 */
class ControlHostStub(
    private val deviceId: String,
    private val displayName: String,
) {
    companion object {
        const val PORT = 9091
        const val BONJOUR_TYPE = "_ronin-phonecam._tcp"
        const val PROTO_VERSION = 1
    }

    var clientCount: Int = 0
        private set
    var lastLog: String = "대기"
        private set

    /** 스텁: 소켓을 열지 않고 준비 로그만. */
    fun startPlaceholder() {
        lastLog = "호스트 자리 :$PORT · mDNS $BONJOUR_TYPE · id=$deviceId name=$displayName"
        clientCount = 0
    }

    fun stopPlaceholder() {
        clientCount = 0
        lastLog = "호스트 중지"
    }

    fun helloOkJson(gimbal: String, ble: String, ndiName: String): String {
        val ts = System.currentTimeMillis()
        return """{"v":$PROTO_VERSION,"op":"helloOk","deviceId":"$deviceId","name":"$displayName","ndiName":"$ndiName","gimbal":"$gimbal","ble":"$ble","ts":$ts}"""
    }

    fun pongJson(echoTs: Long, batt: Int?): String {
        val ts = System.currentTimeMillis()
        val b = if (batt != null) ""","batt":$batt""" else ""
        return """{"v":$PROTO_VERSION,"op":"pong","ts":$echoTs,"serverTs":$ts$b}"""
    }
}
