package com.anyplan75.phonecam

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
import java.util.LinkedHashMap
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference

/**
 * OM4/5/6/Osmo BLE Central. GATT FFF0 / FFF5 WwR / FFF4 notify.
 * Write 16ms 스로틀 · HIGH 우선 · 핸드셰이크 · 실패3 refresh+재스캔. NDI 큐와 분리.
 */
@SuppressLint("MissingPermission")
class BleGimbal(private val context: Context) {
    enum class Phase { IDLE, SCANNING, CONNECTING, READY, WRITING, FAILED }

    data class Seen(val address: String, val name: String, val kind: OsmoMobileKind, val rssi: Int)

    // ControlHost가 다른 스레드에서 읽음 → @Volatile 필수(점유 후 pong에 idle 고착 방지).
    @Volatile var phase: Phase = Phase.IDLE
        private set
    @Volatile var linkedKind: OsmoMobileKind = OsmoMobileKind.UNKNOWN
        private set
    @Volatile var linkedName: String = ""
        private set
    /** 현재 GATT 기기 MAC. UI 목록에서 연결됨 표시. */
    val linkedAddress: String?
        get() = gatt?.device?.address
    @Volatile var linkedRssi: Int? = null
        private set
    @Volatile var note: String = "블루투스 대기"
        private set
    @Volatile var handshakeDone: Boolean = false
        private set
    var connectFailCount: Int = 0
        private set
    var lastPanicAtMs: Long? = null
        private set
    @Volatile var loopbackEnabled: Boolean = false
        private set
    @Volatile var onChange: (() -> Unit)? = null
    @Volatile var seen: List<Seen> = emptyList()
        private set
    /** 패드 진단 1단 덤프. 축·속도 추측 수정용 아님. */
    @Volatile var diagLine: String = "dump · idle"
        private set
    @Volatile var writeDropCount: Int = 0
        private set
    @Volatile var lastWriteKind: String = "-"
        private set
    @Volatile var lastDumlHex: String = ""
        private set
    @Volatile var lastNotifyHex: String = ""
        private set
    @Volatile var lastModeValue: Int? = null
        private set
    /** 마지막 전송이 홈(04/4C FE 01)이면 요를 다시 열 때 FPV를 보냄. */
    @Volatile var lastWasRecenter: Boolean = false
        private set
    @Volatile var lastTiltAxis: Int = 1024
        private set
    @Volatile var lastRollAxis: Int = 1024
        private set
    @Volatile var lastPanAxis: Int = 1024
        private set
    @Volatile var lastTcpPan: Float = 0f
        private set
    @Volatile var lastTcpTilt: Float = 0f
        private set
    @Volatile var lastTcpRoll: Float = 0f
        private set

    private var adapter: GimbalProtocolAdapter = OsmoOtherAdapter()
    /** 메인·쓰기·BLE 콜백 스레드가 같이 씀 → 원자적으로(같은 seq 두 번 방지). */
    private val seqGen = AtomicInteger(0x0100)
    private fun nextSeq(): Int = seqGen.getAndIncrement() and 0xFFFF
    /** 마지막 stick 프레임 쓴 시각. iOS처럼 쓰기 간격 이상으로만 보냄(쓰기 완료 콜백마다 연사 금지). */
    @Volatile private var lastStickWriteMs = 0L
    private val stick = AtomicReference(floatArrayOf(0f, 0f, 0f))
    /** 지금 stick이 손 조작인지(추적이면 false). 전송 간격을 고르는 데만 씀. */
    @Volatile private var stickFromPad = false
    /** 04/01(joystick) 송신 EMA — 패드·추적 대각 계단·뚝뚝 끊김 완화. */
    private var smoothPan = 0f
    private var smoothTilt = 0f
    private var smoothRoll = 0f
    /** 송신 EMA — 건들거림↓(패드). 추적은 컨트롤러 쪽 시작/멈춤 EMA. */
    private val joystickSmoothAlpha = 0.30f
    private val writeExec = Executors.newSingleThreadScheduledExecutor { r ->
        Thread(r, PhoneCamProto.BLE_WRITE_QUEUE).apply {
            isDaemon = true
            // NDI 송출보다 stick 우선 — Wide에서 체감 느림 완화.
            priority = Thread.MAX_PRIORITY
        }
    }
    private var writeFuture: ScheduledFuture<*>? = null
    private val pendingOneShots = ArrayDeque<ByteArray>()
    @Volatile private var writeCredit = true
    @Volatile private var mtu = 23
    private val mtuPending = java.util.concurrent.atomic.AtomicBoolean(false)
    @Volatile private var lastKeepaliveMs = 0L
    /** 기종별 1초 하트비트(OM6=Mimo 묶음 · OM4 등은 빈 목록). 0이면 꺼짐. */
    @Volatile private var heartbeatAtMs = 0L
    @Volatile private var lastStickSentSeq = -1
    @Volatile private var lastStickAckSeq = -1
    @Volatile private var lastStickAckCode = -1
    /** 마지막 04/0C [팬, 틸트, 롤] 0.1°/s. */
    @Volatile private var lastSpeedDeci = intArrayOf(0, 0, 0)
    @Volatile private var stickWasLive = false
    private val mainHandler = Handler(Looper.getMainLooper())
    private val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
    private var autoConnectLast = false
    private var lastSavedAddress: String? = prefs.getString(KEY_LAST_ADDR, null)

    private val btAdapter: BluetoothAdapter? =
        (context.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager)?.adapter
    private var gatt: BluetoothGatt? = null
    private var writeChar: BluetoothGattCharacteristic? = null
    private var notifyChar: BluetoothGattCharacteristic? = null
    private val devices = ConcurrentHashMap<String, BluetoothDevice>()
    private var scanning = false

    val hasSavedDevice: Boolean
        get() = !lastSavedAddress.isNullOrBlank()

    private val svcUuid = uuid16(PhoneCamProto.SERVICE_UUID)
    private val writeUuid = uuid16(PhoneCamProto.WRITE_UUID)
    private val notifyUuid = uuid16(PhoneCamProto.NOTIFY_UUID)
    private val cccd = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")

    val bleStatusText: String
        get() = when {
            loopbackEnabled -> "loopback"
            phase == Phase.READY || phase == Phase.WRITING -> "online"
            phase == Phase.CONNECTING || phase == Phase.SCANNING -> "linking"
            phase == Phase.FAILED -> "fail"
            else -> "idle"
        }

    /** GATT 쓰기 가능(연결·핸드셰이크 후). UI 연결됨 표시용. */
    val isDriveReady: Boolean
        get() = loopbackEnabled || phase == Phase.READY || phase == Phase.WRITING

    fun enableLoopback(kind: OsmoMobileKind = OsmoMobileKind.OM5) {
        linkedKind = kind
        adapter = GimbalProtocolAdapters.make(kind)
        loopbackEnabled = true
        phase = Phase.READY
        handshakeDone = true
        note = "루프백 · ${kind.title} · DUML ${PhoneCamProto.BLE_WRITE_INTERVAL_MS}ms"
        startWriteLoop()
        notifyUi()
    }

    /**
     * 수동 기종 고정(검색·페어링 없음). Adapter·status gimbalKind만 바꿈.
     * 오감지 시 Control 속도표·추적 배율이 틀어지는 문제 대비.
     */
    fun forceKind(kind: OsmoMobileKind) {
        if (kind == OsmoMobileKind.UNKNOWN) return
        linkedKind = kind
        adapter = GimbalProtocolAdapters.make(kind)
        note = "수동 기종 · ${kind.title}"
        publishDiag("forceKind")
        notifyUi()
    }

    /**
     * 목록용 검색만. 시스템 GATT 붙은 Osmo도 seen에 넣음.
     * 자동 점유 금지 — 사용자가 목록에서 탭해야 앱이 GATT를 잡음 → 그 뒤 Control에 표시.
     */
    fun startSmartConnect() {
        if (isDriveReady) {
            note = if (linkedName.isBlank()) "이미 연결됨 · Osmo" else "이미 연결됨 · $linkedName"
            seedConnectedOsmoIntoSeen()
            notifyUi()
            return
        }
        autoConnectLast = false
        startScan()
    }

    /** 이미 GATT 붙은 Osmo(+현재 링크)를 seen에 넣음. 스캔 광고에 안 나와도 목록에 보임. */
    fun seedConnectedOsmoIntoSeen() {
        val list = seen.toMutableList()
        fun upsert(addr: String, device: BluetoothDevice, nameHint: String?, rssi: Int) {
            devices[addr] = device
            val label = nameHint?.ifBlank { null }
                ?: device.name?.ifBlank { null }
                ?: prefs.getString(KEY_LAST_NAME, null)?.ifBlank { null }
                ?: "Osmo"
            val kind = OsmoMobileKind.detect(label, hasFff0 = true, looksLikeDji = true)
                ?: OsmoMobileKind.OSMO_OTHER
            val item = Seen(addr, label, kind, rssi)
            val i = list.indexOfFirst { it.address.equals(addr, ignoreCase = true) }
            if (i >= 0) list[i] = item else list.add(0, item)
        }
        for (d in connectedOsmoDevices()) {
            val addr = d.address ?: continue
            upsert(addr, d, d.name, 0)
        }
        // 이 앱이 이미 붙인 GATT(getConnectedDevices가 빠뜨리는 OEM 대비).
        gatt?.device?.let { d ->
            val addr = d.address ?: return@let
            if (phase == Phase.READY || phase == Phase.WRITING || phase == Phase.CONNECTING || isDriveReady) {
                upsert(addr, d, linkedName.ifBlank { null }, linkedRssi ?: 0)
            }
        }
        seen = list
        notifyUi()
    }

    private fun connectedOsmoDevices(): List<BluetoothDevice> {
        return try {
            val mgr = context.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
                ?: return emptyList()
            val out = LinkedHashMap<String, BluetoothDevice>()
            fun consider(d: BluetoothDevice) {
                val addr = d.address ?: return
                val n = d.name ?: ""
                val saved = !lastSavedAddress.isNullOrBlank() &&
                    addr.equals(lastSavedAddress, ignoreCase = true)
                // 이름 실매칭(OM 4·HG210 등). hasFff0=true 가짜로 전체 GATT 넣지 않음.
                if (saved || OsmoMobileKind.isCandidate(n)) {
                    out[addr.uppercase()] = d
                }
            }
            mgr.getConnectedDevices(BluetoothProfile.GATT).forEach { consider(it) }
            // 페어링만 된 OM4도 목록에(광고 안 나와도).
            btAdapter?.bondedDevices?.forEach { consider(it) }
            out.values.toList()
        } catch (_: Exception) {
            emptyList()
        }
    }

    /** Osmo 후보: connected GATT 먼저 + 스캔. 근처 전부 나열 금지. */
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
        seedConnectedOsmoIntoSeen()
        phase = Phase.SCANNING
        note = when {
            autoConnectLast -> {
                val label = prefs.getString(KEY_LAST_NAME, null)?.ifBlank { null } ?: "Osmo"
                "이전 기기 $label 재연결…"
            }
            seen.isNotEmpty() -> "연결됨 ${seen.size} · 검색 중…"
            else -> "검색 중…"
        }
        scanning = true
        notifyUi()
        try {
            // 광고에 FFF0 없는 OM이 많아 서비스 필터 없이 스캔 후 Osmo만 목록.
            a.bluetoothLeScanner?.startScan(scanCallback)
        } catch (e: Exception) {
            note = "스캔 실패 ${e.message}"
            // 스캔 실패해도 connected 목록은 남김.
            if (seen.isEmpty()) phase = Phase.FAILED
            else phase = Phase.IDLE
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
        // 맵에 없어도 MAC으로 재해석(스캔 갱신 레이스로 devices 비는 경우).
        val device = devices[item.address]
            ?: devices.entries.firstOrNull { it.key.equals(item.address, ignoreCase = true) }?.value
            ?: run {
                try {
                    btAdapter?.getRemoteDevice(item.address)
                } catch (_: Exception) {
                    null
                }
            }
        if (device == null) {
            note = "기기 없음 · 다시 검색"
            phase = Phase.FAILED
            notifyUi()
            return
        }
        devices[item.address] = device
        linkedName = item.name
        linkedKind = item.kind
        linkedRssi = item.rssi
        adapter = GimbalProtocolAdapters.make(item.kind)
        pendingConnectAddress = item.address
        pendingConnectAttempts = 0
        holdReconnectAttempts = 0
        cancelCccdWait()
        // 이미 이 주소로 앱이 점유 중이면 재연결 생략(실기에서 close→즉시 connectGatt 실패 많음).
        val currentAddr = gatt?.device?.address
        if (isDriveReady && currentAddr != null &&
            currentAddr.equals(item.address, ignoreCase = true)
        ) {
            note = "이미 점유 · ${linkedName.ifBlank { item.kind.title }}"
            notifyUi()
            return
        }
        phase = Phase.CONNECTING
        note = "GATT FFF0 연결 중 · ${item.kind.title}"
        notifyUi()
        scheduleConnectGatt(device, delayMs = 350L)
    }

    private var pendingConnectAddress: String? = null
    private var pendingConnectAttempts: Int = 0
    /** READY 뒤 예기치 않은 끊김 재붙임(갤럭시 GATT 레이스 대비). */
    private var holdReconnectAttempts: Int = 0
    /** CCCD 쓰기 콜백 기다리기 — Galaxy에서 descriptor·페어킥·핸드셰이크 동시 쓰기면 133 끊김. */
    @Volatile private var awaitingCccd = false
    private var cccdFallback: Runnable? = null

    /** close 직후 즉시 connectGatt 실패(133) 대비 — 지연·재시도. */
    private fun scheduleConnectGatt(device: BluetoothDevice, delayMs: Long) {
        try {
            cancelCccdWait()
            try {
                gatt?.disconnect()
                gatt?.close()
            } catch (_: Exception) {
            }
            gatt = null
            writeChar = null
            notifyChar = null
            handshakeDone = false
            mainHandler.postDelayed({
                if (phase != Phase.CONNECTING) return@postDelayed
                pendingConnectAttempts += 1
                try {
                    gatt = if (Build.VERSION.SDK_INT >= 23) {
                        device.connectGatt(context, false, gattCallback, BluetoothDevice.TRANSPORT_LE)
                    } else {
                        @Suppress("DEPRECATION")
                        device.connectGatt(context, false, gattCallback)
                    }
                    if (gatt == null) {
                        registerConnectFail("connectGatt null")
                    }
                } catch (e: Exception) {
                    registerConnectFail(e.message ?: "연결 실패")
                }
            }, delayMs)
        } catch (e: Exception) {
            registerConnectFail(e.message ?: "연결 실패")
        }
    }

    private fun cancelCccdWait() {
        awaitingCccd = false
        cccdFallback?.let { mainHandler.removeCallbacks(it) }
        cccdFallback = null
    }

    /**
     * 스캔 광고명이 비어 Galaxy가 Osmo(미확인)로만 잡힌 경우 —
     * 연결 뒤 `BluetoothDevice.name`으로 OM4/6/7을 다시 읽음(Control 속도표·Adapter).
     */
    private fun refineLinkedFromDevice(device: BluetoothDevice?) {
        val n = try {
            device?.name?.trim().orEmpty()
        } catch (_: Exception) {
            ""
        }
        if (n.isEmpty()) return
        val vagueName =
            linkedName.isBlank() ||
                linkedName.startsWith("FFF0-", ignoreCase = true) ||
                linkedName.startsWith("DJI-", ignoreCase = true) ||
                linkedName.equals("Osmo", ignoreCase = true)
        if (vagueName) linkedName = n
        val detected = OsmoMobileKind.detect(n) ?: return
        if (linkedKind == OsmoMobileKind.OSMO_OTHER || linkedKind == OsmoMobileKind.UNKNOWN) {
            linkedKind = detected
            adapter = GimbalProtocolAdapters.make(detected)
        }
    }

    /** CCCD 켠 뒤(또는 스킵) 페어킥 → 핸드셰이크. 한 번에 하나만 씀. */
    private fun afterNotifyEnabled(g: BluetoothGatt) {
        if (gatt !== g || phase == Phase.IDLE || phase == Phase.FAILED) return
        val n = notifyChar
        val canWriteNotify =
            n != null &&
                (n.properties and
                    (BluetoothGattCharacteristic.PROPERTY_WRITE or
                        BluetoothGattCharacteristic.PROPERTY_WRITE_NO_RESPONSE)) != 0
        if (canWriteNotify) {
            try {
                if (Build.VERSION.SDK_INT >= 33) {
                    g.writeCharacteristic(
                        n!!,
                        byteArrayOf(0x01, 0x00),
                        BluetoothGattCharacteristic.WRITE_TYPE_NO_RESPONSE,
                    )
                } else {
                    @Suppress("DEPRECATION")
                    n!!.writeType = BluetoothGattCharacteristic.WRITE_TYPE_NO_RESPONSE
                    @Suppress("DEPRECATION")
                    n.value = byteArrayOf(0x01, 0x00)
                    @Suppress("DEPRECATION")
                    g.writeCharacteristic(n)
                }
            } catch (_: Exception) {
            }
            // 페어킥과 핸드셰이크가 겹치지 않게 짧게 쉼.
            mainHandler.postDelayed({
                if (gatt === g) finishReady()
            }, 80L)
        } else {
            finishReady()
        }
    }

    private fun persistLast(address: String, name: String) {
        lastSavedAddress = address
        prefs.edit()
            .putString(KEY_LAST_ADDR, address)
            .putString(KEY_LAST_NAME, name)
            .apply()
    }

    fun disconnect() {
        // 점유 해제: Follow(1)로 잠금 풀고 루프 중단 후 GATT 끊기.
        holdReconnectAttempts = 0
        pendingConnectAddress = null
        cancelCccdWait()
        if (writeChar != null && gatt != null) {
            try {
                writeFrame(DumlFrame.mode(nextSeq(), 1), requeueOnFail = false)
            } catch (_: Exception) {
            }
        }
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
        linkedKind = OsmoMobileKind.UNKNOWN
        linkedRssi = null
        handshakeDone = false
        loopbackEnabled = false
        levelGen += 1
        levelActive = false
        attitude = null
        stick.set(floatArrayOf(0f, 0f, 0f))
        smoothPan = 0f
        smoothTilt = 0f
        smoothRoll = 0f
        stickWasLive = false
        stopFramesLeft = 0
        note = "끊음 · 점유 해제"
        notifyUi()
    }

    /** Control TCP 정규화 stick(덤프용). 축 매핑 변경 없음. */
    fun noteTcpStick(pan: Float, tilt: Float, roll: Float) {
        lastTcpPan = pan
        lastTcpTilt = tilt
        lastTcpRoll = roll
        publishDiag("tcp")
    }

    @Volatile private var yawFpvEnsured = false
    /** 추적 세션 동안 FPV 유지 — stick=0마다 플래그 지우면 mode 폭주·끊김(준 TF89). */
    @Volatile private var trackingFpvHold = false
    /** 손 뗀 뒤 남은 정지 프레임 수(04/0C 기종). */
    @Volatile private var stopFramesLeft = 0
    /** OM4 요(04/0C) 뒤 04/01·홈으로 넘어가기 전에 보낼 속도 0 프레임 수. writeExec에서만 씀. */
    private var yawStopLeft = 0
    /** 마지막으로 보낸 이동 명령이 04/0C인지(진단 줄 표시용). */
    @Volatile private var lastMotionWasSpeed = false

    // 홈 뒤 수평 맞춤(OM6·OM7). 사람이 패드를 움직이면 바로 그만둠. 0 입력(손 뗌 반복)은 무시.
    @Volatile private var levelGen = 0
    @Volatile private var levelActive = false
    @Volatile private var levelNote = "-"
    @Volatile var attitude: OsmoAttitude? = null
        private set
    @Volatile private var attitudeAtMs = 0L

    fun setStick(pan: Float, tilt: Float, roll: Float = 0f) {
        val live =
            kotlin.math.abs(pan) > 0.001f ||
                kotlin.math.abs(tilt) > 0.001f ||
                kotlin.math.abs(roll) > 0.001f
        if (levelActive) {
            if (!live) return
            cancelLevel("패드 조작으로 중단")
        }
        stickFromPad = true
        applyStick(pan, tilt, roll, allowFpv = true)
    }

    /** LOCKED 진입 시 Follow→FPV. roll(요) stick 전에 모드를 연다. */
    fun ensureTrackingFpv() {
        if (adapter.driveMode != 2) return
        val already = trackingFpvHold && yawFpvEnsured
        trackingFpvHold = true
        yawFpvEnsured = true
        if (already) return
        enqueueOneShot(DumlFrame.mode(nextSeq(), 2))
        writeExec.execute { tickWrite() }
    }

    /** 피사체추적 전용. 가로=팬 · 세로=틸트 · 요(roll)=0. 쓰기 루프를 즉시 깨워 BLE 실전송. */
    fun setTrackingStick(pan: Float, tilt: Float, roll: Float) {
        val live =
            kotlin.math.abs(pan) > 0.001f ||
                kotlin.math.abs(tilt) > 0.001f ||
                kotlin.math.abs(roll) > 0.001f
        if (levelActive && live) {
            cancelLevel("추적으로 중단")
        }
        if (live && kotlin.math.abs(roll) > 0.001f && adapter.driveMode == 2 && !yawFpvEnsured) {
            ensureTrackingFpv()
        }
        stickFromPad = false
        applyStick(pan, tilt, roll, allowFpv = true)
        if (live) {
            writeExec.execute {
                stopFramesLeft = 0
                tickWrite()
            }
        }
    }

    private fun applyStick(pan: Float, tilt: Float, roll: Float, allowFpv: Boolean) {
        // NaN/Inf → BLE·네이티브 쪽 이상 종료 방지(준 TF111 앱 종료).
        val p = if (pan.isFinite()) pan.coerceIn(-1f, 1f) else 0f
        val t = if (tilt.isFinite()) tilt.coerceIn(-1f, 1f) else 0f
        val r = if (roll.isFinite()) roll.coerceIn(-1f, 1f) else 0f
        stick.set(floatArrayOf(p, t, r))
        val live =
            kotlin.math.abs(p) > 0.001f ||
                kotlin.math.abs(t) > 0.001f ||
                kotlin.math.abs(r) > 0.001f
        if (!live) {
            if (!trackingFpvHold) yawFpvEnsured = false
            if (stickWasLive) {
                stickWasLive = false
                stopFramesLeft = adapter.stopBurstCount
                writeExec.execute { tickWrite() }
            }
            return
        }
        stickWasLive = true
        stopFramesLeft = 0
        // 요(roll) 입력 시 FPV 보장 — Follow면 OM 롤 잠금. 홈 직후·Follow면 다시 연다.
        val followStuck = lastModeValue == 1 || lastWasRecenter
        if (allowFpv && kotlin.math.abs(r) > 0.02f && adapter.driveMode == 2 && (!yawFpvEnsured || followStuck)) {
            yawFpvEnsured = true
            enqueueOneShot(DumlFrame.mode(nextSeq(), 2))
        }
        // HIGH는 연결 시 1회만 — Galaxy에서 stick마다 priority 요청하면 끊김 보고 있음.
        writeExec.execute { tickWrite() }
    }

    fun deadman() = setStick(0f, 0f, 0f)

    /** 피사체 추적 종료/유실/수동 — 정지 프레임 최소 count장(사양 3회). */
    fun requestTrackingStopBurst(count: Int = SubjectTrackingController.STOP_PACKET_COUNT) {
        val n = maxOf(1, count)
        setStick(0f, 0f, 0f)
        writeExec.execute {
            if (adapter.stopFrame(0) != null) {
                stopFramesLeft = maxOf(stopFramesLeft, n)
            } else {
                repeat(n) {
                    enqueueOneShot(adapter.stickFrame(nextSeq(), 0f, 0f, 0f))
                }
            }
            tickWrite()
        }
    }

    fun panicStop() {
        cancelLevel("패닉")
        deadman()
        enqueueOneShot(adapter.stopFrame(nextSeq()) ?: DumlFrame.deadman(nextSeq()))
        stopFramesLeft = adapter.stopBurstCount
        enqueueOneShot(DumlFrame.recenter(nextSeq()))
        if (adapter.driveMode == 2) {
            yawFpvEnsured = false
            enqueueOneShot(DumlFrame.mode(nextSeq(), 2))
        }
        lastPanicAtMs = System.currentTimeMillis()
        note = "패닉스톱 · 0×3 + recenter"
        notifyUi()
    }

    /** 홈 = 04/4C FE 01 한 장(TF64와 같은 바이트). 남은 정지 프레임이 홈 동작을 끊지 않게 비움. */
    fun recenter() {
        cancelLevel("-")
        stopFramesLeft = 0
        enqueueOneShot(DumlFrame.recenter(nextSeq()))
        // 홈 뒤에도 요=roll이 잠기지 않게 FPV로 되돌림. Follow(1)면 패드·추적 요가 안 움직임.
        // 전송 확인 전에는 보장 플래그를 켜지 않음 — 요를 다시 누르면 FPV를 한 번 더 보냄.
        if (adapter.driveMode == 2) {
            yawFpvEnsured = false
            enqueueOneShot(DumlFrame.mode(nextSeq(), 2))
        }
        if (adapter.levelsAfterRecenter) startLevel()
    }

    private fun cancelLevel(why: String) {
        levelGen += 1
        if (!levelActive) return
        levelActive = false
        levelNote = why
        applyStick(0f, 0f, 0f, allowFpv = false)
    }

    /** 홈이 끝난 뒤 04/05 틸트·롤을 0으로. 알림이 없으면 아무것도 안 함(홈 한 장과 같음). */
    private fun startLevel() {
        levelGen += 1
        val gen = levelGen
        levelActive = true
        levelNote = "대기"
        publishDiag("level")
        val pitch = OsmoLevel.Axis()
        val roll = OsmoLevel.Axis()
        var steps = 0

        fun finish(why: String) {
            if (gen != levelGen) return
            levelActive = false
            levelNote = why
            publishDiag("level")
        }

        lateinit var waitSample: (Long) -> Unit
        fun step(a: OsmoAttitude) {
            if (gen != levelGen) return
            OsmoLevel.learn(pitch, a.pitch)
            OsmoLevel.learn(roll, a.roll)
            val s = OsmoLevel.plan(a.pitch, a.roll, pitch, roll, adapter.speedPeakDps)
            if (s == null) {
                finish("OK p%.1f r%.1f".format(a.pitch, a.roll))
                return
            }
            steps += 1
            levelNote = "p%.1f r%.1f".format(a.pitch, a.roll)
            applyStick(0f, s.tilt, s.roll, allowFpv = false)
            mainHandler.postDelayed({
                if (gen != levelGen) return@postDelayed
                applyStick(0f, 0f, 0f, allowFpv = false)
                mainHandler.postDelayed({
                    if (gen != levelGen) return@postDelayed
                    if (steps >= OsmoLevel.MAX_STEPS) {
                        val left = attitude?.let { "p%.1f r%.1f".format(it.pitch, it.roll) } ?: "-"
                        finish("횟수 끝 $left")
                    } else {
                        waitSample(System.currentTimeMillis())
                    }
                }, OsmoLevel.SETTLE_AFTER_STOP_MS)
            }, s.durationMs)
        }
        waitSample = { mark ->
            val deadline = mark + OsmoLevel.SAMPLE_TIMEOUT_MS
            lateinit var poll: Runnable
            poll = Runnable {
                if (gen != levelGen) return@Runnable
                val a = attitude
                when {
                    a != null && attitudeAtMs > mark -> step(a)
                    System.currentTimeMillis() > deadline -> finish("자세(04/05) 없음")
                    else -> mainHandler.postDelayed(poll, 50L)
                }
            }
            mainHandler.post(poll)
        }
        mainHandler.postDelayed({
            if (gen == levelGen) waitSample(System.currentTimeMillis())
        }, OsmoLevel.SETTLE_AFTER_RECENTER_MS)
    }

    /** 짐벌 알림 04/30 진행률(%). -1 = 이번 연결에서 아직 없음. 메인 스레드에서만 씀. */
    @Volatile var calibPercent: Int = -1
        private set
    /** 04/30 상태. 01 = 진행 중 · 00 = 완료 · 그 밖 = 멈춤. -1 = 없음. */
    @Volatile var calibState: Int = -1
        private set
    val calibrationText: String?
        get() = if (calibState < 0) null else DumlFrame.calibrationText(calibPercent, calibState)

    /** 자동 캘리브레이션(04/08). 짐벌을 평평한 곳에 내려놓고 손대지 않은 상태에서만. */
    fun autoCalibrate() {
        mainHandler.post {
            calibPercent = 0
            calibState = 1
            notifyUi()
        }
        enqueueOneShot(DumlFrame.autoCalibrate(nextSeq()))
    }

    /** 수평(롤) 미세 조정 한 칸(04/07). step: -1 왼쪽 · +1 오른쪽. */
    fun adjustRoll(step: Int) {
        enqueueOneShot(DumlFrame.rollFinetune(nextSeq(), step))
    }

    /** 짐벌이 알려 준 실제 클램프 방향(04/27 세로 비트). 연결마다 null에서 시작. */
    @Volatile var osmoPortrait: Boolean? = null
        private set

    // 아래 방향 맞춤 상태는 메인 스레드에서만 다룸.
    /** 송출 방향(마지막 요청). 재연결 뒤에도 남아 있어 다시 맞춤. */
    private var wantPortrait: Boolean? = null
    private var alignPending = false
    private var alignRequestedMs = 0L
    private var rotateTries = 0
    private var lastRotateMs = 0L
    private var reconcileScheduled = false

    /** 송출 가로/세로에 맞춰 Osmo도 같이 돌림. 실제 방향(04/27)이 이미 같으면 안 보냄. */
    fun setPhonePortrait(portrait: Boolean) {
        wantPortrait = portrait
        alignPending = true
        alignRequestedMs = System.currentTimeMillis()
        rotateTries = 0
        lastRotateMs = 0L
        reconcilePortrait()
    }

    /**
     * 절대각: 세로 = +90°(Mimo와 같은 바이트) · 가로 = 0°.
     * 미확인(04/27 없음) 상태에서는 04/3A를 보내지 않음 — OM7→OM6 전환 때 폰이 돌아가
     * 캡처/NDI 미리보기가 검정으로 남는 회귀 방지.
     */
    private fun reconcilePortrait() {
        val want = wantPortrait ?: return
        if (!alignPending || !handshakeDone || writeChar == null) return
        val now = System.currentTimeMillis()
        val label = if (want) "세로" else "가로"
        val cur = osmoPortrait
        if (cur == want) {
            alignPending = false
            if (rotateTries > 0) {
                note = "Osmo $label 맞춤 완료(04/27)"
                notifyUi()
            }
            return
        }
        if (now - lastRotateMs < ROTATE_SETTLE_MS) {
            scheduleReconcilePortrait()
            return
        }
        if (cur == null) {
            // 방향 알림이 올 때까지 대기만. 강제 회전 금지.
            if (now - alignRequestedMs < ROTATE_SETTLE_MS * 4) {
                note = "Osmo 방향 확인 중(04/27)"
                notifyUi()
                scheduleReconcilePortrait()
                return
            }
            alignPending = false
            note = "Osmo $label · 방향 알림(04/27) 없음 · 회전 보류"
            notifyUi()
            return
        }
        val target = if (want) DumlFrame.PORTRAIT_DECI_DEG else DumlFrame.LANDSCAPE_DECI_DEG
        val plan = intArrayOf(target, target)
        if (rotateTries >= plan.size) {
            alignPending = false
            note = "Osmo $label 전환 반응 없음 · M 두 번으로 맞춰 주세요"
            notifyUi()
            return
        }
        val deci = plan[rotateTries]
        rotateTries += 1
        lastRotateMs = now
        enqueueOneShot(DumlFrame.rotateCameraX(nextSeq(), deci))
        note = "Osmo $label 전환 요청(04/3A ${deci / 10}°)"
        notifyUi()
        scheduleReconcilePortrait()
    }

    private fun scheduleReconcilePortrait() {
        if (reconcileScheduled) return
        reconcileScheduled = true
        mainHandler.postDelayed({
            reconcileScheduled = false
            reconcilePortrait()
        }, ROTATE_SETTLE_MS + 100L)
    }

    private fun handleNotify(value: ByteArray) {
        val frames = DumlFrame.frames(value)
        if (frames.isEmpty()) return
        mainHandler.post {
            for (f in frames) {
                val p = DumlFrame.portraitFromStatus(f)
                if (p != null) {
                    osmoPortrait = p
                    reconcilePortrait()
                    continue
                }
                val att = DumlFrame.attitude(f)
                if (att != null) {
                    attitude = att
                    attitudeAtMs = System.currentTimeMillis()
                    continue
                }
                val c = DumlFrame.calibrationProgress(f)
                if (c != null) {
                    if (c.first != calibPercent || c.second != calibState) {
                        calibPercent = c.first
                        calibState = c.second
                        notifyUi()
                    }
                    continue
                }
                val a = DumlFrame.stickAckSeq(f)
                if (a != null) {
                    lastStickAckSeq = a
                    DumlFrame.stickAckCode(f)?.let { lastStickAckCode = it }
                    continue
                }
                val r = DumlFrame.rotateAckResult(f)
                if (r != null && r != 0) {
                    note = "Osmo 04/3A 거부(코드 %02x)".format(r)
                    notifyUi()
                }
            }
        }
    }

    fun setMode(mode: Int) {
        enqueueOneShot(DumlFrame.mode(nextSeq(), mode))
    }

    /** 기종 기본 모드(대개 FPV=2). Follow(1)는 OM6/OM7에서 홈이 위로 감(준 2026-12-13). */
    fun restoreDriveMode() {
        trackingFpvHold = false
        yawFpvEnsured = false
        setMode(adapter.driveMode)
    }

    /** 추적 OFF 뒤 수평. 기본 OFF — prefs 켠 경우만(준 TF89 누워짐 금지). */
    fun restoreLevelAfterTrack() {
        if (!adapter.levelsAfterRecenter) return
        val prefs = context.getSharedPreferences("phonecam", Context.MODE_PRIVATE)
        if (!prefs.getBoolean(LEVEL_AFTER_TRACK_KEY, false)) return
        startLevel()
    }

    fun registerConnectFail(reason: String) {
        connectFailCount += 1
        phase = Phase.FAILED
        note = "연결 실패 #$connectFailCount · $reason"
        if (connectFailCount >= PhoneCamProto.BLE_CONNECT_FAIL_REFRESH_LIMIT) {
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
        }, PhoneCamProto.BLE_WRITE_INTERVAL_MS, PhoneCamProto.BLE_WRITE_INTERVAL_MS, TimeUnit.MILLISECONDS)
    }

    private fun stopWriteLoop() {
        writeFuture?.cancel(false)
        writeFuture = null
        writeCredit = true
        heartbeatAtMs = 0L
    }

    /**
     * iOS `tickWriteLocked`와 동일 순서:
     * 1) 조작 중 = stick 우선(하트비트·one-shot이 틱을 가로채 멈칫하지 않게)
     * 2) 조작 없으면 one-shot(홈·모드) → keepalive
     */
    private fun tickWrite() {
        try {
            tickWriteInner()
        } catch (_: Exception) {
            // 쓰기 루프 예외로 프로세스 죽지 않게(준 TF111 「앱 종료」).
            writeCredit = true
            publishDiag("tickEx")
        }
    }

    private fun tickWriteInner() {
        if (writeChar == null && !loopbackEnabled) return
        if (writeChar != null && !writeCredit) return
        val s = stick.get()
        val stickLive =
            kotlin.math.abs(s[0]) > 0.001f ||
                kotlin.math.abs(s[1]) > 0.001f ||
                kotlin.math.abs(s[2]) > 0.001f
        // OM4: 요를 놓으면 속도 0을 먼저 보낸다. 안 보내면 마지막 04/0C가 0.3초 남아 홈·팬과 겹침.
        if (yawStopLeft > 0 && !(stickLive && adapter.commandFor(s[2]) == OsmoStickCommand.SPEED)) {
            val at = System.currentTimeMillis()
            if (at - lastStickWriteMs < PhoneCamProto.BLE_WRITE_INTERVAL_MS) return
            lastStickWriteMs = at
            yawStopLeft--
            writeFrame(DumlFrame.speed(nextSeq(), 0f, 0f, 0f, 1), requeueOnFail = false)
            return
        }
        val nowBeat = System.currentTimeMillis()
        // stick 중엔 하트비트 큐잉 금지 — OM6 묶음이 stick 틱을 훔쳐 멈칫함(준 2026-12-14).
        if (!stickLive && writeChar != null && heartbeatAtMs > 0L && nowBeat - heartbeatAtMs >= 1000L) {
            heartbeatAtMs = nowBeat
            val (beat, _) = adapter.heartbeatFrames(seqGen.getAndAdd(8) and 0xFFFF)
            if (beat.isNotEmpty()) synchronized(pendingOneShots) { beat.forEach { pendingOneShots.addLast(it) } }
        }
        if (stickLive) {
            synchronized(pendingOneShots) {
                pendingOneShots.removeAll { DumlFrame.isKeepalive(it) }
            }
            // 요를 누르는 동안에도 FPV(모드)는 먼저 보냄. 안 보내면 Follow 잠금이 손 뗄 때까지 남음.
            val modeShot = synchronized(pendingOneShots) {
                val idx = pendingOneShots.indexOfFirst { DumlFrame.modeValue(it) != null }
                if (idx >= 0) pendingOneShots.removeAt(idx) else null
            }
            if (modeShot != null) {
                if (!writeFrame(modeShot, requeueOnFail = true)) return
                return
            }
            // SPEED만 2초 KA 삽입. JOYSTICK(OM4)은 stick이 링크 유지 —
            // KA로 stick을 빼면 멈칫·끊김·강제종료처럼 보임(준 TF111).
            if (adapter.stickCommand == OsmoStickCommand.SPEED &&
                writeChar != null &&
                nowBeat - lastKeepaliveMs >= 2000L
            ) {
                lastKeepaliveMs = nowBeat
                writeFrame(DumlFrame.keepalive(nextSeq()), requeueOnFail = true)
                return
            }
        } else {
            val one = synchronized(pendingOneShots) {
                if (pendingOneShots.isNotEmpty()) pendingOneShots.removeFirst() else null
            }
            if (one != null) {
                if (!writeFrame(one, requeueOnFail = true)) return
                return
            }
        }
        if (!stickLive && stopFramesLeft > 0) {
            val now = System.currentTimeMillis()
            if (now - lastStickWriteMs < maxOf(PhoneCamProto.BLE_WRITE_INTERVAL_MS, adapter.stickMinIntervalMs)) return
            val stop = adapter.stopFrame(nextSeq())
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
            if (now - lastKeepaliveMs >= PhoneCamProto.BLE_KEEPALIVE_INTERVAL_MS) {
                lastKeepaliveMs = now
                // iOS와 동일 requeueOnFail=true. stickLive 진입 시 위에서 keepalive 제거.
                writeFrame(DumlFrame.keepalive(nextSeq()), requeueOnFail = true)
            } else if (writeChar != null) {
                phase = Phase.READY
            }
            return
        }
        val now = System.currentTimeMillis()
        val interval = adapter.stickIntervalMs(s[2], stickFromPad)
        if (now - lastStickWriteMs < interval) return
        lastStickWriteMs = now
        phase = Phase.WRITING
        var pan = s[0]
        var tilt = s[1]
        var roll = s[2]
        // JOYSTICK EMA 제거 — OM5 SPEED처럼 통과(준 TF111 느림·부자연).
        if (adapter.stickCommand == OsmoStickCommand.JOYSTICK) {
            smoothPan = pan
            smoothTilt = tilt
            smoothRoll = roll
        }
        if (adapter.stickCommand == OsmoStickCommand.JOYSTICK && adapter.commandFor(s[2]) == OsmoStickCommand.SPEED) {
            yawStopLeft = YAW_STOP_COUNT
        }
        writeFrame(adapter.stickFrame(nextSeq(), pan, tilt, roll), requeueOnFail = false)
        if (interval < PhoneCamProto.BLE_WRITE_INTERVAL_MS) {
            writeExec.schedule({ tickWrite() }, interval, TimeUnit.MILLISECONDS)
        }
        if (writeChar != null || loopbackEnabled) phase = Phase.READY
    }

    private fun remember(frame: ByteArray) {
        lastDumlHex = DumlFrame.toHex(frame, 72)
        when {
            DumlFrame.isRecenter(frame) -> {
                lastWasRecenter = true
                publishDiag("recenter")
            }
            DumlFrame.isKeepalive(frame) -> publishDiag("keepalive")
            else -> {
                DumlFrame.modeValue(frame)?.let {
                    lastModeValue = it
                    lastWasRecenter = false
                    publishDiag("mode$it")
                    return
                }
                DumlFrame.stickAxes(frame)?.let { ax ->
                    lastWasRecenter = false
                    lastTiltAxis = ax[0]
                    lastRollAxis = ax[1]
                    lastPanAxis = ax[2]
                    lastMotionWasSpeed = false
                    lastStickSentSeq = DumlFrame.seq(frame) ?: -1
                    publishDiag("stick")
                    return
                }
                DumlFrame.speedValues(frame)?.let { v ->
                    lastSpeedDeci = v
                    lastMotionWasSpeed = true
                    lastStickSentSeq = DumlFrame.seq(frame) ?: -1
                    publishDiag("speed")
                }
            }
        }
    }

    private fun publishDiag(hint: String) {
        val ka = if (lastKeepaliveMs == 0L) -1
        else (System.currentTimeMillis() - lastKeepaliveMs).toInt()
        val credit = if (writeCredit) 1 else 0
        val mode = lastModeValue?.toString() ?: "-"
        val hex = lastDumlHex.ifBlank { "-" }.take(36)
        val rx = lastNotifyHex.ifBlank { "-" }.take(24)
        // Δ = |axis-1024| — 단·감도 적용 여부 확인용(peak≤660).
        val dTilt = kotlin.math.abs(lastTiltAxis - 1024)
        val dRoll = kotlin.math.abs(lastRollAxis - 1024)
        val dPan = kotlin.math.abs(lastPanAxis - 1024)
        val sent = lastStickSentSeq
        val acked = lastStickAckSeq
        val lag = if (sent < 0 || acked < 0) "-" else ((sent - acked) and 0xFFFF).toString()
        val ack = if (lastStickAckCode < 0) "-" else "%02x".format(lastStickAckCode)
        // 04/0C 기종은 축값 대신 보낸 속도(0.1°/s 팬/틸트/롤)를 보여 줌.
        val motion = if (adapter.stickCommand == OsmoStickCommand.SPEED || lastMotionWasSpeed) {
            "cmd=0C spd=%d/%d/%d".format(lastSpeedDeci[0], lastSpeedDeci[1], lastSpeedDeci[2])
        } else {
            "axis=%d/%d/%d Δ=%d/%d/%d".format(lastTiltAxis, lastRollAxis, lastPanAxis, dTilt, dRoll, dPan)
        }
        // att = 짐벌 04/05 틸트/롤/방위(°, 틸트+ = 위) · lvl = 홈 뒤 수평 맞춤 결과.
        val att = attitude?.let { "%.1f/%.1f/%.1f".format(it.pitch, it.roll, it.yaw) } ?: "-"
        diagLine =
            "${linkedKind.title} · $hint · ori=${osmoPortrait?.let { if (it) "세로" else "가로" } ?: "-"} mtu=$mtu mode=$mode att=$att lvl=$levelNote credit=$credit write=$lastWriteKind drop=$writeDropCount ka=${ka}ms lag=$lag ack=$ack " +
                "tcp=%.2f/%.2f/%.2f %s tx=%s rx=%s".format(
                    lastTcpPan, lastTcpTilt, lastTcpRoll,
                    motion,
                    hex, rx,
                )
        notifyUi()
    }

    /** @return false면 크레딧 없음·재시도 대기. */
    private fun writeFrame(frame: ByteArray, requeueOnFail: Boolean): Boolean {
        val ch = writeChar
        val g = gatt
        if (ch == null || g == null) {
            if (loopbackEnabled) {
                lastWriteKind = "lb"
                remember(frame)
                return true
            }
            return false
        }
        // 크레딧 없음 = 대기(미송신 폭주 drop++ 금지). 실제 write 실패만 drop.
        if (!writeCredit) {
            lastWriteKind = "wait"
            publishDiag("wait")
            if (requeueOnFail) synchronized(pendingOneShots) { pendingOneShots.addFirst(frame) }
            return false
        }
        writeCredit = false
        lastWriteKind = "WR"
        remember(frame)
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
                writeDropCount += 1
                lastWriteKind = "drop"
                writeCredit = true
                publishDiag("writeFail")
                if (requeueOnFail) synchronized(pendingOneShots) { pendingOneShots.addFirst(frame) }
            } else {
                publishDiag("tx")
                // NO_RESPONSE도 콜백이 안 오는 기기가 있어 짧게 크레딧 회복.
                writeExec.schedule({
                    if (!writeCredit) {
                        writeCredit = true
                        publishDiag("credit+")
                        tickWrite()
                    }
                }, PhoneCamProto.BLE_CREDIT_RECOVERY_MS, TimeUnit.MILLISECONDS)
            }
            ok
        } catch (_: Exception) {
            writeDropCount += 1
            lastWriteKind = "drop"
            writeCredit = true
            publishDiag("writeEx")
            if (requeueOnFail) synchronized(pendingOneShots) { pendingOneShots.addFirst(frame) }
            false
        }
    }

    private fun finishReady() {
        cancelCccdWait()
        refineLinkedFromDevice(gatt?.device)
        // 기종 재감지 뒤 핸드셰이크(OM6는 04/0C·하트비트 준비 프레임이 다름).
        val (frames, _) = adapter.handshakeFrames(seqGen.getAndAdd(8) and 0xFFFF)
        writeExec.execute {
            synchronized(pendingOneShots) { frames.forEach { pendingOneShots.addLast(it) } }
            heartbeatAtMs = System.currentTimeMillis()
            writeCredit = true
            tickWrite()
            mainHandler.post {
                handshakeDone = true
                holdReconnectAttempts = 0
                osmoPortrait = null
                attitude = null
                calibPercent = -1
                calibState = -1
                connectFailCount = 0
                phase = Phase.READY
                note = "${linkedKind.title} 준비 · FPV(요=roll) · FFF5"
                val addr = gatt?.device?.address
                if (!addr.isNullOrBlank()) persistLast(addr, linkedName)
                startWriteLoop()
                // OM4/6/7 공통: 연결 직후 04/3A 강제 회전 금지(캡처·NDI 검정 원인).
                // wantPortrait만 남겨 두고, 04/27이 오면 reconcile이 필요할 때만 돌림.
                if (wantPortrait != null) {
                    alignPending = true
                    alignRequestedMs = System.currentTimeMillis()
                    rotateTries = 0
                    lastRotateMs = 0L
                    scheduleReconcilePortrait()
                }
                notifyUi()
            }
        }
    }

    companion object {
        /** OM4 요를 놓을 때 보낼 속도 0 프레임 수. 한두 장 빠져도 멈추게 3장. */
        private const val YAW_STOP_COUNT = 3
        private const val PREFS = "[로닌컨트롤]_phonecam_osmo"
        private const val KEY_LAST_ADDR = "last_addr"
        private const val KEY_LAST_NAME = "last_name"
        /** 추적 OFF 후 수평 — 기본 false(준 TF89). */
        const val LEVEL_AFTER_TRACK_KEY = "[로닌컨트롤]_osmo_level_after_track"
        /** 회전 명령 뒤 04/27에 결과가 보일 때까지 기다리는 시간(실기 로그 약 0.9초). */
        private const val ROTATE_SETTLE_MS = 2500L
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
            // 이름 비어 있어도 FFF0·DJI·이전 MAC이면 후보(안드에서 OM 광고명 빈 경우 많음).
            val kind = OsmoMobileKind.detect(name, hasFff0 = hasFff0, looksLikeDji = looksDji)
                ?: if (savedHit) OsmoMobileKind.OSMO_OTHER else return
            devices[addr] = result.device
            val label = name.ifEmpty {
                when {
                    savedHit -> prefs.getString(KEY_LAST_NAME, null)?.ifBlank { null } ?: "Osmo"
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
                refineLinkedFromDevice(g.device)
                note = "서비스 FFF0 검색"
                notifyUi()
                try {
                    g.requestConnectionPriority(BluetoothGatt.CONNECTION_PRIORITY_HIGH)
                } catch (_: Exception) {
                }
                // stick 프레임 22바이트 > 기본 MTU(23)의 Write 20바이트 → 잘리면 CRC 깨짐.
                // iOS는 자동 협상. 실패·무응답이면 1초 뒤 그냥 서비스 검색.
                mtu = 23
                mtuPending.set(true)
                val asked = try { g.requestMtu(185) } catch (_: Exception) { false }
                if (asked) {
                    mainHandler.postDelayed({
                        if (gatt === g && mtuPending.compareAndSet(true, false)) g.discoverServices()
                    }, 1000L)
                } else if (mtuPending.compareAndSet(true, false)) {
                    g.discoverServices()
                }
            } else if (newState == BluetoothProfile.STATE_DISCONNECTED) {
                cancelCccdWait()
                val wasHeld =
                    handshakeDone || phase == Phase.READY || phase == Phase.WRITING
                stopWriteLoop()
                writeChar = null
                notifyChar = null
                handshakeDone = false
                // 점유 시도 중 133/연결실패 → 최대 2회 재시도(실기 close 직후 실패 많음).
                val addr = pendingConnectAddress
                val device = addr?.let { devices[it] }
                if (phase == Phase.CONNECTING && device != null && pendingConnectAttempts < 3 &&
                    status != BluetoothGatt.GATT_SUCCESS
                ) {
                    note = "GATT 재시도 ${pendingConnectAttempts}/3 · status=$status"
                    notifyUi()
                    try {
                        g.close()
                    } catch (_: Exception) {
                    }
                    gatt = null
                    scheduleConnectGatt(device, delayMs = 600L * pendingConnectAttempts.coerceAtLeast(1))
                    return
                }
                // READY 뒤 갑자기 끊김 → 같은 MAC으로 최대 4회 재붙임(준 TF111 끊김).
                if (wasHeld && device != null && holdReconnectAttempts < 4) {
                    holdReconnectAttempts += 1
                    phase = Phase.CONNECTING
                    note = "유지 재연결 ${holdReconnectAttempts}/4"
                    notifyUi()
                    try {
                        g.close()
                    } catch (_: Exception) {
                    }
                    gatt = null
                    pendingConnectAttempts = 0
                    scheduleConnectGatt(device, delayMs = 500L + 600L * holdReconnectAttempts)
                    return
                }
                try {
                    g.close()
                } catch (_: Exception) {
                }
                if (gatt === g) gatt = null
                phase = if (status == BluetoothGatt.GATT_SUCCESS) Phase.IDLE else Phase.FAILED
                note = if (status == BluetoothGatt.GATT_SUCCESS) "BLE 끊김" else "BLE 오류 $status"
                notifyUi()
            }
        }

        override fun onMtuChanged(g: BluetoothGatt, newMtu: Int, status: Int) {
            if (status == BluetoothGatt.GATT_SUCCESS) mtu = newMtu
            publishDiag("mtu")
            if (mtuPending.compareAndSet(true, false)) g.discoverServices()
        }

        override fun onServicesDiscovered(g: BluetoothGatt, status: Int) {
            if (status != BluetoothGatt.GATT_SUCCESS) {
                registerConnectFail("서비스 검색 실패 $status")
                return
            }
            refineLinkedFromDevice(g.device)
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
                    cancelCccdWait()
                    awaitingCccd = true
                    val fallback = Runnable {
                        if (awaitingCccd && gatt === g) {
                            awaitingCccd = false
                            afterNotifyEnabled(g)
                        }
                    }
                    cccdFallback = fallback
                    mainHandler.postDelayed(fallback, 900L)
                    val wrote = try {
                        if (Build.VERSION.SDK_INT >= 33) {
                            g.writeDescriptor(desc, BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE) ==
                                BluetoothGatt.GATT_SUCCESS
                        } else {
                            @Suppress("DEPRECATION")
                            desc.value = BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
                            @Suppress("DEPRECATION")
                            g.writeDescriptor(desc)
                        }
                    } catch (_: Exception) {
                        false
                    }
                    if (!wrote) {
                        cancelCccdWait()
                        afterNotifyEnabled(g)
                    }
                    return
                }
            }
            afterNotifyEnabled(g)
        }

        override fun onDescriptorWrite(
            g: BluetoothGatt,
            descriptor: BluetoothGattDescriptor,
            status: Int,
        ) {
            if (descriptor.uuid != cccd) return
            if (!awaitingCccd || gatt !== g) return
            cancelCccdWait()
            afterNotifyEnabled(g)
        }

        override fun onCharacteristicWrite(
            g: BluetoothGatt,
            characteristic: BluetoothGattCharacteristic,
            status: Int,
        ) {
            writeExec.execute {
                writeCredit = true
                publishDiag(if (status == BluetoothGatt.GATT_SUCCESS) "wrote" else "writeErr")
                tickWrite()
            }
        }

        override fun onCharacteristicChanged(
            g: BluetoothGatt,
            characteristic: BluetoothGattCharacteristic,
            value: ByteArray,
        ) {
            if (characteristic.uuid != notifyUuid) return
            lastNotifyHex = DumlFrame.toHex(value, 48)
            handleNotify(value)
            publishDiag("rx")
        }

        @Deprecated("Deprecated in Java")
        override fun onCharacteristicChanged(
            g: BluetoothGatt,
            characteristic: BluetoothGattCharacteristic,
        ) {
            if (Build.VERSION.SDK_INT >= 33) return
            if (characteristic.uuid != notifyUuid) return
            @Suppress("DEPRECATION")
            val value = characteristic.value ?: return
            lastNotifyHex = DumlFrame.toHex(value, 48)
            handleNotify(value)
            publishDiag("rx")
        }
    }

    private val uiPending = java.util.concurrent.atomic.AtomicBoolean(false)

    /** stick 10ms마다 덤프가 바뀌어도 UI 갱신은 최대 20Hz로 묶음(메인 스레드 폭주 방지). */
    private fun notifyUi() {
        if (!uiPending.compareAndSet(false, true)) return
        mainHandler.postDelayed({
            uiPending.set(false)
            onChange?.invoke()
        }, 50L)
    }

    private fun uuid16(short: String): UUID {
        val s = short.lowercase()
        return UUID.fromString("0000$s-0000-1000-8000-00805f9b34fb")
    }
}
