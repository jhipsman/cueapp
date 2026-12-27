package app.cue.tv.home

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.BorderStroke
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
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.tv.material3.Border
import androidx.tv.material3.Button
import androidx.tv.material3.ButtonDefaults
import androidx.tv.material3.LocalContentColor
import androidx.tv.material3.Text
import kotlinx.coroutines.delay
import org.json.JSONArray

// ---- The version list ----
//
// Every version Cue found for a film or an episode, in the order Play tries
// them (the first is the one Play picks by itself), each with its picture,
// HDR, sound, size and where it came from, to pick the one to play. Shown
// when Play is pressed with Settings > Playback > Pick version myself on,
// from the player's Other version then too, and from a title page's
// Choose a version.

data class VersionRow(
    val option: Int,
    val id: String,
    val release: String,
    val sizeBytes: Long,
    val source: String,
    val resolution: String,
    val hdr: String,
    val audio: String,
    val video: String,
    val kind: String,
    val edition: String,
    val languages: List<String>,
    val youtube: Boolean,
) {
    // "WEB-DL · HEVC · DD+ Atmos 5.1 · Extended"
    val details: String
        get() = listOf(kind, video, audio, edition, languages.joinToString(", ")).filter { it.isNotEmpty() }.joinToString(" · ")

    companion object {
        fun list(a: JSONArray): List<VersionRow> = (0 until a.length()).mapNotNull { i ->
            val o = a.optJSONObject(i) ?: return@mapNotNull null
            val langs = o.optJSONArray("languages")
            VersionRow(
                option = o.optInt("option", i + 1), id = o.optString("id"), release = o.optString("release"),
                sizeBytes = o.optLong("sizeBytes", 0L), source = o.optString("source"),
                resolution = o.optString("resolution"), hdr = o.optString("hdr"), audio = o.optString("audio"),
                video = o.optString("video"), kind = o.optString("kind"), edition = o.optString("edition"),
                languages = if (langs == null) emptyList() else (0 until langs.length()).map { langs.optString(it) },
                youtube = o.optBoolean("youtube"),
            )
        }
    }
}

// "18.4 GB", "740 MB"
fun versionSize(bytes: Long): String = when {
    bytes <= 0 -> ""
    bytes >= 1L shl 30 -> String.format(java.util.Locale.US, "%.1f GB", bytes / (1L shl 30).toDouble())
    else -> "${bytes / (1L shl 20)} MB"
}

@Composable
fun VersionPicker(p: Playback.Picker, pick: (VersionRow) -> Unit, close: () -> Unit) {
    BackHandler { close() }
    val focus = remember { FocusRequester() }
    val rows = p.rows
    val list = rememberLazyListState()
    LaunchedEffect(rows) {
        if (rows == null) return@LaunchedEffect
        // On the one playing (from the player), else the first.
        val at = rows.indexOfFirst { it.option == p.current }.coerceAtLeast(0)
        if (at > 0) list.scrollToItem(at)
        delay(60)
        runCatching { focus.requestFocus() }
    }
    val shape = RoundedCornerShape(PanelCorner)
    Box(Modifier.fillMaxSize().background(Color(0xCC000000)), contentAlignment = Alignment.CenterEnd) {
        Column(
            Modifier.padding(end = Gutter).width(640.dp).fillMaxHeight(0.88f).clip(shape)
                .background(Color(0xF21B1D22)).border(1.dp, Color(0x1FFFFFFF), shape).padding(26.dp),
        ) {
            Text("Choose a version", fontSize = 22.sp, fontWeight = FontWeight.Bold, color = Color.White)
            Text(
                listOf(p.title, rows?.let { if (it.size == 1) "1 version found" else "${it.size} versions found" } ?: "").filter { it.isNotEmpty() }.joinToString(" · "),
                fontSize = 13.sp, color = Dim, maxLines = 1, overflow = TextOverflow.Ellipsis,
            )
            Gap(16.dp)
            when {
                rows == null -> Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                    LoadingMark(26.dp)
                    Text("Finding every version…", fontSize = 14.sp, color = Color(0xCCFFFFFF))
                }
                rows.isEmpty() -> {
                    Text(p.problem.ifEmpty { "No versions were found." }, fontSize = 14.sp, color = Color(0xCCFFFFFF))
                    Gap(14.dp)
                    Pill("Back", primary = true, modifier = Modifier.focusRequester(focus), onClick = close)
                }
                else -> {
                    val at = rows.indexOfFirst { it.option == p.current }.coerceAtLeast(0)
                    LazyColumn(state = list, verticalArrangement = Arrangement.spacedBy(8.dp), contentPadding = PaddingValues(vertical = 4.dp)) {
                        itemsIndexed(rows, key = { _, r -> r.id }) { i, r ->
                            VersionItem(r, best = i == 0, playing = r.option == p.current,
                                modifier = if (i == at) Modifier.focusRequester(focus) else Modifier) { pick(r) }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun VersionItem(r: VersionRow, best: Boolean, playing: Boolean, modifier: Modifier, onClick: () -> Unit) {
    val shape = RoundedCornerShape(12.dp)
    Button(
        onClick = onClick,
        modifier = modifier.fillMaxWidth(),
        shape = ButtonDefaults.shape(shape),
        scale = ButtonDefaults.scale(focusedScale = 1.02f, pressedScale = 0.98f),
        colors = ButtonDefaults.colors(
            containerColor = Color(0x14FFFFFF),
            contentColor = Color.White,
            focusedContainerColor = Color.White,
            focusedContentColor = Color(0xFF0B0C0F),
            pressedContainerColor = Color(0xFFE6E7EA),
            pressedContentColor = Color(0xFF0B0C0F),
        ),
        border = ButtonDefaults.border(
            border = Border(BorderStroke(1.dp, Color(0x14FFFFFF)), shape = shape),
            focusedBorder = Border(BorderStroke(0.dp, Color.Transparent), shape = shape),
        ),
        contentPadding = PaddingValues(horizontal = 16.dp, vertical = 12.dp),
    ) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                    val tags = listOfNotNull(
                        r.resolution.ifEmpty { if (r.youtube) "YouTube" else null },
                        r.hdr.ifEmpty { null },
                    )
                    tags.forEach { Tag(it) }
                    if (best) Text("BEST MATCH", fontSize = 11.sp, fontWeight = FontWeight.Bold, color = tint(), letterSpacing = 1.sp)
                    if (playing) Text("PLAYING", fontSize = 11.sp, fontWeight = FontWeight.Bold, color = tint(), letterSpacing = 1.sp)
                }
                Gap(6.dp)
                if (r.details.isNotEmpty()) Text(r.details, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(r.release, fontSize = 12.sp, color = LocalContentColor.current.copy(alpha = 0.65f), maxLines = 2, overflow = TextOverflow.Ellipsis, lineHeight = 16.sp)
            }
            HGap(16.dp)
            Column(horizontalAlignment = Alignment.End) {
                val size = versionSize(r.sizeBytes)
                if (size.isNotEmpty()) Text(size, fontSize = 15.sp, fontWeight = FontWeight.Bold, maxLines = 1)
                Text(r.source, fontSize = 12.sp, color = LocalContentColor.current.copy(alpha = 0.7f), maxLines = 1)
            }
        }
    }
}

@Composable
private fun Tag(text: String) {
    val shape = RoundedCornerShape(6.dp)
    Text(text, fontSize = 11.sp, fontWeight = FontWeight.Bold, maxLines = 1,
        modifier = Modifier.border(1.dp, LocalContentColor.current.copy(alpha = 0.5f), shape).padding(horizontal = 6.dp, vertical = 1.dp))
}
