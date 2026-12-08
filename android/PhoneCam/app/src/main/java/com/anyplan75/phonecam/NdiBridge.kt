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
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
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
 *
 * Android에서 NDI Bonjour(`_ndi._tcp`)가 보이려면:
 * - WifiMulticastLock 유지 (없으면 mDNS 드롭)
 * - NsdManager 인스턴스·`_ndi._tcp` discovery 유지
 * - 소스 이름 `RoninPhoneCam-<id>` · 같은 LAN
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
    private val framesSent = java.util.concurrent.atomic.AtomicLong(0)

    /** NDI discovery용 — GC되지 않게 필드로 유지. */
    private val nsdManager: NsdManager =
        context.getSystemService(Context.NSD_SERVICE) as NsdManager
    private var nsdDiscovery: NsdManager.DiscoveryListener? = null

    /** Wi‑Fi 멀티캐스트 — Bonjour `_ndi._tcp` 필수. */
    private var multicastLock: WifiManager.MulticastLock? = null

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
        acquireMulticastAndBonjour()

        // NDI sender를 카메라보다 먼저 — 수신기에 이름이 먼저 뜨도록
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
                "NDI 송출 · $sourceName · 같은LAN·Bonjour"
            } else {
                "NDI sender 생성 실패 · $sourceName"
            }
            notifyUi()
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
        releaseMulticastAndBonjour()
        resolutionText = null
        fpsText = null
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
        // SDK Bonjour와 별도로 NsdManager discovery를 켜 스택을 깨움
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
                    note = if (sending) {
                        "NDI 송출 $sourceName · ${w}x${h}"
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

    private fun onFrame(image: Image, w: Int, h: Int) {
        frameCount++
        val now = System.currentTimeMillis()
        if (now - fpsWindowStart >= 1000) {
            val sent = framesSent.getAndSet(0)
            fpsText = "${frameCount}fps · NDI ${sent}/s"
            frameCount = 0
            fpsWindowStart = now
            resolutionText = "${w}x${h}"
            notifyUi()
        }
        if (!sending || !NdiNative.loaded) return
        if (!sendBusy.compareAndSet(false, true)) return
        try {
            val planes = image.planes
            if (planes.size < 3) {
                sendBusy.set(false)
                return
            }
            val yPlane = planes[0]
            val uPlane = planes[1]
            val vPlane = planes[2]
            copyPlane(yPlane.buffer, yPlane.rowStride, w, h)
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
                    framesSent.incrementAndGet()
                } finally {
                    sendBusy.set(false)
                }
            }
        } catch (_: Exception) {
            sendBusy.set(false)
        }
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

    private fun notifyUi() {
        Handler(context.mainLooper).post { onChange?.invoke() }
    }
}
