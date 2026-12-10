package app.cue.tv.home

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.unit.dp
import androidx.tv.material3.Text
import kotlinx.coroutines.delay

// What a screen shows while its first answer is on the way and nothing is
// kept on the TV from last time: the shape of its rows, dim, where they'll
// be, instead of a page that says "Loading…" (L4). It waits 150 ms before
// showing, so a quick answer goes straight to the page with no blink (S7),
// and then fades in quickly (S3), as the grey of a card still waiting for
// its picture, so the rows read as rows (an 8% shade halfway through a long
// fade looked like an empty page in the recordings).
private val Shade = Color(0x24FFFFFF)

@Composable
fun RowsPlaceholder(rows: Int = 2, modifier: Modifier = Modifier) {
    var show by remember { mutableStateOf(false) }
    val fade = remember { Animatable(0f) }
    LaunchedEffect(Unit) {
        delay(150)
        show = true
        fade.animateTo(1f, tween(150, easing = Settle))
    }
    if (!show) return
    Column(modifier.graphicsLayer { alpha = fade.value }.padding(horizontal = Gutter), verticalArrangement = Arrangement.spacedBy(26.dp)) {
        repeat(rows) {
            Column {
                Box(Modifier.size(150.dp, 14.dp).clip(RoundedCornerShape(4.dp)).background(Shade))
                Gap(12.dp)
                Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                    repeat(7) { Box(Modifier.size(112.dp, 168.dp).clip(RoundedCornerShape(CardCorner)).background(Shade)) }
                }
            }
        }
    }
}

/** While a screen waits: what went wrong if it failed, else its rows' shape. */
@Composable
fun Waiting(problem: String, rows: Int = 2, modifier: Modifier = Modifier) {
    if (problem.isNotEmpty()) Text(problem, color = Dim, modifier = modifier.padding(horizontal = Gutter))
    else RowsPlaceholder(rows, modifier)
}
