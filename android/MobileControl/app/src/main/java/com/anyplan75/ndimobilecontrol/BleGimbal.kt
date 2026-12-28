package com.anyplan75.ndimobilecontrol

import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanResult
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference

/**
 * OM4/5/6/Osmo BLE Central. GATT FFF0 / FFF5 WwR / FFF4 notify.
 * Write 16ms 스로틀 · 핸드셰이크 · 실패3 refresh+재스캔. NDI 큐와 분리.
 */
@SuppressLint("MissingPermission")
class BleGimbal(
    private val context: Context,
    /** Control 칸 번호 — 저장 Osmo를 칸마다 분리. */
    private val slotIndex: Int = 0,
) {
    enum class Phase { IDLE, SCANNING, CONNECTING, READY, WRITING, FAILED }

    data class Seen(val address: String, val name: String, val kind: OsmoMobileKind, val rssi: Int)

    var phase: Phase = Phase.IDLE
        private set
    var linkedKind: OsmoMobileKind = OsmoMobileKind.UNKNOWN
        private set
    var linkedName: String = ""
        private set
    var linkedRssi: Int? = null
        private set
    @Volatile var note: String = "블루투스 대기"
        private set
    var handshakeDone: Boolean = false
        private set
    var connectFailCount: Int = 0
        private set
    var lastPanicAtMs: Long? = null
        private set
    var loopbackEnabled: Boolean = false
        private set
    @Volatile var onChange: (() -> Unit)? = null
    @Volatile var seen: List<Seen> = emptyList()
        private set

    private var adapter: GimbalProtocolAdapter = OsmoOtherAdapter()
    private var seq: Int = 0x0100
    private val stick = AtomicReference(floatArrayOf(0f, 0f, 0f))
    @Volatile private var stickWasLive = false
    /** 손 뗀 뒤 남은 정지 프레임 수(04/0C 기종). */
    @Volatile private var stopFramesLeft = 0
    /** OM4 요(04/0C) 뒤 04/01·홈으로 넘어가기 전에 보낼 속도 0 프레임 수. writeExec에서만 씀. */
    private var yawStopLeft = 0
    @Volatile private var lastStickWriteMs = 0L
    private val writeExec = Executors.newSingleThreadScheduledExecutor { r ->
        Thread(r, ControlProto.BLE_WRITE_QUEUE).apply {
            isDaemon = true
            priority = Thread.MAX_PRIORITY
        }
    }
    private var writeFuture: ScheduledFuture<*>? = null
    private val pendingOneShots = ArrayDeque<ByteArray>()
    @Volatile private var writeCredit = true
    @Volatile private var lastKeepaliveMs = 0L
    private val mainHandler = Handler(Looper.getMainLooper())
    private val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
    private var autoConnectLast = false
    private var lastSavedAddress: String? =
        prefs.getString(keyLastAddr(), null)
            ?: if (slotIndex == 0) prefs.getString(KEY_LAST_ADDR, null) else null

    private val btAdapter: BluetoothAdapter? =
        (context.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager)?.adapter
    private var gatt: BluetoothGatt? = null
    private var writeChar: BluetoothGattCharacteristic? = null
    private var notifyChar: BluetoothGattCharacteristic? = null
    private val devices = ConcurrentHashMap<String, BluetoothDevice>()
    private var scanning = false

    val hasSavedDevice: Boolean
        get() = !lastSavedAddress.isNullOrBlank()

    private val svcUuid = uuid16(ControlProto.SERVICE_UUID)
    private val writeUuid = uuid16(ControlProto.WRITE_UUID)
    private val notifyUuid = uuid16(ControlProto.NOTIFY_UUID)
    private val cccd = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")

    val bleStatusText: String
        get() = when {
            loopbackEnabled -> "loopback"
            phase == Phase.READY || phase == Phase.WRITING -> "online"
            phase == Phase.CONNECTING || phase == Phase.SCANNING -> "linking"
            phase == Phase.FAILED -> "fail"
            else -> "idle"
        }

    /** 패드·상태줄 즉시 활성. READY/WRITING 또는 루프백. */
    val isDriveReady: Boolean
        get() = loopbackEnabled || phase == Phase.READY || phase == Phase.WRITING

    fun enableLoopback(kind: OsmoMobileKind = OsmoMobileKind.OM5) {
        linkedKind = kind
        adapter = GimbalProtocolAdapters.make(kind)
        loopbackEnabled = true
        phase = Phase.READY
        handshakeDone = true
        note = "루프백 · ${kind.title} · DUML 16ms"
        startWriteLoop()
        notifyUi()
    }

    /**
     * 이미 연결돼 있으면 그대로 씀.
     * 저장 기기면 재인식 · 없으면 Osmo만 목록(근처 전부 금지).
     */
    fun startSmartConnect() {
        if (isDriveReady) {
            note = if (linkedName.isBlank()) "이미 연결됨 · Osmo" else "이미 연결됨 · $linkedName"
            notifyUi()
            return
        }
        val a = btAdapter
        if (a == null || !a.isEnabled) {
            note = "블루투스를 켜 주세요."
            phase = Phase.FAILED
            notifyUi()
            return
        }
        if (adoptAlreadyConnectedOsmo()) return
        autoConnectLast = hasSavedDevice
        if (autoConnectLast) {
            val slotName = prefs.getString(keyLastName(), null)?.takeIf { it.isNotBlank() }
            val legacyName =
                if (slotIndex == 0) prefs.getString(KEY_LAST_NAME, null)?.takeIf { it.isNotBlank() } else null
            val label = slotName ?: legacyName ?: "Osmo"
            note = "이전 기기 $label 찾는 중…"
            val addr = lastSavedAddress
            if (!addr.isNullOrBlank()) {
                try {
                    val device = a.getRemoteDevice(addr)
                    devices[addr] = device
                    val kind = OsmoMobileKind.detect(
                        device.name?.takeIf { it.isNotBlank() } ?: label,
                        hasFff0 = true,
                        looksLikeDji = true,
                    ) ?: OsmoMobileKind.OSMO_OTHER
                    connect(Seen(addr, label, kind, linkedRssi ?: 0))
                    return
                } catch (_: Exception) {
                }
            }
        }
        startScan()
    }

    private fun adoptAlreadyConnectedOsmo(): Boolean {
        return try {
            val mgr = context.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
                ?: return false
            val connected = mgr.getConnectedDevices(BluetoothProfile.GATT)
            // 이 칸에 저장한 주소만 채택 — 다른 칸 Osmo를 가로채지 않음.
            val saved = lastSavedAddress
            val hit = if (!saved.isNullOrBlank()) {
                connected.firstOrNull { d -> d.address.equals(saved, ignoreCase = true) }
            } else {
                null
            } ?: return false
            val addr = hit.address ?: return false
            devices[addr] = hit
            val label = hit.name?.ifBlank { null }
                ?: prefs.getString(keyLastName(), null)?.ifBlank { null }
                ?: "Osmo"
            val kind = OsmoMobileKind.detect(label, hasFff0 = true, looksLikeDji = true)
                ?: OsmoMobileKind.OSMO_OTHER
            note = "이미 연결됨 · $label"
            notifyUi()
            connect(Seen(addr, label, kind, 0))
            true
        } catch (_: Exception) {
            false
        }
    }

    fun startScan() {
        seen = emptyList()
        val a = btAdapter
        if (a == null || !a.isEnabled) {
            note = "블루투스를 켜 주세요."
            phase = Phase.FAILED
            notifyUi()
            return
        }
        stopScan()
        phase = Phase.SCANNING
        note = if (autoConnectLast) {
            val label = prefs.getString(keyLastName(), null)?.ifBlank { null } ?: "Osmo"
            "이전 기기 $label 재연결…"
        } else {
            "Osmo만 검색 · DJI 앱 끊기"
        }
        scanning = true
        notifyUi()
        try {
            a.bluetoothLeScanner?.startScan(scanCallback)
        } catch (e: Exception) {
            note = "스캔 실패 ${e.message}"
            phase = Phase.FAILED
            notifyUi()
        }
    }

    fun stopScan() {
        if (!scanning) return
        scanning = false
        try {
            btAdapter?.bluetoothLeScanner?.stopScan(scanCallback)
        } catch (_: Exception) {
        }
        if (phase == Phase.SCANNING) phase = Phase.IDLE
        notifyUi()
    }

    fun connect(item: Seen) {
        autoConnectLast = false
        stopScan()
        val device = devices[item.address]
        if (device == null) {
            note = "스캔 목록에 없음"
            phase = Phase.FAILED
            notifyUi()
            return
        }
        linkedName = item.name
        linkedKind = item.kind
        linkedRssi = item.rssi
        adapter = GimbalProtocolAdapters.make(item.kind)
        phase = Phase.CONNECTING
        note = "GATT FFF0 연결 중"
        notifyUi()
        try {
            gatt = if (Build.VERSION.SDK_INT >= 23) {
                device.connectGatt(context, false, gattCallback, BluetoothDevice.TRANSPORT_LE)
            } else {
                @Suppress("DEPRECATION")
                device.connectGatt(context, false, gattCallback)
            }
        } catch (e: Exception) {
            registerConnectFail(e.message ?: "연결 실패")
        }
    }

    private fun persistLast(address: String, name: String) {
        lastSavedAddress = address
        prefs.edit()
            .putString(keyLastAddr(), address)
            .putString(keyLastName(), name)
            .apply()
    }

    fun disconnect() {
        stopWriteLoop()
        try {
            gatt?.disconnect()
            gatt?.close()
        } catch (_: Exception) {
        }
        gatt = null
        writeChar = null
        notifyChar = null
        phase = Phase.IDLE
        linkedName = ""
        linkedRssi = null
        handshakeDone = false
        loopbackEnabled = false
        note = "끊음"
        notifyUi()
    }

    fun setStick(pan: Float, tilt: Float, roll: Float = 0f) {
        stick.set(floatArrayOf(pan, tilt, roll))
        if (kotlin.math.abs(pan) > 0.001f || kotlin.math.abs(tilt) > 0.001f || kotlin.math.abs(roll) > 0.001f) {
            stickWasLive = true
            stopFramesLeft = 0
            writeExec.execute { tickWrite() }
        } else if (stickWasLive) {
            stickWasLive = false
            stopFramesLeft = adapter.stopBurstCount
            writeExec.execute { tickWrite() }
        }
    }

    fun deadman() = setStick(0f, 0f, 0f)

    fun panicStop() {
        deadman()
        enqueueOneShot(adapter.stopFrame(seq++) ?: DumlFrame.deadman(seq++))
        stopFramesLeft = adapter.stopBurstCount
        enqueueOneShot(DumlFrame.recenter(seq++))
        lastPanicAtMs = System.currentTimeMillis()
        note = "패닉스톱 · 0×3 + recenter"
        notifyUi()
    }

    /** 홈 = 04/4C FE 01 한 장(TF64와 같은 바이트). 남은 정지 프레임이 홈 동작을 끊지 않게 비움. */
    fun recenter() {
        stopFramesLeft = 0
        enqueueOneShot(DumlFrame.recenter(seq++))
    }

    /** 자동 캘리브레이션(04/08). 짐벌을 평평한 곳에 내려놓고 손대지 않은 상태에서만. */
    fun autoCalibrate() {
        enqueueOneShot(DumlFrame.autoCalibrate(seq++))
    }

    /** 수평(롤) 미세 조정 한 칸(04/07). step: -1 왼쪽 · +1 오른쪽. */
    fun adjustRoll(step: Int) {
        enqueueOneShot(DumlFrame.rollFinetune(seq++, step))
    }

    fun setMode(mode: Int) {
        enqueueOneShot(DumlFrame.mode(seq++, mode))
    }

    fun registerConnectFail(reason: String) {
        connectFailCount += 1
        phase = Phase.FAILED
        note = "연결 실패 #$connectFailCount · $reason"
        if (connectFailCount >= ControlProto.BLE_CONNECT_FAIL_REFRESH_LIMIT) {
            refreshGattCache()
            startScan()
            note = "실패 ${connectFailCount}회 · GATT refresh + 재스캔"
        }
        notifyUi()
    }

    private fun refreshGattCache() {
        handshakeDone = false
        linkedRssi = null
        try {
            val method = gatt?.javaClass?.getMethod("refresh")
            method?.invoke(gatt)
        } catch (_: Exception) {
        }
        note = "GATT 캐시 refresh"
    }

    private fun enqueueOneShot(frame: ByteArray) {
        writeExec.execute {
            synchronized(pendingOneShots) { pendingOneShots.addLast(frame) }
            tickWrite()
        }
    }

    private fun startWriteLoop() {
        stopWriteLoop()
        writeCredit = true
        writeExec.execute { yawStopLeft = 0 }
        lastKeepaliveMs = 0L
        writeFuture = writeExec.scheduleAtFixedRate({
            tickWrite()
        }, ControlProto.BLE_WRITE_INTERVAL_MS, ControlProto.BLE_WRITE_INTERVAL_MS, TimeUnit.MILLISECONDS)
    }

    private fun stopWriteLoop() {
        writeFuture?.cancel(false)
        writeFuture = null
        writeCredit = true
    }

    /** iOS `tickWriteLocked`와 같은 순서: one-shot → (조작 없을 때만) keepalive → stick. */
    private fun tickWrite() {
        if (writeChar == null && !loopbackEnabled) return
        if (writeChar != null && !writeCredit) return
        val s = stick.get()
        val stickLive = kotlin.math.abs(s[0]) > 0.001f ||
            kotlin.math.abs(s[1]) > 0.001f ||
            kotlin.math.abs(s[2]) > 0.001f
        // OM4: 요를 놓으면 속도 0을 먼저 보낸다. 안 보내면 마지막 04/0C가 0.3초 남아 홈·팬과 겹침.
        if (yawStopLeft > 0 && !(stickLive && adapter.commandFor(s[2]) == OsmoStickCommand.SPEED)) {
            val at = System.currentTimeMillis()
            if (at - lastStickWriteMs < ControlProto.BLE_WRITE_INTERVAL_MS) return
            lastStickWriteMs = at
            yawStopLeft--
            writeFrame(DumlFrame.speed(seq++, 0f, 0f, 0f, 1), requeueOnFail = false)
            return
        }
        if (stickLive) {
            synchronized(pendingOneShots) { pendingOneShots.removeAll { DumlFrame.isKeepalive(it) } }
        }
        val one = synchronized(pendingOneShots) {
            if (pendingOneShots.isNotEmpty()) pendingOneShots.removeFirst() else null
        }
        if (one != null) {
            writeFrame(one, requeueOnFail = true)
            return
        }
        if (!stickLive && stopFramesLeft > 0) {
            val now = System.currentTimeMillis()
            if (now - lastStickWriteMs < adapter.stickMinIntervalMs) return
            val stop = adapter.stopFrame(seq++)
            if (stop == null) {
                stopFramesLeft = 0
            } else {
                lastStickWriteMs = now
                stopFramesLeft--
                writeFrame(stop, requeueOnFail = false)
                return
            }
        }
        if (!stickLive) {
            val now = System.currentTimeMillis()
            if (now - lastKeepaliveMs >= ControlProto.BLE_KEEPALIVE_INTERVAL_MS) {
                lastKeepaliveMs = now
                writeFrame(DumlFrame.keepalive(seq++), requeueOnFail = true)
            } else if (writeChar != null) {
                phase = Phase.READY
            }
            return
        }
        val now = System.currentTimeMillis()
        if (adapter.stickMinIntervalMs > 0L && now - lastStickWriteMs < adapter.stickMinIntervalMs) return
        lastStickWriteMs = now
        phase = Phase.WRITING
        if (adapter.stickCommand == OsmoStickCommand.JOYSTICK && adapter.commandFor(s[2]) == OsmoStickCommand.SPEED) {
            yawStopLeft = YAW_STOP_COUNT
        }
        writeFrame(adapter.stickFrame(seq++, s[0], s[1], s[2]), requeueOnFail = false)
        if (writeChar != null || loopbackEnabled) phase = Phase.READY
    }

    private fun writeFrame(frame: ByteArray, requeueOnFail: Boolean): Boolean {
        val ch = writeChar
        val g = gatt
        if (ch == null || g == null) return loopbackEnabled
        if (!writeCredit) {
            if (requeueOnFail) synchronized(pendingOneShots) { pendingOneShots.addFirst(frame) }
            return false
        }
        writeCredit = false
        return try {
            val ok = if (Build.VERSION.SDK_INT >= 33) {
                g.writeCharacteristic(ch, frame, BluetoothGattCharacteristic.WRITE_TYPE_NO_RESPONSE) ==
                    BluetoothGatt.GATT_SUCCESS
            } else {
                @Suppress("DEPRECATION")
                ch.writeType = BluetoothGattCharacteristic.WRITE_TYPE_NO_RESPONSE
                @Suppress("DEPRECATION")
                ch.value = frame
                @Suppress("DEPRECATION")
                g.writeCharacteristic(ch)
            }
            if (!ok) {
                writeCredit = true
                if (requeueOnFail) synchronized(pendingOneShots) { pendingOneShots.addFirst(frame) }
            } else {
                writeExec.schedule({
                    if (!writeCredit) {
                        writeCredit = true
                        tickWrite()
                    }
                }, ControlProto.BLE_CREDIT_RECOVERY_MS, TimeUnit.MILLISECONDS)
            }
            ok
        } catch (_: Exception) {
            writeCredit = true
            if (requeueOnFail) synchronized(pendingOneShots) { pendingOneShots.addFirst(frame) }
            false
        }
    }

    private fun finishReady() {
        val (frames, next) = adapter.handshakeFrames(seq)
        seq = next
        writeExec.execute {
            synchronized(pendingOneShots) { frames.forEach { pendingOneShots.addLast(it) } }
            writeCredit = true
            tickWrite()
            mainHandler.post {
                handshakeDone = true
                connectFailCount = 0
                phase = Phase.READY
                note = "${linkedKind.title} 준비 · 핸드셰이크 ${frames.size} · FFF5 게이트"
                val addr = gatt?.device?.address
                if (!addr.isNullOrBlank()) persistLast(addr, linkedName)
                startWriteLoop()
                notifyUi()
            }
        }
    }

    private val scanCallback = object : ScanCallback() {
        override fun onScanResult(callbackType: Int, result: ScanResult) {
            val record = result.scanRecord
            val name = result.device?.name
                ?: record?.deviceName
                ?: ""
            val addr = result.device.address ?: return
            val hasFff0 = record?.serviceUuids?.any {
                it.uuid == svcUuid
            } == true
            val looksDji = OsmoMobileKind.looksLikeDjiManufacturer(record?.bytes)
            val savedHit = !lastSavedAddress.isNullOrBlank() &&
                addr.equals(lastSavedAddress, ignoreCase = true)
            val kind = OsmoMobileKind.detect(name, hasFff0 = hasFff0, looksLikeDji = looksDji)
                ?: if (savedHit) OsmoMobileKind.OSMO_OTHER else return
            devices[addr] = result.device
            val label = name.ifEmpty {
                when {
                    savedHit -> prefs.getString(keyLastName(), null)?.ifBlank { null } ?: "Osmo"
                    hasFff0 -> "FFF0-${addr.takeLast(4)}"
                    looksDji -> "DJI-${addr.takeLast(4)}"
                    else -> addr.takeLast(6)
                }
            }
            val item = Seen(addr, label, kind, result.rssi)
            val list = seen.toMutableList()
            val idx = list.indexOfFirst { it.address == addr }
            if (idx >= 0) list[idx] = item else list.add(item)
            seen = list
            notifyUi()
            if (autoConnectLast && phase == Phase.SCANNING && savedHit) {
                connect(item)
            }
        }

        override fun onScanFailed(errorCode: Int) {
            note = "스캔 실패 $errorCode"
            phase = Phase.FAILED
            notifyUi()
        }
    }

    private val gattCallback = object : BluetoothGattCallback() {
        override fun onConnectionStateChange(g: BluetoothGatt, status: Int, newState: Int) {
            if (newState == BluetoothProfile.STATE_CONNECTED) {
                note = "서비스 FFF0 검색"
                notifyUi()
                g.discoverServices()
            } else if (newState == BluetoothProfile.STATE_DISCONNECTED) {
                stopWriteLoop()
                writeChar = null
                notifyChar = null
                handshakeDone = false
                phase = if (status == BluetoothGatt.GATT_SUCCESS) Phase.IDLE else Phase.FAILED
                note = if (status == BluetoothGatt.GATT_SUCCESS) "BLE 끊김" else "BLE 오류 $status"
                notifyUi()
            }
        }

        override fun onServicesDiscovered(g: BluetoothGatt, status: Int) {
            if (status != BluetoothGatt.GATT_SUCCESS) {
                registerConnectFail("서비스 검색 실패 $status")
                return
            }
            val service = g.getService(svcUuid)
            if (service == null) {
                registerConnectFail("FFF0 없음")
                return
            }
            writeChar = service.getCharacteristic(writeUuid)
            notifyChar = service.getCharacteristic(notifyUuid)
            if (writeChar == null) {
                registerConnectFail("FFF5 없음")
                return
            }
            val n = notifyChar
            if (n != null) {
                g.setCharacteristicNotification(n, true)
                val desc = n.getDescriptor(cccd)
                if (desc != null) {
                    if (Build.VERSION.SDK_INT >= 33) {
                        g.writeDescriptor(desc, BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE)
                    } else {
                        @Suppress("DEPRECATION")
                        desc.value = BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
                        @Suppress("DEPRECATION")
                        g.writeDescriptor(desc)
                    }
                }
                // 페어 트리거 [0x01, 0x00] — iOS와 동일
                try {
                    if (Build.VERSION.SDK_INT >= 33) {
                        g.writeCharacteristic(n, byteArrayOf(0x01, 0x00), BluetoothGattCharacteristic.WRITE_TYPE_NO_RESPONSE)
                    } else {
                        @Suppress("DEPRECATION")
                        n.writeType = BluetoothGattCharacteristic.WRITE_TYPE_NO_RESPONSE
                        @Suppress("DEPRECATION")
                        n.value = byteArrayOf(0x01, 0x00)
                        @Suppress("DEPRECATION")
                        g.writeCharacteristic(n)
                    }
                } catch (_: Exception) {
                }
            }
            finishReady()
        }

        override fun onCharacteristicWrite(
            g: BluetoothGatt,
            characteristic: BluetoothGattCharacteristic,
            status: Int,
        ) {
            writeExec.execute {
                writeCredit = true
                tickWrite()
            }
        }
    }

    private fun notifyUi() {
        mainHandler.post { onChange?.invoke() }
    }

    private fun uuid16(short: String): UUID {
        val s = short.lowercase()
        return UUID.fromString("0000$s-0000-1000-8000-00805f9b34fb")
    }

    private fun keyLastAddr(): String = "${KEY_LAST_ADDR}_$slotIndex"
    private fun keyLastName(): String = "${KEY_LAST_NAME}_$slotIndex"

    companion object {
        /** OM4 요를 놓을 때 보낼 속도 0 프레임 수. 한두 장 빠져도 멈추게 3장. */
        private const val YAW_STOP_COUNT = 3
        private const val PREFS = "[로닌컨트롤]_control_osmo"
        private const val KEY_LAST_ADDR = "last_addr"
        private const val KEY_LAST_NAME = "last_name"
    }
}
