package app.cue.tv.home

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.OutlinedTextField
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.tv.material3.Text
import coil.compose.AsyncImage
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.json.JSONArray
import org.json.JSONObject

// ---- Your own collections ----
//
// Named lists of films and shows ("Christmas films"), picked from title
// pages, or a saved Library view (a genre, sorted, maybe under 90 minutes)
// that fills itself. Each is a row on Home unless taken off it; a pinned one
// sits at the top of Home. They're per profile and kept by Cue, so the phone
// and the other TVs see the same ones (collections.go on the server).

data class UserCollection(
    val id: Long, val name: String, val view: Boolean, val onHome: Boolean, val pinned: Boolean,
    val count: Int, val posters: List<String>, val has: Boolean,
) {
    companion object {
        fun from(o: JSONObject): UserCollection {
            val p = o.optJSONArray("posters") ?: JSONArray()
            return UserCollection(o.optLong("id"), o.optString("name"), o.has("view") && !o.isNull("view"), o.optBoolean("onHome"),
                o.optBoolean("pinned"), o.optInt("count"), (0 until p.length()).map { p.optString(it) }, o.optBoolean("has"))
        }
    }
}

/** This profile's collections; with a title, whether each has it. */
suspend fun CueApi.collections(kind: String? = null, tmdbId: Int = 0): List<UserCollection> {
    val a = arr("/api/watch/collections" + (kind?.let { "?kind=$it&tmdbId=$tmdbId" } ?: ""))
    return (0 until a.length()).map { UserCollection.from(a.getJSONObject(it)) }
}

/** A new collection, with a first title in it when given. */
suspend fun CueApi.createCollection(name: String, add: Tile? = null): UserCollection {
    val body = JSONObject().put("name", name)
    add?.let { body.put("add", JSONObject().put("kind", it.kind).put("tmdbId", it.tmdbId)) }
    return UserCollection.from(JSONObject(request("POST", "/api/watch/collections", body)))
}

/** The Library as it's set now, saved as a row on Home (named after what it shows). */
suspend fun CueApi.saveLibraryView(kind: String, genre: Int, sort: String, short: Boolean): UserCollection {
    val view = JSONObject().put("kind", kind).put("genre", genre).put("sort", sort).put("short", short && kind == "movie")
    return UserCollection.from(JSONObject(request("POST", "/api/watch/collections", JSONObject().put("view", view))))
}

suspend fun CueApi.updateCollection(id: Long, onHome: Boolean? = null, pinned: Boolean? = null) {
    val body = JSONObject()
    onHome?.let { body.put("onHome", it) }
    pinned?.let { body.put("pinned", it) }
    request("PUT", "/api/watch/collections/$id", body)
}

suspend fun CueApi.deleteCollection(id: Long) {
    request("DELETE", "/api/watch/collections/$id")
}

suspend fun CueApi.setInCollection(id: Long, kind: String, tmdbId: Int, on: Boolean) {
    request(if (on) "PUT" else "DELETE", "/api/watch/collections/$id/titles/$kind/$tmdbId")
}

suspend fun CueApi.collectionTitles(id: Long): List<Tile> = (obj("/api/watch/collections/$id").optJSONArray("items") ?: JSONArray()).cards()

// Home is drawn from the copy kept on the TV: after a change to a
// collection, the next Home is the server's.
internal fun CueApi.homeChanged() {
    cachedHome = null
}

// A title page's "Add to a collection": a panel over the page with each of
// the profile's collections (ticked when the title's in it; OK puts it in or
// takes it out) and a way to make a new one with the title in it. Back
// closes it.
@Composable
fun CollectionPicker(api: CueApi, title: Tile, onClose: () -> Unit) {
    var list by remember(title.key) { mutableStateOf<List<UserCollection>?>(null) }
    var problem by remember { mutableStateOf("") }
    var naming by remember { mutableStateOf(false) }
    var name by remember { mutableStateOf("") }
    val scope = rememberCoroutineScope()
    val first = remember { FocusRequester() }
    val field = remember { FocusRequester() }
    BackHandler { if (naming) naming = false else onClose() }
    LaunchedEffect(title.key) {
        runCatching { api.collections(title.kind, title.tmdbId) }
            .onSuccess { list = it.filter { c -> !c.view } }
            .onFailure { problem = it.message ?: "Couldn't load your collections." }
        delay(60)
        runCatching { first.requestFocus() }
    }
    LaunchedEffect(naming) {
        if (naming) {
            delay(60)
            runCatching { field.requestFocus() }
        }
    }
    fun make() {
        val n = name.trim()
        if (n.isEmpty()) return
        scope.launch {
            runCatching { api.createCollection(n, title) }
                .onSuccess { c -> list = listOf(c) + (list ?: emptyList()); naming = false; name = ""; problem = ""; api.homeChanged() }
                .onFailure { problem = it.message ?: "Couldn't make it." }
        }
    }
    val shape = RoundedCornerShape(PanelCorner)
    Box(Modifier.fillMaxSize().background(Color(0xB3000000)), contentAlignment = Alignment.CenterEnd) {
        Column(
            Modifier.padding(end = Gutter).width(460.dp).fillMaxHeight(0.86f).clip(shape)
                .background(Color(0xF21B1D22)).border(1.dp, Color(0x1FFFFFFF), shape).padding(26.dp),
        ) {
            Text("Add to a collection", fontSize = 22.sp, fontWeight = FontWeight.Bold, color = Color.White)
            Gap(4.dp)
            Text(title.title, fontSize = 13.sp, color = Dim, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Gap(16.dp)
            if (naming) {
                OutlinedTextField(name, { name = it.take(40) }, label = { androidx.compose.material3.Text("Name, like Christmas films") }, singleLine = true,
                    colors = fieldColors(), keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done), keyboardActions = KeyboardActions(onDone = { make() }),
                    modifier = Modifier.fillMaxWidth().focusRequester(field).leaveWithArrows())
                Gap(10.dp)
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    Pill("Make it", primary = true) { make() }
                    Pill("Cancel") { naming = false }
                }
            } else {
                Pill("New collection", primary = true, icon = app.cue.tv.R.drawable.ic_cue_add, modifier = Modifier.focusRequester(first)) { naming = true }
            }
            if (problem.isNotEmpty()) {
                Gap(8.dp)
                Text(problem, fontSize = 12.sp, color = Color(0xFFFF8A80))
            }
            Gap(14.dp)
            val l = list
            when {
                l == null -> if (problem.isEmpty()) Text("Loading…", fontSize = 13.sp, color = Dim)
                l.isEmpty() -> Text("No collections yet. Make one and this title goes in it.", fontSize = 13.sp, color = Dim)
                else -> LazyColumn(verticalArrangement = Arrangement.spacedBy(8.dp), contentPadding = PaddingValues(vertical = 4.dp)) {
                    items(l, key = { it.id }) { c ->
                        PickRow(c) {
                            val on = !c.has
                            list = l.map { x -> if (x.id == c.id) x.copy(has = on, count = x.count + if (on) 1 else -1) else x }
                            scope.launch {
                                runCatching { api.setInCollection(c.id, title.kind, title.tmdbId, on) }
                                    .onSuccess { api.homeChanged() }
                                    .onFailure { e ->
                                        problem = e.message ?: "Couldn't save that."
                                        list = list?.map { x -> if (x.id == c.id) x.copy(has = !on, count = x.count + if (on) -1 else 1) else x }
                                    }
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun PickRow(c: UserCollection, onClick: () -> Unit) {
    val shape = RoundedCornerShape(12.dp)
    androidx.tv.material3.Surface(
        onClick = onClick,
        modifier = Modifier.fillMaxWidth().height(58.dp),
        shape = androidx.tv.material3.ClickableSurfaceDefaults.shape(shape),
        scale = androidx.tv.material3.ClickableSurfaceDefaults.scale(focusedScale = 1f),
        colors = androidx.tv.material3.ClickableSurfaceDefaults.colors(
            containerColor = Color(0x14FFFFFF), contentColor = Color.White,
            focusedContainerColor = Color.White, focusedContentColor = Color(0xFF0B0C0F),
        ),
    ) {
        Row(Modifier.fillMaxSize().padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(c.name, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(if (c.count == 1) "1 title" else "${c.count} titles", fontSize = 11.sp, color = androidx.tv.material3.LocalContentColor.current.copy(alpha = 0.6f))
            }
            if (c.has) androidx.tv.material3.Icon(androidx.compose.ui.res.painterResource(app.cue.tv.R.drawable.ic_cue_check), contentDescription = "In it", modifier = Modifier.size(20.dp))
        }
    }
}

// Browse's "Your collections": a tile for each (four of its posters, or the
// colours of a saved view), opening its page.
@Composable
fun UserCollectionTile(c: UserCollection, modifier: Modifier = Modifier, onClick: () -> Unit) {
    val shape = RoundedCornerShape(14.dp)
    androidx.tv.material3.Card(
        onClick = onClick,
        modifier = modifier.width(240.dp).height(112.dp),
        shape = androidx.tv.material3.CardDefaults.shape(shape),
        scale = androidx.tv.material3.CardDefaults.scale(focusedScale = 1.06f),
        border = androidx.tv.material3.CardDefaults.border(focusedBorder = androidx.tv.material3.Border(androidx.compose.foundation.BorderStroke(2.dp, Color.White), shape = shape)),
        colors = androidx.tv.material3.CardDefaults.colors(containerColor = Color(0x14FFFFFF), focusedContainerColor = Color(0x26FFFFFF)),
    ) {
        // A saved view has no posters of its own: a colour, like Browse's collections.
        val bg = if (c.view) listOf(Color(0xFF0091FF), Color(0xFF062A4D)) else listOf(Color(0xFF3A3D45), Color(0xFF15161A))
        Box(Modifier.fillMaxSize().background(Brush.linearGradient(bg))) {
            if (c.posters.isNotEmpty()) Row(Modifier.fillMaxSize()) {
                c.posters.take(4).forEach { p ->
                    AsyncImage(model = small(p) ?: p, contentDescription = null, contentScale = ContentScale.Crop, modifier = Modifier.weight(1f).fillMaxHeight())
                }
            }
            Box(Modifier.fillMaxSize().background(Brush.verticalGradient(0.2f to Color(0x33000000), 1f to Color(0xE6000000))))
            Column(Modifier.align(Alignment.BottomStart).padding(horizontal = 14.dp, vertical = 10.dp)) {
                Text(c.name, fontSize = 16.sp, fontWeight = FontWeight.Bold, color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis)
                val what = when {
                    c.view -> "Fills itself"
                    c.count == 1 -> "1 title"
                    else -> "${c.count} titles"
                }
                Text(what + (if (c.pinned) " · Pinned to the top of Home" else if (c.onHome) " · On Home" else ""), fontSize = 11.sp, color = Color(0xCCFFFFFF), maxLines = 1)
            }
        }
    }
}

// One of your collections: its titles, and On Home, Pin to top and Delete.
@Composable
fun UserCollectionPage(api: CueApi, start: UserCollection, memory: FocusMemory, onCard: (Tile) -> Unit, onGone: () -> Unit) {
    var c by remember(start.id) { mutableStateOf(start) }
    var items by remember(start.id) { mutableStateOf<List<Tile>?>(null) }
    var problem by remember(start.id) { mutableStateOf("") }
    var deleting by remember(start.id) { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val first = remember { FocusRequester() }
    LaunchedEffect(start.id) {
        runCatching { api.collectionTitles(start.id) }
            .onSuccess { items = it }
            .onFailure { problem = it.message ?: "Couldn't load ${start.name}." }
        delay(80)
        if (!memory.restore(items?.firstOrNull()?.let { "mine-${start.id}/${it.key}" })) runCatching { first.requestFocus() }
    }
    fun change(onHome: Boolean? = null, pinned: Boolean? = null) {
        val was = c
        c = c.copy(onHome = onHome ?: c.onHome, pinned = pinned ?: c.pinned)
        scope.launch {
            runCatching { api.updateCollection(c.id, onHome, pinned) }
                .onSuccess { api.homeChanged() }
                .onFailure { c = was; problem = it.message ?: "Couldn't save that." }
        }
    }
    Column(Modifier.fillMaxSize().padding(top = 18.dp)) {
        Column(Modifier.padding(horizontal = Gutter)) {
            Text(c.name, fontSize = 26.sp, fontWeight = FontWeight.Bold, color = Color.White)
            Gap(4.dp)
            Text(if (c.view) "A saved Library view: it fills itself." else "Add titles with the collection button on their page.", fontSize = 13.sp, color = Dim)
            Gap(12.dp)
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Pill(if (c.onHome) "On Home" else "Show on Home", icon = if (c.onHome) app.cue.tv.R.drawable.ic_cue_check else app.cue.tv.R.drawable.ic_cue_add,
                    modifier = Modifier.focusRequester(first)) { change(onHome = !c.onHome) }
                Pill(if (c.pinned) "Pinned to the top" else "Pin to the top of Home", icon = if (c.pinned) app.cue.tv.R.drawable.ic_cue_check else null) {
                    change(pinned = !c.pinned, onHome = if (!c.pinned) true else null)
                }
                Pill(if (deleting) "Press again to delete" else "Delete") {
                    if (!deleting) { deleting = true; return@Pill }
                    scope.launch {
                        runCatching { api.deleteCollection(c.id) }
                            .onSuccess { api.homeChanged(); onGone() }
                            .onFailure { deleting = false; problem = it.message ?: "Couldn't delete it." }
                    }
                }
            }
            if (problem.isNotEmpty()) {
                Gap(6.dp)
                Text(problem, fontSize = 12.sp, color = Color(0xFFFF8A80))
            }
        }
        val list = items
        when {
            list == null -> Waiting(problem, modifier = Modifier.padding(top = 20.dp))
            list.isEmpty() -> Box(Modifier.padding(horizontal = Gutter, vertical = 20.dp)) { Text("Nothing in it yet.", color = Dim) }
            else -> PosterGrid(list, memory, "mine-${c.id}", onCard, state = memory.grid)
        }
    }
}

