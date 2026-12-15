package app.cue.tv.home

import android.content.Context
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.tv.material3.Text
import kotlinx.coroutines.delay

// A pinned game: hold OK on a game on Sports and its score stays in the
// corner of every screen, the player too, until it's over (or held again).
// Kept on this TV ("league-id", as the Sports answer names games).
object PinnedGame {
    private const val KEY = "pinned-game"
    var changed by mutableIntStateOf(0) // redraws what reads it

    fun get(ctx: Context): String? {
        if (changed < 0) return null // read, so pinning shows at once
        return ctx.getSharedPreferences("cue", Context.MODE_PRIVATE).getString(KEY, null)
    }

    fun set(ctx: Context, key: String?) {
        ctx.getSharedPreferences("cue", Context.MODE_PRIVATE).edit().apply {
            if (key == null) remove(KEY) else putString(KEY, key)
        }.apply()
        changed++
    }

    fun toggle(ctx: Context, key: String) = set(ctx, if (get(ctx) == key) null else key)

    /** "BOS 21 – 17 NYJ", the two sides as the score line shows them. */
    fun line(g: GameRow): String =
        if (g.away.score.isNotEmpty() || g.home.score.isNotEmpty()) "${g.away.name} ${g.away.score} – ${g.home.score} ${g.home.name}"
        else "${g.away.name} at ${g.home.name}"
}

// The pinned game's score, small, in the top right corner. Read again every
// 45 seconds (the server keeps the answer, so this costs little); once the
// game is gone from the board twice in a row (it's over), it unpins itself.
@Composable
fun PinnedScore(api: CueApi, modifier: Modifier = Modifier) {
    val ctx = LocalContext.current
    val key = PinnedGame.get(ctx) ?: return
    var game by remember(key) { mutableStateOf(api.lastBoard?.let { find(it, key) }) }
    LaunchedEffect(key) {
        var missing = 0
        while (true) {
            val b = runCatching { api.sportsBoard() }.getOrNull()
            if (b != null) {
                val g = find(b, key)
                if (g != null) { game = g; missing = 0 } else if (++missing >= 2) { PinnedGame.set(ctx, null); return@LaunchedEffect }
            }
            delay(45_000)
        }
    }
    val g = game ?: return
    Box(modifier.padding(top = 18.dp, end = 24.dp)) {
        Row(
            Modifier.clip(RoundedCornerShape(50)).background(Color(0xD90B0C0F)).padding(horizontal = 14.dp, vertical = 7.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (g.live) {
                Box(Modifier.size(7.dp).clip(CircleShape).background(Color(0xFFE5484D)))
                androidx.compose.foundation.layout.Spacer(Modifier.size(8.dp))
            }
            Text(PinnedGame.line(g), fontSize = 13.sp, fontWeight = FontWeight.Bold, color = Color.White, maxLines = 1)
            androidx.compose.foundation.layout.Spacer(Modifier.size(10.dp))
            Text(g.detail, fontSize = 12.sp, color = Color(0xB3FFFFFF), maxLines = 1)
        }
    }
}

private fun find(b: SportsBoard, key: String): GameRow? =
    (listOfNotNull(b.big) + b.now + b.soon).firstOrNull { it.key == key }
