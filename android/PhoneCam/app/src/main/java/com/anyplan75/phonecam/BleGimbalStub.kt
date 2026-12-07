package com.anyplan75.phonecam

/**
 * OM BLE Central 스텁. 실 GATT 연결은 다음 단계.
 * 필터: OM4 / OM5 / OM6 / Osmo. FFF0 · FFF5 WwR · FFF4.
 */
class BleGimbalStub {
    enum class Phase { IDLE, SCANNING, CONNECTING, READY, WRITING, FAILED }

    var phase: Phase = Phase.IDLE
        private set
    var linkedKind: OsmoMobileKind = OsmoMobileKind.UNKNOWN
        private set
    var note: String = "블루투스 대기"
        private set
    private var adapter: GimbalProtocolAdapter = OsmoOtherAdapter()
    private var seq: Int = 0x0100
    private var pan = 0f
    private var tilt = 0f
    private var roll = 0f

    fun startScanPlaceholder() {
        phase = Phase.SCANNING
        note = "OM4/OM5/OM6/Osmo 이름만 찾습니다(스텁·실스캔 없음)"
    }

    fun stopScanPlaceholder() {
        if (phase == Phase.SCANNING) phase = Phase.IDLE
    }

    /** 기종만 고르고 ready 자리로. 실 connect 없음. */
    fun selectKind(kind: OsmoMobileKind) {
        linkedKind = kind
        adapter = GimbalProtocolAdapters.make(kind)
        phase = Phase.READY
        note = "${kind.title} 자리 · FFF5 WwR 미연결"
        val (frames, next) = adapter.handshakeFrames(seq)
        seq = next
        // frames는 실연결 시 FFF5로 보냄. 지금은 버림.
        frames.size
    }

    fun setStick(pan: Float, tilt: Float, roll: Float = 0f) {
        this.pan = pan
        this.tilt = tilt
        this.roll = roll
    }

    fun deadman() = setStick(0f, 0f, 0f)

    /** Latest stick 한 프레임. 실 BLE write 전 바이트만 만듦. */
    fun buildStickFrame(): ByteArray {
        val (p, t, r) = adapter.clampStick(pan, tilt, roll)
        val frame = DumlFrame.stick(seq++, p, t, r)
        phase = Phase.WRITING
        return frame
    }

    fun buildRecenterFrame(): ByteArray = DumlFrame.recenter(seq++)

    fun buildModeFrame(mode: Int): ByteArray = DumlFrame.mode(seq++, mode)

    val bleStatusText: String
        get() = when (phase) {
            Phase.READY, Phase.WRITING -> "online"
            Phase.CONNECTING, Phase.SCANNING -> "linking"
            Phase.FAILED -> "fail"
            Phase.IDLE -> "idle"
        }
}
