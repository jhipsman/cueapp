package app.cue.tv.home

import android.app.Activity
import android.os.Build
import android.webkit.CookieManager
import androidx.metrics.performance.JankStats
import app.cue.tv.BuildConfig
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL

// How smoothly Cue draws on this TV, screen by screen, measured here on the
// TV itself with JankStats (Android's own judgement of a late frame), and
// sent to the server now and then (POST /api/play/frames). Settings > System
// > Problems on the server shows the last week, so the screens that stutter
// on the household's real hardware are the ones that get fixed. Only counts
// go out: no titles, nothing about what's watched.
object FrameStats {
    /** The screen being drawn ("home", "title", "player"...), set as it changes. */
    @Volatile var screen: String = ""

    /** Home's own screen, to go back to when the player closes. */
    @Volatile var homeScreen: String = ""

    // Frame times are kept as counts per bucket (upper bounds in ms), enough
    // for the 50th, 90th and 99th percentiles without keeping every frame.
    private val BOUNDS = intArrayOf(8, 12, 17, 20, 25, 33, 40, 50, 67, 83, 100, 150, 200, 300, 500, 700, 1000, 2000)

    private class Tally {
        var frames = 0
        var janky = 0
        val buckets = IntArray(BOUNDS.size + 1)
    }

    private val tallies = HashMap<String, Tally>()
    private val trackers = HashMap<Activity, JankStats>()

    /** Starts counting the frames [activity] draws (while it's in front). */
    fun track(activity: Activity) {
        if (trackers.containsKey(activity)) return
        runCatching {
            trackers[activity] = JankStats.createAndTrack(activity.window) { f -> add(f.frameDurationUiNanos, f.isJank) }
        }
    }

    /** Stops counting for [activity] (it's gone). */
    fun untrack(activity: Activity) {
        trackers.remove(activity)?.let { runCatching { it.isTrackingEnabled = false } }
    }

    /** Counting is paused while [activity] is behind another (nothing is drawn). */
    fun inFront(activity: Activity, on: Boolean) {
        trackers[activity]?.let { runCatching { it.isTrackingEnabled = on } }
    }

    @Synchronized internal fun add(nanos: Long, jank: Boolean) {
        val name = screen.ifEmpty { return }
        val t = tallies.getOrPut(name) { Tally() }
        t.frames++
        if (jank) t.janky++
        val ms = nanos / 1_000_000
        var i = 0
        while (i < BOUNDS.size && ms > BOUNDS[i]) i++
        t.buckets[i]++
    }

    private fun percentile(t: Tally, p: Double): Int {
        val want = Math.ceil(t.frames * p).toInt().coerceAtLeast(1)
        var seen = 0
        for (i in t.buckets.indices) {
            seen += t.buckets[i]
            if (seen >= want) return if (i < BOUNDS.size) BOUNDS[i] else BOUNDS.last() * 2
        }
        return 0
    }

    /** The counts since the last report, as screens; they start again from zero. Null when there's too little to say. */
    @Synchronized internal fun take(): JSONArray? {
        if (tallies.values.sumOf { it.frames } < 120) return null
        val out = JSONArray()
        for ((name, t) in tallies) {
            if (t.frames == 0) continue
            out.put(JSONObject().put("screen", name).put("frames", t.frames).put("janky", t.janky)
                .put("p50ms", percentile(t, 0.50)).put("p90ms", percentile(t, 0.90)).put("p99ms", percentile(t, 0.99)))
        }
        tallies.clear()
        return out
    }

    /** Sends what's been counted to [server] (off the main thread); nothing goes when there's too little. */
    fun send(server: String, profileToken: String) {
        if (server.isEmpty()) return
        val screens = take() ?: return
        val body = JSONObject()
            .put("app", if (Flavor.launcher) "home" else "tv")
            .put("version", "${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})")
            .put("device", "${Build.MANUFACTURER} ${Build.MODEL} · Android ${Build.VERSION.RELEASE}")
            .put("screens", screens)
            .toString()
        val cookie = CookieManager.getInstance().getCookie(server)
        Thread {
            runCatching {
                val c = URL("$server/api/play/frames").openConnection() as HttpURLConnection
                c.requestMethod = "POST"
                c.doOutput = true
                c.connectTimeout = 8000
                c.readTimeout = 8000
                c.setRequestProperty("Content-Type", "application/json")
                if (cookie != null) c.setRequestProperty("Cookie", cookie)
                if (profileToken.isNotEmpty()) c.setRequestProperty("X-Cue-Profile", profileToken)
                c.outputStream.use { it.write(body.toByteArray()) }
                c.responseCode
                c.disconnect()
            }
        }.start()
    }
}
