package com.anyplan75.phonecam

import java.nio.ByteBuffer

/** 카메라 YUV_420_888의 한 면을 줄 간격·점 간격 없이 빈틈없는 배열로 옮긴다. */
object I420Planes {
    /**
     * @param reuse 크기가 충분하면 다시 쓰는 배열
     * @return 채운 배열([reuse] 또는 새 배열)
     */
    fun pack(
        src: ByteBuffer,
        rowStride: Int,
        pixelStride: Int,
        width: Int,
        height: Int,
        reuse: ByteArray,
    ): ByteArray {
        val need = width * height
        val out = if (reuse.size >= need) reuse else ByteArray(need)
        val buf = src.duplicate()
        var dst = 0
        if (pixelStride == 1) {
            for (r in 0 until height) {
                buf.position(r * rowStride)
                buf.get(out, dst, minOf(width, buf.remaining()))
                dst += width
            }
            return out
        }
        // 마지막 줄은 버퍼가 rowStride보다 짧게 끝날 수 있어 실제로 쓰는 길이만 읽는다.
        val used = (width - 1) * pixelStride + 1
        val row = ByteArray(used)
        for (r in 0 until height) {
            buf.position(r * rowStride)
            buf.get(row, 0, minOf(used, buf.remaining()))
            var s = 0
            for (c in 0 until width) {
                out[dst++] = row[s]
                s += pixelStride
            }
        }
        return out
    }

    /** 빈틈없는 Y·U·V → NV21(Y 다음 V·U 번갈아). */
    fun nv21(y: ByteArray, u: ByteArray, v: ByteArray, width: Int, height: Int): ByteArray {
        val ySize = width * height
        val out = y.copyOf(ySize + ySize / 2)
        var dst = ySize
        for (i in 0 until (width / 2) * (height / 2)) {
            out[dst++] = v[i]
            out[dst++] = u[i]
        }
        return out
    }
}
