package com.anyplan75.ndimobilecontrol

/** Control·Osmo BLE 공통 상수. 클라우드·암호 없음. */
object ControlProto {
    const val VERSION = 1
    const val CONTROL_PORT = 9091
    /** peakΔ 고정 · Camera BLE와 맞춤 16ms. */
    /** 보통·빠름 체감용 — 16→10ms. Δ 천장과 별개(전송 레버). */
    const val BLE_WRITE_INTERVAL_MS = 10L
    const val STICK_FLUSH_INTERVAL_MS = 10L
    const val BLE_CREDIT_RECOVERY_MS = 10L
    /** 제어권한 keepalive(0x04/0x10). 핸드셰이크만내면 stick이 무시되는 OM 대비. */
    const val BLE_KEEPALIVE_INTERVAL_MS = 1000L
    const val BLE_CONNECT_FAIL_REFRESH_LIMIT = 3
    const val BLE_WRITE_QUEUE = "ndi.mobile.control.blewrite"
    const val SERVICE_UUID = "FFF0"
    const val WRITE_UUID = "FFF5"
    const val NOTIFY_UUID = "FFF4"
}
