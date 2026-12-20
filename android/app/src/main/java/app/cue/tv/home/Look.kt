@file:OptIn(androidx.tv.material3.ExperimentalTvMaterial3Api::class)

package app.cue.tv.home

import android.os.Build
import androidx.compose.animation.Crossfade
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.foundation.layout.offset
import androidx.tv.material3.Border
import androidx.compose.foundation.BorderStroke
import androidx.tv.material3.LocalContentColor
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.tv.material3.Button
import androidx.tv.material3.ButtonDefaults
import androidx.tv.material3.Text
import app.cue.tv.Fonts
import coil.compose.AsyncImage
import coil.request.ImageRequest

// The look of the app's screens, as in the TV apps people compare it with
// (Apple's TV app, Strand, Netflix): the picture of whatever is highlighted
// glows softly behind everything, titles are drawn with their own logo
// artwork, buttons are pills that turn white when highlighted, and the
// words are small and quiet so the pictures lead.

// The app's fonts (the player has them too): Inter for words and
// headings, every weight drawn from its one variable file so bold is real
// bold; Sora only for Cue's own name.
object Type {
    @Volatile private var text: FontFamily? = null
    @Volatile private var brand: FontFamily? = null

    @Composable
    fun text(): FontFamily {
        val ctx = LocalContext.current
        return text ?: inter(ctx.assets).also { text = it }
    }

    // Headings: the same family, set heavier where they're drawn.
    @Composable
    fun display(): FontFamily = text()

    @Composable
    fun brand(): FontFamily {
        val ctx = LocalContext.current
        return brand ?: FontFamily(Fonts.brand(ctx, 750)).also { brand = it }
    }

    @OptIn(androidx.compose.ui.text.ExperimentalTextApi::class)
    private fun inter(assets: android.content.res.AssetManager): FontFamily = FontFamily(
        listOf(300, 400, 500, 600, 700, 800, 900).map { w ->
            androidx.compose.ui.text.font.Font(
                Fonts.INTER, assets, FontWeight(w),
                variationSettings = androidx.compose.ui.text.font.FontVariation.Settings(androidx.compose.ui.text.font.FontVariation.weight(w)),
            )
        },
    )
}

// TMDB's smallest backdrop, for the glow behind a screen: drawn full screen
// it is soft by itself, even on TVs too old for a real blur.
fun tiny(url: String?): String? = url?.replace(Regex("/t/p/w\\d+/"), "/t/p/w300/")

// The highlighted title's picture, soft and dark, filling the screen behind
// everything, changing with a slow fade as the highlight moves.
@Composable
fun AmbientBackground(url: String?) {
    Box(Modifier.fillMaxSize().background(Background)) {
        // Light mode: no picture behind (a full-screen blur is costly to draw).
        val light = lightMode()
        if (!light) Crossfade(targetState = tiny(url), animationSpec = tween(700), label = "ambient") { u ->
            if (u != null) {
                AsyncImage(
                    model = ImageRequest.Builder(LocalContext.current).data(u).crossfade(false).build(),
                    contentDescription = null,
                    contentScale = ContentScale.Crop,
                    alpha = 0.55f,
                    modifier = Modifier.fillMaxSize().let { if (Build.VERSION.SDK_INT >= 31) it.blur(48.dp) else it },
                )
            }
        }
        Box(Modifier.fillMaxSize().background(Brush.verticalGradient(0f to Color(0x99000000), 0.45f to shade(0.80f), 1f to shade(0.95f))))
        // With no picture (Live TV, Search, the profile): a soft glow of the
        // profile's colour from the top left instead.
        // Glow defaults to off. Don't animate tint or paint a transparent
        // full-screen gradient on each frame for those profiles.
        val amount = GlowAmount
        if (amount > 0f) {
            val strength = if (url == null) 1f else 0.75f
            val glow = if (light) strength else androidx.compose.animation.core.animateFloatAsState(strength, tween(700), label = "accent-glow").value
            val accent = tint()
            Box(Modifier.fillMaxSize().drawBehind {
                drawRect(Brush.radialGradient(
                    listOf(accent.copy(alpha = (0.18f * glow * amount).coerceAtMost(1f)), Color.Transparent),
                    center = androidx.compose.ui.geometry.Offset(size.width * 0.12f, 0f),
                    radius = size.width * 0.6f,
                ))
            })
        }
    }
}

// Logo artwork per title, looked up once as the highlight reaches it ("" is
// none: the name is drawn instead).
// A title's extras: its logo artwork, the main colour of its picture and a
// YouTube trailer, looked up once per title (GET /api/watch/extras).
data class Extras(val logo: String, val colour: Color?, val trailer: String)

private object ExtrasStore {
    val cache = ArtworkCache<Extras>()

    suspend fun load(api: CueApi, kind: String, id: Int, key: String): Extras =
        cache.get(key) {
            val o = api.obj("/api/watch/extras/$kind/$id")
            Extras(o.optString("logo"), parseColour(o.optString("colour")), o.optString("trailer"))
        }

    // "r, g, b" as the server sends it.
    private fun parseColour(s: String): Color? {
        val p = s.split(",").mapNotNull { it.trim().toIntOrNull() }
        return if (p.size == 3) Color(p[0], p[1], p[2]) else null
    }
}

@Composable
fun rememberExtras(api: CueApi, kind: String, tmdbId: Int, ask: Boolean = true, settleMs: Long = 0): Extras? {
    val k = "${api.server}/$kind/$tmdbId"
    val result = remember(k) { mutableStateOf(ExtrasStore.cache.peek(k)) }
    LaunchedEffect(k, ask, settleMs) {
        if (!ask) return@LaunchedEffect
        if (settleMs > 0 && result.value == null) kotlinx.coroutines.delay(settleMs)
        result.value = try {
            ExtrasStore.load(api, kind, tmdbId, k)
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (_: Exception) {
            // Keep the text fallback local. A future visit can try again.
            Extras("", null, "")
        }
    }
    return result.value
}

@Composable
fun rememberLogo(api: CueApi, kind: String, tmdbId: Int, known: String? = null): String? {
    return known ?: rememberExtras(api, kind, tmdbId)?.logo
}

// The colour of the picture in view: the glow, halos and progress bars take
// it (the profile's colour until one is known).
val LocalTint = compositionLocalOf { mutableStateOf<Color?>(null) }

@Composable
fun tint(): Color {
    val t = LocalTint.current.value ?: LocalAccent.current
    if (lightMode()) return t
    return androidx.compose.animation.animateColorAsState(t, tween(800), label = "tint").value
}

// A title's name as its logo, left-aligned, or in bold type when it has none.
// Until the lookup answers nothing is drawn, so the name doesn't flash
// before the logo replaces it.
@Composable
fun TitleMark(title: String, logo: String?, maxWidth: Dp, maxHeight: Dp, fontSize: TextUnit) {
    when {
        logo == null -> Box(Modifier.heightIn(min = maxHeight * 0.6f))
        logo.isNotEmpty() -> {
            val ctx = LocalContext.current
            val light = lightMode()
            val request = remember(ctx, logo, light) {
                ImageRequest.Builder(ctx).data(logo).crossfade(if (light) 0 else 250).build()
            }
            AsyncImage(
                model = request,
                contentDescription = title,
                contentScale = ContentScale.Fit,
                alignment = Alignment.BottomStart,
                modifier = Modifier.widthIn(max = maxWidth).heightIn(max = maxHeight),
            )
        }
        else -> Text(title, fontFamily = Type.display(), fontSize = fontSize, letterSpacing = (-0.85).sp, fontWeight = FontWeight.Bold, color = Color.White,
            maxLines = 2, overflow = TextOverflow.Ellipsis, lineHeight = fontSize * 1.08f, modifier = Modifier.widthIn(max = maxWidth))
    }
}

// A pill button, as on Apple TV: every one frosted glass with white words
// (the main one a little brighter), and only the one the remote is on turns
// solid white with dark words and grows a touch. One look throughout, so
// it's always clear where the highlight is. An icon (a drawable) can sit
// before the words.
// A small round button with just an emoji or icon (👍, ＋), for the actions
// that don't need words on a title page. Its name shows elsewhere while it
// has the highlight (onFocus gets it, null when it leaves); on marks it as
// done (liked, in My List).
@Composable
fun IconAction(label: String, glyph: String? = null, icon: Int? = null, on: Boolean = false, modifier: Modifier = Modifier,
               onFocus: (String?) -> Unit = {}, onClick: () -> Unit) {
    val shape = CircleShape
    Button(
        onClick = onClick,
        modifier = modifier.size(44.dp).onFocusChanged { onFocus(if (it.isFocused) label else null) }
            .semantics { contentDescription = label },
        shape = ButtonDefaults.shape(shape),
        scale = ButtonDefaults.scale(focusedScale = 1f, pressedScale = 1f),
        colors = ButtonDefaults.colors(
            containerColor = if (on) Color(0x59FFFFFF) else Color(0xB336363C),
            contentColor = Color.White,
            focusedContainerColor = Color.White,
            focusedContentColor = Color(0xFF0B0C0F),
        ),
        border = ButtonDefaults.border(
            border = Border(BorderStroke(1.dp, if (on) Color(0x80FFFFFF) else Color(0x30FFFFFF)), shape = shape),
            focusedBorder = Border(BorderStroke(0.dp, Color.Transparent), shape = shape),
        ),
        contentPadding = PaddingValues(0.dp),
    ) {
        Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            when {
                icon != null -> androidx.tv.material3.Icon(androidx.compose.ui.res.painterResource(icon), contentDescription = null, modifier = Modifier.size(19.dp))
                glyph != null -> Text(glyph, fontSize = 15.sp)
            }
        }
    }
}

@Composable
fun Pill(text: String, primary: Boolean = false, modifier: Modifier = Modifier, small: String? = null, icon: Int? = null, onClick: () -> Unit) {
    val shape = RoundedCornerShape(15.dp)
    Button(
        onClick = onClick,
        modifier = modifier.height(44.dp),
        shape = ButtonDefaults.shape(shape),
        scale = ButtonDefaults.scale(focusedScale = 1f, pressedScale = 1f),
        colors = ButtonDefaults.colors(
            containerColor = if (primary) Color(0xCC505058) else Color(0xB336363C),
            contentColor = Color.White,
            focusedContainerColor = Color.White,
            focusedContentColor = Color(0xFF0B0C0F),
            pressedContainerColor = Color(0xFFE6E7EA),
            pressedContentColor = Color(0xFF0B0C0F),
        ),
        border = ButtonDefaults.border(
            border = Border(BorderStroke(1.dp, Color(0x30FFFFFF)), shape = shape),
            focusedBorder = Border(BorderStroke(0.dp, Color.Transparent), shape = shape),
        ),
        contentPadding = PaddingValues(start = if (icon != null) 18.dp else 22.dp, end = 22.dp, top = 0.dp, bottom = 0.dp),
    ) {
        if (icon != null) {
            androidx.tv.material3.Icon(
                androidx.compose.ui.res.painterResource(icon), contentDescription = null,
                modifier = Modifier.size(18.dp),
            )
            Spacer(Modifier.width(8.dp))
        }
        Text(text, fontFamily = Type.text(), fontSize = 15.sp, lineHeight = 20.sp, letterSpacing = (-0.2).sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
        small?.let {
            Spacer(Modifier.width(8.dp))
            Text(it, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = LocalContentColor.current.copy(alpha = 0.6f), maxLines = 1)
        }
    }
}

// A choice among several (a season, a channel group): plain words, the
// chosen one bright with a short line under it in the profile's colour; the
// one the remote is on turns into a white pill, as buttons do.
@Composable
fun ChoiceTab(text: String, selected: Boolean, modifier: Modifier = Modifier, onClick: () -> Unit) {
    val shape = RoundedCornerShape(50)
    val line = tint()
    Button(
        onClick = onClick,
        modifier = modifier.height(37.dp),
        shape = ButtonDefaults.shape(shape),
        scale = ButtonDefaults.scale(focusedScale = 1f, pressedScale = 1f),
        colors = ButtonDefaults.colors(
            containerColor = Color.Transparent,
            contentColor = if (selected) Color.White else Color(0xC2FFFFFF),
            focusedContainerColor = Color.White,
            focusedContentColor = Color(0xFF0B0C0F),
            pressedContainerColor = Color(0xFFE6E7EA),
            pressedContentColor = Color(0xFF0B0C0F),
        ),
        contentPadding = PaddingValues(horizontal = 16.dp, vertical = 0.dp),
    ) {
        Box(contentAlignment = Alignment.BottomCenter) {
            Text(text, fontFamily = Type.text(), fontSize = 14.sp, letterSpacing = (-0.15).sp, fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium, maxLines = 1,
                modifier = Modifier.padding(bottom = 3.dp))
            if (selected) {
                Box(Modifier.offset(y = 4.dp).width(18.dp).height(2.dp).clip(RoundedCornerShape(1.dp)).background(line))
            }
        }
    }
}

// The small facts under a logo: scores (each with its source), year,
// length, genre, as in the TV apps.
@Composable
fun FactsRow(card: Tile, ratings: Ratings? = null, extra: List<String> = emptyList()) {
    Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
        ratings?.imdb?.let { Badge("IMDb", Color(0xFFF5C518), Color.Black); Fact(it) }
        ratings?.rottenTomatoes?.let { Fact("🍅 $it") }
        ratings?.metacritic?.let { Badge("MC", Color(0xFF3B3F45), Color.White); Fact(it) }
        if (ratings?.imdb == null) card.rating?.takeIf { it > 0 }?.let { Fact("★ %.1f".format(it)) }
        card.year?.let { Fact(it.toString()) }
        extra.forEach { Fact(it) }
    }
}

@Composable
private fun Fact(s: String) = Text(s, fontSize = 13.sp, letterSpacing = 0.sp, fontWeight = FontWeight.Medium, color = Color(0xD9FFFFFF), maxLines = 1)

@Composable
fun Badge(s: String, bg: Color, fg: Color) = Text(s, fontSize = 8.sp, fontWeight = FontWeight.Black, color = fg,
    modifier = Modifier.clip(RoundedCornerShape(3.dp)).background(bg).padding(horizontal = 4.dp, vertical = 1.dp))

// A dark chip on a picture: "S04E04", "NEW".
@Composable
fun Chip(s: String, modifier: Modifier = Modifier, bg: Color = Color(0xB3000000), fg: Color = Color.White) =
    Text(s, fontSize = 8.sp, fontWeight = FontWeight.Bold, color = fg, letterSpacing = 0.4.sp,
        modifier = modifier.clip(RoundedCornerShape(4.dp)).background(bg).padding(horizontal = 5.dp, vertical = 2.dp))

fun epCode(season: Int?, episode: Int?): String? =
    if (season != null && episode != null) "S%02dE%02d".format(season, episode) else null

// ---- Motion, as on Apple TV ----
//
// Nothing snaps. The highlighted card springs toward you (it grows, rises a
// little and its shadow deepens) and a soft light sweeps across it once;
// lists glide to their place with a long ease-out; things arriving fade in
// as they rise into place, one after another.

// One margin, corner sizes and gaps for every screen, so edges line up.
val Gutter = 48.dp
val CardCorner = 12.dp
val PanelCorner = 20.dp

// Apple's curve: quick to start, a long gentle settle.
val Settle = androidx.compose.animation.core.CubicBezierEasing(0.2f, 0.8f, 0.2f, 1f)


// The lift a highlighted card gets: drawn above its neighbours, bigger,
// raised, with a shadow under it.
@Composable
fun Modifier.lift(focused: Boolean, scale: Float, shape: androidx.compose.ui.graphics.Shape): Modifier {
    // No animation state, coroutine or shadow subscriptions per visible tile
    // on built-in TVs. Keep the same layer as focus moves.
    if (lightMode()) {
        val size = if (focused) scale else 1f
        return graphicsLayer(scaleX = size, scaleY = size)
    }
    // A short glide, no spring: a TV's processor keeps up with it, and the
    // highlight lands where the remote put it at once.
    val s by androidx.compose.animation.core.animateFloatAsState(if (focused) scale else 1f,
        tween(190, easing = Settle), label = "lift")
    // The shadow glows in the picture's colour. It's read as the frame is
    // drawn, so a new colour doesn't rebuild every card on the screen.
    val tintState = LocalTint.current
    val accent = LocalAccent.current
    return this.graphicsLayer {
        // Only the highlighted card can cast a shadow. Avoid invalidating the
        // other cards' layers when a new backdrop supplies a different tint.
        val g = if (focused) GlowAmount else 0f
        if (g > 0f) {
            val glow = tintState.value ?: accent
            spotShadowColor = glow.copy(alpha = (0.55f * g).coerceAtMost(1f))
            ambientShadowColor = glow.copy(alpha = (0.35f * g).coerceAtMost(1f))
        }
        scaleX = s
        scaleY = s
        // No rise: a highlighted card moved up counts its neighbours in the
        // row as "below" it, and Down went sideways along the row.
        // The shadow steps on with the highlight rather than growing frame by
        // frame (redrawing a big soft shadow every frame is what makes a
        // Fire TV stutter).
        shadowElevation = if (focused) 18.dp.toPx() else 0f
        this.shape = shape
        clip = false
    }
}

// The light on a highlighted card: a soft shine from the top, and a band of
// light that sweeps across it once as the highlight arrives.
@Composable
fun Sheen(focused: Boolean, modifier: Modifier = Modifier) {
    if (lightMode()) {
        if (focused) Box(modifier.fillMaxSize().background(
            Brush.verticalGradient(0f to Color.White.copy(alpha = 0.16f), 0.45f to Color.Transparent),
        ))
        return
    }
    val sweep = remember { androidx.compose.animation.core.Animatable(-1f) }
    val glow by androidx.compose.animation.core.animateFloatAsState(if (focused) 1f else 0f,
        androidx.compose.animation.core.tween(300), label = "glow")
    LaunchedEffect(focused) {
        if (focused) {
            sweep.snapTo(-0.5f)
            sweep.animateTo(1.5f, androidx.compose.animation.core.tween(1100, easing = Settle))
        } else {
            sweep.snapTo(-1f)
        }
    }
    if (!focused && glow == 0f) return
    Box(modifier.fillMaxSize().drawBehind {
        drawRect(Brush.verticalGradient(0f to Color.White.copy(alpha = 0.16f * glow), 0.45f to Color.Transparent))
        val p = sweep.value
        if (p > -1f && p < 1.5f) {
            val w = size.width
            drawRect(Brush.linearGradient(
                0f to Color.Transparent, 0.5f to Color.White.copy(alpha = 0.20f), 1f to Color.Transparent,
                start = androidx.compose.ui.geometry.Offset(w * (p - 0.35f), 0f),
                end = androidx.compose.ui.geometry.Offset(w * (p + 0.35f), size.height),
            ))
        }
    })
}

// Fades in as it rises into place, after delayMs: a page's parts arrive
// one after another.
@Composable
fun Modifier.rise(delayMs: Int = 0, distance: Dp = 16.dp): Modifier {
    // A page shown while the remote moves down the side menu just fades in
    // (LocalCalm): rising too, each page in turn would bounce.
    if (lightMode()) return this
    val calm = LocalCalm.current
    val a = remember { androidx.compose.animation.core.Animatable(if (calm) 1f else 0f) }
    LaunchedEffect(Unit) {
        if (calm) return@LaunchedEffect
        kotlinx.coroutines.delay(delayMs.toLong())
        a.animateTo(1f, androidx.compose.animation.core.tween(290, easing = Settle))
    }
    return graphicsLayer {
        alpha = a.value
        translationY = (1f - a.value) * distance.toPx()
    }
}

/** True while a page is shown from the side menu: its parts don't rise into place. */
val LocalCalm = androidx.compose.runtime.compositionLocalOf { false }

// A picture that settles from a slight zoom when it first shows.
@Composable
fun Modifier.settleIn(from: Float = 1.06f, settled: Boolean = false): Modifier {
    // settled: already on screen (a title's page taking over from its
    // preview), so it doesn't zoom and fade in a second time.
    if (lightMode() || settled) return this
    val a = remember { androidx.compose.animation.core.Animatable(0f) }
    LaunchedEffect(Unit) { a.animateTo(1f, androidx.compose.animation.core.tween(480, easing = Settle)) }
    return graphicsLayer {
        val z = from - (from - 1f) * a.value
        scaleX = z
        scaleY = z
        alpha = (a.value * 2f).coerceAtMost(1f)
    }
}

// A slow drift on a big picture (Apple's top shelf moves gently).
@Composable
fun Modifier.drift(): Modifier {
    if (lightMode()) return this // Light mode: still (a slow TV redraws the picture every frame otherwise)
    val t = androidx.compose.animation.core.rememberInfiniteTransition(label = "drift")
    val z by t.animateFloat(1f, 1.05f, androidx.compose.animation.core.infiniteRepeatable(
        androidx.compose.animation.core.tween(18000, easing = androidx.compose.animation.core.LinearEasing),
        androidx.compose.animation.core.RepeatMode.Reverse), label = "z")
    return graphicsLayer {
        scaleX = z
        scaleY = z
    }
}
