package com.anyplan75.phonecam

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.ImageFormat
import android.graphics.Rect
import android.graphics.SurfaceTexture
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CaptureRequest
import android.media.Image
import android.media.ImageReader
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.graphics.Matrix
import android.util.Size
import android.view.Surface
import android.view.TextureView
import android.view.WindowManager
import java.nio.ByteBuffer
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/**
 * 카메라 미리보기 + NDI 송출.
 * 제어/BLE Write와 큐·스레드 분리(`ronin.phonecam.ndi`).
 *
 * 송출 기본 가로 1920×1080(기종 없으면 1280×720 등). 세로 토글은 **송출만**.
 * 커스텀 NDI 이름은 SharedPreferences에 유지.
 */
class NdiBridge(
    private val context: Context,
    private val deviceId: String,
) {
    @Volatile var sourceName: String = resolveSourceName(loadSavedCustomName(), deviceId)
        private set
    @Volatile var customNameDraft: String = loadSavedCustomName().orEmpty()
    /** false=가로(기본 1920×1080), true=세로(1080×1920). UI 화면 방향과 별개. */
    @Volatile var sendPortrait: Boolean = false
        private set
    @Volatile var sending: Boolean = false
        private set
    /** Camera2가 열려 있으면 true. BLE 콜백이 start()로 미리보기를 끊지 않게. */
    val isCameraOpen: Boolean
        get() = cameraDevice != null
    /** 앨범/파일 REC. NDI 송출과 별개. */
    @Volatile var recording: Boolean = false
        private set
    @Volatile var note: String = "NDI 준비"
        private set
    @Volatile var resolutionText: String? = null
        private set
    @Volatile var fpsText: String? = null
        private set
    @Volatile var onChange: (() -> Unit)? = null
    /** 캡처 가로 폭(센서 버퍼). UI 레터박스 계산용. */
    @Volatile var captureWidth: Int = 1920
        private set
    @Volatile var captureHeight: Int = 1080
        private set

    /** 세운 미리보기 종횡비(탭·박스 FILL 매핑용). */
    fun previewContentAspect(): Float {
        val sensorSwap = sensorOrientation % 180 != 0
        val natW = if (sensorSwap) captureHeight.toFloat() else captureWidth.toFloat()
        val natH = if (sensorSwap) captureWidth.toFloat() else captureHeight.toFloat()
        val displayDeg = rotationToDegrees(displayRotation())
        val displaySwap = displayDeg % 180 != 0
        val shownW = if (displaySwap) natH else natW
        val shownH = if (displaySwap) natW else natH
        return (shownW / shownH.coerceAtLeast(1f)).coerceAtLeast(0.01f)
    }

    /** 후면 센서 고정 각도(보통 90). 미리보기 Matrix에 사용. */
    @Volatile private var sensorOrientation: Int = 90
    /**
     * 메인 스레드가 미리보기를 맞출 때 찍은 화면 회전.
     * 카메라 스레드의 display 읽기는 회전 직후 가로 값에 남을 수 있어, 추적·송출은 이 값을 씀.
     * 미리보기 Matrix 식은 그대로.
     */
    @Volatile private var previewDisplayRotation: Int? = null

    private val ndiExec = Executors.newSingleThreadExecutor { r ->
        Thread(r, PhoneCamProto.NDI_QUEUE).apply { isDaemon = true }
    }
    private var cameraThread: HandlerThread? = null
    private var cameraHandler: Handler? = null
    private var cameraDevice: CameraDevice? = null
    private var session: CameraCaptureSession? = null
    private var imageReader: ImageReader? = null
    private var previewSurface: Surface? = null
    private var textureViewRef: TextureView? = null
    private var frameCount = 0
    private var fpsWindowStart = 0L
    private val sendBusy = AtomicBoolean(false)
    private val framesSent = java.util.concurrent.atomic.AtomicLong(0)
    private val framesDropped = java.util.concurrent.atomic.AtomicLong(0)
    /**
     * NDI 송출 적응 해상도 단계. 캡처·프리뷰는 1080p 유지, 송출만 낮춤/복귀.
     * 끊김 방지: 기본 720p(1) · 혼잡 시 480p. 화질↓ OK · 끊김 불가.
     * 0=1080p · 1=720p · 2=480p.
     */
    @Volatile private var sendTier: Int = 1
    private var adaptBadStreak = 0
    private var adaptGoodStreak = 0
    private var scaleY = ByteArray(0)
    private var scaleU = ByteArray(0)
    private var scaleV = ByteArray(0)
    /** 레이아웃 재조립 중 SurfaceTexture 파괴 방지. */
    @Volatile private var layoutRebuild = false
    /** Control 세로 줌 슬라이더(디지털 · Camera). 1…max. Osmo BLE 줌 아님. */
    @Volatile private var digitalZoom: Float = 1f
    /** 피사체 추적 줌 스케일용(읽기 전용). */
    val currentDigitalZoom: Float get() = digitalZoom
    private var zoomRatioRange: android.util.Range<Float>? = null
    /** 피사체 추적 프레임 훅(Image 닫기 전). */
    @Volatile var onTrackingFrame: ((Image, Int, Boolean) -> Unit)? = null
    /** API&lt;30 또는 ZOOM_RATIO 실패 시 SCALER_CROP_REGION용. */
    private var sensorActiveArray: Rect? = null

    /** NDI discovery용 — GC되지 않게 필드로 유지. */
    private val nsdManager: NsdManager =
        context.getSystemService(Context.NSD_SERVICE) as NsdManager
    private var nsdDiscovery: NsdManager.DiscoveryListener? = null

    /** Wi‑Fi 멀티캐스트 — Bonjour `_ndi._tcp` 필수. */
    private var multicastLock: WifiManager.MulticastLock? = null

    private var yBuf = ByteArray(0)
    private var uBuf = ByteArray(0)
    private var vBuf = ByteArray(0)
    private var rotY = ByteArray(0)
    private var rotY2 = ByteArray(0)
    private var rotU2 = ByteArray(0)
    private var rotV2 = ByteArray(0)
    /** rotate 출력 슬롯(이중 회전 시 덮어쓰기 방지). */
    private var rotOutAlt = false
    private var rotU = ByteArray(0)
    private var rotV = ByteArray(0)

    fun start(textureView: TextureView) {
        textureViewRef = textureView
        if (context.checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
            note = "카메라 권한 필요"
            notifyUi()
            return
        }
        stopCameraOnly()
        acquireMulticastAndBonjour()
        startSender()
        bindPreviewSurface(textureView)
    }

    /**
     * 회전·configChanges: Camera2/NDI 세션은 **유지**.
     * TextureView만 재배치하고 SurfaceTexture 파괴를 막는다.
     * (매 회전 stop→open 하면 Camera2 콜백 레이스로 프로세스가 죽음.)
     */
    fun beginLayoutRebuild() {
        layoutRebuild = true
    }

    fun endLayoutRebuild(textureView: TextureView) {
        textureViewRef = textureView
        layoutRebuild = false
        if (context.checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
            note = "카메라 권한 필요"
            notifyUi()
            return
        }
        // 카메라가 살아 있으면 변환만. 죽었을 때만 재연결.
        if (cameraDevice != null && session != null && textureView.isAvailable) {
            applyPreviewTransform(textureView, captureWidth, captureHeight)
            return
        }
        bindPreviewSurface(textureView)
    }

    /** @deprecated 호환용 — begin/endLayoutRebuild 사용. */
    fun pausePreviewForLayout() = beginLayoutRebuild()

    fun resumePreviewAfterLayout(textureView: TextureView) = endLayoutRebuild(textureView)

    private fun bindPreviewSurface(textureView: TextureView) {
        stopCameraOnly()
        val thread = HandlerThread(PhoneCamProto.NDI_QUEUE).also { it.start() }
        cameraThread = thread
        cameraHandler = Handler(thread.looper)

        textureView.surfaceTextureListener = object : TextureView.SurfaceTextureListener {
            override fun onSurfaceTextureAvailable(st: SurfaceTexture, w: Int, h: Int) {
                if (layoutRebuild) return
                openCamera(st)
            }
            override fun onSurfaceTextureSizeChanged(st: SurfaceTexture, w: Int, h: Int) {
                applyPreviewTransform(textureView, captureWidth, captureHeight)
            }
            override fun onSurfaceTextureDestroyed(st: SurfaceTexture): Boolean {
                // false = ST 유지. 같은 TextureView를 다시 붙일 때 Camera2 크래시 방지.
                if (layoutRebuild) return false
                // 정상 종료 경로에서도 ST를 뷰가 소유하게 둠(재시작 시 재사용).
                return false
            }
            override fun onSurfaceTextureUpdated(st: SurfaceTexture) {}
        }
        if (textureView.isAvailable) {
            val st = textureView.surfaceTexture
            if (st != null) openCamera(st)
        }
    }

    fun stop() {
        layoutRebuild = false
        stopCameraOnly()
        ndiExec.execute {
            if (NdiNative.loaded) NdiNative.nativeStop()
            sending = false
            note = "NDI/카메라 중지 · 제어/BLE와 무관"
            notifyUi()
        }
        releaseMulticastAndBonjour()
        resolutionText = null
        fpsText = null
        textureViewRef = null
    }

    /** 송출만 가로↔세로. 프리뷰(화면)는 건드리지 않음. */
    fun setSendPortrait(portrait: Boolean) {
        sendPortrait = portrait
        note = if (portrait) "NDI 송출 세로 · ${orientNote()}" else "NDI 송출 가로 · ${orientNote()}"
        notifyUi()
    }

    fun toggleSendOrientation() {
        setSendPortrait(!sendPortrait)
    }

    /**
     * NDI 송출 ON 유지. OFF 요청은 무시(Control 목록에서 아이폰/Wide 사라짐 방지).
     * REC/STOP는 [toggleLocalRecording] — 송출과 분리.
     */
    fun setNdiSending(on: Boolean) {
        if (on) {
            if (!sending) startSender()
        } else {
            if (!sending) startSender()
            note = "송출 OFF 무시 · 항상 ON"
            notifyUi()
        }
    }

    /** 갤러리 동영상 REC/STOP. NDI 송출은 유지. */
    fun toggleLocalRecording() {
        if (recording) stopLocalRecording() else startLocalRecording()
    }

    fun startLocalRecording() {
        if (recording) return
        if (!sending) startSender()
        try {
            val dir = context.getExternalFilesDir(android.os.Environment.DIRECTORY_MOVIES)
                ?: context.filesDir
            val file = java.io.File(dir, "RoninPhoneCam_${System.currentTimeMillis()}.mp4")
            val rec = if (Build.VERSION.SDK_INT >= 31) {
                android.media.MediaRecorder(context)
            } else {
                @Suppress("DEPRECATION")
                android.media.MediaRecorder()
            }
            rec.setVideoSource(android.media.MediaRecorder.VideoSource.SURFACE)
            rec.setOutputFormat(android.media.MediaRecorder.OutputFormat.MPEG_4)
            rec.setVideoEncoder(android.media.MediaRecorder.VideoEncoder.H264)
            rec.setVideoSize(1280, 720)
            rec.setVideoFrameRate(30)
            rec.setVideoEncodingBitRate(8_000_000)
            rec.setOutputFile(file.absolutePath)
            rec.prepare()
            mediaRecorder = rec
            recorderSurface = rec.surface
            recordFile = file
            restartSessionWithRecorder()
            rec.start()
            recording = true
            note = "REC · 저장 중 · 송출 유지"
            notifyUi()
        } catch (e: Exception) {
            releaseRecorder()
            note = "REC 실패 · ${e.message ?: "recorder"}"
            notifyUi()
        }
    }

    fun stopLocalRecording() {
        if (!recording) return
        try {
            mediaRecorder?.apply {
                stop()
                reset()
                release()
            }
        } catch (_: Exception) {
        }
        mediaRecorder = null
        recorderSurface = null
        val file = recordFile
        recordFile = null
        recording = false
        restartSessionWithRecorder()
        if (file != null && file.exists() && file.length() > 0) {
            try {
                val values = android.content.ContentValues().apply {
                    put(android.provider.MediaStore.Video.Media.DISPLAY_NAME, file.name)
                    put(android.provider.MediaStore.Video.Media.MIME_TYPE, "video/mp4")
                    if (Build.VERSION.SDK_INT >= 29) {
                        put(android.provider.MediaStore.Video.Media.RELATIVE_PATH, "Movies/RoninPhoneCam")
                        put(android.provider.MediaStore.Video.Media.IS_PENDING, 1)
                    }
                }
                val uri = context.contentResolver.insert(
                    android.provider.MediaStore.Video.Media.EXTERNAL_CONTENT_URI,
                    values,
                )
                if (uri != null) {
                    context.contentResolver.openOutputStream(uri)?.use { out ->
                        file.inputStream().use { it.copyTo(out) }
                    }
                    if (Build.VERSION.SDK_INT >= 29) {
                        values.clear()
                        values.put(android.provider.MediaStore.Video.Media.IS_PENDING, 0)
                        context.contentResolver.update(uri, values, null, null)
                    }
                    note = "REC 저장 · 갤러리 · 송출 유지"
                } else {
                    note = "REC 저장 · ${file.absolutePath}"
                }
            } catch (e: Exception) {
                note = "REC 저장 실패 · ${e.message ?: "gallery"}"
            }
            file.delete()
        } else {
            note = "REC 중지 · 송출 유지"
        }
        notifyUi()
    }

    private var mediaRecorder: android.media.MediaRecorder? = null
    private var recorderSurface: Surface? = null
    private var recordFile: java.io.File? = null

    private fun releaseRecorder() {
        try {
            mediaRecorder?.release()
        } catch (_: Exception) {
        }
        mediaRecorder = null
        recorderSurface = null
        recordFile = null
        recording = false
    }

    private fun restartSessionWithRecorder() {
        val cam = cameraDevice ?: return
        val w = captureWidth
        val h = captureHeight
        try {
            session?.close()
        } catch (_: Exception) {
        }
        session = null
        startSession(cam, w, h)
    }

    /** 미리보기 프레임 → 갤러리. BLE 셔터 아님. playSound=false면 조용한 행사. */
    fun captureStillToGallery(playSound: Boolean = true) {
        val tv = textureViewRef ?: run {
            note = "스틸 · 미리보기 없음"
            notifyUi()
            return
        }
        val bmp = try {
            tv.bitmap
        } catch (_: Exception) {
            null
        }
        if (bmp == null) {
            note = "스틸 · 프레임 없음"
            notifyUi()
            return
        }
        try {
            val name = "RoninPhoneCam_${System.currentTimeMillis()}.jpg"
            val values = android.content.ContentValues().apply {
                put(android.provider.MediaStore.Images.Media.DISPLAY_NAME, name)
                put(android.provider.MediaStore.Images.Media.MIME_TYPE, "image/jpeg")
            }
            val uri = context.contentResolver.insert(
                android.provider.MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                values,
            )
            if (uri != null) {
                // 셔터음: 설정·Control 플래그. 기본 ON.
                if (playSound) {
                    try {
                        android.media.MediaActionSound().play(android.media.MediaActionSound.SHUTTER_CLICK)
                    } catch (_: Exception) {
                    }
                }
                context.contentResolver.openOutputStream(uri)?.use { out ->
                    // 기본=최고품질(편집용). ProRes급 옵션은 설정 토글.
                    val q = if (editQuality) 100 else 92
                    bmp.compress(android.graphics.Bitmap.CompressFormat.JPEG, q, out)
                }
                note = "스틸 저장 · $name"
            } else {
                note = "스틸 저장 실패"
            }
        } catch (e: Exception) {
            note = "스틸 실패 · ${e.message}"
        }
        notifyUi()
    }

    /** 설정: 편집용 최고품질 JPEG(기본 true). */
    @Volatile var editQuality: Boolean =
        context.getSharedPreferences("phonecam", Context.MODE_PRIVATE)
            .getBoolean("[로닌컨트롤]_cam_edit_quality", true)
        set(value) {
            field = value
            context.getSharedPreferences("phonecam", Context.MODE_PRIVATE)
                .edit()
                .putBoolean("[로닌컨트롤]_cam_edit_quality", value)
                .apply()
        }

    /** 사용자 지정 이름 저장·적용. 빈 값이면 RoninPhoneCam-<id>. 광고명은 항상 RoninPhoneCam- 접두. */
    fun applyCustomNameFromDraft(): String {
        val trimmed = customNameDraft.trim()
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (trimmed.isEmpty()) {
            prefs.edit().remove(CUSTOM_NAME_KEY).apply()
            customNameDraft = ""
        } else {
            val safe = sanitize(trimmed)
            prefs.edit().putString(CUSTOM_NAME_KEY, safe).apply()
            customNameDraft = safe
        }
        val resolved = resolveSourceName(loadSavedCustomName(), deviceId)
        rebuildSender(resolved)
        return resolved
    }

    private fun rebuildSender(resolved: String) {
        sourceName = resolved
        ndiExec.execute {
            if (NdiNative.loaded) NdiNative.nativeStop()
            val okLib = NdiNative.loaded && NdiNative.nativeAvailable()
            if (!okLib) {
                sending = false
                note = "NDI 네이티브 로드 실패 · ${NdiNative.loadError ?: "미리보기만"}"
                notifyUi()
                return@execute
            }
            val started = NdiNative.nativeStart(sourceName)
            sending = started
            note = if (started) {
                "이름 적용 · $sourceName · ${orientNote()}"
            } else {
                "NDI sender 생성 실패 · $sourceName"
            }
            notifyUi()
        }
    }

    private fun startSender() {
        ndiExec.execute {
            val okLib = NdiNative.loaded && NdiNative.nativeAvailable()
            if (!okLib) {
                sending = false
                note = "NDI 네이티브 로드 실패 · ${NdiNative.loadError ?: "미리보기만"}"
                notifyUi()
                return@execute
            }
            val started = NdiNative.nativeStart(sourceName)
            sending = started
            note = if (started) {
                "NDI 송출 · $sourceName · ${orientNote()} · 같은LAN·Bonjour"
            } else {
                "NDI sender 생성 실패 · $sourceName"
            }
            notifyUi()
        }
    }

    private fun orientNote(): String {
        val w = captureWidth.coerceAtLeast(1)
        val h = captureHeight.coerceAtLeast(1)
        return if (sendPortrait) "세로${h}×${w}" else "가로${w}×${h}"
    }

    private fun acquireMulticastAndBonjour() {
        try {
            val wifi = context.applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
            val lock = wifi.createMulticastLock("ronin-phonecam-ndi").also {
                it.setReferenceCounted(false)
                it.acquire()
            }
            multicastLock = lock
        } catch (e: Exception) {
            note = "MulticastLock 실패 ${e.message}"
            notifyUi()
        }
        if (nsdDiscovery == null) {
            val listener = object : NsdManager.DiscoveryListener {
                override fun onStartDiscoveryFailed(serviceType: String?, errorCode: Int) {}
                override fun onStopDiscoveryFailed(serviceType: String?, errorCode: Int) {}
                override fun onDiscoveryStarted(serviceType: String?) {}
                override fun onDiscoveryStopped(serviceType: String?) {}
                override fun onServiceFound(serviceInfo: NsdServiceInfo?) {}
                override fun onServiceLost(serviceInfo: NsdServiceInfo?) {}
            }
            try {
                nsdManager.discoverServices("_ndi._tcp.", NsdManager.PROTOCOL_DNS_SD, listener)
                nsdDiscovery = listener
            } catch (_: Exception) {
            }
        }
    }

    private fun releaseMulticastAndBonjour() {
        nsdDiscovery?.let { listener ->
            try {
                nsdManager.stopServiceDiscovery(listener)
            } catch (_: Exception) {
            }
        }
        nsdDiscovery = null
        try {
            multicastLock?.takeIf { it.isHeld }?.release()
        } catch (_: Exception) {
        }
        multicastLock = null
    }

    private fun stopCameraOnly() {
        // 세션 → 디바이스 → ImageReader → Surface 순. 핸들러에서 닫아 레이스 축소.
        val handler = cameraHandler
        val thread = cameraThread
        val done = java.util.concurrent.CountDownLatch(1)
        val closer = Runnable {
            try {
                try {
                    session?.close()
                } catch (_: Exception) {
                }
                session = null
                try {
                    cameraDevice?.close()
                } catch (_: Exception) {
                }
                cameraDevice = null
                try {
                    imageReader?.close()
                } catch (_: Exception) {
                }
                imageReader = null
                try {
                    previewSurface?.release()
                } catch (_: Exception) {
                }
                previewSurface = null
            } finally {
                done.countDown()
            }
        }
        if (handler != null) {
            try {
                handler.removeCallbacksAndMessages(null)
                if (!handler.post(closer)) {
                    closer.run()
                } else {
                    done.await(500, java.util.concurrent.TimeUnit.MILLISECONDS)
                }
            } catch (_: Exception) {
                closer.run()
            }
        } else {
            closer.run()
        }
        try {
            thread?.quitSafely()
        } catch (_: Exception) {
        }
        cameraThread = null
        cameraHandler = null
    }

    private fun openCamera(st: SurfaceTexture) {
        val mgr = context.getSystemService(Context.CAMERA_SERVICE) as CameraManager
        val id = pickBackCamera(mgr) ?: run {
            note = "후면 카메라 없음"
            notifyUi()
            return
        }
        val chars = mgr.getCameraCharacteristics(id)
        sensorOrientation = chars.get(CameraCharacteristics.SENSOR_ORIENTATION) ?: 90
        sensorActiveArray = chars.get(CameraCharacteristics.SENSOR_INFO_ACTIVE_ARRAY_SIZE)
        if (Build.VERSION.SDK_INT >= 30) {
            zoomRatioRange = chars.get(CameraCharacteristics.CONTROL_ZOOM_RATIO_RANGE)
        }
        val map = chars.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
        // 센서는 가로 버퍼(기본 1920×1080)로 잡고, 세로는 송출 시 회전만.
        val size = pickPreferredLandscape(map?.getOutputSizes(ImageFormat.YUV_420_888))
        val w = size.width
        val h = size.height
        captureWidth = w
        captureHeight = h
        st.setDefaultBufferSize(w, h)
        previewSurface = Surface(st)
        textureViewRef?.let { applyPreviewTransform(it, w, h) }
        imageReader = ImageReader.newInstance(w, h, ImageFormat.YUV_420_888, 2).also { reader ->
            reader.setOnImageAvailableListener({ r ->
                val img = r.acquireLatestImage() ?: return@setOnImageAvailableListener
                try {
                    onFrame(img, w, h)
                } finally {
                    img.close()
                }
            }, cameraHandler)
        }
        try {
            mgr.openCamera(id, object : CameraDevice.StateCallback() {
                override fun onOpened(camera: CameraDevice) {
                    cameraDevice = camera
                    startSession(camera, w, h)
                }
                override fun onDisconnected(camera: CameraDevice) {
                    camera.close()
                    cameraDevice = null
                    note = "카메라 끊김"
                    notifyUi()
                }
                override fun onError(camera: CameraDevice, error: Int) {
                    camera.close()
                    cameraDevice = null
                    note = "카메라 오류 $error"
                    notifyUi()
                }
            }, cameraHandler)
        } catch (e: SecurityException) {
            note = "카메라 권한 거부"
            notifyUi()
        } catch (e: Exception) {
            note = "카메라 열기 실패 ${e.message}"
            notifyUi()
        }
    }

    /**
     * 기본 1920×1080. 없으면 16:9 중 1080p에 가장 가까운 값으로 기종별 축소/확대.
     */
    private fun pickPreferredLandscape(sizes: Array<Size>?): Size {
        if (sizes.isNullOrEmpty()) return Size(1920, 1080)
        sizes.firstOrNull { it.width == 1920 && it.height == 1080 }?.let { return it }
        val landscape = sizes.filter { it.width >= it.height }
        val prefer = landscape.filter {
            it.height in 720..2160 && it.width.toFloat() / it.height in 1.6f..1.9f
        }
        prefer.minByOrNull {
            kotlin.math.abs(it.width - 1920) + kotlin.math.abs(it.height - 1080)
        }?.let { return it }
        return landscape.minByOrNull {
            kotlin.math.abs(it.width - 1920) + kotlin.math.abs(it.height - 1080)
        }
            ?: sizes.minByOrNull {
                kotlin.math.abs(it.width - 1920) + kotlin.math.abs(it.height - 1080)
            }
            ?: Size(1920, 1080)
    }

    /** Control·TCP 디지털 줌(1…). Osmo BLE 줌 아님. ZOOM_RATIO → 실패 시 crop. */
    fun setDigitalZoom(factor: Float) {
        val range = zoomRatioRange
        val maxZ = range?.upper ?: 6f
        val minZ = range?.lower ?: 1f
        digitalZoom = factor.coerceIn(minZ, maxZ)
        val cam = cameraDevice ?: return
        val s = session ?: return
        try {
            val template = if (recorderSurface != null) CameraDevice.TEMPLATE_RECORD else CameraDevice.TEMPLATE_PREVIEW
            val req = cam.createCaptureRequest(template).apply {
                previewSurface?.let { addTarget(it) }
                imageReader?.surface?.let { addTarget(it) }
                recorderSurface?.let { addTarget(it) }
                set(CaptureRequest.CONTROL_MODE, CaptureRequest.CONTROL_MODE_AUTO)
                applyZoomToRequest(this)
            }.build()
            s.setRepeatingRequest(req, null, cameraHandler)
        } catch (_: Exception) {
        }
    }

    /** CaptureRequest에 디지털 줌 반영. */
    private fun applyZoomToRequest(builder: CaptureRequest.Builder) {
        val z = digitalZoom
        if (z <= 1.01f) {
            sensorActiveArray?.let { builder.set(CaptureRequest.SCALER_CROP_REGION, it) }
            return
        }
        var ratioOk = false
        if (Build.VERSION.SDK_INT >= 30) {
            try {
                builder.set(CaptureRequest.CONTROL_ZOOM_RATIO, z)
                ratioOk = true
            } catch (_: Exception) {
                ratioOk = false
            }
        }
        if (!ratioOk) {
            val full = sensorActiveArray ?: return
            val cx = full.centerX()
            val cy = full.centerY()
            val w = (full.width() / z).toInt().coerceAtLeast(2)
            val h = (full.height() / z).toInt().coerceAtLeast(2)
            builder.set(
                CaptureRequest.SCALER_CROP_REGION,
                Rect(cx - w / 2, cy - h / 2, cx + w / 2, cy + h / 2),
            )
        }
    }

    /**
     * 프리뷰 = 일반 카메라 앱(CameraX PreviewView TextureView 모드와 같은 식).
     *
     * Camera2가 SurfaceTexture에 붙이는 변환이 이미 센서 각도를 보정해
     * TextureView에는 「기기 기본 방향(세로) 기준으로 똑바로 선 영상」이 뷰 크기로 늘어나 그려진다.
     * 그래서 여기서 할 일은 세 가지뿐:
     *  1) 뷰 크기로 늘어난 것을 원래 비율(기본 방향 기준 W×H)로 되돌림
     *  2) 화면 회전(displayRotation)만큼 반대로 돌림 — 센서 각도는 다시 넣지 않음(넣으면 눕는다)
     *  3) 균등 배율로 화면을 채움(FILL · 축별 배율 금지)
     * 송출(sendPortrait)과 무관.
     */
    private fun applyPreviewTransform(tv: TextureView, bufW: Int, bufH: Int) {
        if (bufW <= 0 || bufH <= 0) return
        tv.post {
            noteDisplayRotation()
            val vw = tv.width.toFloat()
            val vh = tv.height.toFloat()
            if (vw <= 1f || vh <= 1f) return@post
            val m = previewMatrix(vw, vh, bufW, bufH, sensorOrientation, rotationToDegrees(displayRotation()))
            tv.scaleX = 1f
            tv.scaleY = 1f
            tv.setTransform(m)
        }
    }

    /** 미리보기와 같은 회전. 메인에서 찍은 값이 있으면 카메라 스레드도 그걸 씀. */
    private fun displayRotation(): Int = previewDisplayRotation ?: readDisplayRotation()

    private fun readDisplayRotation(): Int {
        return try {
            if (Build.VERSION.SDK_INT >= 30) {
                context.display?.rotation ?: Surface.ROTATION_0
            } else {
                @Suppress("DEPRECATION")
                (context.getSystemService(Context.WINDOW_SERVICE) as WindowManager)
                    .defaultDisplay.rotation
            }
        } catch (_: Exception) {
            Surface.ROTATION_0
        }
    }

    /** 메인 스레드. 미리보기 변환 직전에 화면 회전을 고정. */
    fun noteDisplayRotation() {
        previewDisplayRotation = readDisplayRotation()
    }

    /** 화면이 세로(0·180)인지. 송출 가로/세로를 기기와 맞출 때. */
    fun displayIsPortrait(): Boolean {
        val deg = rotationToDegrees(displayRotation())
        return deg % 180 == 0
    }

    private fun rotationToDegrees(rotation: Int): Int = when (rotation) {
        Surface.ROTATION_90 -> 90
        Surface.ROTATION_180 -> 180
        Surface.ROTATION_270 -> 270
        else -> 0
    }

    /** 레이아웃 후 호출 — 캡처 비율에 맞춰 변환 갱신. */
    fun refreshPreviewTransform() {
        noteDisplayRotation()
        val tv = textureViewRef ?: return
        applyPreviewTransform(tv, captureWidth, captureHeight)
    }

    private fun startSession(camera: CameraDevice, w: Int, h: Int) {
        val surfaces = listOfNotNull(previewSurface, imageReader?.surface, recorderSurface)
        camera.createCaptureSession(surfaces, object : CameraCaptureSession.StateCallback() {
            override fun onConfigured(s: CameraCaptureSession) {
                session = s
                try {
                    val template = if (recorderSurface != null) {
                        CameraDevice.TEMPLATE_RECORD
                    } else {
                        CameraDevice.TEMPLATE_PREVIEW
                    }
                    val req = camera.createCaptureRequest(template).apply {
                        previewSurface?.let { addTarget(it) }
                        imageReader?.surface?.let { addTarget(it) }
                        recorderSurface?.let { addTarget(it) }
                        set(CaptureRequest.CONTROL_MODE, CaptureRequest.CONTROL_MODE_AUTO)
                        applyZoomToRequest(this)
                    }.build()
                    s.setRepeatingRequest(req, null, cameraHandler)
                    resolutionText = sendLabel(w, h)
                    note = if (sending) {
                        "NDI 송출 $sourceName · ${orientNote()}"
                    } else if (NdiNative.loaded) {
                        "미리보기 ${w}x${h} · NDI 대기($sourceName)"
                    } else {
                        "미리보기 ${w}x${h} · NDI 미로드"
                    }
                    fpsWindowStart = System.currentTimeMillis()
                    frameCount = 0
                    notifyUi()
                } catch (e: Exception) {
                    note = "세션 실패 ${e.message}"
                    notifyUi()
                }
            }
            override fun onConfigureFailed(session: CameraCaptureSession) {
                note = "카메라 세션 구성 실패"
                notifyUi()
            }
        }, cameraHandler)
    }

    private fun sendLabel(capW: Int, capH: Int): String {
        return if (sendPortrait) {
            "${capH}x${capW}(회전자리 · 캡처 ${capW}x${capH})"
        } else {
            "${capW}x${capH}"
        }
    }

    private fun onFrame(image: Image, w: Int, h: Int) {
        frameCount++
        // 피사체 추적: 원본 Image(닫기 전). 호출측이 fps·부하 제한.
        if (frameCount % 2 == 0) {
            try {
                // 추적도 송출과 같이 화면 회전을 뺀 각도로 세움. 센서 각도만 쓰면 가로·거꾸로·누움에서 좌표가 화면과 어긋남.
                val trackDeg = uprightDeg(sensorOrientation, rotationToDegrees(displayRotation()))
                onTrackingFrame?.invoke(image, trackDeg, trackingPortrait(w, h, trackDeg))
            } catch (_: Exception) {
            }
        }
        val now = System.currentTimeMillis()
        if (now - fpsWindowStart >= 1000) {
            val sent = framesSent.getAndSet(0).toInt()
            val dropped = framesDropped.getAndSet(0).toInt()
            val cap = frameCount
            frameCount = 0
            fpsWindowStart = now
            evaluateSendAdapt(sent, dropped, cap)
            val tierLabel = when (sendTier) {
                1 -> "720p적응"
                2 -> "480p적응"
                else -> "1080p"
            }
            fpsText = "${cap}fps · NDI ${sent}/s · $tierLabel"
            resolutionText = sendLabel(w, h) + if (sendTier > 0) " →$tierLabel" else ""
            notifyUi()
        }
        if (!sending || !NdiNative.loaded) return
        if (!sendBusy.compareAndSet(false, true)) {
            framesDropped.incrementAndGet()
            return
        }
        try {
            val planes = image.planes
            if (planes.size < 3) {
                sendBusy.set(false)
                return
            }
            copyPlane(planes[0].buffer, planes[0].rowStride, w, h)
            copyChroma(planes[1], planes[2], w / 2, h / 2)
            // 송출만: 중력 기준 똑바로 + sendPortrait 가로/세로(프리뷰 Matrix와 분리).
            val sendDeg = uprightDeg(sensorOrientation, rotationToDegrees(displayRotation()))
            val wantPortrait = sendPortrait
            val tier = sendTier
            val y = yBuf
            val u = uBuf
            val v = vBuf
            ndiExec.execute {
                try {
                    var oriented = orientI420ForSend(y, u, v, w, h, sendDeg, wantPortrait)
                    oriented = downscaleI420ForTier(oriented, tier)
                    NdiNative.nativeSendI420(
                        oriented.width, oriented.height,
                        oriented.y, oriented.width,
                        oriented.u, oriented.width / 2,
                        oriented.v, oriented.width / 2,
                        30000, 1001,
                    )
                    framesSent.incrementAndGet()
                } finally {
                    sendBusy.set(false)
                }
            }
        } catch (_: Exception) {
            sendBusy.set(false)
        }
    }

    /** 송출 FPS·드롭으로 단계 조절. 기본 720p, 나쁘면 바로 480, 좋아지면 천천히 복귀. */
    private fun evaluateSendAdapt(sent: Int, dropped: Int, captured: Int) {
        if (!sending) {
            sendTier = 1
            adaptBadStreak = 0
            adaptGoodStreak = 0
            return
        }
        val congested = sent < 22 || (captured > 0 && dropped * 3 >= captured)
        val healthy = sent >= 26 && dropped == 0
        if (congested) {
            adaptBadStreak++
            adaptGoodStreak = 0
            if (adaptBadStreak >= 1 && sendTier < 2) {
                sendTier++
                adaptBadStreak = 0
                note = "NDI 적응 ↓${tierName(sendTier)} · 끊김방지"
            }
        } else if (healthy) {
            adaptGoodStreak++
            adaptBadStreak = 0
            if (adaptGoodStreak >= 8 && sendTier > 0) {
                sendTier--
                adaptGoodStreak = 0
                note = "NDI 적응 ↑${tierName(sendTier)}"
            }
        } else {
            adaptBadStreak = 0
            adaptGoodStreak = 0
        }
    }

    private fun tierName(tier: Int): String = when (tier) {
        1 -> "720p"
        2 -> "480p"
        else -> "1080p"
    }

    /** 긴 변 상한: 1080p=1920 · 720p=1280 · 480p=854. 이미 작으면 그대로. */
    private fun tierMaxLong(tier: Int): Int = when (tier) {
        1 -> 1280
        2 -> 854
        else -> 1920
    }

    private fun downscaleI420ForTier(src: OrientedI420, tier: Int): OrientedI420 {
        if (tier <= 0) return src
        val maxLong = tierMaxLong(tier)
        val longEdge = maxOf(src.width, src.height)
        if (longEdge <= maxLong) return src
        val scale = maxLong.toFloat() / longEdge.toFloat()
        var nw = ((src.width * scale).toInt() / 2) * 2
        var nh = ((src.height * scale).toInt() / 2) * 2
        nw = nw.coerceAtLeast(2)
        nh = nh.coerceAtLeast(2)
        return scaleI420Nearest(src, nw, nh)
    }

    /** I420 최근접 축소(송출 전용 · 프리뷰 무관). */
    private fun scaleI420Nearest(src: OrientedI420, nw: Int, nh: Int): OrientedI420 {
        val needY = nw * nh
        val needUv = (nw / 2) * (nh / 2)
        if (scaleY.size < needY) scaleY = ByteArray(needY)
        if (scaleU.size < needUv) scaleU = ByteArray(needUv)
        if (scaleV.size < needUv) scaleV = ByteArray(needUv)
        val sw = src.width
        val sh = src.height
        for (y in 0 until nh) {
            val sy = (y * sh) / nh
            val dstRow = y * nw
            val srcRow = sy * sw
            for (x in 0 until nw) {
                val sx = (x * sw) / nw
                scaleY[dstRow + x] = src.y[srcRow + sx]
            }
        }
        val suw = sw / 2
        val suh = sh / 2
        val duw = nw / 2
        val duh = nh / 2
        for (y in 0 until duh) {
            val sy = (y * suh) / duh
            val dstRow = y * duw
            val srcRow = sy * suw
            for (x in 0 until duw) {
                val sx = (x * suw) / duw
                val si = srcRow + sx
                scaleU[dstRow + x] = src.u[si]
                scaleV[dstRow + x] = src.v[si]
            }
        }
        return OrientedI420(scaleY, scaleU, scaleV, nw, nh)
    }

    private data class OrientedI420(
        val y: ByteArray,
        val u: ByteArray,
        val v: ByteArray,
        val width: Int,
        val height: Int,
    )

    /**
     * 1) uprightDeg(0/90/180/270)로 기기 기준으로 세움
     * 2) wantPortrait와 세로/가로가 안 맞으면 +90
     */
    private fun orientI420ForSend(
        y: ByteArray,
        u: ByteArray,
        v: ByteArray,
        w: Int,
        h: Int,
        uprightDeg: Int,
        wantPortrait: Boolean,
    ): OrientedI420 {
        var cy = y
        var cu = u
        var cv = v
        var cw = w
        var ch = h
        val step1 = ((uprightDeg % 360) + 360) % 360
        if (step1 != 0) {
            val r = rotateI420(cy, cu, cv, cw, ch, step1)
            cy = r.y; cu = r.u; cv = r.v; cw = r.width; ch = r.height
        }
        val isPortrait = ch > cw
        if (wantPortrait != isPortrait) {
            val r = rotateI420(cy, cu, cv, cw, ch, 90)
            cy = r.y; cu = r.u; cv = r.v; cw = r.width; ch = r.height
        }
        return OrientedI420(cy, cu, cv, cw, ch)
    }

    /** I420를 degrees(90/180/270) 회전. 이중 호출 시 출력 버퍼를 번갈아 씀. */
    private fun rotateI420(
        y: ByteArray,
        u: ByteArray,
        v: ByteArray,
        w: Int,
        h: Int,
        degrees: Int,
    ): OrientedI420 {
        val d = ((degrees % 360) + 360) % 360
        if (d == 0) return OrientedI420(y, u, v, w, h)
        rotOutAlt = !rotOutAlt
        val needY = w * h
        val needUv = (w / 2) * (h / 2)
        val outY: ByteArray
        val outU: ByteArray
        val outV: ByteArray
        if (rotOutAlt) {
            if (rotY.size < needY) rotY = ByteArray(needY)
            if (rotU.size < needUv) rotU = ByteArray(needUv)
            if (rotV.size < needUv) rotV = ByteArray(needUv)
            outY = rotY; outU = rotU; outV = rotV
        } else {
            if (rotY2.size < needY) rotY2 = ByteArray(needY)
            if (rotU2.size < needUv) rotU2 = ByteArray(needUv)
            if (rotV2.size < needUv) rotV2 = ByteArray(needUv)
            outY = rotY2; outU = rotU2; outV = rotV2
        }
        if (d == 180) {
            for (i in 0 until needY) outY[needY - 1 - i] = y[i]
            for (i in 0 until needUv) {
                outU[needUv - 1 - i] = u[i]
                outV[needUv - 1 - i] = v[i]
            }
            return OrientedI420(outY, outU, outV, w, h)
        }
        val cw90 = d == 90
        val nw = h
        val nh = w
        for (row in 0 until h) {
            for (col in 0 until w) {
                val src = row * w + col
                val dst = if (cw90) {
                    col * nw + (h - 1 - row)
                } else {
                    (w - 1 - col) * nw + row
                }
                outY[dst] = y[src]
            }
        }
        val uw = w / 2
        val uh = h / 2
        val nuw = uh
        for (row in 0 until uh) {
            for (col in 0 until uw) {
                val src = row * uw + col
                val dst = if (cw90) {
                    col * nuw + (uh - 1 - row)
                } else {
                    (uw - 1 - col) * nuw + row
                }
                outU[dst] = u[src]
                outV[dst] = v[src]
            }
        }
        return OrientedI420(outY, outU, outV, nw, nh)
    }

    private fun copyPlane(buf: ByteBuffer, rowStride: Int, width: Int, height: Int) {
        val need = width * height
        if (yBuf.size < need) yBuf = ByteArray(need)
        var dst = 0
        val row = ByteArray(rowStride)
        val dup = buf.duplicate()
        for (r in 0 until height) {
            dup.position(r * rowStride)
            val toRead = minOf(rowStride, dup.remaining())
            dup.get(row, 0, toRead)
            System.arraycopy(row, 0, yBuf, dst, width)
            dst += width
        }
    }

    private fun copyChroma(uPlane: Image.Plane, vPlane: Image.Plane, width: Int, height: Int) {
        val need = width * height
        if (uBuf.size < need) uBuf = ByteArray(need)
        if (vBuf.size < need) vBuf = ByteArray(need)
        extractChroma(uPlane, uBuf, width, height)
        extractChroma(vPlane, vBuf, width, height)
    }

    private fun extractChroma(plane: Image.Plane, out: ByteArray, width: Int, height: Int) {
        val buf = plane.buffer.duplicate()
        val rowStride = plane.rowStride
        val pixelStride = plane.pixelStride
        var dst = 0
        if (pixelStride == 1) {
            for (r in 0 until height) {
                buf.position(r * rowStride)
                val toRead = minOf(width, buf.remaining())
                buf.get(out, dst, toRead)
                dst += width
            }
        } else {
            val row = ByteArray(rowStride.coerceAtLeast(width * pixelStride))
            for (r in 0 until height) {
                buf.position(r * rowStride)
                val toRead = minOf(row.size, buf.remaining())
                buf.get(row, 0, toRead)
                var c = 0
                while (c < width) {
                    out[dst++] = row[c * pixelStride]
                    c++
                }
            }
        }
    }

    private fun pickBackCamera(mgr: CameraManager): String? {
        for (id in mgr.cameraIdList) {
            val facing = mgr.getCameraCharacteristics(id)
                .get(CameraCharacteristics.LENS_FACING)
            if (facing == CameraCharacteristics.LENS_FACING_BACK) return id
        }
        return mgr.cameraIdList.firstOrNull()
    }

    private fun loadSavedCustomName(): String? {
        val v = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getString(CUSTOM_NAME_KEY, null)
            ?.trim()
        return if (v.isNullOrEmpty()) null else v
    }

    private fun notifyUi() {
        Handler(context.mainLooper).post { onChange?.invoke() }
    }

    companion object {
        const val PREFS = "ndi_mobile_camera"
        /** iOS와 동일 키 — 커스텀 NDI 이름 유지. */
        const val CUSTOM_NAME_KEY = "[로닌컨트롤]_ndi_cam_custom_name"
        const val SOURCE_PREFIX = "RoninPhoneCam"

        /**
         * TextureView용 미리보기 Matrix. [sensorDeg]는 기본 방향 기준 영상 크기를 정할 때만 쓴다.
         * [displayDeg] = 화면 회전(0/90/180/270).
         */
        fun previewMatrix(
            vw: Float,
            vh: Float,
            bufW: Int,
            bufH: Int,
            sensorDeg: Int,
            displayDeg: Int,
        ): Matrix {
            val sensorSwap = sensorDeg % 180 != 0
            val natW = if (sensorSwap) bufH.toFloat() else bufW.toFloat()
            val natH = if (sensorSwap) bufW.toFloat() else bufH.toFloat()
            val displaySwap = displayDeg % 180 != 0
            val shownW = if (displaySwap) natH else natW
            val shownH = if (displaySwap) natW else natH
            val fill = maxOf(vw / shownW, vh / shownH)
            return Matrix().apply {
                postScale(natW / vw, natH / vh)
                postTranslate(-natW / 2f, -natH / 2f)
                postRotate(-displayDeg.toFloat())
                postScale(fill, fill)
                postTranslate(vw / 2f, vh / 2f)
            }
        }

        /**
         * NDI 광고 이름.
         * - 항상 `RoninPhoneCam-` 접두(PTZ 오인 방지)
         * - 커스텀이 있어도 **deviceId를 끝에 붙임** — 와이드·갤럭시가 같은 저장명이면
         *   NDI/mDNS/칸 라벨이 충돌해 화면·Osmo가 한쪽으로 붙는 원인.
         */
        fun resolveSourceName(custom: String?, deviceId: String): String {
            val id = deviceId.trim().ifEmpty { "cam" }
            if (custom.isNullOrEmpty()) return "$SOURCE_PREFIX-$id"
            val body = stripSourcePrefix(sanitize(custom))
            if (body.isEmpty()) return "$SOURCE_PREFIX-$id"
            // 이미 …-deviceId 이면 중복 금지.
            if (body.equals(id, ignoreCase = true) ||
                body.endsWith("-$id", ignoreCase = true)
            ) {
                return "$SOURCE_PREFIX-$body".take(64)
            }
            return "$SOURCE_PREFIX-$body-$id".take(64)
        }

        /** 이미 붙은 RoninPhoneCam 접두·구분자를 걷어 중복을 막는다. */
        fun stripSourcePrefix(raw: String): String {
            var t = raw.trim()
            val p = SOURCE_PREFIX.lowercase()
            while (t.lowercase().startsWith(p)) {
                t = t.drop(SOURCE_PREFIX.length).trimStart('-', ' ', '_')
            }
            return t.trim()
        }

        /**
         * UI 표시용 이름 = **저장 이름만**.
         * `RoninPhoneCam-` · LOCALHOST · IP · 괄호 호스트는 보이지 않게.
         * 검색·매칭·수신은 전체 NDI 이름을 그대로 쓴다.
         */
        /** 송출·추적 공통. 센서 각도에서 화면 회전을 빼 기기 기준으로 세움. 미리보기 Matrix는 이 값을 쓰지 않음. */
        fun uprightDeg(sensorOrientation: Int, displayDeg: Int): Int =
            (sensorOrientation - displayDeg + 360) % 360

        /** 세운 뒤 세로인지. 90/270이면 가로·세로가 바뀜. */
        fun trackingPortrait(bufW: Int, bufH: Int, uprightDeg: Int): Boolean {
            val swap = uprightDeg % 180 != 0
            val uw = if (swap) bufH else bufW
            val uh = if (swap) bufW else bufH
            return uh > uw
        }

        fun displayLabel(fromNdiName: String, limit: Int = 24): String {
            val t = fromNdiName.trim()
            if (t.isEmpty()) return "카메라"
            val parts = mutableListOf<String>()
            val open = t.indexOf('(')
            val close = t.lastIndexOf(')')
            if (open >= 0 && close > open) {
                val before = t.substring(0, open).trim()
                val inner = t.substring(open + 1, close).trim()
                if (before.isNotEmpty()) parts.add(before)
                if (inner.isNotEmpty()) parts.add(inner)
            }
            parts.add(t)
            fun usable(s: String): String? {
                var body = stripSourcePrefix(s).trim()
                val o = body.indexOf('(')
                val c = body.lastIndexOf(')')
                if (o >= 0 && c > o) {
                    val head = body.substring(0, o).trim()
                    if (head.isNotEmpty()) body = head
                }
                if (body.isEmpty() || isJunkHostLabel(body)) return null
                val lower = body.lowercase()
                if (lower.contains("roninphonecam") || lower.contains("localhost")) return null
                if (lower.startsWith("ronin")) return null
                return body.take(limit)
            }
            for (c in parts) {
                val lower = c.lowercase()
                if (lower.contains("roninphonecam") || lower.startsWith("phonecam")) {
                    usable(c)?.let { return it }
                }
            }
            for (c in parts.sortedBy { it.length }) {
                usable(c)?.let { return it }
            }
            return "카메라"
        }

        /** LOCALHOST · IP 등 UI 이름 금지. */
        fun isJunkHostLabel(raw: String): Boolean {
            val h = raw.trim().lowercase()
            if (h.isEmpty()) return true
            if (h.contains("localhost")) return true
            if (h.contains("127.0.0.1") || h == "::1") return true
            if (h.matches(Regex("""^\d{1,3}(\.\d{1,3}){3}(:\d+)?$"""))) return true
            return false
        }

        fun sanitize(raw: String): String {
            val cleaned = raw.trim().replace(Regex("[\\r\\n\\t]"), " ")
            return cleaned.take(64).ifEmpty { SOURCE_PREFIX }
        }
    }
}
