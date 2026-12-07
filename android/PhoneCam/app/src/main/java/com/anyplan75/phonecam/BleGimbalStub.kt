package com.anyplan75.phonecam

import java.util.concurrent.Executors
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference

/** NDI Mobile Camera BLE 스텁. Write 40ms · 핸드셰이크 · 실패3 refresh · 패닉. */
class BleGimbalStub {
    enum class Phase { IDLE, SCANNING, CONNECTING, READY, WRITING, FAILED }
    companion object {
        const val WRITE_INTERVAL_MS = 40L
        const val CONNECT_FAIL_REFRESH_LIMIT = 3
        const val BLE_WRITE_DISPATCH = "ronin.phonecam.blewrite"
        const val APP_DISPLAY_NAME = "NDI Mobile Camera"
    }
    var phase: Phase = Phase.IDLE; private set
    var linkedKind: OsmoMobileKind = OsmoMobileKind.UNKNOWN; private set
    var linkedName: String = ""; private set
    var linkedRssi: Int? = null; private set
    var note: String = "블루투스 대기"; private set
    var handshakeDone: Boolean = false; private set
    var connectFailCount: Int = 0; private set
    var lastPanicAtMs: Long? = null; private set
    private var adapter: GimbalProtocolAdapter = OsmoOtherAdapter()
    private var seq: Int = 0x0100
    private val stick = AtomicReference(floatArrayOf(0f, 0f, 0f))
    private val writeExec = Executors.newSingleThreadScheduledExecutor { r ->
        Thread(r, BLE_WRITE_DISPATCH).apply { isDaemon = true }
    }
    private var writeFuture: ScheduledFuture<*>? = null
    fun startScanPlaceholder() { phase = Phase.SCANNING; note = "OM 스캔 자리" }
    fun stopScanPlaceholder() { if (phase == Phase.SCANNING) phase = Phase.IDLE }
    fun selectKind(kind: OsmoMobileKind, name: String = kind.title, rssi: Int? = null) {
        linkedKind = kind; linkedName = name; linkedRssi = rssi
        adapter = GimbalProtocolAdapters.make(kind)
        val (frames, next) = adapter.handshakeFrames(seq); seq = next
        handshakeDone = frames.size >= 3; phase = Phase.READY
        note = "${kind.title} 핸드셰이크 ${frames.size} · 40ms"; startWriteLoop()
    }
    fun registerConnectFail(reason: String) {
        connectFailCount += 1; phase = Phase.FAILED; note = "실패 #$connectFailCount · $reason"
        if (connectFailCount >= CONNECT_FAIL_REFRESH_LIMIT) {
            refreshGattCachePlaceholder(); startScanPlaceholder()
            note = "실패 ${connectFailCount}회 · GATT refresh + 재스캔"
        }
    }
    fun refreshGattCachePlaceholder() { handshakeDone = false; linkedRssi = null; note = "GATT 캐시 refresh 자리" }
    fun setStick(pan: Float, tilt: Float, roll: Float = 0f) { stick.set(floatArrayOf(pan, tilt, roll)) }
    fun deadman() = setStick(0f, 0f, 0f)
    fun panicStop() { deadman(); lastPanicAtMs = System.currentTimeMillis(); note = "패닉스톱 · 0×3 + recenter"; DumlFrame.deadman(seq++); DumlFrame.recenter(seq++) }
    fun buildStickFrame(): ByteArray {
        val s = stick.get(); val (p, t, r) = adapter.clampStick(s[0], s[1], s[2])
        phase = Phase.WRITING; return DumlFrame.stick(seq++, p, t, r)
    }
    fun startWriteLoop() {
        stopWriteLoop()
        writeFuture = writeExec.scheduleAtFixedRate({ buildStickFrame(); phase = Phase.READY }, WRITE_INTERVAL_MS, WRITE_INTERVAL_MS, TimeUnit.MILLISECONDS)
    }
    fun stopWriteLoop() { writeFuture?.cancel(false); writeFuture = null }
    val bleStatusText: String get() = when (phase) {
        Phase.READY, Phase.WRITING -> "online"
        Phase.CONNECTING, Phase.SCANNING -> "linking"
        Phase.FAILED -> "fail"
        Phase.IDLE -> "idle"
    }
}
