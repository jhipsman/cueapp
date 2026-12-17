package me.cuetv.player

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.*
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*

internal class HomePosition(var focus: String = "live")

// The buttons for each service stay in the same place as the two requests
// finish. Each shelf has one way into the full list and up to three shortcuts.
@Composable
internal fun HomeScreen(
    live: Shelf, videos: Shelf, connectedLive: Boolean, connectedVideos: Boolean,
    resume: Channel?, position: HomePosition, demo: Boolean,
    browse: (Boolean) -> Unit, play: (Channel) -> Unit,
    search: () -> Unit, favorites: () -> Unit, accounts: () -> Unit
) {
    val focus = remember {
        val key = position.focus
        when {
            key == "resume" && resume == null -> "live"
            key.startsWith("live.") && (key.substringAfter('.').toIntOrNull() ?: 9) >= live.items.size -> "live"
            key.startsWith("videos.") && (key.substringAfter('.').toIntOrNull() ?: 9) >= videos.items.size -> "videos"
            else -> key
        }
    }
    fun Modifier.track(id: String) = onFocusChanged { if (it.isFocused) position.focus = id }

    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(9.dp)) {
            Text("Home", Modifier.weight(1f), color = Color.White, fontSize = 33.sp, lineHeight = 39.sp,
                fontWeight = FontWeight.Bold, letterSpacing = (-0.85).sp)
            Action("Search", Modifier.width(101.dp).track("search"), first = focus == "search", click = search)
            Action("Favorites", Modifier.width(122.dp).track("favorites"), first = focus == "favorites", click = favorites)
            Action(if (demo) "Exit demo" else "Accounts", Modifier.width(125.dp).track("accounts"),
                first = focus == "accounts", click = accounts)
        }
        if (resume != null) {
            Action("Continue watching", Modifier.track("resume"), first = focus == "resume",
                detail = resume.name, wide = true, icon = R.drawable.setup_demo) { play(resume) }
        }
        for (video in listOf(false, true)) key(video) {
            val id = if (video) "videos" else "live"
            val data = if (video) videos else live
            val connected = if (video) connectedVideos else connectedLive
            val title = if (video) "My videos" else "Live TV"
            val info = when {
                data.loading -> "Refreshing…"
                data.issue != null -> "Needs attention"
                demo -> if (video) "3 sample videos" else "3 sample channels"
                !connected -> if (video) "Connect Real-Debrid" else "Connect IPTV"
                video -> "Real-Debrid  ·  " + data.items.size
                else -> data.items.size.toString() + if (data.items.size == 1) " channel" else " channels"
            }
            Column(verticalArrangement = Arrangement.spacedBy(7.dp)) {
                Text(title, fontSize = 20.sp, lineHeight = 25.sp, color = Color.White, fontWeight = FontWeight.SemiBold)
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    val empty = data.items.isEmpty()
                    val label = when {
                        !empty -> if (video) "All videos" else "All channels"
                        data.loading -> "Accounts"
                        data.issue != null -> "Review account"
                        !connected -> "Add account"
                        else -> "Manage account"
                    }
                    ActionTile(label, info, Modifier.weight(1f).track(id), focus == id, video, 0) {
                        if (empty) accounts() else browse(video)
                    }
                    if (empty) {
                        val hint = when {
                            data.issue != null -> data.issue
                            data.loading -> "You can keep browsing while this loads."
                            !connected && video -> "Add your own Real-Debrid videos alongside your channels."
                            !connected -> "Bring your own HTTPS playlist or Xtream login."
                            video -> "No playable HTTPS videos in your recent downloads."
                            else -> "There are no channels to show."
                        }
                        Box(Modifier.weight(3f).height(106.dp).padding(horizontal = 16.dp), contentAlignment = Alignment.CenterStart) {
                            Copy(hint)
                        }
                    } else repeat(3) { i ->
                        val item = data.items.getOrNull(i)
                        if (item != null) {
                            val itemId = id + "." + i
                            ActionTile(item.name, item.group, Modifier.weight(1f).track(itemId), focus == itemId, video, i + 1) {
                                play(item)
                            }
                        } else Spacer(Modifier.weight(1f))
                    }
                }
            }
        }
    }
}

@Composable
private fun ActionTile(title: String, subtitle: String, modifier: Modifier, first: Boolean,
                       videos: Boolean, tile: Int, click: () -> Unit) {
    val requester = remember { FocusRequester() }
    var focused by remember { mutableStateOf(false) }
    val shape = RoundedCornerShape(13.dp)
    val tones = if (videos) videoTones else liveTones
    val bg = tones[tile]
    Box(modifier.height(106.dp).focusRequester(requester).onFocusChanged { focused = it.isFocused }
        .clip(shape).background(if (focused) Color.White else Color(0xff101c2d))
        .border(1.dp, if (focused) Color.White else Color(0x36ffffff), shape)
        .clickable(onClick = click)) {
        if (!focused) Canvas(Modifier.fillMaxSize()) {
            val w = size.width
            val h = size.height
            drawRect(Brush.linearGradient(listOf(bg, Color(0xff0d1727)), Offset(w, 0f), Offset(.35f*w, h)))
            if (tile != 0) {
                // Original abstract channel art. No third-party logo lookups.
                drawCircle(Color(0x64ffdda9), h*.24f, Offset(w*.78f,h*.18f))
                for (n in 0..2) {
                    val path = Path()
                    path.moveTo(0f, h)
                    for (i in 0..32) {
                        val x = i/32f
                        val y = .38f + .1f*n + .105f*kotlin.math.sin(9*x + n + tile) + .045f*kotlin.math.cos(17*x+n)
                        path.lineTo(x*w, y*h)
                    }
                    path.lineTo(w,h); path.close()
                    drawPath(path,Color(0x80061022))
                }
            }
        }
        val fg = if (focused) Color(0xff091824) else Color.White
        Column(Modifier.fillMaxSize().padding(horizontal = 14.dp, vertical = 12.dp),
            verticalArrangement = Arrangement.Bottom) {
            if (tile == 0) {
                Text(if (videos) "VIDEO" else "TV", color = if (focused) fg else Color(0xff92f9d9),
                    fontSize = 12.sp, fontWeight = FontWeight.Bold, letterSpacing = 1.sp)
                Spacer(Modifier.weight(1f))
            }
            Text(title, color = fg, fontSize = 17.sp, lineHeight = 20.sp, maxLines = 2,
                overflow = TextOverflow.Ellipsis, fontWeight = FontWeight.Bold, letterSpacing = (-.3).sp)
            if (subtitle.isNotBlank()) Text(subtitle, color = fg.copy(alpha = .86f), fontSize = 13.sp,
                lineHeight = 17.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
    if (first) LaunchedEffect(Unit) { requester.requestFocus() }
}

private val liveTones = listOf(Color(0xff187069), Color(0xff3b9295), Color(0xff3872b8), Color(0xff916097))
private val videoTones = listOf(Color(0xff514291), Color(0xffcd7844), Color(0xff954977), Color(0xff7757ac))
