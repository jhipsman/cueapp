package app.cue.tv.home

import android.content.Context
import android.graphics.Bitmap
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.ui.layout.layout
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.OutlinedTextField
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.foundation.focusGroup
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.tv.material3.Text
import com.google.zxing.BarcodeFormat
import com.google.zxing.EncodeHintType
import com.google.zxing.qrcode.QRCodeWriter
import kotlinx.coroutines.delay

// Search: the field and the ways in down the left (the TV's keyboard, Speak
// where the TV lets apps listen, a phone through the QR code, recent
// searches), and the posters on the right: until something's typed, titles
// picked for the profile and the genres as coloured tiles (as on the
// phone); then what matches, as you go, with more like the best match.
//
// A Fire TV keeps its remote's microphone for Alexa, so the phone is how Cue
// hears you there: scan the code, then type or say it on the phone, and the
// words show up here (the server passes them along, /api/watch/remote).

// Genres to browse before anything's typed: TMDB's ids for films and
// shows, and each tile's colours (as on the phone and the web).
private data class Genre(val name: String, val movie: Int?, val tv: Int?, val from: Long, val to: Long)
private val GENRES = listOf(
    Genre("Action", 28, 10759, 0xFFFF512F, 0xFFDD2476), Genre("Comedy", 35, 35, 0xFFF7B733, 0xFFFC4A1A),
    Genre("Drama", 18, 18, 0xFF614385, 0xFF516395), Genre("Sci-Fi", 878, 10765, 0xFF00C6FF, 0xFF0072FF),
    Genre("Documentary", 99, 99, 0xFF11998E, 0xFF38EF7D), Genre("Family", 10751, 10751, 0xFF56AB2F, 0xFFA8E063),
    Genre("Animation", 16, 16, 0xFFEE9CA7, 0xFFC471ED), Genre("Crime", 80, 80, 0xFF434343, 0xFF8E0E00),
    Genre("Mystery", 9648, 9648, 0xFF141E30, 0xFF4B6CB7), Genre("Thriller", 53, null, 0xFF232526, 0xFFB31217),
    Genre("Romance", 10749, null, 0xFFFF758C, 0xFFFF7EB3), Genre("Reality", null, 10764, 0xFFF857A6, 0xFFFF5858),
    Genre("Kids", 10751, 10762, 0xFF36D1DC, 0xFF5B86E5), Genre("Fantasy", 14, 10765, 0xFF8E2DE2, 0xFF4A00E0),
    Genre("History & War", 10752, 10768, 0xFF7F5A3C, 0xFFC0874F), Genre("Western", 37, 37, 0xFFC79081, 0xFFDFA579),
)

private const val ALPHABET = "ABCDEFGHJKMNPQRSTUVWXYZ23456789" // no 0/O, 1/I/L

@OptIn(ExperimentalLayoutApi::class, androidx.compose.ui.ExperimentalComposeUiApi::class)
@Composable
fun SearchScreen(api: CueApi, memory: FocusMemory, listen: Boolean = false, listened: () -> Unit = {}, onAsk: (() -> Unit)? = null, askFocus: Boolean = false, askFocused: () -> Unit = {}, onCard: (Tile) -> Unit) {
    val askButton = remember { androidx.compose.ui.focus.FocusRequester() }
    // Back from Ask Cue: the highlight onto its button. Asked again until
    // it's there: just after Ask Cue closes (taking the highlighted idea
    // with it) a TV can refuse the first ask, which left nothing
    // highlighted.
    var askLanded by remember { mutableStateOf(false) } // it got there (even if the remote has moved on since)
    LaunchedEffect(askFocus) {
        if (!askFocus) return@LaunchedEffect
        askLanded = false
        // Once it's there, done: the remote may move on at once (Back to
        // the menu), and must not be pulled back.
        for (i in 0 until 12) {
            kotlinx.coroutines.delay(if (i == 0) 120L else 100L)
            if (askLanded) break
            runCatching { askButton.requestFocus() }
        }
        // A moment for the highlight to settle there before the menu takes
        // visitors again (see MainScreen).
        kotlinx.coroutines.delay(150)
        askFocused()
    }
    val ctx = LocalContext.current
    var query by remember { mutableStateOf("") }

    // Voice, where the TV lets apps listen (Google TV, Android TV).
    val speech = remember {
        android.content.Intent(android.speech.RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
            .putExtra(android.speech.RecognizerIntent.EXTRA_LANGUAGE_MODEL, android.speech.RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            .putExtra(android.speech.RecognizerIntent.EXTRA_PROMPT, "Say a movie or show")
    }
    val canListen = remember { speech.resolveActivity(ctx.packageManager) != null }
    val listener = androidx.activity.compose.rememberLauncherForActivityResult(
        androidx.activity.result.contract.ActivityResultContracts.StartActivityForResult(),
    ) { r ->
        r.data?.getStringArrayListExtra(android.speech.RecognizerIntent.EXTRA_RESULTS)?.firstOrNull()?.let { query = it }
    }
    LaunchedEffect(listen) {
        if (listen) {
            listened()
            if (canListen) runCatching { listener.launch(speech) }
        }
    }

    // A phone, through the code: what it types becomes the search.
    val code = remember { (1..5).map { ALPHABET.random() }.joinToString("") }
    val phoneUrl = "${api.server.trimEnd('/')}/watch/remote/$code"
    LaunchedEffect(code) {
        var seen = 0
        while (true) {
            delay(800)
            val (q, seq) = runCatching { api.remoteSearch(code) }.getOrNull() ?: continue
            if (seq > seen) {
                seen = seq
                query = q
            }
        }
    }

    // Until something's typed: titles picked for this profile (what's like
    // the ones it watched, then what's popular), as the streaming apps open
    // their search.
    var picks by remember { mutableStateOf<Shelf?>(null) }
    LaunchedEffect(Unit) {
        picks = runCatching { api.searchRows("").rows.firstOrNull() }.getOrNull()
    }
    // A genre picked from the tiles: its films and shows, mixed.
    var genre by remember { mutableStateOf<Genre?>(null) }
    // Back from a genre: the tiles again, with the highlight on its tile.
    val genreTiles = remember { GENRES.associateWith { androidx.compose.ui.focus.FocusRequester() } }
    var lastGenre by remember { mutableStateOf<Genre?>(null) }
    androidx.activity.compose.BackHandler(enabled = genre != null && query.trim().length < 2) { lastGenre = genre; genre = null }
    LaunchedEffect(lastGenre, genre) {
        val g = lastGenre ?: return@LaunchedEffect
        if (genre != null) return@LaunchedEffect
        delay(80)
        runCatching { genreTiles[g]?.requestFocus() }
    }
    var genreItems by remember { mutableStateOf<List<Tile>>(emptyList()) }
    LaunchedEffect(genre) {
        val g = genre ?: return@LaunchedEffect
        genreItems = emptyList()
        val films = g.movie?.let { runCatching { api.genre("movie", it) }.getOrDefault(emptyList()) } ?: emptyList()
        val shows = g.tv?.let { runCatching { api.genre("tv", it) }.getOrDefault(emptyList()) } ?: emptyList()
        genreItems = (0 until maxOf(films.size, shows.size)).flatMap { i -> listOfNotNull(films.getOrNull(i), shows.getOrNull(i)) }
    }
    // What a search finds, as rows: a person's films, what it describes
    // ("funny 90s movies"), a topic ("zombies"), titles named like it.
    var answer by remember { mutableStateOf<SearchAnswer?>(null) }
    LaunchedEffect(query) {
        val q = query.trim()
        if (q.length < 2) { answer = null; return@LaunchedEffect }
        delay(350)
        answer = runCatching { api.searchRows(q) }.getOrDefault(answer ?: SearchAnswer(null, null, emptyList()))
    }
    val results = answer?.rows?.flatMap { it.items }
    var recent by remember { mutableStateOf(recentSearches(ctx)) }
    val open: (Tile) -> Unit = { c ->
        val q = query.trim()
        if (q.length >= 2) { saveRecent(ctx, q); recent = recentSearches(ctx) }
        onCard(c)
    }

    // Coming over from the side menu, the highlight lands on Ask Cue (top
    // left), not on whatever on the right happens to be level with Search.
    Row(Modifier.fillMaxSize().focusProperties {
        if (onAsk != null) enter = { askButton }
    }.focusGroup()) {
        // ---- the ways in ----
        Column(
            Modifier.width(400.dp).fillMaxHeight()
                .background(Brush.horizontalGradient(0f to Color(0x66101318), 1f to Color.Transparent))
                .padding(start = Gutter, end = 28.dp, top = 22.dp),
        ) {
            Text("Search", fontFamily = Type.display(), fontSize = 34.sp, fontWeight = FontWeight.Bold, color = Color.White, modifier = Modifier.rise(0))
            Spacer(Modifier.height(14.dp))
            // Ask Cue lives here: first, so coming over from the side menu
            // lands on it rather than on the typing box (and its keyboard).
            if (onAsk != null) {
                Box(Modifier.rise(30)) { Pill("✨  Ask Cue", primary = true, modifier = Modifier.focusRequester(askButton).onFocusChanged { if (it.hasFocus) askLanded = true }, onClick = onAsk) }
                Spacer(Modifier.height(12.dp))
            }
            OutlinedTextField(
                query, { query = it }, singleLine = true, colors = fieldColors(),
                placeholder = { androidx.compose.material3.Text("Movies and shows") },
                leadingIcon = { androidx.compose.material3.Text("🔍", fontSize = 16.sp) },
                shape = RoundedCornerShape(14.dp),
                modifier = Modifier.fillMaxWidth().leaveWithArrows().rise(60),
            )
            if (canListen) {
                Spacer(Modifier.height(10.dp))
                Box(Modifier.rise(100)) { Pill("🎙  Speak") { runCatching { listener.launch(speech) } } }
            }
            Spacer(Modifier.height(20.dp))
            PhoneCard(phoneUrl, code, Modifier.rise(140))
            if (recent.isNotEmpty()) {
                Spacer(Modifier.height(20.dp))
                Text("RECENT", fontSize = 11.sp, fontWeight = FontWeight.Bold, color = Dim, letterSpacing = 1.5.sp)
                Spacer(Modifier.height(8.dp))
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    recent.forEach { r -> Pill(r) { query = r } }
                }
            }
        }
        // ---- the posters ----
        Column(Modifier.weight(1f).fillMaxHeight().padding(top = 26.dp)) {
            val shown = results
            val q = query.trim()
            val g = genre
            if (shown == null && g == null) {
                // Nothing typed: picks for this profile, then the genres.
                PicksAndGenres(picks, memory, genreTiles, open) { genre = it }
                return@Column
            }
            val heading = when {
                shown == null && g != null -> g.name
                shown.isNullOrEmpty() -> "Nothing matches “$q”"
                answer?.didYouMean != null -> "Showing results for “${answer?.didYouMean}”"
                else -> "Results for “$q”"
            }
            Row(verticalAlignment = Alignment.CenterVertically) {
                if (shown == null && g != null) {
                    // The genre's colours, small, beside its name.
                    Box(Modifier.padding(start = 4.dp, end = 10.dp).size(14.dp).clip(RoundedCornerShape(4.dp))
                        .background(Brush.linearGradient(listOf(Color(g.from), Color(g.to)))))
                }
                Text(heading, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = Color.White, modifier = Modifier.padding(start = 4.dp))
            }
            if (shown != null && shown.isEmpty()) {
                Text("Try fewer words, or another spelling.", fontSize = 13.sp, color = Dim, modifier = Modifier.padding(start = 4.dp, top = 6.dp))
            }
            if (shown == null && g != null) {
                Text("Back for every genre", fontSize = 12.sp, color = Dim, modifier = Modifier.padding(start = 4.dp, top = 4.dp))
            }
            val rows = answer?.rows.orEmpty()
            if (rows.size > 1) {
                // More than one kind of answer: a row each, under its heading.
                androidx.compose.foundation.lazy.LazyColumn(contentPadding = PaddingValues(top = 6.dp, bottom = 48.dp),
                    verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    items(rows.size, key = { rows[it].key }) { i -> EdgeRow { CardRow(rows[i], memory, onClick = open) } }
                }
            } else {
                PosterGrid(shown ?: genreItems, memory,
                    if (shown != null) "search" else "genre-${g?.name}", open, sidePadding = 4.dp)
            }
        }
    }
}

// A card row in the posters' column: wider by the screen's margin and
// moved left by it, so it lines up with the headings and still runs off
// the screen's right edge. (Rows keep the screen's margin; here that's the
// column's edge.)
@Composable
private fun EdgeRow(content: @Composable () -> Unit) {
    Box(Modifier.layout { m, c ->
        val extra = (Gutter - 4.dp).roundToPx()
        val p = m.measure(c.copy(minWidth = c.maxWidth + extra, maxWidth = c.maxWidth + extra))
        layout(c.maxWidth, p.height) { p.place(-extra, 0) }
    }) { content() }
}

// Search before anything's typed: the profile's picks in a row, then every
// genre as a coloured tile, three across, Documentary near the top.
@Composable
private fun PicksAndGenres(picks: Shelf?, memory: FocusMemory, tiles: Map<Genre, androidx.compose.ui.focus.FocusRequester>, open: (Tile) -> Unit, pick: (Genre) -> Unit) {
    val rows = GENRES.chunked(3)
    androidx.compose.foundation.lazy.LazyColumn(contentPadding = PaddingValues(bottom = 48.dp)) {
        // Always the first item, even before the picks arrive: a list keeps
        // its place by the first item it shows, so picks arriving later
        // would otherwise open the page scrolled past them.
        item(key = "picks") {
            if (picks != null && picks.items.isNotEmpty()) {
                EdgeRow { CardRow(Shelf("search-recommended", picks.title, picks.items), memory, onClick = open) }
            } else {
                Spacer(Modifier.height(1.dp))
            }
        }
        item(key = "genres-title") {
            Text("Browse by genre", fontSize = 17.sp, letterSpacing = (-0.3).sp, fontWeight = FontWeight.SemiBold, color = Color(0xF2FFFFFF),
                modifier = Modifier.padding(start = 4.dp, top = if (picks == null) 6.dp else 0.dp, bottom = 12.dp))
        }
        items(rows.size, key = { "genres-$it" }) { i ->
            Row(Modifier.padding(start = 4.dp, end = Gutter, bottom = 14.dp), horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                rows[i].forEach { g -> GenreTile(g, Modifier.weight(1f).focusRequester(tiles.getValue(g))) { pick(g) } }
                repeat(3 - rows[i].size) { Spacer(Modifier.weight(1f)) }
            }
        }
    }
}

// One genre: its name on its colours, with a soft circle in the corner (as
// on the phone). The one the remote is on gets a white ring and lifts.
@Composable
private fun GenreTile(g: Genre, modifier: Modifier = Modifier, onClick: () -> Unit) {
    val shape = RoundedCornerShape(CardCorner)
    androidx.tv.material3.Surface(
        onClick = onClick,
        modifier = modifier.height(72.dp),
        shape = androidx.tv.material3.ClickableSurfaceDefaults.shape(shape),
        scale = androidx.tv.material3.ClickableSurfaceDefaults.scale(focusedScale = if (lightMode()) 1f else 1.05f),
        border = androidx.tv.material3.ClickableSurfaceDefaults.border(
            focusedBorder = androidx.tv.material3.Border(androidx.compose.foundation.BorderStroke(3.dp, Color.White), shape = shape),
        ),
        colors = androidx.tv.material3.ClickableSurfaceDefaults.colors(containerColor = Color.Transparent, focusedContainerColor = Color.Transparent),
    ) {
        Box(Modifier.fillMaxSize().background(Brush.linearGradient(listOf(Color(g.from), Color(g.to))))) {
            Box(Modifier.align(Alignment.TopEnd).layout { m, c ->
                val d = (c.maxWidth * 0.55f).toInt()
                val p = m.measure(androidx.compose.ui.unit.Constraints.fixed(d, d))
                layout(0, 0) { p.place(-d * 2 / 3, -d / 3) }
            }.clip(androidx.compose.foundation.shape.CircleShape).background(Color(0x24FFFFFF)))
            Box(Modifier.fillMaxSize().background(Brush.verticalGradient(0.4f to Color.Transparent, 1f to Color(0x47000000))))
            Text(g.name, fontFamily = Type.display(), fontSize = 16.sp, fontWeight = FontWeight.ExtraBold, color = Color.White, maxLines = 1,
                overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis,
                modifier = Modifier.align(Alignment.BottomStart).padding(start = 14.dp, end = 10.dp, bottom = 9.dp))
        }
    }
}

// The QR code for searching from a phone, with its address in words for
// anyone without a camera app that reads codes.
@Composable
private fun PhoneCard(url: String, code: String, modifier: Modifier = Modifier) {
    val qr = remember(url) { qrBitmap(url, 360) }
    Row(
        modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp))
            .background(Brush.linearGradient(listOf(Color(0x22E4E4E7), Color(0x0FFFFFFF))))
            .border(1.dp, Color(0x1FFFFFFF), RoundedCornerShape(18.dp))
            .padding(14.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        Box(Modifier.size(104.dp).clip(RoundedCornerShape(12.dp)).background(Color.White).padding(6.dp)) {
            if (qr != null) Image(qr.asImageBitmap(), contentDescription = "QR code to search from your phone", modifier = Modifier.fillMaxSize())
        }
        Column(Modifier.weight(1f)) {
            Text("Search from your phone", fontSize = 15.sp, fontWeight = FontWeight.Bold, color = Color.White)
            Spacer(Modifier.height(4.dp))
            Text("Scan with the camera, then type or say it. It shows up here.", fontSize = 12.sp, color = Dim, lineHeight = 16.sp)
            Spacer(Modifier.height(8.dp))
            Text("Code $code", fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = tint(), letterSpacing = 1.sp)
        }
    }
}

internal fun qrBitmap(text: String, size: Int): Bitmap? = runCatching {
    val m = QRCodeWriter().encode(text, BarcodeFormat.QR_CODE, size, size, mapOf(EncodeHintType.MARGIN to 0))
    val px = IntArray(m.width * m.height) { i -> if (m.get(i % m.width, i / m.width)) 0xFF0B0C0F.toInt() else 0xFFFFFFFF.toInt() }
    Bitmap.createBitmap(px, m.width, m.height, Bitmap.Config.ARGB_8888)
}.getOrNull()

// The last few searches that led somewhere, newest first.
private fun recentSearches(ctx: Context): List<String> =
    (ctx.getSharedPreferences("cue", Context.MODE_PRIVATE).getString("recentSearches", "") ?: "").split('\n').filter { it.isNotBlank() }

private fun saveRecent(ctx: Context, q: String) {
    val list = (listOf(q) + recentSearches(ctx).filter { !it.equals(q, ignoreCase = true) }).take(6)
    ctx.getSharedPreferences("cue", Context.MODE_PRIVATE).edit().putString("recentSearches", list.joinToString("\n")).apply()
}
