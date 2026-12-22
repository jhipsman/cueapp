package app.cue.tv.home

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusDirection
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.tv.material3.Border
import androidx.tv.material3.Card
import androidx.tv.material3.CardDefaults
import androidx.tv.material3.Text
import coil.compose.AsyncImage
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

// ---- Browse: Coming soon and the Top 10, a page per streaming service,
// collections across services, and the big film series. Opening any of them
// shows it in place; Back comes back here.

data class BrowseService(val key: String, val name: String, val logo: String?)
data class BrowseCollection(val key: String, val title: String, val blurb: String)
data class BrowseFranchise(val id: Int, val name: String, val poster: String?)
data class BrowseHome(val services: List<BrowseService>, val collections: List<BrowseCollection>, val franchises: List<BrowseFranchise>)

private fun JSONArray?.objects(): List<JSONObject> = if (this == null) emptyList() else (0 until length()).map { getJSONObject(it) }

private const val BROWSE = "/api/watch/browse"
suspend fun CueApi.browse(): BrowseHome = browseFrom(JSONObject(keptGet(BROWSE).ifEmpty { "{}" }))
fun CueApi.savedBrowse(): BrowseHome? = kept(BROWSE)?.let { runCatching { browseFrom(JSONObject(it)) }.getOrNull() }
private fun browseFrom(o: JSONObject): BrowseHome {
    return BrowseHome(
        o.optJSONArray("services").objects().map { BrowseService(it.optString("key"), it.optString("name"), it.str("logo")) },
        o.optJSONArray("collections").objects().map { BrowseCollection(it.optString("key"), it.optString("title"), it.optString("blurb")) },
        o.optJSONArray("franchises").objects().map { BrowseFranchise(it.optInt("id"), it.optString("name"), it.str("poster")) },
    )
}

// Each of these is kept on the TV too: its page opens on the last copy.
private fun CueApi.servicePath(key: String) = "/api/watch/browse/service/${q(key)}"
private fun serviceFrom(key: String, o: JSONObject): List<Shelf> = o.optJSONArray("rows").objects().map {
    Shelf("svc-$key-" + it.optString("key"), it.optString("title"), (it.optJSONArray("items") ?: JSONArray()).cards())
}
suspend fun CueApi.browseService(key: String): List<Shelf> = serviceFrom(key, JSONObject(keptGet(servicePath(key)).ifEmpty { "{}" }))
fun CueApi.savedService(key: String): List<Shelf>? = kept(servicePath(key))?.let { runCatching { serviceFrom(key, JSONObject(it)) }.getOrNull() }

private fun itemsFrom(text: String): List<Tile> = (JSONObject(text.ifEmpty { "{}" }).optJSONArray("items") ?: JSONArray()).cards()
private fun CueApi.collectionPath(key: String) = "/api/watch/browse/collection/${q(key)}"
private fun franchisePath(id: Int) = "/api/watch/browse/franchise/$id"
suspend fun CueApi.browseCollection(key: String): List<Tile> = itemsFrom(keptGet(collectionPath(key)))
fun CueApi.savedCollection(key: String): List<Tile>? = kept(collectionPath(key))?.let { runCatching { itemsFrom(it) }.getOrNull() }
suspend fun CueApi.browseFranchise(id: Int): List<Tile> = itemsFrom(keptGet(franchisePath(id)))
fun CueApi.savedFranchise(id: Int): List<Tile>? = kept(franchisePath(id))?.let { runCatching { itemsFrom(it) }.getOrNull() }

sealed interface BrowseAt {
    // The Browse tile that opens it (Back puts the highlight there again).
    val tileKey: String
        get() = when (this) {
            Soon -> "soon"
            Top -> "top"
            MyList -> "mylist"
            is Service -> "svc-${s.key}"
            is Collection -> "col-${c.key}"
            is Franchise -> "fr-${f.id}"
            is Mine -> "mine-${c.id}"
        }
    data object Soon : BrowseAt
    data object Top : BrowseAt
    data object MyList : BrowseAt
    data class Service(val s: BrowseService) : BrowseAt
    data class Collection(val c: BrowseCollection) : BrowseAt
    data class Franchise(val f: BrowseFranchise) : BrowseAt
    // One of this profile's own collections (Collections.kt).
    data class Mine(val c: UserCollection) : BrowseAt
}

// Where Browse has got to, kept by the main screen: opening a title covers
// Browse (it leaves the screen), and Back from the title must land on the
// same service or collection, the highlight on the title that was opened.
class BrowseState {
    var at by mutableStateOf<BrowseAt?>(null)
    var cameBack by mutableStateOf(false)
    // The tile that opened the page, so Back lands on it again.
    var openedFrom by mutableStateOf<String?>(null)
        private set
    // A page has just opened and is about to put the highlight on its first
    // title: the side menu turns the highlight away meanwhile (the tile that
    // had it is gone), so the menu doesn't flash open. Cleared by the main
    // screen once the page has the highlight.
    var handing by mutableStateOf(false)
    // Keep the menu and open page scroll positions separate. Opening
    // another page starts on its first title.
    val menuMemory = FocusMemory()
    var pageMemory = FocusMemory()
        private set

    fun open(to: BrowseAt) {
        openedFrom = to.tileKey
        at = to
        handing = true
        pageMemory = FocusMemory()
    }

    fun back() {
        at = null
        cameBack = true
        handing = true
    }
}

private var browseCache: BrowseHome? = null
private var mineCache: List<UserCollection>? = null

@Composable
fun BrowseScreen(api: CueApi, memory: FocusMemory, state: BrowseState, onCard: (Tile) -> Unit) {
    // Back from a service, collection or Coming soon: here again, the
    // highlight back on the menu. (Arriving from the side menu, the menu
    // doesn't take the highlight: moving down the side menu past Browse
    // mustn't pull the remote into it.)
    val active = LocalPageActive.current
    BackHandler(enabled = active && state.at != null) { state.back() }
    val page = state.pageMemory
    when (val a = state.at) {
        null -> BrowseMenu(api, state.menuMemory, takeFocus = active && state.cameBack, returnTo = state.openedFrom, tookFocus = { state.cameBack = false }) { state.open(it) }
        BrowseAt.Soon -> ComingSoonScreen(api, onCard)
        BrowseAt.Top -> TopScreen(api, memory, onCard)
        BrowseAt.MyList -> MyListScreen(api, page, true, {}, onCard)
        is BrowseAt.Service -> ServicePage(api, a.s, page, onCard)
        is BrowseAt.Collection -> GridPage(a.c.title, a.c.blurb, "col-${a.c.key}", page, onCard, { api.savedCollection(a.c.key) }) { api.browseCollection(a.c.key) }
        is BrowseAt.Mine -> UserCollectionPage(api, a.c, page, onCard) { state.back() }
        is BrowseAt.Franchise -> GridPage(a.f.name, "In the order they came out.", "fr-${a.f.id}", page, onCard, { api.savedFranchise(a.f.id) }) { api.browseFranchise(a.f.id) }
    }
}

@Composable
private fun BrowseMenu(api: CueApi, memory: FocusMemory, takeFocus: Boolean, returnTo: String?, tookFocus: () -> Unit, open: (BrowseAt) -> Unit) {
    var home by remember { mutableStateOf(browseCache) }
    var problem by remember { mutableStateOf("") }
    // This profile's own collections, fresh each time Browse shows.
    var mine by remember { mutableStateOf(mineCache) }
    LaunchedEffect(Unit) {
        runCatching { api.collections() }.onSuccess { mine = it; mineCache = it }
    }
    LaunchedEffect(Unit) {
        if (home == null) withContext(Dispatchers.IO) { api.savedBrowse() }?.let { home = it; browseCache = it }
        runCatching { api.browse() }
            .onSuccess { home = it; browseCache = it }
            .onFailure { if (home == null) problem = it.message ?: "Couldn't load Browse." }
    }
    val first = remember { FocusRequester() }
    // Each tile's own requester, by its key, so Back can land on the one
    // that was opened.
    val tiles = remember { mutableMapOf<String, FocusRequester>() }
    val tile = { key: String -> tiles.getOrPut(key) { FocusRequester() } }
    LaunchedEffect(takeFocus) {
        if (!takeFocus) return@LaunchedEffect
        // Back here: the highlight on the tile that was opened (asked a few
        // times while the rows come in), else on the first tile.
        var landed = false
        for (i in 0 until 8) {
            delay(if (i == 0) 120L else 100L)
            val target = returnTo?.let { tiles[it] } ?: continue
            if (runCatching { target.requestFocus(FocusDirection.Enter) }.getOrDefault(false)) { landed = true; break }
        }
        if (!landed) runCatching { first.requestFocus() }
        tookFocus() // once: coming here from the side menu later mustn't take it
    }
    LazyColumn(Modifier.fillMaxSize(), state = memory.page, contentPadding = PaddingValues(top = 18.dp, bottom = 48.dp), verticalArrangement = Arrangement.spacedBy(22.dp)) {
        item(key = "head") {
            Column(Modifier.padding(horizontal = Gutter)) {
                Text("Browse", fontSize = 26.sp, fontWeight = FontWeight.Bold, color = Color.White)
                Gap(14.dp)
                Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                    QuickTile("Coming soon", "New films and episodes on the way", listOf(Color(0xFF3E63DD), Color(0xFF1B2A6B)), Modifier.focusRequester(first).focusRequester(tile("soon"))) { open(BrowseAt.Soon) }
                    QuickTile("Top 10", "By service, genre, decade and country", listOf(Color(0xFFD6409F), Color(0xFF5E1A47)), Modifier.focusRequester(tile("top"))) { open(BrowseAt.Top) }
                    QuickTile("My List", "Everything you've saved", listOf(Color(0xFF52525B), Color(0xFF1C1C1F)), Modifier.focusRequester(tile("mylist"))) { open(BrowseAt.MyList) }
                }
            }
        }
        mine?.takeIf { it.isNotEmpty() }?.let { list ->
            item(key = "mine") {
                Section("Your collections", memory.row("mine")) {
                    items(list, key = { it.id }) { c -> UserCollectionTile(c, Modifier.focusRequester(tile("mine-${c.id}"))) { open(BrowseAt.Mine(c)) } }
                }
            }
        }
        val h = home
        if (h == null) {
            item(key = "wait") { Waiting(problem, rows = 1) }
            return@LazyColumn
        }
        if (h.services.isNotEmpty()) item(key = "services") {
            Section("Streaming services", memory.row("services")) {
                items(h.services, key = { it.key }) { s -> ServiceTile(s, Modifier.focusRequester(tile("svc-${s.key}"))) { open(BrowseAt.Service(s)) } }
            }
        }
        if (h.collections.isNotEmpty()) item(key = "collections") {
            Section("Collections", memory.row("collections")) {
                items(h.collections, key = { it.key }) { c -> CollectionTile(c, Modifier.focusRequester(tile("col-${c.key}"))) { open(BrowseAt.Collection(c)) } }
            }
        }
        if (h.franchises.isNotEmpty()) item(key = "franchises") {
            Section("Film series", memory.row("franchises")) {
                items(h.franchises, key = { it.id }) { f -> FranchiseTile(f, Modifier.focusRequester(tile("fr-${f.id}"))) { open(BrowseAt.Franchise(f)) } }
            }
        }
    }
}

@Composable
private fun Section(title: String, state: LazyListState, content: androidx.compose.foundation.lazy.LazyListScope.() -> Unit) {
    Column {
        Text(title, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = Color(0xF2FFFFFF), modifier = Modifier.padding(start = Gutter + 2.dp, bottom = 8.dp))
        LazyRow(state = state, contentPadding = PaddingValues(horizontal = Gutter), horizontalArrangement = Arrangement.spacedBy(14.dp), content = content)
    }
}

private val tileShape = RoundedCornerShape(14.dp)

@Composable
private fun TileCard(onClick: () -> Unit, modifier: Modifier = Modifier, content: @Composable () -> Unit) {
    Card(
        onClick = onClick,
        modifier = modifier,
        shape = CardDefaults.shape(tileShape),
        scale = CardDefaults.scale(focusedScale = 1.06f),
        border = CardDefaults.border(focusedBorder = Border(androidx.compose.foundation.BorderStroke(2.dp, Color.White), shape = tileShape)),
        colors = CardDefaults.colors(containerColor = Color(0x14FFFFFF), focusedContainerColor = Color(0x26FFFFFF)),
    ) { content() }
}

@Composable
private fun QuickTile(title: String, blurb: String, colors: List<Color>, modifier: Modifier = Modifier, onClick: () -> Unit) {
    TileCard(onClick, modifier.width(300.dp).height(92.dp)) {
        Column(Modifier.fillMaxSize().background(Brush.linearGradient(colors)).padding(horizontal = 18.dp, vertical = 14.dp), verticalArrangement = Arrangement.Center) {
            Text(title, fontSize = 18.sp, fontWeight = FontWeight.Bold, color = Color.White)
            Gap(4.dp)
            Text(blurb, fontSize = 12.sp, color = Color(0xD9FFFFFF), maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

@Composable
private fun ServiceTile(s: BrowseService, modifier: Modifier = Modifier, onClick: () -> Unit) {
    TileCard(onClick, modifier.width(132.dp).height(112.dp)) {
        Column(Modifier.fillMaxSize().padding(10.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
            if (s.logo != null) {
                AsyncImage(model = s.logo, contentDescription = null, contentScale = ContentScale.Crop,
                    modifier = Modifier.size(54.dp).clip(RoundedCornerShape(12.dp)))
                Gap(8.dp)
            }
            Text(s.name, fontSize = 12.sp, fontWeight = FontWeight.Medium, color = Color(0xD9FFFFFF), maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

// Each collection has its own colour, so the row reads as a set of shelves.
private fun collectionColors(key: String): List<Color> = when (key) {
    "holiday" -> listOf(Color(0xFFB3261E), Color(0xFF3B0D0A))
    "halloween" -> listOf(Color(0xFFE86A1A), Color(0xFF3A1606))
    "acclaimed" -> listOf(Color(0xFFC9A227), Color(0xFF3D2F06))
    "family" -> listOf(Color(0xFF30A46C), Color(0xFF0D3320))
    "short" -> listOf(Color(0xFF0091FF), Color(0xFF062A4D))
    "gems" -> listOf(Color(0xFF8E4EC6), Color(0xFF2A1240))
    else -> listOf(Color(0xFF4A4D55), Color(0xFF16171B))
}

@Composable
private fun CollectionTile(c: BrowseCollection, modifier: Modifier = Modifier, onClick: () -> Unit) {
    TileCard(onClick, modifier.width(240.dp).height(112.dp)) {
        Column(Modifier.fillMaxSize().background(Brush.linearGradient(collectionColors(c.key))).padding(horizontal = 16.dp, vertical = 12.dp), verticalArrangement = Arrangement.Bottom) {
            Text(c.title, fontSize = 17.sp, fontWeight = FontWeight.Bold, color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Gap(3.dp)
            Text(c.blurb, fontSize = 11.sp, color = Color(0xCCFFFFFF), maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
    }
}

@Composable
private fun FranchiseTile(f: BrowseFranchise, modifier: Modifier = Modifier, onClick: () -> Unit) {
    Column(Modifier.width(118.dp)) {
        TileCard(onClick, modifier.fillMaxWidth().aspectRatio(2f / 3f)) {
            AsyncImage(model = f.poster, contentDescription = f.name, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
        }
        Gap(6.dp)
        Text(f.name, fontSize = 11.sp, color = Color(0xCCFFFFFF), maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

// Restore as soon as cached cards are laid out. Refreshing the same page
// mustn't move focus a second time, or reclaim it from the rail.
@Composable
private fun RestoreBrowseCard(memory: FocusMemory, first: String?) {
    val active by rememberUpdatedState(LocalPageActive.current)
    val fallback by rememberUpdatedState(first)
    LaunchedEffect(memory, first != null) {
        if (first == null) return@LaunchedEffect
        repeat(8) {
            androidx.compose.runtime.withFrameNanos { }
            if (!active || memory.restore(fallback)) return@LaunchedEffect
        }
        // The saved title may have left the catalog.
        fallback?.let { runCatching { memory.requester(it).requestFocus() } }
    }
}

// A service's page: its rows, as on Home.
@Composable
private fun ServicePage(api: CueApi, s: BrowseService, memory: FocusMemory, onCard: (Tile) -> Unit) {
    var rows by remember(s.key) { mutableStateOf<List<Shelf>?>(null) }
    var problem by remember(s.key) { mutableStateOf("") }
    LaunchedEffect(s.key) {
        // The copy kept from last time at once, then the server's.
        withContext(Dispatchers.IO) { api.savedService(s.key) }?.let { rows = it }
        runCatching { api.browseService(s.key) }
            .onSuccess { rows = it }
            .onFailure { if (rows == null) problem = it.message ?: "Couldn't load ${s.name}." }
    }
    val r = rows
    RestoreBrowseCard(memory, r?.firstOrNull { it.items.isNotEmpty() }?.let { "${it.key}/${it.items.first().key}" })
    val scroll = if (r.isNullOrEmpty()) androidx.compose.foundation.lazy.rememberLazyListState() else memory.page
    LazyColumn(Modifier.fillMaxSize(), state = scroll, contentPadding = PaddingValues(top = 18.dp, bottom = 48.dp), verticalArrangement = Arrangement.spacedBy(18.dp)) {
        item(key = "head") {
            Row(Modifier.padding(horizontal = Gutter), verticalAlignment = Alignment.CenterVertically) {
                if (s.logo != null) {
                    AsyncImage(model = s.logo, contentDescription = null, contentScale = ContentScale.Crop,
                        modifier = Modifier.size(40.dp).clip(RoundedCornerShape(10.dp)))
                    HGap(14.dp)
                }
                Text(s.name, fontSize = 26.sp, fontWeight = FontWeight.Bold, color = Color.White)
                // Cue Home: the service's own app, from its page.
                val ctx = androidx.compose.ui.platform.LocalContext.current
                if (ServiceApps.has(ctx, s.key)) {
                    HGap(20.dp)
                    Pill("Open ${s.name}", primary = true) { ServiceApps.openApp(ctx, s.key) }
                }
            }
        }
        when {
            r == null -> item(key = "wait") { Waiting(problem) }
            r.isEmpty() -> item(key = "none") { Text("Nothing to show for ${s.name} right now.", color = Dim, modifier = Modifier.padding(horizontal = Gutter)) }
            else -> items(r, key = { it.key }) { shelf -> CardRow(shelf, memory, keepPlace = true, onClick = onCard) }
        }
    }
}

// A collection or film series: its titles in a grid.
@Composable
private fun GridPage(title: String, blurb: String, key: String, memory: FocusMemory, onCard: (Tile) -> Unit, saved: () -> List<Tile>?, load: suspend () -> List<Tile>) {
    var items by remember(key) { mutableStateOf<List<Tile>?>(null) }
    var problem by remember(key) { mutableStateOf("") }
    LaunchedEffect(key) {
        withContext(Dispatchers.IO) { saved() }?.let { items = it }
        runCatching { load() }
            .onSuccess { items = it }
            .onFailure { if (items == null) problem = it.message ?: "Couldn't load $title." }
    }
    RestoreBrowseCard(memory, items?.firstOrNull()?.let { "$key/${it.key}" })
    Column(Modifier.fillMaxSize().padding(top = 18.dp)) {
        Column(Modifier.padding(horizontal = Gutter)) {
            Text(title, fontSize = 26.sp, fontWeight = FontWeight.Bold, color = Color.White)
            // A film series: how many of its films this profile has seen.
            val seen = items?.count { it.watched } ?: 0
            val line = if (seen > 0 && items?.any { it.part != null } == true) {
                val out = items?.count { !it.soon } ?: 0
                "$blurb  ${if (seen >= out) "All watched" else "$seen of $out watched"}"
            } else blurb
            if (line.isNotEmpty()) {
                Gap(4.dp)
                Text(line, fontSize = 13.sp, color = Dim)
            }
        }
        val list = items
        when {
            list == null -> Waiting(problem, modifier = Modifier.padding(top = 20.dp))
            list.isEmpty() -> Box(Modifier.padding(horizontal = Gutter, vertical = 20.dp)) { Text("Nothing here right now.", color = Dim) }
            else -> PosterGrid(list, memory, key, onCard, state = memory.grid)
        }
    }
}
