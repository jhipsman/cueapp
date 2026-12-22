@file:OptIn(androidx.tv.material3.ExperimentalTvMaterial3Api::class)

package app.cue.tv.home

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.lazy.items
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.tv.material3.Text
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.launch

// Movies and Shows open two ways, picked at the top right: Spotlight (the
// banner and rows, as before) or Library, every title in a poster grid that
// filters by genre and sorts by what's popular, newest or best rated, and
// for films, shorter than 90 minutes. Any of these can be saved as a row on
// Home (a collection that fills itself, Collections.kt).
@Composable
fun VodPage(api: CueApi, kind: String, memory: FocusMemory, takeFocus: Boolean, tookFocus: () -> Unit,
            setAmbient: (Tile?) -> Unit, onCard: (Tile) -> Unit, playback: Playback) {
    var library by rememberSaveable(kind) { mutableStateOf(false) }
    Box(Modifier.fillMaxSize()) {
        if (library) {
            LaunchedEffect(Unit) { setAmbient(null) }
            LibraryScreen(api, kind, memory, onCard)
        } else {
            HomeScreen(api, kind, memory, takeFocus, tookFocus, setAmbient, onCard, playback)
        }
        Row(Modifier.align(Alignment.TopEnd).padding(top = 14.dp, end = Gutter), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            ChoiceTab("Spotlight", selected = !library) { library = false }
            ChoiceTab("Library", selected = library) { library = true }
        }
    }
}

private data class LibraryGenre(val name: String, val movie: Int, val tv: Int)

private val libraryGenres = listOf(
    LibraryGenre("Action", 28, 10759), LibraryGenre("Comedy", 35, 35), LibraryGenre("Drama", 18, 18),
    LibraryGenre("Sci-Fi", 878, 10765), LibraryGenre("Crime", 80, 80), LibraryGenre("Thriller", 53, 0),
    LibraryGenre("Horror", 27, 0), LibraryGenre("Romance", 10749, 0), LibraryGenre("Animation", 16, 16),
    LibraryGenre("Family", 10751, 10751), LibraryGenre("Kids", 0, 10762), LibraryGenre("Mystery", 9648, 9648),
    LibraryGenre("Documentary", 99, 99), LibraryGenre("Reality", 0, 10764), LibraryGenre("Fantasy", 14, 10765),
    LibraryGenre("War", 10752, 10768), LibraryGenre("Western", 37, 37),
)

private val librarySorts = listOf("popular" to "Popular", "newest" to "Newest", "rating" to "Best rated")

@Composable
fun LibraryScreen(api: CueApi, kind: String, memory: FocusMemory, onCard: (Tile) -> Unit) {
    var genre by rememberSaveable(kind) { mutableIntStateOf(0) }
    var sort by rememberSaveable(kind) { mutableStateOf("popular") }
    var short by rememberSaveable(kind) { mutableStateOf(false) }
    var items by remember(kind, genre, sort, short) { mutableStateOf<List<Tile>?>(null) }
    var page by remember(kind, genre, sort, short) { mutableIntStateOf(0) }
    var more by remember(kind, genre, sort, short) { mutableStateOf(true) }
    var problem by remember(kind, genre, sort, short) { mutableStateOf("") }
    var busy by remember(kind, genre, sort, short) { mutableStateOf(false) }
    val grid = rememberLazyGridState()
    var saved by remember(kind, genre, sort, short) { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    val genres = remember(kind) { libraryGenres.filter { (if (kind == "movie") it.movie else it.tv) > 0 } }

    // The first two pages at once (a screenful and the next), then another
    // as the highlight nears the end.
    suspend fun loadMore() {
        if (!more || busy) return
        busy = true
        val next = page + 1
        val got = runCatching { api.library(kind, genre, sort, short && kind == "movie", next) }
        busy = false
        got.onFailure { if (items == null) problem = it.message ?: "Couldn't load the library." }
        val list = got.getOrNull() ?: return
        page = next
        if (list.isEmpty() || next >= 20) more = false
        items = ((items ?: emptyList()) + list).distinctBy { it.key }
    }
    LaunchedEffect(kind, genre, sort, short) {
        loadMore()
        loadMore()
    }
    LaunchedEffect(grid, kind, genre, sort, short) {
        snapshotFlow { grid.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: 0 }
            .distinctUntilChanged()
            .collect { last -> if (last >= (items?.size ?: 0) - 14) loadMore() }
    }

    Column(Modifier.fillMaxSize().padding(top = 14.dp)) {
        Text(if (kind == "movie") "Movies" else "Shows", fontSize = 22.sp, fontWeight = FontWeight.Bold, color = Color.White,
            modifier = Modifier.padding(start = Gutter + 2.dp, top = 2.dp, bottom = 8.dp))
        LazyRow(Modifier.keepRowFocus(), contentPadding = PaddingValues(horizontal = Gutter, vertical = 4.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            item(key = "all") { ChoiceTab("All", selected = genre == 0) { genre = 0 } }
            items(genres, key = { it.name }) { g ->
                val id = if (kind == "movie") g.movie else g.tv
                ChoiceTab(g.name, selected = genre == id) { genre = id }
            }
        }
        LazyRow(Modifier.keepRowFocus(), contentPadding = PaddingValues(horizontal = Gutter, vertical = 4.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            items(librarySorts, key = { it.first }) { (value, label) -> ChoiceTab(label, selected = sort == value) { sort = value } }
            if (kind == "movie") item(key = "short") { ChoiceTab("Under 90 min", selected = short) { short = !short } }
            // The Library as it's set now, as a row of its own on Home.
            item(key = "save") {
                ChoiceTab(saved ?: "Save as a Home row", selected = false, modifier = Modifier.padding(start = 18.dp)) {
                    if (saved != null) return@ChoiceTab
                    scope.launch {
                        saved = runCatching { api.saveLibraryView(kind, genre, sort, short); api.homeChanged(); "Saved: it's a row on Home" }
                            .getOrElse { it.message ?: "Couldn't save it." }
                    }
                }
            }
        }
        val list = items
        when {
            list == null -> Waiting(problem, modifier = Modifier.padding(top = 40.dp))
            list.isEmpty() -> Centered { Text("Nothing matches these choices.", color = Dim) }
            else -> LazyVerticalGrid(
                state = grid,
                columns = GridCells.Adaptive(118.dp),
                contentPadding = PaddingValues(start = Gutter, end = Gutter, top = 14.dp, bottom = 40.dp),
                horizontalArrangement = Arrangement.spacedBy(18.dp),
                verticalArrangement = Arrangement.spacedBy(22.dp),
            ) {
                items(list, key = { it.key }) { c -> PosterCard(c, memory, "library/${c.key}", onClick = onCard) }
            }
        }
    }
}
