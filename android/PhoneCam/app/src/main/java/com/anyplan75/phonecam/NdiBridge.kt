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
import android.media.Image
import android.media.ImageReader
import android.net.nsd.NsdManager
import android.os.Handler
import android.os.HandlerThread
import android.view.Surface
import android.view.TextureView
import java.nio.ByteBuffer
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/**
 * 카메라 미리보기 + NDI 송출.
 * 제어/BLE Write와 큐·스레드 분리(`ronin.phonecam.ndi`).
 * docs: Android는 NsdManager 인스턴스 유지 필요.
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
    private val sendBusy = AtomicBoolean(false)

    /** NDI discovery용 — GC되지 않게 필드로 유지. */
    @Suppress("unused")
    private val nsdManager: NsdManager =
        context.getSystemService(Context.NSD_SERVICE) as NsdManager

    private var yBuf = ByteArray(0)
    private var uBuf = ByteArray(0)
    private var vBuf = ByteArray(0)

    fun start(textureView: TextureView) {
        if (context.checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
            note = "카메라 권한 필요"
            notifyUi()
            return
        }
        stopCameraOnly()
        ndiExec.execute {
            val okLib = NdiNative.loaded && NdiNative.nativeAvailable()
            if (!okLib) {
                note = "NDI 네이티브 로드 실패 · 미리보기만"
                notifyUi()
            } else {
                val started = NdiNative.nativeStart(sourceName)
                sending = started
                note = if (started) "NDI 송출 시작 · $sourceName" else "NDI sender 생성 실패"
                notifyUi()
            }
        }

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
        ndiExec.execute {
            if (NdiNative.loaded) NdiNative.nativeStop()
            sending = false
            note = "NDI/카메라 중지 · 제어/BLE와 무관"
            notifyUi()
        }
        resolutionText = null
        fpsText = null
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
                    if (sending) {
                        note = "NDI 송출 $sourceName · ${w}x${h}"
                    } else {
                        note = "미리보기 ${w}x${h} · NDI ${if (NdiNative.loaded) "대기" else "미로드"}"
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

    private fun onFrame(image: Image, w: Int, h: Int) {
        frameCount++
        val now = System.currentTimeMillis()
        if (now - fpsWindowStart >= 1000) {
            fpsText = "${frameCount}fps"
            frameCount = 0
            fpsWindowStart = now
            resolutionText = "${w}x${h}"
            notifyUi()
        }
        if (!sending || !NdiNative.loaded) return
        if (!sendBusy.compareAndSet(false, true)) return
        try {
            val planes = image.planes
            if (planes.size < 3) return
            val yPlane = planes[0]
            val uPlane = planes[1]
            val vPlane = planes[2]
            copyPlane(yPlane.buffer, yPlane.rowStride, w, h, needY = true)
            // chroma: half res. pixelStride may be 2 (interleaved)
            copyChroma(uPlane, vPlane, w / 2, h / 2)
            val y = yBuf
            val u = uBuf
            val v = vBuf
            ndiExec.execute {
                try {
                    NdiNative.nativeSendI420(
                        w, h,
                        y, w,
                        u, w / 2,
                        v, w / 2,
                        30000, 1001,
                    )
                } finally {
                    sendBusy.set(false)
                }
            }
        } catch (_: Exception) {
            sendBusy.set(false)
        }
    }

    private fun copyPlane(buf: ByteBuffer, rowStride: Int, width: Int, height: Int, needY: Boolean) {
        val need = width * height
        if (yBuf.size < need) yBuf = ByteArray(need)
        var dst = 0
        val row = ByteArray(rowStride)
        for (r in 0 until height) {
            buf.position(r * rowStride)
            val toRead = minOf(rowStride, buf.remaining())
            buf.get(row, 0, toRead)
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
                buf.get(out, dst, width)
                dst += width
            }
        } else {
            val row = ByteArray(rowStride)
            for (r in 0 until height) {
                buf.position(r * rowStride)
                val toRead = minOf(rowStride, buf.remaining())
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

    private fun notifyUi() {
        Handler(context.mainLooper).post { onChange?.invoke() }
    }
}
