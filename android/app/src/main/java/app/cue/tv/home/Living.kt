@file:OptIn(androidx.tv.material3.ExperimentalTvMaterial3Api::class)

package app.cue.tv.home

import android.app.ActivityManager
import android.content.Context
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.Crossfade
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.animation.core.animateFloat
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.tv.material3.Text
import coil.compose.AsyncImage
import kotlinx.coroutines.delay

// Bringing the artwork alive: the banner's trailer and the screensaver.

// The signed-in connection to Cue, for pieces deep in the screens (a card's
// logo) that would otherwise need it passed through every layer.
val LocalApi = staticCompositionLocalOf<CueApi?> { null }

// ---- The living banner ----

// How long a title's page rests before its clip starts.
private const val TRAILER_REST_MS = 800L

// In Light mode (slow TVs) the pictures stay still.
private fun trailersFit(ctx: Context): Boolean = !LightMode.on(ctx)

// Light mode: no moving previews (Home's banner, a title's page, live TV's
// picture), highlighted cards without their shadow and sweeping shine, no
// blurred picture behind the pages, still pictures where they'd drift
// (the screensaver, the tour, the opening logo), and two channels at most in
// Multiview, for TVs with a slow processor. On by itself on a TV with little
// memory (most built-in Google TVs); Profile switches it either way.
object LightMode {
    private const val KEY = "lightMode"
    var changed by androidx.compose.runtime.mutableIntStateOf(0) // redraws what reads it

    private var known: Boolean? = null // worked out once: every card asks while it draws

    /** Light mode as last worked out (for code that runs outside drawing, such as scrolling). */
    val now: Boolean get() = known == true

    fun on(ctx: Context): Boolean {
        if (changed < 0) return false // read, so a switch on Profile takes effect at once
        known?.let { return it }
        val prefs = ctx.getSharedPreferences("cue", Context.MODE_PRIVATE)
        val v = if (prefs.contains(KEY)) prefs.getBoolean(KEY, false) else {
            val am = ctx.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
            val mem = ActivityManager.MemoryInfo().also { am.getMemoryInfo(it) }
            am.isLowRamDevice || mem.totalMem < 2_600_000_000L || builtInTV()
        }
        known = v
        return v
    }

    // A TV with Google TV built in (TCL, Hisense, Sony, Philips…) runs its
    // menus on the chip that also drives the panel, a much slower one than a
    // streaming box's: Light mode from the start there.
    private fun builtInTV(): Boolean {
        val who = (android.os.Build.MANUFACTURER + " " + android.os.Build.BRAND).lowercase()
        return listOf("tcl", "hisense", "sony", "philips", "tpv", "sharp", "skyworth", "xiaomi", "toshiba", "panasonic").any { it in who }
    }

    fun set(ctx: Context, on: Boolean) {
        ctx.getSharedPreferences("cue", Context.MODE_PRIVATE).edit().putBoolean(KEY, on).apply()
        known = on
        changed++
    }
}

// Whether this TV is in Light mode, for drawing.
@Composable
fun lightMode(): Boolean = LightMode.on(LocalContext.current)

// ---- The screensaver ----

const val SAVER_IDLE_MS = 3 * 60_000L
private const val SLIDE_MS = 9000L

data class SaverSlide(val tile: Tile, val line: String, val detail: String)

fun saverSlides(home: Home): List<SaverSlide> {
    // Yours (where you stopped, new episodes, your list) and ones you
    // haven't watched (trending, "because you watched", the rest of Home),
    // taken in turn, a new one first; the new ones shuffled each time.
    val mine = ArrayList<SaverSlide>()
    val fresh = ArrayList<SaverSlide>()
    val seen = HashSet<String>()
    fun add(to: MutableList<SaverSlide>, t: Tile, line: String, detail: String) {
        val k = "${t.kind}-${t.tmdbId}"
        if (t.backdrop == null || t.quiet || !seen.add(k)) return
        to.add(SaverSlide(t, line, detail))
    }
    val yours = setOf("continue", "new-episodes", "my-list")
    for (r in home.rows.filter { it.key in yours }) for (t in r.items.take(8)) {
        val kind = if (t.kind == "tv") "Series" else "Movie"
        when (r.key) {
            "new-episodes" -> add(mine, t, "New episode", t.episodeLine)
            "continue" -> if (t.progress == null && t.episode == null) add(mine, t, "Next in the series", t.episodeTitle ?: "")
                else add(mine, t, "You stopped here", t.episodeLine.ifEmpty { "${((t.progress ?: 0.0) * 100).toInt()}% watched" })
            else -> add(mine, t, "On your list", listOfNotNull(t.year?.toString(), kind).joinToString(" · "))
        }
    }
    for (r in home.rows.filter { it.key !in yours }) for (t in r.items.take(10)) {
        val kind = if (t.kind == "tv") "Series" else "Movie"
        val line = when {
            r.key.startsWith("trending") -> "Trending this week"
            else -> r.title
        }
        add(fresh, t, line, listOfNotNull(t.year?.toString(), kind).joinToString(" · "))
    }
    fresh.shuffle()
    val out = ArrayList<SaverSlide>()
    var i = 0
    while (out.size < 20 && (i < fresh.size || i < mine.size)) {
        if (i < fresh.size) out.add(fresh[i])
        if (i < mine.size && out.size < 20) out.add(mine[i])
        i++
    }
    return out
}

// Screensaver: the household's own titles full screen, one after another,
// each picture slowly moving, with its logo, a line about it and a clock.
@Composable
fun Screensaver(api: CueApi, slides: List<SaverSlide>) {
    var index by remember { mutableStateOf(0) }
    LaunchedEffect(slides) {
        while (true) {
            delay(SLIDE_MS)
            index++
        }
    }
    val slide = slides[index % slides.size]
    val ex = rememberExtras(api, slide.tile.kind, slide.tile.tmdbId)
    val tintState = LocalTint.current
    LaunchedEffect(ex?.colour) { ex?.colour?.let { tintState.value = it } }
    var clock by remember { mutableStateOf(System.currentTimeMillis()) }
    LaunchedEffect(Unit) {
        while (true) {
            clock = System.currentTimeMillis()
            delay(15_000)
        }
    }
    // Light mode: the pictures stay still (no slow zoom), and change with a shorter fade.
    val light = lightMode()
    Box(Modifier.fillMaxSize().background(Color.Black)) {
        Crossfade(targetState = index % slides.size, animationSpec = tween(if (light) 900 else 2200), label = "saver") { i ->
            val drift = remember(i) { Animatable(0f) }
            LaunchedEffect(i) { if (!light) drift.animateTo(1f, tween((SLIDE_MS + 3000).toInt(), easing = LinearEasing)) }
            AsyncImage(
                model = slides[i].tile.backdrop,
                contentDescription = null,
                contentScale = ContentScale.Crop,
                modifier = Modifier.fillMaxSize().graphicsLayer {
                    val z = 1.02f + 0.1f * drift.value
                    scaleX = z
                    scaleY = z
                    translationX = size.width * (0.01f - 0.03f * drift.value)
                    translationY = -size.height * 0.01f * drift.value
                },
            )
        }
        Box(Modifier.fillMaxSize().background(Brush.verticalGradient(0.5f to Color.Transparent, 1f to Color(0xC8000000))))
        Box(Modifier.fillMaxSize().background(Brush.horizontalGradient(0f to Color(0x80000000), 0.55f to Color.Transparent)))
        Column(Modifier.align(Alignment.TopEnd).padding(top = 36.dp, end = Gutter + 8.dp), horizontalAlignment = Alignment.End) {
            Text(clockTime(clock), fontFamily = Type.display(), fontSize = 46.sp, fontWeight = FontWeight.SemiBold, color = Color.White)
            Text(java.text.SimpleDateFormat("EEEE, MMMM d", java.util.Locale.getDefault()).format(java.util.Date(clock)),
                fontSize = 13.sp, color = Color(0xB3FFFFFF))
        }
        AnimatedContent(
            targetState = slide,
            transitionSpec = {
                (fadeIn(tween(900, delayMillis = 500, easing = Settle)) + slideInVertically(tween(1000, delayMillis = 500, easing = Settle)) { it / 5 }) togetherWith
                    fadeOut(tween(600))
            },
            label = "saver-caption",
            modifier = Modifier.align(Alignment.BottomStart).padding(start = Gutter + 16.dp, bottom = 48.dp),
        ) { s ->
            val sx = rememberExtras(api, s.tile.kind, s.tile.tmdbId)
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                TitleMark(s.tile.title, sx?.logo, maxWidth = 420.dp, maxHeight = 130.dp, fontSize = 44.sp)
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    Box(Modifier.size(8.dp).clip(CircleShape).background(tint()))
                    Text(s.line, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = Color.White)
                    if (s.detail.isNotEmpty()) Text(s.detail, fontSize = 14.sp, color = Color(0xD9FFFFFF))
                }
            }
        }
        Text("Press any button to come back", fontSize = 11.sp, color = Color(0x80FFFFFF),
            modifier = Modifier.align(Alignment.BottomEnd).padding(end = Gutter + 8.dp, bottom = 52.dp))
    }
}

// ---- Live TV: the highlighted channel, live ----

// LivePreview plays the highlighted channel, muted, once the remote has
// rested on it a moment, fading in at its first picture (the logo shows
// until then). It stops whenever this screen isn't in front, so the full
// player never shares the TV's video decoder with it.
//
// One player for the whole preview: moving to another channel changes what
// it plays instead of making a new one, so the TV never runs two decoders
// at once (a Fire TV Stick struggles with that) and the next channel comes
// up sooner. Place it outside any per-channel animation.
@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
@Composable
fun LivePreview(api: CueApi, ch: Channel, modifier: Modifier = Modifier, settle: Long = 700) {
    val ctx = LocalContext.current
    if (!trailersFit(ctx)) return
    var shown by remember { mutableStateOf(false) }
    val player = remember {
        androidx.media3.exoplayer.ExoPlayer.Builder(ctx)
            // Starts with a second of picture, as the full player does for live.
            .setLoadControl(androidx.media3.exoplayer.DefaultLoadControl.Builder().setBufferDurationsMs(8_000, 20_000, 1_000, 2_500).build())
            .build().apply {
                volume = 0f
                addListener(object : androidx.media3.common.Player.Listener {
                    override fun onRenderedFirstFrame() { shown = true }
                })
            }
    }
    LaunchedEffect(ch.id) {
        shown = false
        player.stop()
        player.clearMediaItems()
        delay(settle)
        val answer = runCatching { api.livePlay(ch.id) }.getOrNull() ?: return@LaunchedEffect
        LiveResolved.keep(ch.id, answer)
        val u = answer.optString("direct").ifEmpty { null } ?: return@LaunchedEffect
        player.setMediaItem(androidx.media3.common.MediaItem.fromUri(u))
        player.prepare()
        player.playWhenReady = true
    }
    val owner = androidx.compose.ui.platform.LocalLifecycleOwner.current
    androidx.compose.runtime.DisposableEffect(player, owner) {
        val watch = androidx.lifecycle.LifecycleEventObserver { _, e ->
            when (e) {
                androidx.lifecycle.Lifecycle.Event.ON_PAUSE -> { player.stop(); shown = false }
                androidx.lifecycle.Lifecycle.Event.ON_RESUME -> if (player.mediaItemCount > 0) { player.prepare(); player.playWhenReady = true }
                else -> {}
            }
        }
        owner.lifecycle.addObserver(watch)
        onDispose {
            owner.lifecycle.removeObserver(watch)
            player.release()
        }
    }
    val alpha by animateFloatAsState(if (shown) 1f else 0f, tween(if (shown) 400 else 120), label = "live-preview")
    AndroidView(
        factory = { c ->
            androidx.media3.ui.PlayerView(c).apply {
                useController = false
                isFocusable = false
                resizeMode = androidx.media3.ui.AspectRatioFrameLayout.RESIZE_MODE_ZOOM
                setShutterBackgroundColor(android.graphics.Color.TRANSPARENT)
                this.player = player
            }
        },
        modifier = modifier.graphicsLayer { this.alpha = alpha },
    )
}

// The last channel the preview looked up (its stream addresses), so OK on
// it opens the full player without asking Cue again.
object LiveResolved {
    private var id = ""
    private var answer: org.json.JSONObject? = null
    private var at = 0L

    fun keep(channel: String, a: org.json.JSONObject) {
        id = channel; answer = a; at = android.os.SystemClock.elapsedRealtime()
    }

    /** The answer for this channel when it's under half a minute old. */
    fun fresh(channel: String): org.json.JSONObject? =
        answer?.takeIf { id == channel && android.os.SystemClock.elapsedRealtime() - at < 30_000 }
}

// ---- Up next ----

private const val UP_NEXT_SECONDS = 10

// UpNextScreen: an episode has ended. The next one fills the screen (its
// still, the show's logo, its name and story) and plays after a countdown
// that runs round the Play button; Back stays where you were.
@Composable
fun UpNextScreen(api: CueApi, next: Playback.UpNext, play: () -> Unit, dismiss: () -> Unit) {
    androidx.activity.compose.BackHandler { dismiss() }
    val ring = remember(next) { Animatable(0f) }
    LaunchedEffect(next) {
        ring.animateTo(1f, tween(UP_NEXT_SECONDS * 1000, easing = LinearEasing))
        play()
    }
    val ex = rememberExtras(api, "tv", next.showId)
    val ep = next.episode
    val focus = remember { androidx.compose.ui.focus.FocusRequester() }
    LaunchedEffect(Unit) { runCatching { focus.requestFocus() } }
    Box(Modifier.fillMaxSize().background(Color.Black)) {
        AsyncImage(
            model = ep.still?.replace("/w300/", "/w780/") ?: next.backdrop,
            contentDescription = null,
            contentScale = ContentScale.Crop,
            modifier = Modifier.fillMaxSize().settleIn(1.08f),
        )
        Box(Modifier.fillMaxSize().background(Brush.horizontalGradient(0f to shade(0.95f), 0.5f to shade(0.60f), 0.85f to Color.Transparent)))
        Box(Modifier.fillMaxSize().background(Brush.verticalGradient(0.55f to Color.Transparent, 1f to shade(0.90f))))
        Column(Modifier.align(Alignment.CenterStart).padding(start = Gutter + 8.dp).fillMaxSize(0.5f), verticalArrangement = Arrangement.Center) {
            Text("UP NEXT", fontSize = 12.sp, fontWeight = FontWeight.Bold, color = tint(), letterSpacing = 2.sp, modifier = Modifier.rise(0))
            androidx.compose.foundation.layout.Spacer(Modifier.size(12.dp))
            Box(Modifier.rise(80)) { TitleMark(next.show, ex?.logo, maxWidth = 360.dp, maxHeight = 110.dp, fontSize = 36.sp) }
            androidx.compose.foundation.layout.Spacer(Modifier.size(16.dp))
            Text("S${ep.season} · E${ep.episode}  ${ep.title}", fontSize = 18.sp, fontWeight = FontWeight.SemiBold, color = Color.White, modifier = Modifier.rise(160))
            ep.runtime?.takeIf { it > 0 }?.let { Text("$it min", fontSize = 12.sp, color = Dim, modifier = Modifier.padding(top = 4.dp).rise(200)) }
            ep.overview?.let {
                Text(it, fontSize = 13.sp, color = Color(0xD9FFFFFF), maxLines = 3, lineHeight = 19.sp,
                    modifier = Modifier.padding(top = 10.dp).rise(240))
            }
            androidx.compose.foundation.layout.Spacer(Modifier.size(22.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically, modifier = Modifier.rise(300)) {
                Box(contentAlignment = Alignment.Center) {
                    // The countdown, running round the button.
                    androidx.compose.foundation.Canvas(Modifier.size(58.dp)) {
                        drawArc(Color(0x33FFFFFF), 0f, 360f, false, style = androidx.compose.ui.graphics.drawscope.Stroke(4.dp.toPx()))
                        drawArc(Color.White, -90f, 360f * ring.value, false,
                            style = androidx.compose.ui.graphics.drawscope.Stroke(4.dp.toPx(), cap = androidx.compose.ui.graphics.StrokeCap.Round))
                    }
                }
                Pill("Play now", primary = true, icon = app.cue.tv.R.drawable.ic_cue_play, modifier = Modifier.focusRequester(focus), onClick = play)
                Pill("Back", onClick = dismiss)
            }
        }
    }
}

// StartingScreen: the next episode while its version is found, so the end
// of an episode leads straight into the next one's picture and name instead
// of back to the menus. Back stops it.
@Composable
fun StartingScreen(api: CueApi, s: Playback.Starting, note: String, back: () -> Unit) {
    androidx.activity.compose.BackHandler { back() }
    val ex = rememberExtras(api, "tv", s.showId)
    val ep = s.episode
    val focus = remember { androidx.compose.ui.focus.FocusRequester() }
    LaunchedEffect(s.failed) { if (s.failed) runCatching { focus.requestFocus() } }
    Box(Modifier.fillMaxSize().background(Color.Black)) {
        val picture = ep?.still?.replace("/w300/", "/w780/") ?: s.backdrop
        Crossfade(targetState = picture, animationSpec = tween(500), label = "starting") { u ->
            if (u != null) AsyncImage(model = u, contentDescription = null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
        }
        Box(Modifier.fillMaxSize().background(Brush.horizontalGradient(0f to shade(0.95f), 0.5f to shade(0.60f), 0.85f to Color.Transparent)))
        Box(Modifier.fillMaxSize().background(Brush.verticalGradient(0.55f to Color.Transparent, 1f to shade(0.90f))))
        Column(Modifier.align(Alignment.CenterStart).padding(start = Gutter + 8.dp).fillMaxSize(0.5f), verticalArrangement = Arrangement.Center) {
            Text(if (s.failed) "COULDN'T START" else "STARTING", fontSize = 12.sp, fontWeight = FontWeight.Bold, color = tint(), letterSpacing = 2.sp)
            androidx.compose.foundation.layout.Spacer(Modifier.size(12.dp))
            if (s.show.isNotEmpty() || ex?.logo != null) {
                TitleMark(s.show, ex?.logo, maxWidth = 360.dp, maxHeight = 110.dp, fontSize = 36.sp)
                androidx.compose.foundation.layout.Spacer(Modifier.size(16.dp))
            }
            if (ep != null) {
                Text("S${ep.season} · E${ep.episode}  ${ep.title}", fontSize = 18.sp, fontWeight = FontWeight.SemiBold, color = Color.White, modifier = Modifier.rise(0))
                ep.overview?.let {
                    Text(it, fontSize = 13.sp, color = Color(0xD9FFFFFF), maxLines = 3, lineHeight = 19.sp, modifier = Modifier.padding(top = 10.dp).rise(80))
                }
            }
            androidx.compose.foundation.layout.Spacer(Modifier.size(24.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
                if (!s.failed) {
                    LoadingMark(26.dp)
                    Text(note.ifEmpty { "Finding a version…" }, fontSize = 14.sp, color = Color(0xCCFFFFFF))
                } else {
                    Pill("Back", primary = true, modifier = Modifier.focusRequester(focus), onClick = back)
                    Text(note.ifEmpty { "This episode wouldn't start." }, fontSize = 13.sp, color = Color(0xCCFFFFFF), maxLines = 2)
                }
            }
        }
    }
}

// ---- A real clip, when there's no trailer ----

// ClipLayer plays a moment of the title itself (muted, or with its sound
// rising gently on a title's page, as on Netflix), when it has no
// trailer: the stream Play would use (looked up now, so Play then starts at
// once), from a little before where you stopped (a mini "previously") or,
// for a title not started, from early on, too early to spoil much. Like the
// trailer it sits under the picture and says when its first frame is up, and
// stops after a while, or whenever this screen isn't in front (so it never
// shares the TV's video decoder with the player). It draws into a
// TextureView, which is clipped, rounded and layered like the rest of the
// screen (a SurfaceView would cut a hole through the app instead), cropped
// to fill its box whatever the video's shape.
@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
@Composable
fun ClipLayer(api: CueApi, tile: Tile, modifier: Modifier = Modifier, sound: Boolean = false, stop: Boolean = false, onShown: (Boolean) -> Unit = {}) {
    val ctx = LocalContext.current
    if (!trailersFit(ctx)) return
    val key = "${tile.kind}-${tile.tmdbId}-${tile.season ?: 0}-${tile.episode ?: 0}"
    var url by remember(key) { mutableStateOf<String?>(null) }
    var shown by remember(key) { mutableStateOf(false) }
    var ended by remember(key) { mutableStateOf(false) }
    var fading by remember(key) { mutableStateOf(false) }
    LaunchedEffect(key) {
        delay(TRAILER_REST_MS)
        val path = if (tile.kind == "tv") "/api/play/tmdb/tv/${tile.tmdbId}/${tile.season ?: 1}/${tile.episode ?: 1}" else "/api/play/tmdb/movie/${tile.tmdbId}"
        url = runCatching { api.obj(path).optString("url").ifEmpty { null } }.getOrNull()
        if (url == null) return@LaunchedEffect
        delay(45_000)
        fading = true
        delay(900)
        shown = false
        delay(900)
        ended = true
    }
    LaunchedEffect(shown) { onShown(shown) }
    // Play was pressed: the clip lets go of the decoder and the connection
    // straight away, instead of loading on until the player's screen opens.
    LaunchedEffect(stop) {
        if (stop) { shown = false; ended = true }
    }
    val u = url ?: return
    if (ended) return
    val crop = remember(u) { VideoCrop() }
    val player = remember(u) {
        // Over the client the player uses too, so Play finds the connection
        // to the file's server already open.
        androidx.media3.exoplayer.ExoPlayer.Builder(ctx)
            .setMediaSourceFactory(androidx.media3.exoplayer.source.DefaultMediaSourceFactory(app.cue.tv.StartCache.previewSource("CueTV/1")))
            .build().apply {
            volume = 0f
            // The English sound, where the file has several.
            trackSelectionParameters = trackSelectionParameters.buildUpon().setPreferredAudioLanguage("en").build()
            setMediaItem(androidx.media3.common.MediaItem.fromUri(u))
            var placed = false
            addListener(object : androidx.media3.common.Player.Listener {
                override fun onPlaybackStateChanged(state: Int) {
                    if (state != androidx.media3.common.Player.STATE_READY || placed) return
                    placed = true
                    val dur = duration.takeIf { it > 0 } ?: return
                    val p = tile.progress
                    val at = if (p != null && p > 0.02) (p * dur).toLong() - 20_000 else dur / 10
                    seekTo(at.coerceIn(0, dur - 5_000))
                }
                override fun onVideoSizeChanged(size: androidx.media3.common.VideoSize) {
                    if (size.width > 0 && size.height > 0) crop.video(size.width * size.pixelWidthHeightRatio / size.height)
                }
                override fun onRenderedFirstFrame() { if (placed) shown = true }
            })
            prepare()
            playWhenReady = true
        }
    }
    // The sound rises once the picture shows, and falls before it goes.
    LaunchedEffect(player, shown, fading) {
        if (!sound) return@LaunchedEffect
        val to = if (shown && !fading) 0.7f else 0f
        val from = player.volume
        for (i in 1..12) {
            player.volume = from + (to - from) * i / 12f
            delay(if (to > from) 120 else 70)
        }
    }
    val owner = androidx.compose.ui.platform.LocalLifecycleOwner.current
    androidx.compose.runtime.DisposableEffect(player, owner) {
        val watch = androidx.lifecycle.LifecycleEventObserver { _, e ->
            if (e == androidx.lifecycle.Lifecycle.Event.ON_PAUSE) { player.stop(); shown = false; ended = true }
        }
        owner.lifecycle.addObserver(watch)
        onDispose {
            owner.lifecycle.removeObserver(watch)
            player.release()
        }
    }
    AndroidView(
        factory = { c ->
            android.view.TextureView(c).apply {
                isFocusable = false
                crop.view = this
                addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ -> crop.apply() }
                player.setVideoTextureView(this)
            }
        },
        onRelease = { crop.view = null },
        modifier = modifier,
    )
}

// Crops a video to fill its TextureView, as ContentScale.Crop does a picture
// (a TextureView on its own stretches the video to the box).
private class VideoCrop {
    var view: android.view.TextureView? = null
    private var aspect = 0f

    fun video(a: Float) {
        aspect = a
        view?.post { apply() }
    }

    fun apply() {
        val v = view ?: return
        val w = v.width.toFloat()
        val h = v.height.toFloat()
        if (w <= 0f || h <= 0f || aspect <= 0f) return
        val box = w / h
        val m = android.graphics.Matrix()
        if (aspect > box) m.setScale(aspect / box, 1f, w / 2, h / 2) else m.setScale(1f, box / aspect, w / 2, h / 2)
        v.setTransform(m)
    }
}

// ---- Home's banner, alive ----

// BannerPreview plays the title's own preview clip (cut by the server: a
// small 720p file, light for the TV to decode, so the rows below stay
// smooth), muted, once the highlight has rested on a title for a moment.
// While the server is still making it, it asks again every couple of
// seconds; moving on cancels it. It fades in over the banner's picture once
// its first frame is up and plays for up to a minute.
@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
@Composable
fun BannerPreview(api: CueApi, tile: Tile, modifier: Modifier = Modifier, onShown: (Boolean) -> Unit = {}) {
    val ctx = LocalContext.current
    if (!trailersFit(ctx) || tile.tmdbId <= 0) return // (another app's title has no clip)
    val key = "${tile.kind}-${tile.tmdbId}-${tile.season ?: 0}-${tile.episode ?: 0}"
    var url by remember(key) { mutableStateOf<String?>(null) }
    var shown by remember(key) { mutableStateOf(false) }
    var ended by remember(key) { mutableStateOf(false) }
    LaunchedEffect(key) {
        delay(1500)
        val path = "/api/watch/preview/${tile.kind}/${tile.tmdbId}?season=${tile.season ?: 1}&episode=${tile.episode ?: 1}"
        for (attempt in 0 until 45) {
            val a = runCatching { api.obj(path) }.getOrNull() ?: return@LaunchedEffect
            val u = a.optString("url")
            if (u.isNotEmpty()) {
                url = api.server.trimEnd('/') + u
                break
            }
            if (!a.optBoolean("pending")) return@LaunchedEffect
            delay(2000)
        }
        if (url == null) return@LaunchedEffect
        delay(60_000)
        shown = false
        delay(700)
        ended = true
    }
    LaunchedEffect(shown) { onShown(shown) }
    DisposableEffectOnLeave { onShown(false) }
    val u = url ?: return
    if (ended) return
    val player = remember(u) {
        // The clip comes from Cue itself: signed in, as this profile.
        val http = androidx.media3.datasource.DefaultHttpDataSource.Factory()
            .setUserAgent("CueTV/1 (native)")
            .setDefaultRequestProperties(
                buildMap {
                    api.cookie.takeIf { it.isNotEmpty() }?.let { put("Cookie", it) }
                    api.profileToken.takeIf { it.isNotEmpty() }?.let { put("X-Cue-Profile", it) }
                },
            )
        androidx.media3.exoplayer.ExoPlayer.Builder(ctx)
            .setMediaSourceFactory(androidx.media3.exoplayer.source.DefaultMediaSourceFactory(http))
            .build().apply {
                volume = 0f
                // Played once, then the picture comes back (no looping).
                repeatMode = androidx.media3.common.Player.REPEAT_MODE_OFF
                setMediaItem(androidx.media3.common.MediaItem.fromUri(u))
                addListener(object : androidx.media3.common.Player.Listener {
                    override fun onRenderedFirstFrame() { shown = true }
                    override fun onPlaybackStateChanged(state: Int) {
                        if (state == androidx.media3.common.Player.STATE_ENDED) shown = false
                    }
                })
                prepare()
                playWhenReady = true
            }
    }
    val owner = androidx.compose.ui.platform.LocalLifecycleOwner.current
    androidx.compose.runtime.DisposableEffect(player, owner) {
        val watch = androidx.lifecycle.LifecycleEventObserver { _, e ->
            if (e == androidx.lifecycle.Lifecycle.Event.ON_PAUSE) { player.stop(); shown = false; ended = true }
        }
        owner.lifecycle.addObserver(watch)
        onDispose {
            owner.lifecycle.removeObserver(watch)
            player.release()
        }
    }
    val alpha by animateFloatAsState(if (shown) 1f else 0f, tween(700), label = "banner-preview")
    AndroidView(
        factory = { c ->
            androidx.media3.ui.PlayerView(c).apply {
                useController = false
                isFocusable = false
                resizeMode = androidx.media3.ui.AspectRatioFrameLayout.RESIZE_MODE_ZOOM
                setShutterBackgroundColor(android.graphics.Color.TRANSPARENT)
                this.player = player
            }
        },
        modifier = modifier.graphicsLayer { this.alpha = alpha },
    )
}

// Runs once when the caller leaves the screen (or the title changes).
@Composable
private fun DisposableEffectOnLeave(leave: () -> Unit) {
    androidx.compose.runtime.DisposableEffect(Unit) { onDispose { leave() } }
}

/** Loading: the Cue mark gently breathing (growing and fading a touch), not a spinning ring. */
@androidx.compose.runtime.Composable
fun LoadingMark(size: androidx.compose.ui.unit.Dp) {
    val t = androidx.compose.animation.core.rememberInfiniteTransition(label = "loading")
    val k by t.animateFloat(
        0f, 1f,
        androidx.compose.animation.core.infiniteRepeatable(
            androidx.compose.animation.core.tween(900, easing = androidx.compose.animation.core.FastOutSlowInEasing),
            androidx.compose.animation.core.RepeatMode.Reverse,
        ),
        label = "breath",
    )
    androidx.compose.foundation.Image(
        androidx.compose.ui.res.painterResource(app.cue.tv.R.drawable.ic_cue_mark), contentDescription = "Loading",
        modifier = Modifier.size(size).graphicsLayer {
            alpha = 0.55f + 0.45f * k
            scaleX = 0.92f + 0.12f * k
            scaleY = 0.92f + 0.12f * k
        },
    )
}
