package com.anyplan75.ndimobilecontrol

import android.graphics.Bitmap

/**
 * Control용 NDI Find·Recv JNI.
 * 구도 미리보기만 — bandwidth_lowest. 송출(PhoneCam)과 큐·소켓 분리.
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
            System.loadLibrary("ndimobilecontrol_ndi")
            true
        } catch (e: UnsatisfiedLinkError) {
            loadError = e.message
            false
        }
    }

    external fun nativeAvailable(): Boolean
    external fun nativeFindSources(waitMs: Int): Array<String>
    external fun nativeRecvCreate(recvName: String, previewLow: Boolean): Long
    external fun nativeRecvDestroy(handle: Long)
    external fun nativeRecvConnect(handle: Long, nameContains: String, waitMs: Int): Boolean
    external fun nativeRecvCaptureBitmap(handle: Long, timeoutMs: Int): Bitmap?
}
