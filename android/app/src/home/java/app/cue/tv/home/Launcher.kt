package app.cue.tv.home

import android.graphics.drawable.Drawable
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.EnterTransition
import androidx.compose.animation.ExitTransition
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.focusable
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.foundation.gestures.LocalBringIntoViewSpec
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
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.State
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.zIndex
import androidx.core.graphics.drawable.toBitmap
import androidx.tv.material3.Border
import androidx.tv.material3.Card
import androidx.tv.material3.CardDefaults
import androidx.tv.material3.Text
import coil.compose.AsyncImage
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.withContext
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.ShaderBrush
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.heightIn

// Cue Home's home screen: what you were watching, big, at the top (from Cue
// or from Netflix and the other apps), then Continue watching, Live TV on
// now, your streaming services, your apps, and Cue's rows for you. The
// remote's Home button always comes back here (HomeSignal).

// One thing in Continue watching: a Cue title, or another app's.
private sealed interface Resume {
    val key: String
    val title: String
    val line: String // the episode, or how long's left
    val image: String?
    val progress: Float?

    data class FromCue(val tile: Tile) : Resume {
        override val key get() = "cue-" + tile.key
        override val title get() = tile.title
        override val line get() = tile.episodeLine.ifEmpty { if (tile.kind == "tv") "Series" else "Film" }
        override val image get() = small(tile.backdrop) ?: tile.poster
        override val progress get() = tile.progress?.toFloat()
    }

    data class FromApp(val next: AppNext, val app: String) : Resume {
        override val key get() = next.key
        override val title get() = next.title
        override val line get() = listOfNotNull(next.episode.takeIf { it.isNotEmpty() }, next.minutesLeft?.let { left(it) }, app).joinToString(" · ")
        override val image get() = next.image
        override val progress get() = next.progress
    }
}

private fun left(min: Int): String = when {
    min < 1 -> "Ending"
    min < 60 -> "${min}m left"
    else -> "${min / 60}h ${min % 60}m left"
}

// Cue's own Continue watching has no time on it: other apps' watched in the
// last day come first, then Cue's, then the rest.
private fun mixed(cue: List<Tile>, apps: List<AppNext>, appName: (String) -> String): List<Resume> {
    val day = System.currentTimeMillis() - 24 * 3600_000L
    val (recent, older) = apps.partition { it.engaged >= day }
    return recent.map { Resume.FromApp(it, appName(it.pkg)) } + cue.map { Resume.FromCue(it) } + older.map { Resume.FromApp(it, appName(it.pkg)) }
}

private var launcherHomeCache: Home? = null
private var servicesCache: List<BrowseService>? = null
private var liveCache: List<Channel>? = null

@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
@Composable
fun LauncherHome(
    api: CueApi,
    playback: Playback,
    memory: FocusMemory,
    takeFocus: Boolean,
    tookFocus: () -> Unit,
    setAmbient: (Tile?) -> Unit,
    onCard: (Tile) -> Unit,
    openService: (BrowseService) -> Unit,
    openLive: () -> Unit,
) {
    val ctx = LocalContext.current
    var home by remember { mutableStateOf(launcherHomeCache) }
    var services by remember { mutableStateOf(servicesCache ?: emptyList()) }
    var live by remember { mutableStateOf(liveCache ?: emptyList()) }
    var appsNext by remember { mutableStateOf<List<AppNext>>(emptyList()) }
    var apps by remember { mutableStateOf<List<TvApp>>(emptyList()) }
    // Read again each time Home comes back: the Home button, or back from
    // Cue's own player or another app (an app or a title was just watched).
    // Back from the player isn't a Home press, so before this, something
    // started in Cue never reached Continue watching until the TV restarted.
    var visits by remember { mutableIntStateOf(0) }
    val owner = androidx.compose.ui.platform.LocalLifecycleOwner.current
    androidx.compose.runtime.DisposableEffect(owner) {
        var away = false
        val watch = androidx.lifecycle.LifecycleEventObserver { _, e ->
            if (e == androidx.lifecycle.Lifecycle.Event.ON_STOP) away = true
            if (e == androidx.lifecycle.Lifecycle.Event.ON_START && away) { away = false; visits++ }
        }
        owner.lifecycle.addObserver(watch)
        onDispose { owner.lifecycle.removeObserver(watch) }
    }
    LaunchedEffect(HomeSignal.presses, visits) {
        withContext(Dispatchers.IO) {
            apps = TvApps.list(ctx)
            appsNext = WatchNext.read(ctx)
        }
        runCatching { api.home() }.getOrNull()?.let { launcherHomeCache = it; home = it }
        if (services.isEmpty()) runCatching { api.browse().services }.getOrNull()?.let { servicesCache = it; services = it }
        runCatching { api.channels() }.getOrNull()?.takeIf { it.configured }?.let { l ->
            val on = l.channels.filter { !it.divider && !it.copy && it.now != null }
                .sortedWith(compareBy({ it.rank }, { if (it.num > 0) it.num else Int.MAX_VALUE })).take(16)
            liveCache = on
            live = on
        }
    }
    val names = remember(apps) { apps.associate { it.pkg to it.label } }
    val h = home
    val cueContinue = h?.rows?.firstOrNull { it.key == "continue" }?.items.orEmpty()
    val resume = remember(cueContinue, appsNext, names) { mixed(cueContinue, appsNext, { names[it] ?: "" }) }
    val forYou = h?.rows?.filter { it.key != "continue" }.orEmpty().take(4)

    // The top: whatever the highlight is on, settled (Continue watching
    // first, before anything is highlighted).
    // Held in a box that only the top and the backdrop read, so moving the
    // highlight redraws them, not every row on the screen (that made
    // scrolling choppy on a TV).
    val spotState = remember { mutableStateOf<Any?>(null) }
    val firstResume by rememberUpdatedState(resume.firstOrNull())
    val heroTile by rememberUpdatedState(h?.hero)
    LaunchedEffect(Unit) {
        snapshotFlow { (spotState.value ?: firstResume) to heroTile }
            .distinctUntilChanged { a, b -> heroKey(a.first) == heroKey(b.first) && a.second?.key == b.second?.key }
            .collectLatest { (shown, hero) ->
                // The big picture changes once the highlight has settled,
                // not at every press while it's moving along a row.
                delay(450)
                setAmbient(
                    when (shown) {
                        is Resume.FromCue -> shown.tile
                        is Resume.FromApp -> Tile("app", 0, shown.title, null, null, null, shown.image, null, shown.progress?.toDouble(), null, null, null, false)
                        is Tile -> shown
                        is Channel -> null
                        else -> hero
                    },
                )
            }
    }
    val setSpot: (Any?) -> Unit = remember { { r -> spotState.value = r } }
    // The highlight starts on Continue watching, so it waits for Cue's rows
    // (the apps are read quicker, and would otherwise take it).
    LaunchedEffect(h != null, takeFocus) {
        if (!takeFocus || h == null) return@LaunchedEffect
        delay(120)
        if (memory.restore(resume.firstOrNull()?.let { "resume/${it.key}" } ?: apps.firstOrNull()?.let { "apps/${it.key}" })) tookFocus()
    }

    // Rows arrive at different times (the apps first, Cue's a moment later):
    // until the remote is in the list, it stays at its top, so a row that
    // arrives above the others doesn't land out of sight.
    val listState = androidx.compose.foundation.lazy.rememberLazyListState()
    var inList by remember { mutableStateOf(false) }
    LaunchedEffect(resume.size, live.size, services.size, apps.size, forYou.size) {
        if (!inList) listState.scrollToItem(0)
    }
    Column(Modifier.fillMaxSize()) {
        TopBar(api)
        LocalAccentColor = LocalAccent.current
        HeroSlot(api, spotState, resume.firstOrNull(), h?.hero)
        CompositionLocalProvider(LocalBringIntoViewSpec provides rememberShelvesSpec()) {
            LazyColumn(Modifier.fillMaxSize().onFocusChanged { inList = it.hasFocus }, state = listState, contentPadding = PaddingValues(top = 4.dp, bottom = 120.dp)) {
                if (resume.isNotEmpty()) item(key = "resume") {
                    Shelf("Continue watching", "${resume.size} in progress" + if (WatchNext.problem == "permission") " · Cue only (see Settings › Cue Home)" else "") {
                        items(resume, key = { it.key }) { r ->
                            ResumeCard(api, r, memory, "resume/${r.key}", onFocus = { setSpot(r) }) {
                                when (r) {
                                    is Resume.FromCue -> onCard(r.tile)
                                    is Resume.FromApp -> WatchNext.open(ctx, r.next)
                                }
                            }
                        }
                    }
                }
                if (live.isNotEmpty()) item(key = "live") {
                    Shelf("Live TV", "On now") {
                        item(key = "guide") { GuideTile(memory, "live/guide", onFocus = { setSpot(null) }, onClick = openLive) }
                        items(live, key = { it.id }) { ch ->
                            ChannelCard(api, ch, memory, "live/${ch.id}", onFocus = { setSpot(ch) }) { playback.playLive(ch, live) }
                        }
                    }
                }
                if (services.isNotEmpty()) item(key = "services") {
                    Shelf("Your services", "What's on each") {
                        items(services, key = { it.key }) { s ->
                            ServiceCard(s, memory, "services/${s.key}", onFocus = { setSpot(null) }) { openService(s) }
                        }
                    }
                }
                if (apps.isNotEmpty()) item(key = "apps") {
                    Shelf("Apps", null) {
                        items(apps.take(14), key = { it.key }) { a ->
                            AppBanner(a, memory, "apps/${a.key}", onFocus = { setSpot(null) }) { TvApps.open(ctx, a.pkg) }
                        }
                    }
                }
                forYou.forEach { r ->
                    item(key = "cue-${r.key}") {
                        CardRow(r, memory, onFocus = { t -> setSpot(t) }, onClick = onCard)
                    }
                }
            }
        }
    }
}

// The top line: the profile, the time.
@Composable
private fun TopBar(api: CueApi) {
    val now by produceState(System.currentTimeMillis()) {
        while (true) {
            value = System.currentTimeMillis()
            delay(15_000)
        }
    }
    val ctx = LocalContext.current
    val clock = remember(now / 60_000) { android.text.format.DateFormat.getTimeFormat(ctx).format(java.util.Date(now)) }
    val day = remember(now / 3_600_000) { java.text.SimpleDateFormat("EEEE, MMMM d", java.util.Locale.getDefault()).format(java.util.Date(now)) }
    Row(Modifier.fillMaxWidth().padding(start = Gutter, end = Gutter, top = 18.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(30.dp).clip(CircleShape).background(LocalAccent.current), contentAlignment = Alignment.Center) {
            AvatarFace(api.profileAvatar, api.profileName, 14.sp)
        }
        HGap(10.dp)
        Text(api.profileName, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = Color.White)
        Spacer(Modifier.weight(1f))
        Text(day, fontSize = 13.sp, color = Dim)
        HGap(14.dp)
        Text(clock, fontFamily = Type.display(), fontSize = 22.sp, fontWeight = FontWeight.Bold, color = Color.White)
    }
}

// The top, reading the highlight itself (see spotState).
@Composable
private fun HeroSlot(api: CueApi, spot: State<Any?>, first: Resume?, forYou: Tile?) {
    Hero(api, spot.value ?: first, forYou)
}

// Shelves going up and down: the highlighted row moves to the top of the
// list with its name in view above it, and stays put while the remote moves
// along it (the highlight's lift used to nudge the list a few pixels).
@Composable
private fun rememberShelvesSpec(): androidx.compose.foundation.gestures.BringIntoViewSpec {
    val density = androidx.compose.ui.platform.LocalDensity.current
    val above = with(density) { 36.dp.toPx() } // the shelf's name and its row's top padding
    val slack = with(density) { 20.dp.toPx() }
    return remember(above, slack) {
        object : androidx.compose.foundation.gestures.BringIntoViewSpec {
            override val scrollAnimationSpec: androidx.compose.animation.core.AnimationSpec<Float>
                get() = scrollSpec(240)

            override fun calculateScrollDistance(offset: Float, size: Float, containerSize: Float): Float {
                val d = offset - above
                return if (kotlin.math.abs(d) < slack) 0f else d
            }
        }
    }
}

// The top: what the highlight is on, big. A title: its own logo art (or
// its name), the year, the episode, the rating and a line about it; another
// app's: its name and where you are; a channel: what's on, until when and
// how far through. The picture behind is the page's (HomeBackdrop).
@Composable
private fun Hero(api: CueApi, spot: Any?, forYou: Tile?) {
    val light = lightMode()
    val shown: Any? = spot ?: forYou
    Box(Modifier.fillMaxWidth().height(168.dp).padding(horizontal = Gutter)) {
        AnimatedContent(
            targetState = shown,
            contentKey = { heroKey(it) },
            // Light mode: the words change at once (a fade is a few slow frames there).
            transitionSpec = { if (light) EnterTransition.None togetherWith ExitTransition.None else fadeIn(tween(260, delayMillis = 80, easing = Settle)) togetherWith fadeOut(tween(110)) },
            label = "launcher-hero",
            modifier = Modifier.align(Alignment.BottomStart),
        ) { s ->
            Column(Modifier.padding(bottom = 10.dp).width(560.dp)) {
                when (s) {
                    is Resume.FromCue -> TitleTop(api, "CONTINUE", s.tile, s.tile.episodeLine)
                    is Tile -> TitleTop(api, "FOR YOU", s, s.episodeLine)
                    is Resume.FromApp -> {
                        Kicker("CONTINUE  ·  ${s.app.ifEmpty { "Another app" }.uppercase()}")
                        Gap(6.dp)
                        BigTitle(s.title)
                        Gap(6.dp)
                        Text(s.line, fontSize = 13.sp, color = Color(0xD9FFFFFF), maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                    is Channel -> {
                        Kicker("●  LIVE  ·  ${s.name.uppercase()}", Color(0xFFFF6B6B))
                        Gap(6.dp)
                        BigTitle(s.now?.title ?: s.name)
                        s.now?.let { now ->
                            Gap(8.dp)
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Text("Until " + android.text.format.DateFormat.getTimeFormat(LocalContext.current).format(java.util.Date(now.stop)),
                                    fontSize = 13.sp, color = Color(0xD9FFFFFF))
                                HGap(12.dp)
                                Box(Modifier.width(160.dp).height(3.dp).drawBehind {
                                    drawRect(Color(0x40FFFFFF))
                                    drawRect(Color.White, size = size.copy(width = size.width * now.progress()))
                                })
                            }
                        }
                    }
                    else -> {}
                }
            }
        }
    }
}

private fun heroKey(s: Any?): String = when (s) {
    is Resume -> s.key
    is Tile -> "t-" + s.key
    is Channel -> "ch-" + s.id
    else -> ""
}

@Composable
private fun Kicker(text: String, color: Color = LocalAccent.current) {
    Text(text, fontSize = 11.sp, fontWeight = FontWeight.Bold, letterSpacing = 2.sp, color = color, maxLines = 1)
}

@Composable
private fun BigTitle(text: String) {
    Text(text, fontFamily = Type.display(), fontSize = 38.sp, fontWeight = FontWeight.Bold, color = Color.White,
        maxLines = 1, overflow = TextOverflow.Ellipsis)
}

// A Cue title at the top: its logo art where it has one, then the year,
// the episode and the rating as small chips, and a line about it.
@Composable
private fun TitleTop(api: CueApi, kicker: String, t: Tile, episode: String) {
    val ex = rememberExtras(api, t.kind, t.tmdbId, ask = t.tmdbId > 0)
    Kicker(kicker)
    Gap(8.dp)
    TitleMark(t.title, ex?.logo, maxWidth = 420.dp, maxHeight = 78.dp, fontSize = 38.sp)
    Gap(10.dp)
    Row(verticalAlignment = Alignment.CenterVertically) {
        val bits = listOfNotNull(t.year?.toString(), if (t.kind == "tv") "Series" else "Film")
        Text(bits.joinToString("   "), fontSize = 13.sp, color = Color(0xD9FFFFFF))
        if (episode.isNotEmpty()) {
            HGap(12.dp)
            Chip(episode.substringBefore(" · "))
        }
        t.rating?.takeIf { it > 0 }?.let {
            HGap(8.dp)
            Chip("★ " + String.format(java.util.Locale.US, "%.1f", it), LocalAccent.current)
        }
    }
    val about = t.recap ?: t.episodeTitle?.let { "“$it”" } ?: t.overview
    if (!about.isNullOrEmpty()) {
        Gap(8.dp)
        Text(about, fontSize = 13.sp, color = Color(0xB3FFFFFF), maxLines = 2, overflow = TextOverflow.Ellipsis, lineHeight = 18.sp)
    }
}

// A small outlined label (the episode, the rating).
@Composable
private fun Chip(text: String, colour: Color = Color(0x66FFFFFF)) {
    Text(text, fontSize = 11.sp, fontWeight = FontWeight.SemiBold, color = Color.White, maxLines = 1,
        modifier = Modifier.border(1.dp, colour, RoundedCornerShape(5.dp)).padding(horizontal = 7.dp, vertical = 2.dp))
}

// A row's name (and a few words beside it), then its things, sideways.
@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
@Composable
private fun Shelf(title: String, note: String?, content: androidx.compose.foundation.lazy.LazyListScope.() -> Unit) {
    Column(Modifier.padding(bottom = 6.dp)) {
        Row(Modifier.padding(start = Gutter + 2.dp), verticalAlignment = Alignment.Bottom) {
            Text(title, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = Color(0xF2FFFFFF))
            note?.let {
                HGap(10.dp)
                Text(it, fontSize = 11.sp, color = Dim)
            }
        }
        CompositionLocalProvider(LocalBringIntoViewSpec provides PivotSpec) {
            LazyRow(
                modifier = Modifier.keepRowFocus(),
                contentPadding = PaddingValues(horizontal = Gutter, vertical = 12.dp),
                horizontalArrangement = Arrangement.spacedBy(14.dp),
                content = content,
            )
        }
    }
}

// A highlightable card: white edge and a lift when the highlight is on it.
@Composable
private fun LaunchCard(
    memory: FocusMemory, memKey: String, width: androidx.compose.ui.unit.Dp, height: androidx.compose.ui.unit.Dp, round: androidx.compose.ui.unit.Dp,
    onFocus: () -> Unit, onClick: () -> Unit, fill: Color = Color(0x1FFFFFFF), focusedFill: Color = Color(0x33FFFFFF),
    content: @Composable (focused: Boolean) -> Unit,
) {
    var focused by remember { mutableStateOf(false) }
    val shape = RoundedCornerShape(round)
    if (lightMode()) {
        // Light mode (a slow TV): a plain rounded box with a white edge
        // when highlighted. No clipping, layers, lift or animated colours:
        // the full card drew too slowly there, every card, every frame.
        Box(
            Modifier.size(width, height)
                .focusRequester(memory.requester(memKey))
                .onFocusChanged {
                    focused = it.isFocused
                    if (it.isFocused) {
                        memory.key = memKey
                        onFocus()
                    }
                }
                // OK (or Enter) presses it, when let go, as a card does.
                .onKeyEvent {
                    val ok = it.key == Key.DirectionCenter || it.key == Key.Enter || it.key == Key.NumPadEnter
                    if (ok && it.type == KeyEventType.KeyUp) onClick()
                    ok
                }
                .focusable()
                .background(if (focused) focusedFill else fill, shape)
                .border(if (focused) 2.dp else 1.dp, if (focused) Color.White else Color(0x14FFFFFF), shape),
        ) { content(focused) }
        return
    }
    Card(
        onClick = onClick,
        modifier = Modifier.size(width, height).zIndex(if (focused) 1f else 0f)
            .lift(focused, 1.06f, shape)
            .focusRequester(memory.requester(memKey))
            .onFocusChanged {
                focused = it.isFocused
                if (it.isFocused) {
                    memory.key = memKey
                    onFocus()
                }
            },
        shape = CardDefaults.shape(shape),
        scale = CardDefaults.scale(focusedScale = 1f),
        colors = CardDefaults.colors(containerColor = fill, focusedContainerColor = focusedFill),
        border = CardDefaults.border(
            border = Border(BorderStroke(1.dp, Color(0x14FFFFFF)), shape = shape),
            focusedBorder = Border(BorderStroke(2.dp, Color.White), shape = shape),
        ),
    ) { Box(Modifier.fillMaxSize()) { content(focused) } }
}

// ---- Picture cards ----
//
// A card whose picture fills it, drawn in one pass: the picture is painted
// as a rounded shape (a shader), with the shade under the words, the
// progress bar and the highlight's white edge in the same pass. Nothing is
// clipped and no extra layers are made, which is what made the home screen
// slow on a TV with a weak chip.

private val artCache = android.util.LruCache<String, ImageBitmap>(48)

// A picture, at about the size it's shown, kept for the next time.
@Composable
private fun rememberArt(url: String?, w: androidx.compose.ui.unit.Dp, h: androidx.compose.ui.unit.Dp): ImageBitmap? {
    val ctx = LocalContext.current
    val density = androidx.compose.ui.platform.LocalDensity.current
    var art by remember(url) { mutableStateOf(url?.let { artCache.get(it) }) }
    LaunchedEffect(url) {
        if (url == null || art != null) return@LaunchedEffect
        val (pw, ph) = with(density) { w.roundToPx() to h.roundToPx() }
        val req = coil.request.ImageRequest.Builder(ctx).data(url).size(pw, ph).scale(coil.size.Scale.FILL).allowHardware(false).build()
        val result = runCatching { coil.Coil.imageLoader(ctx).execute(req) }.getOrNull() as? coil.request.SuccessResult
        (result?.drawable as? android.graphics.drawable.BitmapDrawable)?.bitmap?.asImageBitmap()?.let {
            artCache.put(url, it)
            art = it
        }
    }
    return art
}

// The picture filling a box, cropped to it, as a brush.
private fun cropBrush(img: ImageBitmap, w: Float, h: Float): Brush {
    val b = img.asAndroidBitmap()
    val s = maxOf(w / b.width, h / b.height)
    val m = android.graphics.Matrix().apply {
        setScale(s, s)
        postTranslate((w - b.width * s) / 2f, (h - b.height * s) / 2f)
    }
    return ShaderBrush(android.graphics.BitmapShader(b, android.graphics.Shader.TileMode.CLAMP, android.graphics.Shader.TileMode.CLAMP).apply { setLocalMatrix(m) })
}

@Composable
private fun ArtCard(
    memory: FocusMemory, memKey: String, width: androidx.compose.ui.unit.Dp, height: androidx.compose.ui.unit.Dp,
    onFocus: () -> Unit, onClick: () -> Unit,
    art: ImageBitmap? = null, fill: Brush = SolidColor(Color(0xFF1B1C21)), shade: Boolean = true, progress: Float? = null,
    content: @Composable BoxScope.(focused: Boolean) -> Unit,
) {
    var focused by remember { mutableStateOf(false) }
    val light = lightMode()
    val grow by androidx.compose.animation.core.animateFloatAsState(if (focused) 1.05f else 1f,
        if (light) androidx.compose.animation.core.snap() else androidx.compose.animation.core.tween(160, easing = Settle), label = "grow")
    Box(
        Modifier.size(width, height)
            .zIndex(if (focused) 1f else 0f)
            .graphicsLayer { scaleX = grow; scaleY = grow }
            .focusRequester(memory.requester(memKey))
            .onFocusChanged {
                focused = it.isFocused
                if (it.isFocused) {
                    memory.key = memKey
                    onFocus()
                }
            }
            .onKeyEvent {
                val ok = it.key == Key.DirectionCenter || it.key == Key.Enter || it.key == Key.NumPadEnter
                if (ok && it.type == KeyEventType.KeyUp) onClick()
                ok
            }
            .focusable()
            .drawWithCache {
                val r = CornerRadius(12.dp.toPx())
                val pic = art?.let { cropBrush(it, size.width, size.height) }
                val under = Brush.verticalGradient(0.35f to Color.Transparent, 1f to Color(0xE6000000))
                val edge = Stroke(3.dp.toPx())
                val inset = 12.dp.toPx()
                val barY = size.height - 8.dp.toPx()
                val barH = 3.dp.toPx()
                onDrawWithContent {
                    drawRoundRect(pic ?: fill, cornerRadius = r)
                    if (shade) drawRoundRect(under, cornerRadius = r)
                    drawContent()
                    progress?.let { p ->
                        val w = size.width - inset * 2
                        drawRect(Color(0x55FFFFFF), topLeft = Offset(inset, barY), size = Size(w, barH))
                        drawRect(LocalAccentColor ?: Color.White, topLeft = Offset(inset, barY), size = Size(w * p.coerceIn(0f, 1f), barH))
                    }
                    if (focused) drawRoundRect(Color.White, cornerRadius = r, style = edge)
                }
            },
    ) { content(focused) }
}

// Set while drawing the home screen: the profile's colour, for the progress bars.
private var LocalAccentColor: Color? = null

// Continue watching: the picture fills the card; the name (or its logo art)
// and the episode at the bottom, over a shade, and how far you are.
@Composable
private fun ResumeCard(api: CueApi, r: Resume, memory: FocusMemory, memKey: String, onFocus: () -> Unit, onClick: () -> Unit) {
    val art = rememberArt(r.image, 248.dp, 140.dp)
    val logo = (r as? Resume.FromCue)?.tile?.let { t -> rememberExtras(api, t.kind, t.tmdbId, ask = t.tmdbId > 0)?.logo }
    ArtCard(memory, memKey, 248.dp, 140.dp, onFocus, onClick, art = art, progress = r.progress) {
        Column(Modifier.align(Alignment.BottomStart).padding(start = 12.dp, end = 12.dp, bottom = 16.dp)) {
            if (!logo.isNullOrEmpty()) {
                AsyncImage(model = logo, contentDescription = r.title, contentScale = ContentScale.Fit, alignment = Alignment.BottomStart,
                    modifier = Modifier.widthIn(max = 150.dp).heightIn(max = 38.dp))
            } else {
                Text(r.title, fontSize = 15.sp, fontWeight = FontWeight.Bold, color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            Gap(2.dp)
            Text(r.line, fontSize = 10.sp, color = Color(0xCCFFFFFF), maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

// The full TV guide, first in the Live TV row.
@Composable
private fun GuideTile(memory: FocusMemory, memKey: String, onFocus: () -> Unit, onClick: () -> Unit) {
    ArtCard(memory, memKey, 150.dp, 140.dp, onFocus, onClick,
        fill = Brush.linearGradient(listOf(Color(0xFF6B1525), Color(0xFF2A0C14))), shade = false) {
        Column(Modifier.align(Alignment.BottomStart).padding(14.dp)) {
            Text("●  LIVE", fontSize = 10.sp, fontWeight = FontWeight.Bold, letterSpacing = 1.sp, color = Color(0xFFFF8A8A))
            Gap(2.dp)
            Text("TV Guide", fontFamily = Type.display(), fontSize = 20.sp, fontWeight = FontWeight.Bold, color = Color.White)
        }
    }
}

// A channel on now: its logo big, LIVE, what's on and how far through.
@Composable
private fun ChannelCard(api: CueApi, ch: Channel, memory: FocusMemory, memKey: String, onFocus: () -> Unit, onClick: () -> Unit) {
    ArtCard(memory, memKey, 248.dp, 140.dp, onFocus, onClick,
        fill = Brush.verticalGradient(listOf(Color(0xFF26272E), Color(0xFF16171B))), shade = false, progress = ch.now?.progress()) {
        Row(Modifier.align(Alignment.TopStart).fillMaxWidth().padding(12.dp), verticalAlignment = Alignment.Top) {
            Box(Modifier.size(84.dp, 44.dp).background(Color(0x14FFFFFF), RoundedCornerShape(8.dp))) {
                ChannelLogo(api, ch, Modifier.fillMaxSize().padding(5.dp))
            }
            Spacer(Modifier.weight(1f))
            Text("LIVE", fontSize = 9.sp, fontWeight = FontWeight.Bold, letterSpacing = 1.sp, color = Color.White,
                modifier = Modifier.background(Color(0xFFD7263D), RoundedCornerShape(4.dp)).padding(horizontal = 6.dp, vertical = 2.dp))
        }
        Column(Modifier.align(Alignment.BottomStart).padding(start = 12.dp, end = 12.dp, bottom = 16.dp)) {
            Text(ch.now?.title.orEmpty(), fontSize = 14.sp, fontWeight = FontWeight.Bold, color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(ch.name, fontSize = 10.sp, color = Dim, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

// A streaming service: its logo (its page in Cue opens: what's on it, and
// Open the app).
@Composable
private fun ServiceCard(s: BrowseService, memory: FocusMemory, memKey: String, onFocus: () -> Unit, onClick: () -> Unit) {
    LaunchCard(memory, memKey, 150.dp, 84.dp, 16.dp, onFocus, onClick, fill = Color(0xFF111113), focusedFill = Color(0xFF1C1C1F)) {
        Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            if (s.logo != null) {
                AsyncImage(model = s.logo, contentDescription = s.name, contentScale = ContentScale.Crop, modifier = Modifier.size(52.dp).roundIfFast(12.dp))
            } else {
                Text(s.name, fontSize = 15.sp, fontWeight = FontWeight.Bold, color = Color.White)
            }
        }
    }
}

// An app: its TV banner (or its icon and name).
@Composable
private fun AppBanner(a: TvApp, memory: FocusMemory, memKey: String, onFocus: () -> Unit, onClick: () -> Unit) {
    LaunchCard(memory, memKey, 150.dp, 84.dp, 14.dp, onFocus, onClick, fill = Color(0xFF1B1B1E)) {
        val banner = remember(a.pkg) { a.banner?.let { pictures.getOrPut("b:" + a.pkg) { bitmap(it, 320, 180) } } }
        val icon = remember(a.pkg) { if (banner == null) a.icon?.let { pictures.getOrPut("i:" + a.pkg) { bitmap(it, 96, 96) } } else null }
        when {
            banner != null -> Image(banner, contentDescription = a.label, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
            else -> Column(Modifier.fillMaxSize().padding(10.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
                icon?.let { Image(it, contentDescription = null, modifier = Modifier.size(36.dp)) }
                Gap(6.dp)
                Text(a.label, fontSize = 11.sp, color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
    }
}

// The apps' pictures, drawn once (drawing a banner as the Apps row scrolls
// was a stutter at every step).
private val pictures = HashMap<String, androidx.compose.ui.graphics.ImageBitmap?>()

// Rounded corners on a picture (clipping it), except in Light mode, where
// each clipped picture cost the slow TV an extra drawing pass every frame.
@Composable
private fun Modifier.roundIfFast(r: androidx.compose.ui.unit.Dp): Modifier = if (lightMode()) this else clip(RoundedCornerShape(r))

private fun bitmap(d: Drawable, w: Int, h: Int) = runCatching { d.toBitmap(w, h).asImageBitmap() }.getOrNull()

// Apps: everything on the TV.
@Composable
fun AppsScreen(memory: FocusMemory, takeFocus: Boolean, tookFocus: () -> Unit) {
    val ctx = LocalContext.current
    var apps by remember { mutableStateOf<List<TvApp>?>(null) }
    LaunchedEffect(Unit) {
        TvApps.refresh()
        apps = withContext(Dispatchers.IO) { TvApps.list(ctx) }
    }
    val list = apps
    LaunchedEffect(list != null, takeFocus) {
        if (!takeFocus || list.isNullOrEmpty()) return@LaunchedEffect
        delay(80)
        if (memory.restore("all/${list.first().key}")) tookFocus()
    }
    if (list == null) {
        Centered { Text("Loading…", color = Dim) }
        return
    }
    Column(Modifier.fillMaxSize()) {
        Text("Apps", fontFamily = Type.display(), fontSize = 24.sp, fontWeight = FontWeight.Bold, color = Color.White,
            modifier = Modifier.padding(start = Gutter, top = 24.dp, bottom = 4.dp))
        LazyVerticalGrid(
            columns = GridCells.Adaptive(160.dp),
            contentPadding = PaddingValues(start = Gutter, end = Gutter, top = 14.dp, bottom = 40.dp),
            horizontalArrangement = Arrangement.spacedBy(16.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            items(list.size, key = { list[it].key }) { i ->
                val a = list[i]
                Column {
                    AppBanner(a, memory, "all/${a.key}", onFocus = {}) { TvApps.open(ctx, a.pkg) }
                    Gap(6.dp)
                    Text(a.label, fontSize = 11.sp, color = Dim, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
        }
    }
}
