package com.anyplan75.phonecam

/** 폰카메라·OM 로컬제어 공통 상수. 클라우드·암호 없음. */
object PhoneCamProto {
    const val VERSION = 1
    const val BONJOUR_TYPE = "_ronin-phonecam._tcp."
    const val BONJOUR_TYPE_SHORT = "_ronin-phonecam._tcp"
    const val CONTROL_PORT = 9091
    /** peakΔ 고정 · Android Wide는 iOS보다 BLE 간격이 길어 체감 느림 → 16ms(~62Hz). */
    /** 보통·빠름 체감용 — 16→10ms. Assist Δ 천장과 별개(전송 레버). */
    const val BLE_WRITE_INTERVAL_MS = 10L
    const val STICK_FLUSH_INTERVAL_MS = 10L
    /** NO_RESPONSE 크레딧 회복(ms). 루프보다 짧아야 드롭 없이 유지. */
    const val BLE_CREDIT_RECOVERY_MS = 10L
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
    /** Control·Camera 설정: 스틸 셔터음. 기본 ON. 조용한 행사에서 OFF. */
    const val SHUTTER_SOUND_KEY = "[로닌컨트롤]_shutter_sound"
}
