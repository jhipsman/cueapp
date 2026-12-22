@file:OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class, androidx.tv.material3.ExperimentalTvMaterial3Api::class)

package app.cue.tv.home

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.zIndex
import androidx.tv.material3.Border
import androidx.tv.material3.Card
import androidx.tv.material3.CardDefaults
import androidx.tv.material3.Text
import kotlinx.coroutines.delay
import org.json.JSONArray
import org.json.JSONObject

// A person's page (an actor, a director), opened from a title's cast: who
// they are, the awards they won and were up for, what they're known for,
// and every role by year, all of it or only what's in Cue already.

data class AwardItem(val name: String, val year: Int?, val work: String?, val won: Boolean, val major: String?)
data class AwardsInfo(val summary: String?, val wins: List<AwardItem>, val nominations: List<AwardItem>)

data class PersonPage(
    val id: Int, val name: String, val photo: String?, val biography: String?, val born: String?, val died: String?,
    val birthplace: String?, val knownFor: String?, val credits: List<Tile>, val roles: List<Tile>, val awards: AwardsInfo?,
) {
    companion object {
        private fun awards(a: JSONArray?): List<AwardItem> = if (a == null) emptyList() else (0 until a.length()).map { a.getJSONObject(it) }.map {
            AwardItem(it.optString("name"), it.optInt("year").takeIf { y -> y > 0 }, it.str("work"), it.optBoolean("won"), it.str("major"))
        }

        fun from(o: JSONObject) = PersonPage(
            o.optInt("id"), o.optString("name"), o.str("photo"), o.str("biography"), o.str("born"), o.str("died"),
            o.str("birthplace"), o.str("knownFor"),
            (o.optJSONArray("credits") ?: JSONArray()).cards(),
            (o.optJSONArray("roles") ?: JSONArray()).cards(),
            o.optJSONObject("awards")?.let { AwardsInfo(it.str("summary"), awards(it.optJSONArray("wins")), awards(it.optJSONArray("nominations"))) },
        )
    }
}

suspend fun CueApi.person(id: Int): PersonPage = PersonPage.from(obj("/api/watch/person/$id"))

// Which of their films and shows are in Cue already: "movie-603", "tv-1399".
suspend fun CueApi.personInCue(id: Int): Set<String> =
    obj("/api/watch/person/$id/in-cue").optJSONArray("keys")?.let { a -> (0 until a.length()).map { a.getString(it) }.toSet() } ?: emptySet()

// A cast member as a page to open (the title stack holds titles and people).
fun personTile(p: CastPerson) = Tile("person", p.id, p.name, null, null, p.photo, null, null, null, null, null, p.character, false)

// "March 3, 1970" from "1970-03-03".
private fun longDate(iso: String?): String? = iso?.let {
    runCatching {
        val d = java.text.SimpleDateFormat("yyyy-MM-dd", java.util.Locale.US).parse(it) ?: return@runCatching it
        java.text.SimpleDateFormat("MMMM d, yyyy", java.util.Locale.US).format(d)
    }.getOrDefault(it)
}

@Composable
fun PersonScreen(api: CueApi, card: Tile, memory: FocusMemory, openTitle: (Tile) -> Unit) {
    var page by remember(card.tmdbId) { mutableStateOf<PersonPage?>(null) }
    var problem by remember(card.tmdbId) { mutableStateOf("") }
    // null while Cue is still checking.
    var inCue by remember(card.tmdbId) { mutableStateOf<Set<String>?>(null) }
    var onlyInCue by remember(card.tmdbId) { mutableStateOf(false) }
    LaunchedEffect(card.tmdbId) {
        runCatching { api.person(card.tmdbId) }.onSuccess { page = it }.onFailure { problem = it.message ?: "Couldn't load ${card.title}." }
        inCue = runCatching { api.personInCue(card.tmdbId) }.getOrDefault(emptySet())
    }
    val first = remember(card.tmdbId) { FocusRequester() }
    val p = page
    if (p != null && LocalPageActive.current) LaunchedEffect(card.tmdbId) {
        delay(80)
        runCatching { first.requestFocus() }
    }
    Box(Modifier.fillMaxSize().background(Background)) {
        if (p == null) {
            Column(Modifier.padding(start = Gutter, top = 60.dp)) {
                Text(card.title, fontSize = 30.sp, fontWeight = FontWeight.Bold, color = Color.White)
                Waiting(problem, modifier = Modifier.padding(top = 20.dp))
            }
            return@Box
        }
        // Down the page, the highlighted row moves up near the top, as on Home.
        CompositionLocalProvider(androidx.compose.foundation.gestures.LocalBringIntoViewSpec provides rememberRowsSpec()) {
        LazyColumn(contentPadding = PaddingValues(top = 48.dp, bottom = 120.dp)) {
            item(key = "head") {
                Row(Modifier.padding(horizontal = Gutter)) {
                    Box(Modifier.size(150.dp, 200.dp).clip(RoundedCornerShape(16.dp)).background(Color(0x22FFFFFF)), contentAlignment = Alignment.Center) {
                        if (p.photo != null) Art(p.photo, Modifier.fillMaxSize(), p.name)
                        else Text(p.name.take(1), fontSize = 48.sp, fontWeight = FontWeight.Bold, color = Dim)
                    }
                    Column(Modifier.padding(start = 28.dp).width(560.dp)) {
                        Text(p.name, fontSize = 34.sp, fontWeight = FontWeight.Bold, color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        val facts = listOfNotNull(
                            p.knownFor?.let { if (it == "Acting") "Actor" else it },
                            longDate(p.born)?.let { b -> "Born $b" + (p.birthplace?.let { " in $it" } ?: "") },
                            longDate(p.died)?.let { "Died $it" },
                        )
                        if (facts.isNotEmpty()) {
                            Gap(6.dp)
                            Text(facts.joinToString(" · "), fontSize = 13.sp, color = Dim, maxLines = 2, overflow = TextOverflow.Ellipsis)
                        }
                        p.awards?.summary?.let {
                            Gap(10.dp)
                            Text("🏆  $it", fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = Color(0xFFF5C518), maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                        p.biography?.let {
                            Gap(10.dp)
                            Text(it, fontSize = 13.sp, lineHeight = 18.sp, color = Color(0xE6FFFFFF), maxLines = 5, overflow = TextOverflow.Ellipsis)
                        }
                    }
                }
                Gap(26.dp)
            }
            // The filter: every role, or only what's in Cue already.
            item(key = "filter") {
                Row(Modifier.padding(horizontal = Gutter), horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                    ChoiceTab("Every role", selected = !onlyInCue, modifier = Modifier.focusRequester(first)) { onlyInCue = false }
                    val n = inCue?.let { set -> p.roles.count { it.kind + "-" + it.tmdbId in set } }
                    ChoiceTab(if (n == null) "In Cue · checking…" else "In Cue · $n", selected = onlyInCue) { if (n != null) onlyInCue = true }
                }
                Gap(10.dp)
            }
            val awards = p.awards
            if (awards != null && (awards.wins.isNotEmpty() || awards.nominations.isNotEmpty()) && !onlyInCue) item(key = "awards") {
                Column {
                    Text("Awards", fontSize = 17.sp, fontWeight = FontWeight.SemiBold, color = Color(0xF2FFFFFF), modifier = Modifier.padding(start = Gutter, top = 6.dp))
                    LazyRow(Modifier.keepRowFocus(), contentPadding = PaddingValues(horizontal = Gutter, vertical = 14.dp), horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                        items((awards.wins + awards.nominations).take(40)) { a -> AwardCard(a) }
                    }
                }
            }
            if (p.credits.isNotEmpty() && !onlyInCue) item(key = "known") {
                CardRow(Shelf("known-${p.id}", "Known for", p.credits.take(18)), memory, onClick = openTitle)
            }
            // Every role, newest first, a row a year (what's coming on top).
            val set = inCue ?: emptySet()
            val roles = if (onlyInCue) p.roles.filter { it.kind + "-" + it.tmdbId in set } else p.roles
            val years = roles.groupBy { if (it.soon) "Coming" else it.year?.toString() ?: "Coming" }
            if (roles.isEmpty()) item(key = "none") {
                Text(if (onlyInCue) "None of their films or shows are in Cue yet." else "No roles listed.", color = Dim, modifier = Modifier.padding(horizontal = Gutter, vertical = 10.dp))
            }
            for ((year, list) in years) item(key = "year-$year-$onlyInCue") {
                CardRow(Shelf("roles-${p.id}-$year", year, list), memory, roles = true, onClick = openTitle)
            }
        }
        }
    }
}

// One award: its name, what for and when; won ones in gold.
@Composable
private fun AwardCard(a: AwardItem) {
    var focused by remember { mutableStateOf(false) }
    val shape = RoundedCornerShape(14.dp)
    Card(
        onClick = {},
        modifier = Modifier.width(230.dp).zIndex(if (focused) 1f else 0f).lift(focused, 1.05f, shape).onFocusChanged { focused = it.isFocused },
        shape = CardDefaults.shape(shape),
        scale = CardDefaults.scale(focusedScale = 1f),
        colors = CardDefaults.colors(containerColor = Color(0x991B1D22), focusedContainerColor = Color(0xCC2A2C33)),
        border = CardDefaults.border(
            border = Border(BorderStroke(1.dp, Color(0x1FFFFFFF)), shape = shape),
            focusedBorder = Border(BorderStroke(1.dp, Color(0x80FFFFFF)), shape = shape),
        ),
    ) {
        Column(Modifier.padding(horizontal = 14.dp, vertical = 12.dp)) {
            Text(if (a.won) "WON" + (a.year?.let { " · $it" } ?: "") else "NOMINATED" + (a.year?.let { " · $it" } ?: ""),
                fontSize = 9.sp, fontWeight = FontWeight.Bold, letterSpacing = 1.sp, color = if (a.won) Color(0xFFF5C518) else Dim)
            Gap(4.dp)
            Text(a.name, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = Color.White, maxLines = 2, overflow = TextOverflow.Ellipsis, lineHeight = 15.sp)
            a.work?.let {
                Gap(2.dp)
                Text(it, fontSize = 11.sp, color = Dim, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
    }
}
