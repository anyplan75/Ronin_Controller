package com.anyplan75.phonecam

/** 폰카메라·OM 로컬제어 공통 상수. 클라우드·암호 없음. */
object PhoneCamProto {
    const val VERSION = 1
    const val BONJOUR_TYPE = "_ronin-phonecam._tcp."
    const val BONJOUR_TYPE_SHORT = "_ronin-phonecam._tcp"
    const val CONTROL_PORT = 9091
    /** peakΔ 고정 · 체감 속도는 Hz(50). */
    const val BLE_WRITE_INTERVAL_MS = 20L
    const val STICK_FLUSH_INTERVAL_MS = 20L
    /** 제어권한 keepalive(0x04/0x10). 핸드셰이크만내면 stick이 무시되는 OM 대비. */
    const val BLE_KEEPALIVE_INTERVAL_MS = 1000L
    const val BLE_CONNECT_FAIL_REFRESH_LIMIT = 3
    const val HOST_QUEUE = "ronin.phonecam.host"
    const val BLE_WRITE_QUEUE = "ronin.phonecam.blewrite"
    const val NDI_QUEUE = "ronin.phonecam.ndi"
    const val APP_DISPLAY_NAME = "NDI Mobile Camera"
    const val SERVICE_UUID = "FFF0"
    const val WRITE_UUID = "FFF5"
    const val NOTIFY_UUID = "FFF4"
}
