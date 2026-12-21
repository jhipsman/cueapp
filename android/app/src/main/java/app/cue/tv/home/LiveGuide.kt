package app.cue.tv.home

import app.cue.tv.LastChannel

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.LocalBringIntoViewSpec
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.tv.material3.Border
import androidx.tv.material3.Card
import androidx.tv.material3.CardDefaults
import androidx.tv.material3.Text
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import kotlinx.coroutines.launch
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Spacer
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.focusProperties

// ---- Live TV ----
//
// Live TV as a TV guide. At the top, what's on the channel the highlight is
// on, big: its name, how long it runs and when it started, what it's about
// and how far through it is, with the channel itself playing on the right
// (once the remote rests), fading into the page. Under it, the games on now
// (when there are any), then the topics and the country as tabs, then the
// guide: a row per channel with its shows laid along the next two hours,
// sized by how long they run, and a line at the time now. Select plays the
// channel; in the player, up and down change channel.

private const val HALF_HOUR = 30 * 60_000L
private val NameWidth = 196.dp // the channel names down the left of the guide
private val CellGap = 4.dp
private val RowHeight = 44.dp
private val LiveRed = Color(0xFFE5484D)

// The guide as read so far, for as long as the app runs. One state that
// every Live TV page reads: a page made while another was still loading
// sees the guide when it arrives (each used to keep its own copy, and a
// second page could skip the load as already asked and stay empty).
private object GuideKept {
    val shows = mutableStateOf<Map<String, List<GuideShow>>>(emptyMap())
    // Channels and hours read in already (only once read: a load cut off
    // part way leaves them to be asked again).
    val asked = HashSet<String>()
}

@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
@Composable
fun LiveScreen(api: CueApi, playback: Playback, openWeb: (String) -> Unit) {
    val ctx = androidx.compose.ui.platform.LocalContext.current
    var live by remember { mutableStateOf<LiveChannels?>(null) }
    var problem by remember { mutableStateOf("") }
    var group by remember { mutableStateOf("") } // "★" favourites, "*" every topic, "you" For you, "tonight", "list:<id>" a list, else a topic's key
    var picks by remember { mutableStateOf(LivePicks(emptyList(), emptyList())) }
    LaunchedEffect(Unit) { runCatching { api.livePicks() }.getOrNull()?.let { picks = it } }
    var country by remember { mutableStateOf<String?>(null) } // "" is every country
    var picking by remember { mutableStateOf(false) } // the tabs list the countries
    var find by remember { mutableStateOf("") } // a game no channel was matched to: channels showing it
    var board by remember { mutableStateOf(api.lastBoard ?: SportsBoard(null, emptyList(), emptyList())) }
    // The time now, a minute at a time: the guide's line and the shows' progress follow it.
    var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(Unit) {
        while (true) {
            delay(30_000)
            now = System.currentTimeMillis()
        }
    }
    LaunchedEffect(Unit) {
        // Scores change: read again every minute while Live TV is open.
        while (true) {
            runCatching { api.sportsBoard() }.getOrNull()?.let { board = it }
            delay(60_000)
        }
    }
    LaunchedEffect(Unit) {
        fun show(l: LiveChannels) {
            live = l
            if (group.isEmpty()) group = if (l.channels.any { it.favorite }) "★" else "*"
            if (country == null) country = api.liveCountry ?: l.home
        }
        // The channels as kept last time, at once; then the provider's.
        if (live == null) withContext(Dispatchers.IO) { api.savedChannels() }?.takeIf { it.configured }?.let { show(it) }
        try {
            show(api.channels())
        } catch (e: Exception) {
            if (live == null) problem = e.message ?: "Couldn't load Live TV."
        }
    }
    val l = live
    if (l == null) {
        Waiting(problem, modifier = Modifier.padding(top = 60.dp))
        return
    }
    if (!l.configured) {
        Centered { Text("Live TV isn't set up on this Cue yet: add your IPTV provider in Cue's settings.", color = Dim) }
        return
    }
    // Sorted by Cue's catalog, not the provider's groups: one of each
    // channel (no copies, no dividers), in the picked country.
    val place = country.orEmpty()
    // The big networks first; the 24/7 loops, events and adult last; then by number.
    val real = remember(l) { l.channels.filter { !it.divider && !it.copy && !it.hidden }.sortedWith(compareBy({ it.rank }, { it.now == null }, { if (it.num > 0) it.num else Int.MAX_VALUE })) }
    // A channel the list gives no country shows in every one.
    val here = remember(real, place) { if (place.isEmpty()) real else real.filter { it.country == place || it.country.isEmpty() } }
    val topicCounts = remember(here) { here.groupingBy { it.topic }.eachCount() }
    // Favorites in the profile's own order (held OK on one moves it); the
    // channels it hid wait under Hidden, to be shown again.
    val favorites = remember(l) { l.channels.filter { it.favorite && !it.hidden }.sortedBy { if (it.favPos > 0) it.favPos else Int.MAX_VALUE } }
    val hiddenList = remember(l) { l.channels.filter { it.hidden && !it.divider } }
    // The channel last watched on this TV leads the list (when it's in it),
    // so Live TV opens on it, playing at the top.
    val lastId = remember { LastChannel.get(ctx) }
    // The channels last watched on this TV, newest first (Recent).
    val recent = remember(real) { LastChannel.recent(ctx).mapNotNull { id -> real.firstOrNull { it.id == id } } }
    // Filters (above the guide): "4K" or "HD" pictures, one language, only
    // channels with a guide, A to Z.
    var picture by remember { mutableStateOf("") }
    var language by remember { mutableStateOf("") }
    var withGuide by remember { mutableStateOf(false) }
    var az by remember { mutableStateOf(false) }
    var filtering by remember { mutableStateOf(false) } // the filters' panel is open
    val languages = remember(here) { here.mapNotNull { it.language.ifEmpty { null } }.groupingBy { it }.eachCount().entries.sortedByDescending { it.value }.map { it.key }.take(8) }
    val shown = remember(l, here, group, find, picks, picture, language, withGuide, az, recent) {
        val list = when {
            find.isNotEmpty() -> real.filter { it.name.contains(find, true) || it.now?.title?.contains(find, true) == true }
            group == "★" -> favorites
            group == "hidden" -> hiddenList
            group == "recent" -> recent
            group == "you" -> picks.forYou.mapNotNull { id -> real.firstOrNull { it.id == id } }
            group == "tonight" -> picks.tonight.mapNotNull { (id, _) -> real.firstOrNull { it.id == id } }
            group.startsWith("list:") -> l.lists.firstOrNull { "list:${it.id}" == group }?.items.orEmpty().mapNotNull { id -> real.firstOrNull { it.id == id } }
            group == "*" || group.isEmpty() -> here
            else -> here.filter { it.topic == group }
        }.distinctBy { it.id }
        // The filters: the picture, the language, only channels with a guide, A to Z.
        val list2 = list.filter { c ->
            (picture.isEmpty() || c.quality == picture || (picture == "HD" && c.quality == "4K")) &&
                (language.isEmpty() || c.language == language) &&
                (!withGuide || c.now != null)
        }.let { l2 -> if (az) l2.sortedBy { it.name.lowercase() } else l2 }
        val last = list2.firstOrNull { it.id == lastId }
        val ownOrder = group.startsWith("list:") || group == "you" || group == "tonight" || group == "★" || group == "hidden" || group == "recent"
        (if (last != null && find.isEmpty() && !ownOrder && !az) listOf(last) + (list2 - last) else list2).take(300)
    }
    val countryName = l.countries.firstOrNull { it.first == place }?.second ?: "Every country"
    // Back closes the country tabs, or the search for a game, first.
    val pageActive = LocalPageActive.current
    BackHandler(enabled = pageActive && picking) { picking = false }
    BackHandler(enabled = pageActive && find.isNotEmpty() && !picking) { find = "" }
    BackHandler(enabled = pageActive && filtering) { filtering = false }

    // The guide's two hours start at the half hour before now.
    // Tonight: the guide opens at the evening's first show.
    val evening = picks.tonight.minOfOrNull { it.second }?.takeIf { group == "tonight" && it > now }
    // The guide's controls: earlier or later an hour at a time (back to a
    // day ago, on to two days ahead), and the zoom: 2, 4 or 6 hours across.
    var shift by remember { mutableLongStateOf(0L) }
    var hours by remember { mutableIntStateOf(2) }
    val window = hours * 2 * HALF_HOUR
    val start = (evening ?: now) - (evening ?: now) % HALF_HOUR + shift
    // What the guide has read, kept while the app runs: coming back to Live
    // TV shows it at once. Only channels and hours not asked for yet are
    // fetched (Live TV opening used to read every channel two or three
    // times as the list settled, redrawing every row each time).
    val guideState = GuideKept.shows
    val guide by guideState
    val ids = remember(shown) { shown.map { it.id } }
    LaunchedEffect(ids, start, hours) {
        delay(120) // the list often changes twice as Live TV opens: ask once
        val need = ids.filter { "$it@$start@$hours" !in GuideKept.asked }
        if (need.isEmpty()) return@LaunchedEffect
        // The rows on screen first, so the guide fills in at once; the rest
        // after. Each answer is read and merged off the main thread, which
        // used to stall the remote as Live TV opened.
        for (part in listOf(need.take(24), need.drop(24)).filter { it.isNotEmpty() }) {
            val fetched = try { api.guide(part, start, hours + 1) } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { null }
                ?: continue // ask again next time
            // Merged show by show, so moving the guide keeps what it had.
            val merge = { had: Map<String, List<GuideShow>> ->
                had + fetched.mapValues { (id, list) -> (had[id].orEmpty() + list).distinctBy { it.start }.sortedBy { it.start } }
            }
            val had = GuideKept.shows.value
            val merged = withContext(Dispatchers.Default) { merge(had) }
            // Another page added to it meanwhile: merged again into that (rare).
            GuideKept.shows.value = if (GuideKept.shows.value === had) merged else merge(GuideKept.shows.value)
            part.forEach { GuideKept.asked.add("$it@$start@$hours") }
        }
    }

    // The channel the highlight is on, for the top. Held as a state that
    // only the top and the glow read, so moving the highlight redraws them
    // and not the whole page.
    val spotState = remember { mutableStateOf<Channel?>(null) }
    val games = remember(board) { listOfNotNull(board.big) + board.now.filter { it.key != board.big?.key } }

    // Held OK on a channel: its options, in a panel on the right.
    var options by remember { mutableStateOf<Channel?>(null) }
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    BackHandler(enabled = pageActive && options != null) { options = null }
    fun change(id: String, f: (Channel) -> Channel) {
        live = live?.let { it.copy(channels = it.channels.map { c -> if (c.id == id) f(c) else c }) }
        options = options?.let { o -> live?.channels?.firstOrNull { it.id == o.id } }
    }
    fun moveFavorite(ch: Channel, by: Int) {
        val order = favorites.toMutableList()
        val i = order.indexOfFirst { it.id == ch.id }
        val j = i + by
        if (i < 0 || j !in order.indices) return
        order.add(j, order.removeAt(i))
        val pos = order.mapIndexed { n, c -> c.id to n + 1 }.toMap()
        live = live?.let { it.copy(channels = it.channels.map { c -> pos[c.id]?.let { p -> c.copy(favPos = p) } ?: c }) }
        options = options?.let { o -> live?.channels?.firstOrNull { it.id == o.id } }
        scope.launch { runCatching { api.setFavoriteOrder(order.map { it.id }) } }
    }

    Box(Modifier.fillMaxSize()) {
    // A soft light in the highlighted channel's topic colour behind the top
    // left of the page, easing from one colour to the next as the highlight
    // moves. Under the page, and only as big as the light: a full-screen
    // layer on top had to be blended again on every frame (the Fire TV Cube
    // ran slightly late on most frames with it).
    LiveGlow(spotState, shown)
    Column(Modifier.fillMaxSize()) {
        HeroSlot(api, spotState, guideState, shown, now)

        if (games.isNotEmpty()) {
            LazyRow(contentPadding = PaddingValues(horizontal = 24.dp), horizontalArrangement = Arrangement.spacedBy(10.dp),
                modifier = Modifier.padding(bottom = 6.dp)) {
                items(games, key = { it.key }) { g ->
                    GamePill(g) {
                        val ch = g.channelId?.let { id -> l.channels.firstOrNull { it.id == id } }
                        // No channel matched: every channel whose name or show has the team in it.
                        if (ch != null) playback.playLive(ch, shown) else find = g.home.name
                    }
                }
            }
        }

        // Below: the lists down the left (as in UHF and MTIVI), the guide
        // beside them. Picking a list keeps the highlight on it; right goes
        // into the guide.
        Row(Modifier.fillMaxSize()) {
            val cats = buildList {
                if (picking) {
                    (l.countries + Triple("", "Every country", real.size)).forEach { (code, name, n) ->
                        add(GuideList("c-$code", name, n, code == place, hue = null) {
                            country = code
                            api.liveCountry = code
                            picking = false
                            find = ""
                            if (group != "★") group = "*"
                        })
                    }
                } else {
                    if (find.isNotEmpty()) add(GuideList("find", "“$find”", shown.size, true, hue = null) { find = "" })
                    if (favorites.isNotEmpty()) add(GuideList("★", "Favorites", favorites.size, group == "★" && find.isEmpty(), hue = 45f) { group = "★"; find = "" })
                    if (recent.isNotEmpty()) add(GuideList("recent", "Recent", recent.size, group == "recent" && find.isEmpty(), hue = 205f) { group = "recent"; find = "" })
                    if (picks.forYou.isNotEmpty()) add(GuideList("you", "For you", picks.forYou.size, group == "you" && find.isEmpty(), hue = 262f) { group = "you"; find = "" })
                    if (picks.tonight.isNotEmpty()) add(GuideList("tonight", "Tonight", picks.tonight.size, group == "tonight" && find.isEmpty(), hue = 330f) { group = "tonight"; find = "" })
                    l.lists.forEach { li ->
                        add(GuideList("list-${li.id}", li.name, li.items.size, group == "list:${li.id}" && find.isEmpty(), hue = topicHue("list-${li.id}")) { group = "list:${li.id}"; find = "" })
                    }
                    add(GuideList("*", "All channels", here.size, group == "*" && find.isEmpty(), hue = null) { group = "*"; find = "" })
                    l.topics.filter { (topicCounts[it.first] ?: 0) > 0 }.forEach { (key, name) ->
                        add(GuideList("t-$key", name, topicCounts[key] ?: 0, group == key && find.isEmpty(), hue = topicHue(key)) { group = key; find = "" })
                    }
                    if (hiddenList.isNotEmpty()) add(GuideList("hidden", "Hidden", hiddenList.size, group == "hidden" && find.isEmpty(), hue = null) { group = "hidden"; find = "" })
                    if (l.countries.isNotEmpty()) add(GuideList("country", "$countryName  ›", null, false, hue = null) { picking = true })
                }
            }
            LiveLists(cats)

            Column(Modifier.fillMaxSize()) {
                Gap(4.dp)
                BoxWithConstraints(Modifier.fillMaxSize().padding(start = 14.dp, end = Gutter)) {
                    val area = maxWidth - NameWidth - CellGap
                    val at: (Long) -> Dp = { t -> area * ((t - start).toFloat() / window).coerceIn(0f, 1f) }
                    Column(Modifier.fillMaxSize()) {
                        GuideRuler(start, window, area, now, shifted = shift != 0L, hours = hours,
                            onEarlier = { if (shift > -24 * 2 * HALF_HOUR) shift -= 2 * HALF_HOUR },
                            onLater = { if (shift < 48 * 2 * HALF_HOUR) shift += 2 * HALF_HOUR },
                            onNow = { shift = 0L },
                            onZoom = { hours = when (hours) { 2 -> 4; 4 -> 6; else -> 2 } },
                            filters = {
                                val on = listOf(picture.isNotEmpty(), language.isNotEmpty(), withGuide, az).count { it }
                                GuideButton(if (on > 0) "Filters  ·  $on" else "Filters", { filtering = true }, bright = on > 0)
                            })
                        Gap(6.dp)
                        CompositionLocalProvider(LocalBringIntoViewSpec provides PivotSpec) {
                            LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 40.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                items(shown, key = { it.id }) { ch ->
                                    GuideRow(api, ch, guide[ch.id], start, window, now, area, onFocus = { spotState.value = ch }, onLongClick = { options = ch }) { playback.playLive(ch, shown) }
                                }
                                if (shown.isEmpty()) item(key = "none") {
                                    Text(if (group == "recent") "Channels you watch show up here." else "No channels here.", fontSize = 13.sp, color = Dim,
                                        modifier = Modifier.padding(top = 16.dp))
                                }
                            }
                        }
                    }
                    // The time now, down the whole guide (while it's in view).
                    if (now in start..(start + window)) {
                        // (below the controls, from the times down)
                        Box(Modifier.padding(top = 36.dp).offset(x = NameWidth + CellGap + at(now)).width(2.dp).fillMaxHeight().background(Color(0xCCFFFFFF)))
                    }
                }
            }
        }
    }
    if (filtering) {
        GuideFilters(
            picture = picture, onPicture = { picture = when (picture) { "" -> "HD"; "HD" -> "4K"; else -> "" } },
            language = language, onLanguage = if (languages.size > 1) ({ language = (listOf("") + languages).let { all -> all[(all.indexOf(language) + 1) % all.size] } }) else null,
            withGuide = withGuide, onWithGuide = { withGuide = !withGuide },
            az = az, onAz = { az = !az },
            onWeb = { filtering = false; openWeb("/watch/live") },
            onClose = { filtering = false },
        )
    }
    options?.let { ch ->
        val inFavorites = group == "★" && find.isEmpty()
        val place = favorites.indexOfFirst { it.id == ch.id }
        ChannelOptions(
            ch,
            canMoveUp = inFavorites && place > 0,
            canMoveDown = inFavorites && place in 0 until favorites.size - 1,
            onPlay = { options = null; playback.playLive(ch, shown) },
            onFavorite = {
                val on = !ch.favorite
                change(ch.id) { it.copy(favorite = on, favPos = if (on) (favorites.maxOfOrNull { f -> f.favPos } ?: 0) + 1 else 0) }
                scope.launch { runCatching { api.setFavorite(ch.id, on) }.onFailure { change(ch.id) { c -> c.copy(favorite = !on) } } }
                options = null
            },
            onHide = {
                val on = !ch.hidden
                change(ch.id) { it.copy(hidden = on) }
                scope.launch { runCatching { api.setHidden(ch.id, on) }.onFailure { change(ch.id) { c -> c.copy(hidden = !on) } } }
                options = null
            },
            onMove = { by -> moveFavorite(ch, by) },
            onClose = { options = null },
        )
    }
    }
}

// A channel's options, from holding OK on it: play, add to or remove from
// Favorites, move it within Favorites, hide it (or show it again).
@Composable
private fun ChannelOptions(ch: Channel, canMoveUp: Boolean, canMoveDown: Boolean, onPlay: () -> Unit, onFavorite: () -> Unit,
                           onHide: () -> Unit, onMove: (Int) -> Unit, onClose: () -> Unit) {
    val first = remember { androidx.compose.ui.focus.FocusRequester() }
    LaunchedEffect(ch.id) { runCatching { first.requestFocus() } }
    Box(Modifier.fillMaxSize().background(Color(0x99000000))) {
        Column(
            Modifier.align(Alignment.CenterEnd).fillMaxHeight().width(340.dp).background(Color(0xF2141416))
                .padding(horizontal = 24.dp, vertical = 32.dp)
                .focusGroup(),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Text(ch.name, fontSize = 20.sp, fontWeight = FontWeight.Bold, color = Color.White, maxLines = 2, overflow = TextOverflow.Ellipsis)
            ch.now?.title?.let { Text("Now: $it", fontSize = 12.sp, color = Dim, maxLines = 1, overflow = TextOverflow.Ellipsis) }
            Gap(10.dp)
            OptionButton("Watch now", Modifier.focusRequester(first), onPlay)
            OptionButton(if (ch.favorite) "Remove from Favorites" else "Add to Favorites", onClick = onFavorite)
            if (canMoveUp) OptionButton("Move up in Favorites") { onMove(-1) }
            if (canMoveDown) OptionButton("Move down in Favorites") { onMove(1) }
            OptionButton(if (ch.hidden) "Show this channel again" else "Hide this channel", onClick = onHide)
            OptionButton("Close", onClick = onClose)
            Spacer(Modifier.weight(1f))
            Text(if (ch.hidden) "Hidden channels wait under Hidden." else "Hidden channels leave every list but Hidden, where you can bring them back.",
                fontSize = 11.sp, color = Dim)
        }
    }
}

@Composable
private fun OptionButton(text: String, modifier: Modifier = Modifier, onClick: () -> Unit) {
    androidx.tv.material3.Button(
        onClick = onClick,
        modifier = modifier.fillMaxWidth().height(44.dp),
        shape = androidx.tv.material3.ButtonDefaults.shape(RoundedCornerShape(10.dp)),
        scale = androidx.tv.material3.ButtonDefaults.scale(focusedScale = 1f, pressedScale = 1f),
        colors = androidx.tv.material3.ButtonDefaults.colors(
            containerColor = Color(0x26FFFFFF), contentColor = Color.White,
            focusedContainerColor = Color.White, focusedContentColor = Color(0xFF0B0C0F),
        ),
    ) { Text(text, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 1) }
}

private val HeroHeight = 192.dp

// The top, reading the highlighted channel itself, so a move of the
// highlight recomposes only this.
@Composable
private fun HeroSlot(api: CueApi, spot: androidx.compose.runtime.State<Channel?>, guide: androidx.compose.runtime.State<Map<String, List<GuideShow>>>,
                     shown: List<Channel>, now: Long) {
    val at = spot.value ?: shown.firstOrNull()
    if (at != null) GuideHero(api, at, guide.value[at.id], now)
    else Box(Modifier.fillMaxWidth().height(HeroHeight))
}

// The glow: its colour eases in composition here alone, and the gradient is
// drawn from it in the draw phase, so its frames don't recompose the page.
@Composable
private fun LiveGlow(spot: androidx.compose.runtime.State<Channel?>, shown: List<Channel>) {
    val at = spot.value ?: shown.firstOrNull()
    val glow = androidx.compose.animation.animateColorAsState(
        if (at == null || at.topic.isEmpty()) Color.Transparent else Color.hsl(topicHue(at.topic), 0.65f, 0.5f, alpha = 0.16f), tween(600), label = "live-glow")
    Box(Modifier.fillMaxWidth(0.62f).fillMaxHeight(0.62f).drawBehind {
        val c = glow.value
        if (c.alpha > 0f) drawRect(Brush.radialGradient(listOf(c, Color.Transparent),
            center = androidx.compose.ui.geometry.Offset(size.width * 0.12f, size.height * 0.1f), radius = size.height * 0.85f)) // fades out before the box ends and before the preview starts: no edge
    })
}

// The top: the highlighted channel's show, big, with the channel playing on
// the right. The words fade and rise in as the highlight moves.
@Composable
private fun GuideHero(api: CueApi, ch: Channel, shows: List<GuideShow>?, now: Long) {
    val show = shows?.firstOrNull { it.start <= now && it.stop > now }
        ?: ch.now?.let { GuideShow(it.title, "", it.start, it.stop) }
    Box(Modifier.fillMaxWidth().height(HeroHeight)) {
        // The channel, live, on the right; its logo until the picture comes.
        Box(Modifier.align(Alignment.CenterEnd).fillMaxHeight().fillMaxWidth(0.58f)) {
            AnimatedContent(targetState = ch, contentKey = { it.id }, transitionSpec = { fadeIn(tween(400)) togetherWith fadeOut(tween(200)) }, label = "live-picture") { c ->
                Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    ChannelLogo(api, c, Modifier.size(180.dp, 100.dp))
                }
            }
            // One preview for every channel, over the logo (it fades in at its picture).
            // Only once the highlight has rested a moment: starting a stream
            // while the remote is still moving made some presses lag.
            LivePreview(api, ch, Modifier.fillMaxSize(), settle = 1200)
            // Fading into the page, to the left and at the bottom.
            Box(Modifier.fillMaxSize().background(Brush.horizontalGradient(0f to Background, 0.45f to Background.copy(alpha = 0.35f), 1f to Color.Transparent)))
            Box(Modifier.fillMaxSize().background(Brush.verticalGradient(0.6f to Color.Transparent, 1f to Background)))
            Row(Modifier.align(Alignment.TopEnd).padding(top = 18.dp, end = Gutter), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.size(7.dp).clip(CircleShape).background(LiveRed))
                HGap(6.dp)
                Text("LIVE", fontSize = 11.sp, fontWeight = FontWeight.Bold, letterSpacing = 1.sp, color = Color.White)
            }
        }
        AnimatedContent(
            targetState = ch to show,
            contentKey = { it.first.id + "|" + it.second?.title },
            transitionSpec = {
                (fadeIn(tween(380, delayMillis = 80, easing = Settle)) + slideInVertically(tween(480, delayMillis = 80, easing = Settle)) { it / 8 }) togetherWith
                    fadeOut(tween(150))
            },
            label = "live-words",
            modifier = Modifier.fillMaxHeight().fillMaxWidth(0.56f).padding(start = 24.dp, top = 18.dp),
        ) { (c, s) ->
            Column {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.size(64.dp, 36.dp).clip(RoundedCornerShape(8.dp)).background(Color(0x1FFFFFFF)), contentAlignment = Alignment.Center) {
                        ChannelLogo(api, c, Modifier.fillMaxSize().padding(5.dp))
                    }
                    HGap(12.dp)
                    Text((if (c.num > 0) "${c.num}  " else "") + c.name, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, color = Dim, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    if (c.favorite) { HGap(8.dp); Text("★", fontSize = 13.sp, color = Color(0xFFF5C518)) }
                }
                Gap(12.dp)
                Text(s?.title ?: "No guide for this channel", fontFamily = Type.display(), fontSize = 30.sp, fontWeight = FontWeight.Bold,
                    color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis)
                if (s != null) {
                    Gap(6.dp)
                    Text(showTimes(s, now), fontSize = 13.sp, fontWeight = FontWeight.SemiBold, color = Color(0xE6FFFFFF), maxLines = 1)
                    if (s.desc.isNotBlank()) {
                        Gap(6.dp)
                        Text(s.desc, fontSize = 13.sp, lineHeight = 18.sp, color = Color(0xCCFFFFFF), maxLines = 2, overflow = TextOverflow.Ellipsis)
                    }
                    Gap(12.dp)
                    val through = if (s.stop > s.start) ((now - s.start).toFloat() / (s.stop - s.start)).coerceIn(0f, 1f) else 0f
                    Box(Modifier.width(240.dp).height(3.dp).clip(RoundedCornerShape(2.dp)).background(Color(0x33FFFFFF))) {
                        Box(Modifier.fillMaxWidth(through).fillMaxHeight().background(Color.White))
                    }
                }
            }
        }
    }
}

// "1h 0m · ends in 25 min · at 11:00 PM", or "· Starts at" for one still to come.
private fun showTimes(s: GuideShow, now: Long): String {
    val mins = ((s.stop - s.start) / 60_000L).coerceAtLeast(0)
    val length = if (mins >= 60) "${mins / 60}h ${mins % 60}m" else "${mins}m"
    val left = ((s.stop - now) / 60_000L).coerceAtLeast(0)
    return if (s.start <= now && s.stop > now) {
        length + " · " + (if (left >= 60) "ends in ${left / 60}h ${left % 60}m" else "ends in ${left} min") + " · at " + clockTime(s.stop)
    } else {
        length + " · Starts at " + clockTime(s.start)
    }
}

// The top of the guide: the day, its controls (earlier, later, back to
// now, the zoom), and the times along it (every half hour, or every hour
// zoomed out).
@Composable
private fun GuideRuler(start: Long, window: Long, area: Dp, now: Long, shifted: Boolean, hours: Int,
                       onEarlier: () -> Unit, onLater: () -> Unit, onNow: () -> Unit, onZoom: () -> Unit,
                       filters: @Composable () -> Unit = {}) {
    Column {
        Row(Modifier.fillMaxWidth().horizontalScroll(androidx.compose.foundation.rememberScrollState()).padding(bottom = 6.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(dayName(start, now), fontSize = 13.sp, fontWeight = FontWeight.Bold, color = Color.White, modifier = Modifier.width(NameWidth - 6.dp))
            GuideButton("‹  Earlier", onEarlier)
            GuideButton("Later  ›", onLater)
            if (shifted) GuideButton("Back to now", onNow, bright = true)
            GuideButton("$hours hours", onZoom)
            Spacer(Modifier.width(10.dp))
            filters()
        }
        Row(Modifier.fillMaxWidth().height(18.dp), verticalAlignment = Alignment.CenterVertically) {
            Spacer(Modifier.width(NameWidth + CellGap))
            Box(Modifier.width(area).fillMaxHeight()) {
                val step = if (window > 4 * HALF_HOUR) 2 * HALF_HOUR else HALF_HOUR
                val marks = (window / step).toInt()
                for (i in 0 until marks) {
                    Text(clockTime(start + i * step), fontSize = 11.sp, color = Dim, modifier = Modifier.offset(x = area * (i.toFloat() / marks)))
                }
            }
        }
    }
}

@Composable
private fun GuideButton(text: String, onClick: () -> Unit, bright: Boolean = false) {
    androidx.tv.material3.Button(
        onClick = onClick,
        modifier = Modifier.height(33.dp),
        shape = androidx.tv.material3.ButtonDefaults.shape(RoundedCornerShape(50)),
        scale = androidx.tv.material3.ButtonDefaults.scale(focusedScale = 1f, pressedScale = 1f),
        colors = androidx.tv.material3.ButtonDefaults.colors(
            containerColor = if (bright) Color(0x40FFFFFF) else Color(0x14FFFFFF), contentColor = Color.White,
            focusedContainerColor = Color.White, focusedContentColor = Color(0xFF0B0C0F),
        ),
        contentPadding = PaddingValues(horizontal = 12.dp, vertical = 0.dp),
    ) { Text(text, fontFamily = Type.text(), fontSize = 12.sp, letterSpacing = 0.sp, fontWeight = FontWeight.Medium, maxLines = 1) }
}

// "Today", "Tomorrow", "Yesterday", or the weekday, for the guide's start.
private fun dayName(at: Long, now: Long): String {
    val cal = java.util.Calendar.getInstance()
    fun day(t: Long): Int { cal.timeInMillis = t; return cal.get(java.util.Calendar.YEAR) * 400 + cal.get(java.util.Calendar.DAY_OF_YEAR) }
    return when (day(at) - day(now)) {
        0 -> "Today"
        1 -> "Tomorrow"
        -1 -> "Yesterday"
        else -> java.text.SimpleDateFormat("EEEE", java.util.Locale.getDefault()).format(java.util.Date(at))
    }
}

// A channel's row: its logo and name, then its shows along the hours. The
// whole row takes the highlight as one: the name turns into a white pill
// and the show on now brightens (no second outline). A thin edge in the
// channel's topic colour says where it lives, as UHF's guide does.
@Composable
private fun GuideRow(api: CueApi, ch: Channel, shows: List<GuideShow>?, start: Long, window: Long, now: Long, area: Dp, onFocus: () -> Unit, onLongClick: () -> Unit = {}, onClick: () -> Unit) {
    var focused by remember { mutableStateOf(false) }
    val shape = RoundedCornerShape(8.dp)
    val end = start + window
    val list = shows?.filter { it.stop > start && it.start < end }.orEmpty().ifEmpty {
        // No guide: what the channel list says is on, else the channel's name across the row.
        listOf(ch.now?.let { GuideShow(it.title, "", it.start, it.stop) } ?: GuideShow(ch.name, "", start, end))
    }
    // The row read out as one ("2 World News: The World Tonight, then The
    // Week Ahead"). It's the row's own description, so when the guide
    // arrives after the row first showed, the row itself changes and a
    // screen reader (or the nightly walk, which reads the screen the same
    // way) hears the new shows, not the ones from the channel list.
    val spoken = (if (ch.num > 0) "${ch.num} " else "") + ch.name + ": " + list.joinToString(", then ") { it.title }
    val edge = remember(ch.topic) { if (ch.topic.isEmpty()) Color.Transparent else Color.hsl(topicHue(ch.topic), 0.6f, 0.55f) }
    Card(
        onClick = onClick,
        onLongClick = onLongClick,
        modifier = Modifier.fillMaxWidth().height(RowHeight).semantics { contentDescription = spoken }
            .onFocusChanged { focused = it.isFocused; if (it.isFocused) onFocus() },
        shape = CardDefaults.shape(shape),
        scale = CardDefaults.scale(focusedScale = 1f),
        colors = CardDefaults.colors(containerColor = Color.Transparent, focusedContainerColor = Color.Transparent),
        border = CardDefaults.border(border = Border.None, focusedBorder = Border.None),
    ) {
        Row(Modifier.fillMaxSize()) {
            Box(
                Modifier.width(NameWidth).fillMaxHeight().clip(shape).background(if (focused) Color.White else Color(0x1AFFFFFF)),
                contentAlignment = Alignment.CenterStart,
            ) {
                Box(Modifier.width(3.dp).fillMaxHeight().background(edge))
                Row(Modifier.padding(start = 10.dp, end = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                    if (ch.num > 0) {
                        Text("${ch.num}", fontSize = 11.sp, color = if (focused) Color(0x990B0C0F) else Dim, maxLines = 1, modifier = Modifier.width(26.dp))
                    }
                    ChannelLogo(api, ch, Modifier.size(38.dp, 26.dp))
                    HGap(8.dp)
                    Text(ch.name, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = if (focused) Color(0xFF0B0C0F) else Color.White,
                        maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                    if (ch.favorite) Text("★", fontSize = 11.sp, color = Color(0xFFF5C518))
                }
            }
            HGap(CellGap)
            Box(Modifier.width(area).fillMaxHeight()) {
                list.forEach { s ->
                    val from = maxOf(s.start, start)
                    val to = minOf(s.stop, end)
                    val x = area * ((from - start).toFloat() / window)
                    val w = (area * ((to - from).toFloat() / window) - CellGap).coerceAtLeast(6.dp)
                    val on = s.start <= now && s.stop > now
                    val cell = RoundedCornerShape(6.dp)
                    Box(
                        Modifier.offset(x = x).width(w).fillMaxHeight().clip(cell)
                            .background(if (focused && on) Color(0x40FFFFFF) else if (focused) Color(0x1AFFFFFF) else if (on) Color(0x1FFFFFFF) else Color(0x0DFFFFFF))
                            .border(BorderStroke(1.dp, Color(0x24FFFFFF)), cell),
                        contentAlignment = Alignment.CenterStart,
                    ) {
                        if (w > 28.dp) {
                            Text(s.title, fontSize = 13.sp, fontWeight = if (on) FontWeight.SemiBold else FontWeight.Normal,
                                color = if (on || focused) Color.White else Color(0xB3FFFFFF), maxLines = 1, overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.padding(horizontal = 10.dp))
                        }
                    }
                }
            }
        }
    }
}

// The lists down the left of Live TV: Favorites, Recent, the topics...
data class GuideList(val key: String, val name: String, val count: Int?, val selected: Boolean, val hue: Float?, val pick: () -> Unit)

private val ListsWidth = 168.dp

// Each list a line, with a dot in its colour and how many channels it
// holds; the one picked has a bar in the profile's colour, the one the
// highlight is on turns white. Coming back from the guide lands on the
// one picked.
@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class, androidx.compose.ui.ExperimentalComposeUiApi::class)
@Composable
private fun LiveLists(lists: List<GuideList>) {
    val line = tint()
    val picked = remember { androidx.compose.ui.focus.FocusRequester() }
    val pickedKey = lists.firstOrNull { it.selected }?.key
    run {
        LazyColumn(
            Modifier.width(ListsWidth + 24.dp).fillMaxHeight()
                .focusProperties { enter = { if (pickedKey != null) picked else androidx.compose.ui.focus.FocusRequester.Default } },
            contentPadding = PaddingValues(start = 24.dp, top = 2.dp, bottom = 40.dp),
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            items(lists, key = { it.key }) { li ->
                var focused by remember { mutableStateOf(false) }
                Card(
                    onClick = li.pick,
                    modifier = Modifier.width(ListsWidth).height(38.dp)
                        .then(if (li.key == pickedKey) Modifier.focusRequester(picked) else Modifier)
                        .onFocusChanged { focused = it.isFocused },
                    shape = CardDefaults.shape(RoundedCornerShape(10.dp)),
                    scale = CardDefaults.scale(focusedScale = 1f),
                    colors = CardDefaults.colors(
                        containerColor = if (li.selected) Color(0x1AFFFFFF) else Color.Transparent,
                        focusedContainerColor = Color.White,
                    ),
                    border = CardDefaults.border(border = Border.None, focusedBorder = Border.None),
                ) {
                    Row(Modifier.fillMaxSize().padding(horizontal = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                        if (li.selected && !focused) {
                            Box(Modifier.offset(x = (-9).dp).width(3.dp).height(18.dp).clip(RoundedCornerShape(2.dp)).background(line))
                        }
                        li.hue?.let { h ->
                            Box(Modifier.size(8.dp).clip(CircleShape).background(Color.hsl(h, 0.6f, 0.55f)))
                            HGap(10.dp)
                        }
                        Text(li.name, fontSize = 14.sp, fontWeight = if (li.selected || focused) FontWeight.SemiBold else FontWeight.Medium,
                            color = if (focused) Color(0xFF0B0C0F) else if (li.selected) Color.White else Color(0xC2FFFFFF),
                            maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                        li.count?.let { n ->
                            Text("$n", fontSize = 12.sp, color = if (focused) Color(0x990B0C0F) else Dim, maxLines = 1)
                        }
                    }
                }
            }
            item(key = "hint") {
                Text("Hold OK on a channel for its options", fontSize = 11.sp, lineHeight = 15.sp, color = Dim,
                    modifier = Modifier.width(ListsWidth).padding(start = 12.dp, top = 14.dp))
            }
        }
    }
}

// A topic's colour, the same every time (and on every TV) for its key.
private val TopicHues = floatArrayOf(174f, 205f, 262f, 330f, 14f, 38f, 140f, 190f, 290f, 100f)
fun topicHue(key: String): Float = TopicHues[Math.floorMod(key.fold(7) { h, c -> h * 31 + c.code }, TopicHues.size)]

// The guide's filters, in a panel on the right (they used to sit as a row
// of buttons over the guide): the picture, the language, only channels
// with a guide, the order; and the full guide on the web.
@Composable
private fun GuideFilters(picture: String, onPicture: () -> Unit, language: String, onLanguage: (() -> Unit)?, withGuide: Boolean, onWithGuide: () -> Unit,
                         az: Boolean, onAz: () -> Unit, onWeb: () -> Unit, onClose: () -> Unit) {
    val first = remember { androidx.compose.ui.focus.FocusRequester() }
    LaunchedEffect(Unit) { runCatching { first.requestFocus() } }
    Box(Modifier.fillMaxSize().background(Color(0x99000000))) {
        Column(
            Modifier.align(Alignment.CenterEnd).fillMaxHeight().width(340.dp).background(Color(0xF2141416))
                .padding(horizontal = 24.dp, vertical = 32.dp)
                .focusGroup(),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Text("Filters", fontSize = 20.sp, fontWeight = FontWeight.Bold, color = Color.White)
            Text("OK changes each one", fontSize = 12.sp, color = Dim)
            Gap(10.dp)
            OptionButton("Picture: " + (if (picture.isEmpty()) "any" else "$picture only"), Modifier.focusRequester(first), onPicture)
            if (onLanguage != null) OptionButton("Language: " + language.ifEmpty { "any" }, onClick = onLanguage)
            OptionButton(if (withGuide) "Only channels with a guide" else "All channels, guide or not", onClick = onWithGuide)
            OptionButton(if (az) "Order: A to Z" else "Order: usual", onClick = onAz)
            Gap(10.dp)
            OptionButton("Full guide on the web", onClick = onWeb)
            OptionButton("Done", onClick = onClose)
        }
    }
}

// A game on now, small: the score (or when it starts) and where; select
// plays the channel it's on.
@Composable
private fun GamePill(g: GameRow, onClick: () -> Unit) {
    val score = if (g.away.score.isNotEmpty() || g.home.score.isNotEmpty()) "${g.away.name} ${g.away.score} – ${g.home.score} ${g.home.name}"
    else "${g.away.name} at ${g.home.name}"
    Pill(score, small = listOf(g.detail, g.where).filter { it.isNotBlank() }.joinToString(" · ").ifEmpty { null },
        icon = null, primary = g.live, onClick = onClick)
}
