package app.cue.tv

import android.app.Activity
import android.app.AlertDialog
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.TypedValue
import android.view.Gravity
import android.view.KeyEvent
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast
import androidx.annotation.OptIn
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.trackselection.DefaultTrackSelector
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import org.json.JSONArray
import org.json.JSONObject

// Multiview: up to nine live channels at once, in six layouts (two, four,
// one big with three, six, one big with five, nine). The remote moves
// between them. The sound follows the highlight, or stays on one channel
// (Keep the sound here). OK on one offers: watch it full screen, change
// it, record what's on, take it out, the layout, whole pictures or filling
// the screen, and Scenes: the channels, layout and sound saved to open
// again in one press. The last Multiview is kept, so it opens as it was
// (Home's Multiview tile picks it up too). Back goes back to the channel
// that was playing.
//
// Each channel is its own connection to the provider and its own video
// decoder on the TV: a channel the provider or the TV won't add says so.
// Small tiles ask for small pictures (where the stream offers a choice),
// so many at once stay smooth.
@OptIn(UnstableApi::class)
class MultiviewActivity : Activity() {
    private val main = Handler(Looper.getMainLooper())
    private var server = ""
    private var token = ""
    private var accent = 0xFFE4E4E7.toInt()
    private var channels = JSONArray()
    private var dp = 1f
    private var layout = Layouts[0]
    private val slots = Array(MAX) { "" } // channel ids
    private val tiles = arrayOfNulls<Tile>(MAX)
    private lateinit var stage: FrameLayout
    private lateinit var header: TextView
    private var heard = 0 // the tile with the sound
    private var locked = false // the sound stays on heard, whatever is highlighted
    private var fill = false // pictures fill their tiles (cropped) instead of showing whole
    private var focused = 0

    // A layout: each tile's place as fractions of the screen (x, y, w, h).
    class Layout(val key: String, val name: String, val rects: List<FloatArray>) {
        val size get() = rects.size
    }

    private inner class Tile(val index: Int) {
        val root = FrameLayout(this@MultiviewActivity)
        val video = PlayerView(this@MultiviewActivity).apply {
            useController = false
            resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT
            setShutterBackgroundColor(Color.BLACK)
        }
        val label = TextView(this@MultiviewActivity)
        val note = TextView(this@MultiviewActivity)
        val speaker = TextView(this@MultiviewActivity)
        val frame = View(this@MultiviewActivity)
        var player: ExoPlayer? = null
        var channel = ""
        val alts = ArrayDeque<String>()
        var started = false
        var retries = 0
        private val tunes = TuneSequence()

        init {
            root.setBackgroundColor(0xFF111216.toInt())
            root.isFocusable = true
            root.addView(video, FrameLayout.LayoutParams(MATCH, MATCH))
            note.setTextColor(0xFFC7C8CC.toInt())
            note.textSize(14f)
            note.gravity = Gravity.CENTER
            note.setPadding(px(16), 0, px(16), 0)
            root.addView(note, FrameLayout.LayoutParams(MATCH, MATCH))
            label.setTextColor(Color.WHITE)
            label.textSize(13f)
            label.typeface = Fonts.text(this@MultiviewActivity, 600)
            label.maxLines = 2
            label.setPadding(px(12), px(20), px(12), px(8))
            label.background = GradientDrawable(GradientDrawable.Orientation.BOTTOM_TOP, intArrayOf(0xCC000000.toInt(), 0x00000000))
            root.addView(label, FrameLayout.LayoutParams(MATCH, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM))
            speaker.text = "🔊"
            speaker.textSize(14f)
            speaker.setPadding(px(8), px(4), px(8), px(4))
            speaker.background = GradientDrawable().apply { cornerRadius = px(12).toFloat(); setColor(0xB3000000.toInt()) }
            speaker.visibility = View.GONE
            root.addView(speaker, FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.TOP or Gravity.END).apply {
                setMargins(0, px(8), px(8), 0)
            })
            root.addView(frame, FrameLayout.LayoutParams(MATCH, MATCH))
            root.setOnFocusChangeListener { _, has ->
                if (has) {
                    focused = index
                    if (!locked) hear(index) else mark()
                } else mark()
            }
            root.setOnClickListener { tileMenu(index) }
        }

        fun show(id: String) {
            stop()
            channel = id
            retries = 0
            val c = channelById(id)
            if (c == null) {
                label.text = ""
                note.text = "＋\nAdd a channel"
                return
            }
            val now = c.optString("now")
            label.text = (if (c.optString("num").isNotEmpty()) c.optString("num") + "  " else "") + c.optString("name") +
                (if (now.isNotEmpty()) "\n$now" else "")
            note.text = "Tuning in…"
            val ticket = tunes.advance()
            Thread {
                val answer = fetch("/api/live/play/" + CueHttp.part(id))
                runOnUiThread {
                    if (isFinishing || isDestroyed || !tunes.current(ticket)) return@runOnUiThread
                    val direct = answer?.optString("direct").orEmpty()
                    val url = direct.ifEmpty { answer?.optString("url")?.takeIf { it.isNotEmpty() }?.let { server + it }.orEmpty() }
                    if (url.isEmpty()) {
                        note.text = "${c.optString("name")} won't play right now."
                        return@runOnUiThread
                    }
                    alts.clear()
                    answer?.optJSONArray("directAlts")?.let { l -> for (i in 0 until l.length()) l.optString(i).takeIf { it.isNotEmpty() }?.let { alts.addLast(it) } }
                    play(url)
                }
            }.start()
        }

        private fun play(url: String) {
            val http = DefaultHttpDataSource.Factory()
                .setAllowCrossProtocolRedirects(true)
                .setConnectTimeoutMs(15000)
                .setReadTimeoutMs(30000)
                .setUserAgent("CueTV/1")
            // A small tile asks for a small picture (a stream with a choice
            // of sizes), so many decoders at once keep up.
            val w = root.width.takeIf { it > 0 } ?: resources.displayMetrics.widthPixels / 2
            val h = root.height.takeIf { it > 0 } ?: resources.displayMetrics.heightPixels / 2
            val selector = DefaultTrackSelector(this@MultiviewActivity).apply {
                setParameters(buildUponParameters().setMaxVideoSize(maxOf(w, 640), maxOf(h, 360)).setViewportSize(w, h, true))
            }
            // Less buffered per tile than full screen: nine players share the TV's memory.
            val load = DefaultLoadControl.Builder().setBufferDurationsMs(8_000, 20_000, 1_500, 3_000).build()
            val p = ExoPlayer.Builder(this@MultiviewActivity)
                .setMediaSourceFactory(DefaultMediaSourceFactory(http))
                .setTrackSelector(selector)
                .setLoadControl(load)
                .build()
            player = p
            started = false
            video.player = p
            p.volume = if (heard == index) 1f else 0f
            p.addListener(object : Player.Listener {
                override fun onPlaybackStateChanged(state: Int) {
                    if (state == Player.STATE_READY) {
                        started = true
                        retries = 0
                        note.text = ""
                    }
                }

                override fun onPlayerError(error: PlaybackException) {
                    if (!started && alts.isNotEmpty()) {
                        p.setMediaItem(MediaItem.fromUri(alts.removeFirst()))
                        p.prepare()
                        return
                    }
                    if (error.errorCode == PlaybackException.ERROR_CODE_BEHIND_LIVE_WINDOW) {
                        p.seekToDefaultPosition()
                        p.prepare()
                        return
                    }
                    // A channel that was playing and dropped: try again a few
                    // times before saying so, as the full-screen player does.
                    if (started && retries < 3) {
                        retries++
                        note.text = "Reconnecting…"
                        val id = channel
                        main.postDelayed({ if (channel == id && player === p) { p.prepare(); p.playWhenReady = true } }, 2000L * retries)
                        return
                    }
                    note.text = if (started) "${channelById(channel)?.optString("name") ?: "This channel"} stopped. OK to try again."
                    else "This one won't play alongside the others: your provider or this TV may allow fewer at once."
                }
            })
            p.setMediaItem(MediaItem.fromUri(url))
            p.prepare()
            p.playWhenReady = true
        }

        fun stop() {
            // A reply after a layout change must not start a hidden decoder.
            tunes.advance()
            video.player = null
            player?.release()
            player = null
        }

        fun style() {
            val on = index == focused && root.hasFocus()
            frame.background = GradientDrawable().apply {
                setColor(Color.TRANSPARENT)
                setStroke(px(if (on) 4 else 1), if (on) accent else 0x22FFFFFF)
            }
            speaker.visibility = if (index == heard && channel.isNotEmpty() && layout.size > 1) View.VISIBLE else View.GONE
            speaker.text = if (locked && index == heard) "🔊 kept" else "🔊"
            player?.volume = if (index == heard) 1f else 0f
            video.resizeMode = if (fill) AspectRatioFrameLayout.RESIZE_MODE_ZOOM else AspectRatioFrameLayout.RESIZE_MODE_FIT
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        dp = resources.displayMetrics.density
        server = intent.getStringExtra(EXTRA_SERVER).orEmpty()
        val info = runCatching { JSONObject(intent.getStringExtra(EXTRA_JSON).orEmpty()) }.getOrDefault(JSONObject())
        token = info.optString("token")
        channels = info.optJSONArray("channels") ?: JSONArray()
        runCatching { Color.parseColor(info.optString("accent")) }.getOrNull()?.let { accent = it }

        // What to open: a scene asked for (Home's tile), else the channel
        // that was playing with the rest of the last Multiview around it,
        // else it and the next channel in the list.
        val current = info.optString("id")
        val last = Scenes.last(this)
        val asked = info.optJSONObject("scene")
        when {
            asked != null -> applyScene(asked, start = false)
            last != null -> {
                applyScene(last, start = false)
                if (current.isNotEmpty() && slots[0] != current) {
                    val rest = slots.filter { it.isNotEmpty() && it != current }
                    for (k in 0 until MAX) slots[k] = ""
                    slots[0] = current
                    rest.take(layout.size - 1).forEachIndexed { k, id -> slots[k + 1] = id }
                    heard = 0
                    locked = false
                }
            }
            else -> {
                slots[0] = current
                val i = (0 until channels.length()).indexOfFirst { channels.optJSONObject(it)?.optString("id") == current }
                if (channels.length() > 1) slots[1] = channels.optJSONObject((i + 1).mod(channels.length()))?.optString("id").orEmpty()
            }
        }
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(Color.BLACK)
        }
        header = TextView(this).apply {
            setTextColor(0xFFC7C8CC.toInt())
            textSize(13f)
            typeface = Fonts.text(this@MultiviewActivity, 500)
            setPadding(px(24), px(10), px(24), px(8))
        }
        root.addView(header)
        stage = FrameLayout(this)
        root.addView(stage, LinearLayout.LayoutParams(MATCH, 0, 1f))
        setContentView(root)
        stage.post {
            if (isFinishing || isDestroyed) return@post
            layoutTiles()
            for (k in 0 until layout.size) tiles[k]?.show(slots[k])
            mark()
            tiles[heard.coerceIn(0, layout.size - 1)]?.root?.requestFocus()
        }
    }

    private fun updateHeader() {
        val sound = if (locked) "the sound stays on the one marked 🔊" else "the channel you're on has the sound"
        header.text = "Multiview · ${layout.name}   ·   $sound   ·   OK for more"
    }

    // Places the tiles of the layout on the stage; the rest leave it.
    private fun layoutTiles() {
        val w = stage.width.takeIf { it > 0 } ?: resources.displayMetrics.widthPixels
        val h = stage.height.takeIf { it > 0 } ?: resources.displayMetrics.heightPixels
        // The tiles keep to a 16:9 area in the middle of the stage.
        val areaW = minOf(w, h * 16 / 9)
        val areaH = areaW * 9 / 16
        val x0 = (w - areaW) / 2
        val y0 = (h - areaH) / 2
        val gap = px(3)
        stage.removeAllViews()
        // Each tile includes a PlayerView and a video surface. Keep only
        // the visible layout, especially on two-channel Light mode TVs.
        for (k in layout.size until MAX) {
            tiles[k]?.stop()
            tiles[k] = null
        }
        for (k in 0 until layout.size) {
            val t = tiles[k] ?: Tile(k).also { tiles[k] = it }
            val r = layout.rects[k]
            val lp = FrameLayout.LayoutParams((r[2] * areaW).toInt() - gap * 2, (r[3] * areaH).toInt() - gap * 2).apply {
                leftMargin = x0 + (r[0] * areaW).toInt() + gap
                topMargin = y0 + (r[1] * areaH).toInt() + gap
            }
            stage.addView(t.root, lp)
        }
        if (heard >= layout.size) heard = 0
        mark()
        updateHeader()
    }

    private fun hear(index: Int) {
        heard = index
        mark()
    }

    private fun mark() {
        for (k in 0 until MAX) tiles[k]?.style()
    }

    private fun tileMenu(index: Int) {
        val t = tiles[index] ?: return
        if (t.channel.isEmpty() || channelById(t.channel) == null) {
            pickChannel(index)
            return
        }
        val name = channelById(t.channel)?.optString("name").orEmpty()
        val items = mutableListOf<Pair<String, () -> Unit>>()
        items += "Watch $name full screen" to { done(t.channel) }
        if (t.player == null || t.note.text.isNotEmpty()) items += "Try it again" to { t.show(t.channel) }
        items += "Change channel" to { pickChannel(index) }
        if (layout.size > 1) {
            items += (if (locked && heard == index) "Let the sound follow the highlight" else "Keep the sound on $name") to {
                if (locked && heard == index) {
                    locked = false
                    hear(focused)
                } else {
                    locked = true
                    hear(index)
                }
                updateHeader()
            }
        }
        items += "Record what's on" to { recordNow(t.channel) }
        if (layout.size > 1) items += "Take it out" to {
            slots[index] = ""
            t.show("")
            mark()
        }
        items += "Layout: ${layout.name}…" to { pickLayout() }
        items += (if (fill) "Show whole pictures" else "Fill the screen (crop the pictures)") to {
            fill = !fill
            mark()
        }
        items += "Scenes…" to { scenesMenu() }
        AlertDialog.Builder(this)
            .setTitle(name)
            .setItems(items.map { it.first }.toTypedArray()) { _, w -> items[w].second() }
            .show()
    }

    private fun pickLayout() {
        val light = app.cue.tv.home.LightMode.on(this)
        val list = Layouts.filter { !light || it.size <= LIGHT_MAX }
        AlertDialog.Builder(this)
            .setTitle(if (light) "Layout (Light mode: two at most)" else "Layout")
            .setItems(list.map { (if (it === layout) "✓  " else "     ") + it.name }.toTypedArray()) { _, w -> setLayout(list[w]) }
            .show()
    }

    private fun setLayout(l: Layout) {
        if (l === layout) return
        val before = layout.size
        // New places get the next channels in the list not shown yet.
        if (l.size > before) {
            var from = (0 until channels.length()).indexOfFirst { channels.optJSONObject(it)?.optString("id") == slots[0] }.coerceAtLeast(0)
            for (k in before until l.size) {
                if (slots[k].isNotEmpty()) continue
                for (step in 1..channels.length()) {
                    val id = channels.optJSONObject((from + step).mod(channels.length()))?.optString("id").orEmpty()
                    if (id.isNotEmpty() && id !in slots.take(l.size)) {
                        slots[k] = id
                        from += step
                        break
                    }
                }
            }
        }
        layout = l
        layoutTiles()
        for (k in before until l.size) tiles[k]?.show(slots[k])
        mark()
        if (l.size > 4) Toast.makeText(this, "${l.size} channels at once is a lot for some TVs and plans: a tile that won't start says so.", Toast.LENGTH_LONG).show()
        main.post { tiles[focused.coerceIn(0, l.size - 1)]?.root?.requestFocus() }
    }

    private fun pickChannel(index: Int) {
        val shown = slots.take(layout.size)
        val list = (0 until channels.length()).mapNotNull { channels.optJSONObject(it) }.filter { it.optString("id") !in shown }
        if (list.isEmpty()) return
        val names = list.map { c ->
            val now = c.optString("now")
            (if (c.optString("num").isNotEmpty()) c.optString("num") + "  " else "") + c.optString("name") + (if (now.isNotEmpty()) "  ·  $now" else "")
        }
        AlertDialog.Builder(this)
            .setTitle("Pick a channel")
            .setItems(names.toTypedArray()) { _, w ->
                slots[index] = list[w].optString("id")
                tiles[index]?.show(slots[index])
                if (!locked) hear(index) else mark()
            }
            .show()
    }

    // Records the show on now on that channel (on the server, as the guide's
    // Record does), and says if it clashes with other recordings.
    private fun recordNow(id: String) {
        Thread {
            val now = System.currentTimeMillis()
            val guide = fetch("/api/live/guide?hours=2&from=${now / 1000 - 6 * 3600}&ids=" + CueHttp.part(id))
            val list = guide?.optJSONObject("programmes")?.optJSONArray(id)
            var show: JSONObject? = null
            for (i in 0 until (list?.length() ?: 0)) {
                val p = list?.optJSONObject(i) ?: continue
                val s = app.cue.tv.home.Show.parseTime(p.optString("start"))
                val e = app.cue.tv.home.Show.parseTime(p.optString("stop"))
                if (s <= now && now < e) show = p
            }
            val body = show?.let { JSONObject().put("channelId", id).put("title", it.optString("title")).put("start", it.optString("start")).put("stop", it.optString("stop")) }
            val answer = body?.let { CueHttp.send(server, "PUT", "/api/live/recordings", token, it) }
            runOnUiThread {
                val msg = when {
                    show == null -> "The guide doesn't say what's on there, so it can't be recorded from here."
                    answer == null -> "Couldn't start the recording."
                    answer.optString("error").isNotEmpty() -> answer.optString("error")
                    answer.optString("clash").isNotEmpty() -> "Recording ${show.optString("title")}. ${answer.optString("clash")}"
                    else -> "Recording ${show.optString("title")} on the server. It's in the Planner."
                }
                Toast.makeText(this, msg, Toast.LENGTH_LONG).show()
            }
        }.start()
    }

    // ---- Scenes

    private fun currentScene(name: String): JSONObject {
        val ids = JSONArray()
        for (k in 0 until layout.size) ids.put(slots[k])
        return JSONObject().put("name", name).put("layout", layout.key).put("slots", ids).put("heard", heard).put("locked", locked).put("fill", fill)
    }

    private fun applyScene(o: JSONObject, start: Boolean) {
        val l = sceneLayout(o.optString("layout"), app.cue.tv.home.LightMode.on(this))
        for (k in 0 until MAX) slots[k] = ""
        val ids = o.optJSONArray("slots") ?: JSONArray()
        for (k in 0 until minOf(ids.length(), l.size)) slots[k] = ids.optString(k)
        layout = l
        heard = o.optInt("heard").coerceIn(0, l.size - 1)
        locked = o.optBoolean("locked")
        fill = o.optBoolean("fill")
        if (start) {
            layoutTiles()
            for (k in 0 until l.size) tiles[k]?.show(slots[k])
            mark()
            main.post { tiles[heard]?.root?.requestFocus() }
        }
    }

    private fun sceneName(): String {
        val names = (0 until layout.size).mapNotNull { channelById(slots[it])?.optString("name") }
        return when (names.size) {
            0 -> "Empty"
            1 -> names[0]
            else -> "${names[0]} + ${names.size - 1}"
        }
    }

    private fun scenesMenu() {
        val saved = Scenes.list(this)
        val items = mutableListOf<Pair<String, () -> Unit>>()
        items += "Save this as a scene" to {
            val name = sceneName()
            Scenes.save(this, currentScene(name))
            Toast.makeText(this, "Saved \"$name\". Scenes… opens it again.", Toast.LENGTH_SHORT).show()
        }
        saved.forEach { s -> items += "Open \"${s.optString("name")}\" (${Layouts.firstOrNull { it.key == s.optString("layout") }?.name ?: ""})" to { applyScene(s, start = true) } }
        saved.forEach { s -> items += "Delete \"${s.optString("name")}\"" to { Scenes.delete(this, s.optString("name")) } }
        AlertDialog.Builder(this)
            .setTitle("Scenes")
            .setItems(items.map { it.first }.toTypedArray()) { _, w -> items[w].second() }
            .show()
    }

    private fun done(channel: String) {
        setResult(RESULT_OK, Intent().putExtra(RESULT_CHANNEL, channel))
        finish()
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (event.action == KeyEvent.ACTION_DOWN) {
            when (event.keyCode) {
                KeyEvent.KEYCODE_MENU -> {
                    tileMenu(focused)
                    return true
                }
                // Play/pause: the highlighted channel full screen, in one press.
                KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE, KeyEvent.KEYCODE_MEDIA_PLAY -> {
                    tiles[focused]?.channel?.takeIf { it.isNotEmpty() }?.let { done(it) }
                    return true
                }
            }
        }
        return super.dispatchKeyEvent(event)
    }

    private fun channelById(id: String): JSONObject? =
        if (id.isEmpty()) null else (0 until channels.length()).mapNotNull { channels.optJSONObject(it) }.firstOrNull { it.optString("id") == id }

    // fetch GETs a Cue address as this TV (blocking: off the main thread).
    private fun fetch(path: String): JSONObject? = CueHttp.json(server, path, token)

    override fun onStop() {
        super.onStop()
        // Kept to open as it was next time.
        if (slots.any { it.isNotEmpty() }) Scenes.keepLast(this, currentScene("Last Multiview"))
        // Connections and decoders back as soon as it's out of sight.
        tiles.forEach { it?.stop() }
        if (!isFinishing) finish()
    }

    override fun onDestroy() {
        main.removeCallbacksAndMessages(null)
        tiles.forEach { it?.stop() }
        super.onDestroy()
    }

    private fun px(v: Int) = (v * dp).toInt()
    private fun TextView.textSize(units: Float) = setTextSize(TypedValue.COMPLEX_UNIT_PX, units * dp)

    companion object {
        const val EXTRA_JSON = "json"
        const val EXTRA_SERVER = "server"
        const val RESULT_CHANNEL = "channel"
        private const val MATCH = ViewGroup.LayoutParams.MATCH_PARENT
        const val MAX = 9
        private const val LIGHT_MAX = 2 // Light mode (a slow TV): two at most

        // A scene saved before enabling Light mode can also be opened from
        // the in-player menu. Leave the saved scene itself intact.
        internal fun sceneLayout(key: String, light: Boolean): Layout =
            Layouts.firstOrNull { it.key == key && (!light || it.size <= LIGHT_MAX) } ?: Layouts[0]

        private fun r(x: Float, y: Float, w: Float, h: Float) = floatArrayOf(x, y, w, h)
        private const val T = 1f / 3
        private fun grid(cols: Int, rows: Int) = (0 until rows).flatMap { y -> (0 until cols).map { x -> r(x.toFloat() / cols, y.toFloat() / rows, 1f / cols, 1f / rows) } }

        val Layouts = listOf(
            Layout("two", "Two", listOf(r(0f, 0.25f, 0.5f, 0.5f), r(0.5f, 0.25f, 0.5f, 0.5f))),
            Layout("four", "Four", grid(2, 2)),
            Layout("big3", "One big, three small", listOf(r(0f, 0f, 2 * T, 1f), r(2 * T, 0f, T, T), r(2 * T, T, T, T), r(2 * T, 2 * T, T, T))),
            Layout("six", "Six", grid(3, 2)),
            Layout("big5", "One big, five small", listOf(r(0f, 0f, 2 * T, 2 * T), r(2 * T, 0f, T, T), r(2 * T, T, T, T), r(0f, 2 * T, T, T), r(T, 2 * T, T, T), r(2 * T, 2 * T, T, T))),
            Layout("nine", "Nine", grid(3, 3)),
        )
    }
}

// Multiview scenes, kept on this TV: the ones saved by name, and the last
// Multiview (to open as it was).
object Scenes {
    private fun prefs(ctx: Context) = ctx.getSharedPreferences("multiview", Context.MODE_PRIVATE)

    fun list(ctx: Context): List<JSONObject> {
        val a = runCatching { JSONArray(prefs(ctx).getString("scenes", "[]")) }.getOrDefault(JSONArray())
        return (0 until a.length()).mapNotNull { a.optJSONObject(it) }
    }

    fun save(ctx: Context, scene: JSONObject) {
        val keep = list(ctx).filter { it.optString("name") != scene.optString("name") }.takeLast(7) + scene
        prefs(ctx).edit().putString("scenes", JSONArray(keep).toString()).apply()
    }

    fun delete(ctx: Context, name: String) {
        prefs(ctx).edit().putString("scenes", JSONArray(list(ctx).filter { it.optString("name") != name }).toString()).apply()
    }

    fun last(ctx: Context): JSONObject? = prefs(ctx).getString("last", null)?.let { runCatching { JSONObject(it) }.getOrNull() }

    fun keepLast(ctx: Context, scene: JSONObject) {
        prefs(ctx).edit().putString("last", scene.toString()).apply()
    }
}
