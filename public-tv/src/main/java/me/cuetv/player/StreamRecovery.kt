package me.cuetv.player

import androidx.media3.common.PlaybackException

// On constrained TVs, leave most of the heap for the catalog, UI and decoder.
// This is a Media3 allocator target, not an upper bound on process memory.
internal fun constrainedBufferBytes(heapMb: Int, lowRam: Boolean): Int? {
    if (!lowRam && heapMb > 128) return null
    return (heapMb / 6).coerceIn(8, 24) * 1024 * 1024
}

/** Bound automatic retries. A manual retry or different stream gets a fresh budget. */
internal class StreamRecovery {
    private var attempts = 0
    private var last = 0L

    fun reset() { attempts = 0 }

    fun delayMs(code: Int, http: Int?, live: Boolean, now: Long): Long? {
        val transient = when {
            // 501 means the server lacks the requested capability. Retrying won't add it.
            http != null -> http == 408 || http == 500 || http in 502..504
            code == PlaybackException.ERROR_CODE_BEHIND_LIVE_WINDOW -> live
            else -> code == PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED ||
                code == PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT ||
                code == PlaybackException.ERROR_CODE_TIMEOUT
        }
        if (!transient) return null
        if (now - last >= 60_000L) reset()
        if (attempts >= (if (live) 3 else 2)) return null
        last = now
        return 700L shl attempts++
    }
}

internal fun resumable(live: Boolean, duration: Long, position: Long): Boolean =
    !live && duration >= 60_000 && position >= 5_000 && position < duration - 15_000

internal fun nextChannel(current: Int, count: Int, delta: Int): Int? {
    if (count < 2 || current !in 0 until count) return null
    return (current + delta).takeIf { it in 0 until count }
}
