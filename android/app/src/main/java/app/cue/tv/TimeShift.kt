package app.cue.tv

import android.os.Handler
import androidx.media3.common.C
import androidx.media3.common.Player
import java.net.HttpURLConnection
import java.net.URL

// Pausing and going back in live TV, the player's side of it: Cue's server
// keeps a copy of the channel (live_timeshift.go) and the player plays that
// instead of the provider's stream. This asks for the copy, keeps it going
// while paused, and lets it go; PlayerActivity draws the buttons and the
// "−2:34" where LIVE was.
//
// viewer is this player's id with the server, so changing channel stops the
// copy no one else is watching (providers allow few connections).
class TimeShift(private val server: () -> String, private val token: () -> String, private val main: Handler) {
    private val viewer = java.util.UUID.randomUUID().toString()

    /** The copy's playlist address while one plays, else "". */
    var url = ""
        private set

    /** The player is on the server's copy (it can pause and go back). */
    val on get() = url.isNotEmpty()

    /** Asks Cue for its copy of the channel (blocking: off the main thread): its playlist's address, or null. */
    fun address(path: String): String? {
        val s = server()
        if (s.isEmpty()) return null
        // Up to 25 s: the server answers once the copy's first piece is made.
        return CueHttp.json(s, "$path?v=$viewer", token(), readTimeoutMs = 25000)
            ?.optString("url")?.takeIf { it.isNotEmpty() }?.let { s + it }
    }

    /** Playing this copy now ("" for the provider's own stream). */
    fun use(address: String) {
        url = address
        main.removeCallbacks(keeper)
        if (on) main.postDelayed(keeper, KEEP_MS)
    }

    /** This player is done with its copy (leaving, or Multiview): it stops if no one else watches. */
    fun leave() {
        main.removeCallbacks(keeper)
        val s = server()
        if (s.isEmpty()) return
        val t = token()
        Thread {
            runCatching {
                val h = CueHttp.open(s, "/api/live/timeshift?v=$viewer", t)
                h.requestMethod = "DELETE"
                h.readTimeout = 5000
                h.responseCode
                h.disconnect()
            }
        }.start()
    }

    // While paused the player may fetch nothing: a word now and then keeps
    // the server's copy going.
    private val keeper = object : Runnable {
        override fun run() {
            val u = url
            if (u.isEmpty()) return
            Thread {
                runCatching {
                    val h = URL(u).openConnection() as HttpURLConnection
                    h.connectTimeout = 8000
                    h.readTimeout = 8000
                    h.responseCode
                    h.disconnect()
                }
            }.start()
            main.postDelayed(this, KEEP_MS)
        }
    }

    /** How far behind live the picture is (ms), on the copy. */
    fun behind(player: Player): Long {
        if (!on) return 0
        val off = player.currentLiveOffset
        if (off == C.TIME_UNSET) return 0
        return maxOf(0L, off - LIVE_OFFSET_SLACK)
    }

    /** Moves ms back or on within what's kept. */
    fun seek(player: Player, ms: Long) {
        if (!on) return
        val dur = player.duration
        if (dur == C.TIME_UNSET || dur <= 0) return
        player.seekTo((player.currentPosition + ms).coerceIn(0, maxOf(0L, dur - 8_000)))
    }

    fun goLive(player: Player) {
        player.seekToDefaultPosition()
        player.play()
    }

    companion object {
        private const val KEEP_MS = 30_000L
        // ExoPlayer sits this far behind the newest piece when "at live"
        // (three four-second pieces).
        const val LIVE_OFFSET_SLACK = 12_000L
    }
}
