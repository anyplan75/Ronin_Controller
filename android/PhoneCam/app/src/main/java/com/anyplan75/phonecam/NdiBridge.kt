package com.anyplan75.phonecam

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.ImageFormat
import android.graphics.SurfaceTexture
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CaptureRequest
import android.media.ImageReader
import android.os.Handler
import android.os.HandlerThread
import android.view.Surface
import android.view.TextureView
import java.util.concurrent.Executors

/**
 * 카메라 미리보기 + NDI 송출 브릿지.
 * 제어/BLE Write와 큐·스레드 분리(`ronin.phonecam.ndi`).
 * Android NDI SDK(.so)가 jniLibs에 있으면 로드·송출, 없으면 카메라만 유지.
 */
class NdiBridge(
    private val context: Context,
    deviceId: String,
) {
    val sourceName: String = "RoninPhoneCam-$deviceId"
    @Volatile var sending: Boolean = false
        private set
    @Volatile var note: String = "NDI 준비"
        private set
    @Volatile var resolutionText: String? = null
        private set
    @Volatile var fpsText: String? = null
        private set
    @Volatile var onChange: (() -> Unit)? = null

    private val ndiExec = Executors.newSingleThreadExecutor { r ->
        Thread(r, PhoneCamProto.NDI_QUEUE).apply { isDaemon = true }
    }
    private var cameraThread: HandlerThread? = null
    private var cameraHandler: Handler? = null
    private var cameraDevice: CameraDevice? = null
    private var session: CameraCaptureSession? = null
    private var imageReader: ImageReader? = null
    private var previewSurface: Surface? = null
    private var frameCount = 0
    private var fpsWindowStart = 0L
    private var sdkLoaded = false

    init {
        ndiExec.execute {
            sdkLoaded = tryLoadNdiSdk()
            note = if (sdkLoaded) {
                "NDI SDK 로드 · $sourceName"
            } else {
                "카메라 미리보기 ON · NDI SDK 없음(jniLibs/libndi.so) · $sourceName"
            }
            notifyUi()
        }
    }

    fun start(textureView: TextureView) {
        if (context.checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
            note = "카메라 권한 필요"
            notifyUi()
            return
        }
        stopCameraOnly()
        val thread = HandlerThread(PhoneCamProto.NDI_QUEUE).also { it.start() }
        cameraThread = thread
        cameraHandler = Handler(thread.looper)

        if (textureView.isAvailable) {
            openCamera(textureView.surfaceTexture!!)
        } else {
            textureView.surfaceTextureListener = object : TextureView.SurfaceTextureListener {
                override fun onSurfaceTextureAvailable(st: SurfaceTexture, w: Int, h: Int) {
                    openCamera(st)
                }
                override fun onSurfaceTextureSizeChanged(st: SurfaceTexture, w: Int, h: Int) {}
                override fun onSurfaceTextureDestroyed(st: SurfaceTexture): Boolean = true
                override fun onSurfaceTextureUpdated(st: SurfaceTexture) {}
            }
        }
    }

    fun stop() {
        stopCameraOnly()
        sending = false
        resolutionText = null
        fpsText = null
        note = "NDI/카메라 중지 · 제어/BLE와 무관"
        notifyUi()
    }

    private fun stopCameraOnly() {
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
        imageReader?.close()
        imageReader = null
        previewSurface?.release()
        previewSurface = null
        cameraThread?.quitSafely()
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
        val map = mgr.getCameraCharacteristics(id)
            .get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
        val size = map?.getOutputSizes(SurfaceTexture::class.java)
            ?.firstOrNull { it.width <= 1280 }
            ?: map?.getOutputSizes(SurfaceTexture::class.java)?.firstOrNull()
        val w = size?.width ?: 1280
        val h = size?.height ?: 720
        st.setDefaultBufferSize(w, h)
        previewSurface = Surface(st)
        imageReader = ImageReader.newInstance(w, h, ImageFormat.YUV_420_888, 2).also { reader ->
            reader.setOnImageAvailableListener({ r ->
                val img = r.acquireLatestImage() ?: return@setOnImageAvailableListener
                try {
                    onFrame(w, h)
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

    private fun startSession(camera: CameraDevice, w: Int, h: Int) {
        val surfaces = listOfNotNull(previewSurface, imageReader?.surface)
        camera.createCaptureSession(surfaces, object : CameraCaptureSession.StateCallback() {
            override fun onConfigured(s: CameraCaptureSession) {
                session = s
                try {
                    val req = camera.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW).apply {
                        previewSurface?.let { addTarget(it) }
                        imageReader?.surface?.let { addTarget(it) }
                        set(CaptureRequest.CONTROL_MODE, CaptureRequest.CONTROL_MODE_AUTO)
                    }.build()
                    s.setRepeatingRequest(req, null, cameraHandler)
                    resolutionText = "${w}x${h}"
                    sending = sdkLoaded
                    note = if (sdkLoaded) {
                        "NDI 송출 $sourceName · ${w}x${h}"
                    } else {
                        "미리보기 ${w}x${h} · NDI SDK 없음 · 이름 $sourceName"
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

    private fun onFrame(w: Int, h: Int) {
        frameCount++
        val now = System.currentTimeMillis()
        if (now - fpsWindowStart >= 1000) {
            fpsText = "${frameCount}fps"
            frameCount = 0
            fpsWindowStart = now
            resolutionText = "${w}x${h}"
            notifyUi()
        }
    }

    private fun tryLoadNdiSdk(): Boolean {
        return try {
            System.loadLibrary("ndi")
            true
        } catch (_: UnsatisfiedLinkError) {
            try {
                System.loadLibrary("ndi_android")
                true
            } catch (_: UnsatisfiedLinkError) {
                false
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

    private fun notifyUi() {
        Handler(context.mainLooper).post { onChange?.invoke() }
    }
}
