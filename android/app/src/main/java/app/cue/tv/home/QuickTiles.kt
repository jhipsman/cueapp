@file:OptIn(androidx.tv.material3.ExperimentalTvMaterial3Api::class)

package app.cue.tv.home

import androidx.compose.foundation.BorderStroke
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
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.graphics.Brush
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.border
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.tv.material3.Border
import androidx.tv.material3.Card
import androidx.tv.material3.CardDefaults
import androidx.tv.material3.Icon
import androidx.tv.material3.Text
import app.cue.tv.LastChannel
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

// Opens one of the side menu's pages (Live TV, Movies, Shows, My List) from
// inside a page, as if it had been picked in the menu.
val LocalOpenPage = compositionLocalOf<(Int) -> Unit> { {} }

// Home's quick tiles, one press from anywhere on the page: the channel last
// watched ("Jump back in", playing at once), then big tiles for Live TV,
// Movies, Shows, My List, the last Multiview and the Planner (recordings and
// reminders). Plain glass cards with a white edge when highlighted, so they
// sit quietly under the banner.
@Composable
fun QuickTiles(api: CueApi, playback: Playback, memory: FocusMemory, onFocus: () -> Unit, openTitle: (Tile) -> Unit = {}) {
    val ctx = LocalContext.current
    val open = LocalOpenPage.current
    var live by remember { mutableStateOf<LiveChannels?>(null) }
    LaunchedEffect(Unit) {
        if (live == null) withContext(Dispatchers.IO) { api.savedChannels() }?.takeIf { it.configured }?.let { live = it }
        runCatching { api.channels() }.getOrNull()?.takeIf { it.configured }?.let { live = it }
    }
    val channels = remember(live) { live?.channels.orEmpty().filter { !it.divider && !it.copy } }
    val lastId = remember(live) { LastChannel.get(ctx) }
    val last = remember(channels, lastId) { channels.firstOrNull { it.id == lastId } }
    val note = Modifier.onFocusChanged { if (it.hasFocus) onFocus() }
    // Multiview from Home: the last one kept on this TV; a channel picked
    // there to watch full screen plays as Live TV does.
    val lastMulti = remember(live) { app.cue.tv.Scenes.last(ctx) }
    val multiview = androidx.activity.compose.rememberLauncherForActivityResult(androidx.activity.result.contract.ActivityResultContracts.StartActivityForResult()) { res ->
        val id = res.data?.getStringExtra(app.cue.tv.MultiviewActivity.RESULT_CHANNEL) ?: return@rememberLauncherForActivityResult
        channels.firstOrNull { it.id == id }?.let { playback.playLive(it, channels) }
    }

    val trailers = androidx.activity.compose.rememberLauncherForActivityResult(androidx.activity.result.contract.ActivityResultContracts.StartActivityForResult()) { res ->
        val d = res.data ?: return@rememberLauncherForActivityResult
        val id = d.getIntExtra(TrailersActivity.RESULT_ID, 0)
        val kind = d.getStringExtra(TrailersActivity.RESULT_KIND) ?: return@rememberLauncherForActivityResult
        if (id > 0) openTitle(Tile(kind, id, d.getStringExtra(TrailersActivity.RESULT_TITLE) ?: "", null, null,
            d.getStringExtra(TrailersActivity.RESULT_POSTER), d.getStringExtra(TrailersActivity.RESULT_BACKDROP), null, null, null, null, null, false))
    }

    // "Jump back in" and Live TV arrive with the channel list, after the
    // row first showed: a lazy row keeps the tile it began with in place,
    // which left the new first tiles scrolled half under the menu. The row
    // starts afresh, at its first tile, when they arrive.
    val row = androidx.compose.runtime.key(live != null, last != null) { androidx.compose.foundation.lazy.rememberLazyListState() }

    Column(Modifier.padding(bottom = 16.dp).then(note)) {
        LazyRow(state = row, contentPadding = PaddingValues(horizontal = Gutter), horizontalArrangement = Arrangement.spacedBy(14.dp)) {
            if (last != null) item(key = "jump") {
                QuickCard(memory, "tiles/jump", 300.dp, { playback.playLive(last, channels) }) {
                    Row(Modifier.fillMaxSize().padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
                        Box(Modifier.size(72.dp, 48.dp).clip(RoundedCornerShape(8.dp)).background(Color(0x14FFFFFF))) {
                            ChannelLogo(api, last, Modifier.fillMaxSize().padding(6.dp))
                        }
                        Spacer(Modifier.width(14.dp))
                        Column(Modifier.weight(1f)) {
                            LiveBadge()
                            Spacer(Modifier.height(6.dp))
                            Text("Jump back in", fontSize = 16.sp, fontWeight = FontWeight.Bold, color = Color.White, maxLines = 1)
                            Text(last.now?.title?.let { "${last.name} · $it" } ?: last.name, fontSize = 12.sp, color = Dim,
                                maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                    }
                    last.now?.progress()?.let { p -> Progress(p, Modifier.align(Alignment.BottomStart)) }
                }
            }
            if (live != null) item(key = "live") {
                PageTile(memory, "tiles/live", app.cue.tv.R.drawable.ic_nav_live, "Live TV", "${channels.size} channels", hue = 352f, badge = true) { open(3) }
            }
            item(key = "movies") { PageTile(memory, "tiles/movies", app.cue.tv.R.drawable.ic_nav_movies, "Movies", "Browse movies", hue = 24f) { open(2) } }
            item(key = "shows") { PageTile(memory, "tiles/shows", app.cue.tv.R.drawable.ic_nav_shows, "Shows", "Browse shows", hue = 208f) { open(1) } }
            item(key = "list") { PageTile(memory, "tiles/list", app.cue.tv.R.drawable.ic_nav_mylist, "My List", "Saved for later", hue = 268f) { open(5) } }
            // The trailer feed; Watch there comes back here with the title's page open.
            item(key = "trailers") { PageTile(memory, "tiles/trailers", app.cue.tv.R.drawable.ic_cue_play, "Trailers", "Flip through by mix", hue = 4f) { trailers.launch(android.content.Intent(ctx, TrailersActivity::class.java)) } }
            // The last Multiview, as it was.
            if (live != null && lastMulti != null) item(key = "multiview") {
                val n = lastMulti.optJSONArray("slots")?.let { a -> (0 until a.length()).count { a.optString(it).isNotEmpty() } } ?: 0
                PageTile(memory, "tiles/multiview", app.cue.tv.R.drawable.ic_nav_browse, "Multiview", if (n == 1) "Pick up where you were" else "Pick up your $n channels", hue = 174f) {
                    val list = JSONArray()
                    channels.take(400).forEach { c ->
                        list.put(JSONObject().put("id", c.id).put("num", if (c.num > 0) "${c.num}" else "").put("name", c.name).put("now", c.now?.title ?: ""))
                    }
                    multiview.launch(android.content.Intent(ctx, app.cue.tv.MultiviewActivity::class.java)
                        .putExtra(app.cue.tv.MultiviewActivity.EXTRA_SERVER, api.server)
                        .putExtra(app.cue.tv.MultiviewActivity.EXTRA_JSON, JSONObject().put("token", api.profileToken).put("accent", api.accent)
                            .put("channels", list).put("scene", lastMulti).toString()))
                }
            }
            // Recordings and reminders (the Planner), when there's Live TV.
            if (live != null) item(key = "planner") {
                PageTile(memory, "tiles/planner", app.cue.tv.R.drawable.ic_cue_calendar, "Planner", "Recordings and reminders", hue = 140f) {
                    ctx.startActivity(android.content.Intent(ctx, PlannerActivity::class.java))
                }
            }
        }
    }
}

private val quickShape = RoundedCornerShape(14.dp)

@Composable
private fun QuickCard(memory: FocusMemory, memKey: String, width: Dp, onClick: () -> Unit, content: @Composable androidx.compose.foundation.layout.BoxScope.() -> Unit) {
    Card(
        onClick = onClick,
        modifier = Modifier.width(width).height(96.dp)
            .focusRequester(memory.requester(memKey))
            .onFocusChanged { if (it.isFocused) memory.key = memKey },
        shape = CardDefaults.shape(quickShape),
        scale = CardDefaults.scale(focusedScale = 1.05f),
        border = CardDefaults.border(
            border = Border(BorderStroke(1.dp, Color(0x14FFFFFF)), shape = quickShape),
            focusedBorder = Border(BorderStroke(2.dp, Color.White), shape = quickShape),
        ),
        colors = CardDefaults.colors(containerColor = Color(0x1AFFFFFF), focusedContainerColor = Color(0x33FFFFFF)),
    ) { Box(Modifier.fillMaxSize(), content = content) }
}

// Each page's tile in its own colour (as the phone's genre tiles are): a
// deep two-tone wash with a soft light in the corner, so Home's bottom row
// has some life without changing the app's dark look.
@Composable
private fun PageTile(memory: FocusMemory, memKey: String, icon: Int, title: String, blurb: String, hue: Float, badge: Boolean = false, onClick: () -> Unit) {
    QuickCard(memory, memKey, 196.dp, onClick) {
        Box(Modifier.fillMaxSize().background(Brush.linearGradient(listOf(Color.hsl(hue, 0.62f, 0.40f), Color.hsl((hue + 24f) % 360f, 0.66f, 0.22f)))))
        Box(Modifier.align(Alignment.TopEnd).offset(x = 34.dp, y = (-46).dp).size(120.dp).clip(CircleShape).background(Color(0x1FFFFFFF)))
        Icon(painterResource(icon), contentDescription = null, tint = Color.White, modifier = Modifier.align(Alignment.TopStart).padding(14.dp).size(22.dp))
        if (badge) LiveBadge(Modifier.align(Alignment.TopEnd).padding(14.dp))
        Column(Modifier.align(Alignment.BottomStart).padding(start = 14.dp, end = 14.dp, bottom = 12.dp)) {
            Text(title, fontSize = 16.sp, fontWeight = FontWeight.Bold, color = Color.White, maxLines = 1)
            Text(blurb, fontSize = 11.sp, color = Color(0xD9FFFFFF), maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

@Composable
private fun LiveBadge(modifier: Modifier = Modifier) {
    Row(modifier.background(Color(0xFFD7263D), RoundedCornerShape(4.dp)).border(1.dp, Color(0x66FFFFFF), RoundedCornerShape(4.dp)).padding(horizontal = 6.dp, vertical = 2.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(5.dp).clip(CircleShape).background(Color.White))
        Spacer(Modifier.width(4.dp))
        Text("LIVE", fontSize = 9.sp, fontWeight = FontWeight.Bold, letterSpacing = 1.sp, color = Color.White)
    }
}

@Composable
private fun Progress(p: Float, modifier: Modifier) {
    val accent = LocalAccent.current
    Box(modifier.padding(horizontal = 14.dp, vertical = 7.dp).fillMaxWidth().height(3.dp).clip(RoundedCornerShape(2.dp)).background(Color(0x40FFFFFF))) {
        Box(Modifier.fillMaxWidth(p.coerceIn(0f, 1f)).fillMaxHeight().background(accent))
    }
}
