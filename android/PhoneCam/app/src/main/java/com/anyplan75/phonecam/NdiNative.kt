package com.anyplan75.phonecam

/**
 * NDI C API JNI. 제어/BLE 큐와 분리된 `phonecam_ndi` 네이티브 라이브러리.
 */
object NdiNative {
    @Volatile
    var loaded: Boolean = false
        private set

    init {
        loaded = try {
            System.loadLibrary("phonecam_ndi")
            true
        } catch (e: UnsatisfiedLinkError) {
            false
        }
    }

    external fun nativeAvailable(): Boolean
    external fun nativeStart(name: String): Boolean
    external fun nativeStop()
    external fun nativeSendI420(
        width: Int,
        height: Int,
        y: ByteArray,
        yStride: Int,
        u: ByteArray,
        uStride: Int,
        v: ByteArray,
        vStride: Int,
        fpsN: Int,
        fpsD: Int,
    )
}
