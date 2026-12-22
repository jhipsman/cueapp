@file:OptIn(androidx.tv.material3.ExperimentalTvMaterial3Api::class)

package app.cue.tv.home

import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.os.SystemClock
import android.util.Log
import android.webkit.JavascriptInterface
import android.webkit.WebView
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.tv.material3.Text
import app.cue.tv.Server
import coil.compose.AsyncImage
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.json.JSONObject

// The trailer feed: one trailer after another, full screen, in a mix
// (For you, Comedy, Documentary…). Up and Down (or the remote's skip keys)
// flip to the next or the one before; a trailer that ends moves on by
// itself. Watch opens the title's page, ＋ puts it on My List, 👎 means
// Not interested (it's gone from every mix and Home). The mix and the
// trailer you were on are kept, so the feed opens where you left it.
//
// The trailers are YouTube's (the official one for each title), played in
// YouTube's own player in a WebView (assets/trailer-player.html). Flipping
// is quick because there are two players: while one plays, the other has
// the next trailer loaded and waiting on its first frame. Light mode keeps
// to one player. How long each flip took goes to the log (CueTrailers), for
// testing on a real TV.
class TrailersActivity : ComponentActivity() {
    private var player: TrailerPlayer? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val server = Server.address(this) ?: run { finish(); return }
        val api = CueApi(this, server)
        FrameStats.track(this)
        FrameStats.screen = "trailers"
        setContent {
            remember { CueTheme.from(api); true }
            val accent = CueTheme.accent
            androidx.tv.material3.MaterialTheme(
                colorScheme = androidx.tv.material3.darkColorScheme(primary = accent, onPrimary = Color.Black, surface = Panel, background = Color.Black),
            ) {
                CompositionLocalProvider(LocalAccent provides accent, LocalApi provides api) {
                    androidx.tv.material3.ProvideTextStyle(androidx.compose.ui.text.TextStyle(fontFamily = Type.text())) {
                        TrailerFeed(api, onPlayer = { player = it }, openTitle = { t ->
                            setResult(RESULT_OK, Intent().putExtra(RESULT_KIND, t.kind).putExtra(RESULT_ID, t.tmdbId)
                                .putExtra(RESULT_TITLE, t.title).putExtra(RESULT_POSTER, t.poster).putExtra(RESULT_BACKDROP, t.backdrop))
                            finish()
                        }, close = { finish() })
                    }
                }
            }
        }
    }

    override fun onPause() {
        player?.pause()
        super.onPause()
    }

    override fun onResume() {
        super.onResume()
        player?.resume()
    }

    override fun onDestroy() {
        player?.release()
        FrameStats.untrack(this)
        super.onDestroy()
    }

    companion object {
        const val RESULT_KIND = "kind"
        const val RESULT_ID = "tmdbId"
        const val RESULT_TITLE = "title"
        const val RESULT_POSTER = "poster"
        const val RESULT_BACKDROP = "backdrop"
    }
}

// ---- What the server says

data class TrailerMix(val key: String, val title: String, val from: Color, val to: Color)

data class TrailerItem(val tile: Tile, val trailer: String, val inList: Boolean)

private fun hexColour(s: String, fallback: Color): Color =
    runCatching { Color(android.graphics.Color.parseColor(s)) }.getOrDefault(fallback)

suspend fun CueApi.trailerMixes(): List<TrailerMix> {
    val a = obj("/api/watch/trailers").optJSONArray("mixes") ?: return emptyList()
    return (0 until a.length()).map { a.getJSONObject(it) }.map {
        TrailerMix(it.optString("key"), it.optString("title"), hexColour(it.optString("from"), Color.DarkGray), hexColour(it.optString("to"), Color.Black))
    }
}

suspend fun CueApi.trailerFeed(mix: String): List<TrailerItem> {
    val a = obj("/api/watch/trailers/$mix").optJSONArray("items") ?: return emptyList()
    return (0 until a.length()).map { a.getJSONObject(it) }.mapNotNull { o: JSONObject ->
        o.optString("trailer").takeIf { it.isNotEmpty() }?.let { TrailerItem(Tile.from(o), it, o.optBoolean("inList")) }
    }
}

// Where the feed was: the mix, and the title it was on in each mix.
private object FeedPlace {
    private fun prefs(ctx: Context) = ctx.getSharedPreferences("trailers", Context.MODE_PRIVATE)
    fun mix(ctx: Context): String = prefs(ctx).getString("mix", null) ?: "for-you"
    fun at(ctx: Context, mix: String): String? = prefs(ctx).getString("at-$mix", null)
    fun save(ctx: Context, mix: String, key: String?) {
        prefs(ctx).edit().putString("mix", mix).apply { if (key != null) putString("at-$mix", key) }.apply()
    }
}

private val TrailerItem.place get() = "${tile.kind}-${tile.tmdbId}"

// ---- The two YouTube players

// TrailerPlayer drives the page's two players: [show] puts a trailer on
// screen (at once when it's the one waiting) and starts the next one
// loading behind it. The page's news comes back on the main thread.
class TrailerPlayer(private val web: WebView, private val twoPlayers: Boolean, private val onNews: (String, String, String) -> Unit) {
    private val slots = mutableMapOf<String, String>() // slot ("a"/"b") -> video id
    private val held = mutableSetOf<String>() // video ids loaded and waiting
    private var front = "b"
    private var paused = false
    var current: String = ""
        private set

    // When the current flip began, and whether its trailer was waiting.
    private var flipAt = 0L
    private var flipHeld = false

    // What's said before the page has loaded waits for it.
    private var pageUp = false
    private val waiting = mutableListOf<String>()

    init {
        web.webViewClient = object : android.webkit.WebViewClient() {
            override fun onPageFinished(view: WebView?, url: String?) {
                pageUp = true
                waiting.forEach { web.evaluateJavascript(it, null) }
                waiting.clear()
            }
        }
    }

    private fun js(s: String) {
        if (pageUp) web.evaluateJavascript(s, null) else waiting.add(s)
    }

    fun show(id: String, next: String?) {
        current = id
        flipAt = SystemClock.elapsedRealtime()
        val ready = slots.entries.firstOrNull { it.value == id }?.key
        flipHeld = ready != null && id in held
        if (ready != null) {
            front = ready
            js("cue.show('$front')")
        } else {
            front = if (front == "a") "b" else "a"
            slots[front]?.let { held.remove(it) }
            slots[front] = id
            js("cue.load('$front', '${safe(id)}', true); cue.show('$front')")
        }
        if (twoPlayers && next != null && next != id) {
            val back = if (front == "a") "b" else "a"
            if (slots[back] != next) {
                slots[back]?.let { held.remove(it) }
                slots[back] = next
                js("cue.load('$back', '${safe(next)}', false)")
            }
        }
    }

    fun pause() { paused = true; js("cue.pause()") }
    fun resume() { if (paused) { paused = false; js("cue.play()") } }
    fun toggle() = if (paused) resume() else pause()
    fun release() {
        runCatching { js("cue.stopAll()") }
        web.destroy()
    }

    @JavascriptInterface fun ready(slot: String) = post { onNews(slot, "", "ready") }
    @JavascriptInterface fun state(slot: String, id: String, state: String) = post {
        if (state == "held") held.add(id)
        if (state == "playing" && id == current && flipAt > 0) {
            Log.i("CueTrailers", "flip ${SystemClock.elapsedRealtime() - flipAt} ms (${if (flipHeld) "was waiting" else "loaded on the spot"})")
            flipAt = 0
        }
        if (state == "playing" || state == "paused") paused = state == "paused" && id == current
        onNews(slot, id, state)
    }
    @JavascriptInterface fun error(slot: String, id: String, code: Int) = post { onNews(slot, id, "error:$code") }

    private fun post(f: () -> Unit) { web.post(f) }

    companion object {
        // YouTube ids are letters, digits, - and _: nothing else goes into the page.
        fun safe(id: String) = id.filter { it.isLetterOrDigit() || it == '-' || it == '_' }
    }
}

@SuppressLint("SetJavaScriptEnabled")
private fun trailerWebView(ctx: Context): WebView = WebView(ctx).apply {
    isFocusable = false
    isFocusableInTouchMode = false
    setBackgroundColor(android.graphics.Color.BLACK)
    settings.javaScriptEnabled = true
    settings.domStorageEnabled = true
    settings.mediaPlaybackRequiresUserGesture = false
}

// ---- The feed

@Composable
fun TrailerFeed(api: CueApi, onPlayer: (TrailerPlayer?) -> Unit, openTitle: (Tile) -> Unit, close: () -> Unit) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    val light = lightMode()
    var mixes by remember { mutableStateOf<List<TrailerMix>>(emptyList()) }
    var mix by remember { mutableStateOf(FeedPlace.mix(ctx)) }
    val items = remember { mutableStateListOf<TrailerItem>() }
    var at by remember { mutableIntStateOf(0) }
    var loading by remember { mutableStateOf(true) }
    var problem by remember { mutableStateOf<String?>(null) }
    var playingId by remember { mutableStateOf("") }
    var failsInARow by remember { mutableIntStateOf(0) }
    var picking by remember { mutableStateOf(false) }
    var note by remember { mutableStateOf<String?>(null) }
    var lastKey by remember { mutableLongStateOf(SystemClock.elapsedRealtime()) }
    var calm by remember { mutableStateOf(false) } // the words fade while a trailer plays
    val bad = remember { mutableSetOf<String>() } // trailers YouTube won't play here
    val watchFocus = remember { FocusRequester() }
    val mixFocus = remember { FocusRequester() }

    val current = items.getOrNull(at)
    fun nextAfter(i: Int): TrailerItem? = (1..items.size).asSequence().map { items[(i + it) % items.size] }.firstOrNull { it.trailer !in bad }

    var player by remember { mutableStateOf<TrailerPlayer?>(null) }
    fun flip(by: Int) {
        if (items.isEmpty()) return
        var i = at
        repeat(items.size) {
            i = (i + by + items.size) % items.size
            if (items[i].trailer !in bad) { at = i; return }
        }
    }

    // The mixes, then the mix's titles, opening on the one last watched.
    LaunchedEffect(Unit) { mixes = runCatching { api.trailerMixes() }.getOrDefault(emptyList()) }
    LaunchedEffect(mix) {
        loading = true
        problem = null
        val got = runCatching { api.trailerFeed(mix) }
        items.clear()
        got.getOrNull()?.let { items.addAll(it) }
        val saved = FeedPlace.at(ctx, mix)
        at = items.indexOfFirst { it.place == saved }.coerceAtLeast(0)
        loading = false
        if (got.isFailure) problem = "Couldn't load the trailers. Check that Cue's server is on."
        else if (items.isEmpty()) problem = "No trailers in this mix right now."
        // Watch takes the highlight once it's drawn.
        repeat(10) {
            androidx.compose.runtime.withFrameNanos { }
            if (runCatching { watchFocus.requestFocus() }.isSuccess) return@LaunchedEffect
            delay(50)
        }
    }
    // Each flip: play it (it's usually waiting already) and load the next.
    LaunchedEffect(current?.trailer, player) {
        val p = player ?: return@LaunchedEffect
        val c = current ?: return@LaunchedEffect
        FeedPlace.save(ctx, mix, c.place)
        playingId = ""
        p.show(c.trailer, nextAfter(at)?.trailer)
    }
    // The words step back after a few seconds of no buttons while it plays.
    LaunchedEffect(lastKey, playingId, picking) {
        calm = false
        if (picking || playingId.isEmpty()) return@LaunchedEffect
        delay(6000)
        calm = true
    }
    LaunchedEffect(note) { if (note != null) { delay(2200); note = null } }

    val onNews: (String, String, String) -> Unit = { _, id, state ->
        when {
            id != current?.trailer -> if (state.startsWith("error")) bad.add(id)
            state == "playing" -> { playingId = id; failsInARow = 0 }
            state == "ended" -> flip(1)
            state.startsWith("error") -> {
                // Not allowed outside YouTube, taken down, or YouTube didn't load:
                // on to the next, unless none are playing at all.
                bad.add(id)
                failsInARow++
                if (failsInARow >= 4 || state == "error:-1") problem = "YouTube isn't playing trailers on this TV right now."
                else scope.launch { delay(400); flip(1) }
            }
        }
    }

    // The page's player was made once; it hears the news through the latest copy.
    val news by androidx.compose.runtime.rememberUpdatedState(onNews)

    BackHandler(enabled = picking) { picking = false; runCatching { watchFocus.requestFocus() } }
    BackHandler(enabled = !picking) { close() }

    Box(
        Modifier.fillMaxSize().background(Color.Black).onPreviewKeyEvent { e ->
            if (e.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
            lastKey = SystemClock.elapsedRealtime()
            if (picking) return@onPreviewKeyEvent false
            when (e.key) {
                Key.DirectionDown, Key.MediaFastForward, Key.MediaNext, Key.ChannelDown -> { flip(1); true }
                Key.DirectionUp, Key.MediaRewind, Key.MediaPrevious, Key.ChannelUp -> { flip(-1); true }
                Key.MediaPlayPause, Key.MediaPlay, Key.MediaPause -> { player?.toggle(); true }
                else -> false
            }
        },
    ) {
        AndroidView(
            factory = { c ->
                trailerWebView(c).also { w ->
                    val p = TrailerPlayer(w, twoPlayers = !light) { slot, id, state -> news(slot, id, state) }
                    w.addJavascriptInterface(p, "CueTrailers")
                    // Served as if from Cue's own address: YouTube's player wants
                    // to know which site it's on.
                    val html = c.assets.open("trailer-player.html").bufferedReader().use { it.readText() }
                    w.loadDataWithBaseURL(api.server.trimEnd('/') + "/", html, "text/html", "utf-8", null)
                    player = p
                    onPlayer(p)
                }
            },
            modifier = Modifier.fillMaxSize(),
        )
        DisposableEffect(Unit) { onDispose { onPlayer(null) } }

        // The title's picture until its trailer is playing.
        val still by animateFloatAsState(if (current != null && playingId == current.trailer) 0f else 1f, tween(if (light) 0 else 300), label = "still")
        if (current != null && still > 0f) {
            AsyncImage(model = current.tile.backdrop, contentDescription = null, contentScale = ContentScale.Crop,
                modifier = Modifier.fillMaxSize().alpha(still))
        }
        // Shade at the bottom, for the words.
        Box(Modifier.fillMaxSize().background(Brush.verticalGradient(0.5f to Color.Transparent, 1f to Color(0xE6000000))))

        val words by animateFloatAsState(if (calm) 0f else 1f, tween(if (calm) 900 else 200), label = "words")
        val thisMix = mixes.firstOrNull { it.key == mix }
        Column(Modifier.align(Alignment.BottomStart).padding(start = Gutter, end = Gutter, bottom = 40.dp).widthIn(max = 720.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text((thisMix?.title ?: "Trailers").uppercase(), fontSize = 12.sp, fontWeight = FontWeight.Bold, letterSpacing = 1.4.sp,
                    color = Color.White, modifier = Modifier.clip(RoundedCornerShape(6.dp))
                        .background(Brush.horizontalGradient(listOf(thisMix?.from ?: Color.DarkGray, thisMix?.to ?: Color.Black)))
                        .padding(horizontal = 9.dp, vertical = 4.dp))
                if (items.isNotEmpty()) Text("  ${at + 1} of ${items.size}", fontSize = 12.sp, color = Dim)
            }
            Spacer(Modifier.height(12.dp))
            if (current != null) {
                TitleMark(current.tile.title, rememberLogo(api, current.tile.kind, current.tile.tmdbId), 420.dp, 110.dp, 40.sp)
                Column(Modifier.alpha(words)) {
                    Spacer(Modifier.height(10.dp))
                    FactsRow(current.tile, extra = listOf(if (current.tile.kind == "tv") "Series" else "Film"))
                    current.tile.overview?.let {
                        Spacer(Modifier.height(8.dp))
                        Text(it, fontSize = 14.sp, lineHeight = 19.sp, color = Color(0xD9FFFFFF), maxLines = 2, overflow = TextOverflow.Ellipsis)
                    }
                }
            }
            Spacer(Modifier.height(18.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                Pill("Watch", primary = true, icon = app.cue.tv.R.drawable.ic_cue_play, modifier = Modifier.focusRequester(watchFocus)) {
                    current?.let { openTitle(it.tile) }
                }
                val inList = current?.inList == true
                IconAction(if (inList) "On My List" else "Add to My List", icon = if (inList) app.cue.tv.R.drawable.ic_cue_check else app.cue.tv.R.drawable.ic_cue_add, on = inList) {
                    val c = current ?: return@IconAction
                    val i = at
                    items[i] = c.copy(inList = !c.inList)
                    note = if (!c.inList) "Added to My List" else "Taken off My List"
                    scope.launch { runCatching { api.setInList(c.tile.kind, c.tile.tmdbId, !c.inList) } }
                }
                IconAction("Not interested", icon = app.cue.tv.R.drawable.ic_cue_dislike) {
                    val c = current ?: return@IconAction
                    scope.launch { runCatching { api.setThumb(c.tile.kind, c.tile.tmdbId, "down") } }
                    note = "You won't see ${c.tile.title} again"
                    val i = at
                    items.removeAt(i)
                    if (items.isNotEmpty()) at = i % items.size
                }
                Pill(thisMix?.let { "Mix: ${it.title}" } ?: "Mixes", small = "▾") { picking = true }
            }
            Spacer(Modifier.height(14.dp))
            Text("▲ ▼  more trailers", fontSize = 12.sp, color = Dim, modifier = Modifier.alpha(words))
        }

        note?.let {
            Text(it, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = Color.White,
                modifier = Modifier.align(Alignment.TopEnd).padding(28.dp).clip(RoundedCornerShape(10.dp)).background(Color(0xCC26262B)).padding(horizontal = 16.dp, vertical = 10.dp))
        }
        if (loading) Text("Loading trailers…", fontSize = 16.sp, color = Dim, modifier = Modifier.align(Alignment.Center))
        problem?.let {
            Text(it, fontSize = 17.sp, color = Color.White, modifier = Modifier.align(Alignment.Center)
                .clip(RoundedCornerShape(14.dp)).background(Color(0xCC26262B)).padding(horizontal = 24.dp, vertical = 16.dp))
        }

        // The mixes, down the left side.
        if (picking) {
            LaunchedEffect(Unit) { runCatching { mixFocus.requestFocus() } }
            Box(Modifier.fillMaxHeight().width(320.dp).background(Brush.horizontalGradient(listOf(Color(0xF20B0C0F), Color(0xCC0B0C0F))))) {
                LazyColumn(contentPadding = PaddingValues(start = Gutter, end = 24.dp, top = 48.dp, bottom = 48.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    item { Text("Mixes", fontSize = 22.sp, fontWeight = FontWeight.Bold, color = Color.White, modifier = Modifier.padding(bottom = 8.dp)) }
                    itemsIndexed(mixes, key = { _, m -> m.key }) { _, m ->
                        val mod = if (m.key == mix || (mixes.none { it.key == mix } && m == mixes.first())) Modifier.focusRequester(mixFocus) else Modifier
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Box(Modifier.size(12.dp).clip(RoundedCornerShape(3.dp)).background(Brush.linearGradient(listOf(m.from, m.to))))
                            Spacer(Modifier.width(10.dp))
                            ChoiceTab(m.title, selected = m.key == mix, modifier = mod.fillMaxWidth()) {
                                picking = false
                                if (m.key != mix) mix = m.key
                                runCatching { watchFocus.requestFocus() }
                            }
                        }
                    }
                }
            }
        }
    }
}
