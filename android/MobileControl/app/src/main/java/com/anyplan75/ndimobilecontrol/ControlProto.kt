package com.anyplan75.ndimobilecontrol

/** Control·Osmo BLE 공통 상수. 클라우드·암호 없음. */
object ControlProto {
    const val VERSION = 1
    const val CONTROL_PORT = 9091
    const val BLE_WRITE_INTERVAL_MS = 40L
    /** 제어권한 keepalive(0x04/0x10). 핸드셰이크만내면 stick이 무시되는 OM 대비. */
    const val BLE_KEEPALIVE_INTERVAL_MS = 1000L
    const val BLE_CONNECT_FAIL_REFRESH_LIMIT = 3
    const val BLE_WRITE_QUEUE = "ndi.mobile.control.blewrite"
    const val SERVICE_UUID = "FFF0"
    const val WRITE_UUID = "FFF5"
    const val NOTIFY_UUID = "FFF4"
}
