package app.cue.tv

import androidx.media3.common.PlaybackException

/** Bound automatic retries. A manual retry or different stream gets a fresh budget. */
internal class StreamRecovery {
    private var attempts = 0
    private var last = 0L

    fun reset() { attempts = 0 }

    fun delayMs(code: Int, http: Int?, live: Boolean, now: Long): Long? {
        val transient = when {
            http != null -> http == 408 || http in 500..504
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

// A channel ID alone cannot distinguish the two A requests in A -> B -> A.
internal class TuneSequence {
    @Volatile private var latest = 0L
    fun advance(): Long = ++latest // main thread
    fun current(ticket: Long) = ticket == latest
}
