package com.anyplan75.phonecam

import java.util.concurrent.atomic.AtomicReference

/** Latest-Value-Wins. 키별 최신만 보관. */
class LatestQueue {
    data class Snap(val keys: Map<String, Float>, val seq: Int)

    private val ref = AtomicReference<Snap?>(null)

    fun merge(keys: Map<String, Any?>, seq: Int = 0) {
        val floats = LinkedHashMap<String, Float>()
        for ((k, v) in keys) {
            floats[k] = toFloat(v)
        }
        while (true) {
            val cur = ref.get()
            val merged = LinkedHashMap(cur?.keys ?: emptyMap())
            merged.putAll(floats)
            val next = Snap(merged, if (seq != 0) seq else (cur?.seq ?: 0))
            if (ref.compareAndSet(cur, next)) return
        }
    }

    fun take(): Snap? = ref.getAndSet(null)

    private fun toFloat(v: Any?): Float = when (v) {
        is Number -> v.toFloat()
        is String -> v.toFloatOrNull() ?: 0f
        else -> 0f
    }
}
