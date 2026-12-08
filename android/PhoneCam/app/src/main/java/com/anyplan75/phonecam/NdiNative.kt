package com.anyplan75.phonecam

/**
 * NDI C API JNI. 제어/BLE 큐와 분리된 `phonecam_ndi` 네이티브 라이브러리.
 * 로드 순서: c++_shared → ndi → phonecam_ndi (DT_NEEDED만으로 부족한 기기 대비).
 */
object NdiNative {
    @Volatile
    var loaded: Boolean = false
        private set

    @Volatile
    var loadError: String? = null
        private set

    init {
        loaded = try {
            System.loadLibrary("c++_shared")
            System.loadLibrary("ndi")
            System.loadLibrary("phonecam_ndi")
            true
        } catch (e: UnsatisfiedLinkError) {
            loadError = e.message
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
