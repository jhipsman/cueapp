package app.cue.tv

import android.graphics.Color
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ForwardingRenderer
import androidx.media3.exoplayer.Renderer
import androidx.media3.ui.CaptionStyleCompat
import kotlin.math.abs

// How subtitles look and when they show, chosen on this TV in the player's
// Subtitles list. Size and background stay for what plays next (until then
// they follow Watch on the web); timing is for the video playing, since
// each file is out by its own amount.
@OptIn(UnstableApi::class)
internal object SubtitleLook {
    const val STEP_MS = 250L
    const val MAX_MS = 10_000L

    val sizes = listOf(
        "small" to "Small",
        "medium" to "Medium",
        "large" to "Large",
        "xlarge" to "Extra large",
    )

    val backgrounds = listOf(
        "band" to "Dark band",
        "black" to "Solid black",
        "none" to "Shadow only",
    )

    fun scale(size: String): Float = when (size) {
        "small" -> 0.85f
        "large" -> 1.35f
        "xlarge" -> 1.7f
        else -> 1.1f
    }

    // Watch sends a size and whether the dark band is on; a choice made on
    // the TV wins over both.
    fun size(tv: String?, watch: String): String =
        tv?.takeIf { s -> sizes.any { it.first == s } } ?: watch.takeIf { s -> sizes.any { it.first == s } } ?: "medium"

    fun background(tv: String?, watchBand: Boolean): String =
        tv?.takeIf { b -> backgrounds.any { it.first == b } } ?: if (watchBand) "band" else "none"

    fun sizeName(size: String) = sizes.firstOrNull { it.first == size }?.second ?: "Medium"
    fun backgroundName(bg: String) = backgrounds.firstOrNull { it.first == bg }?.second ?: "Dark band"

    fun style(bg: String): CaptionStyleCompat = CaptionStyleCompat(
        Color.WHITE,
        when (bg) {
            "black" -> Color.BLACK
            "none" -> Color.TRANSPARENT
            else -> 0xB8000000.toInt()
        },
        Color.TRANSPARENT,
        if (bg == "none") CaptionStyleCompat.EDGE_TYPE_DROP_SHADOW else CaptionStyleCompat.EDGE_TYPE_NONE,
        Color.BLACK,
        null,
    )

    // One step of the remote, kept within ten seconds either way.
    fun nudge(delayMs: Long, later: Boolean): Long =
        (delayMs + if (later) STEP_MS else -STEP_MS).coerceIn(-MAX_MS, MAX_MS)

    // "In sync", "0.5 s later", "1.25 s earlier".
    fun timingText(delayMs: Long): String {
        if (delayMs == 0L) return "In sync"
        val s = abs(delayMs) / 1000.0
        val n = if (abs(delayMs) % 1000 == 0L) "%.0f".format(java.util.Locale.US, s)
        else "%.2f".format(java.util.Locale.US, s).trimEnd('0')
        return "$n s " + if (delayMs > 0) "later" else "earlier"
    }
}

// The text renderer told a different time, so subtitles show earlier or
// later than the picture. Later asks for the lines of a moment ago; earlier
// reads ahead in what's already loaded (seconds ahead of the picture). The
// delay is read on the playback thread every frame, so a change shows at
// once without restarting the video.
@UnstableApi
internal class ShiftedTextRenderer(inner: Renderer, private val delayMs: () -> Long) : ForwardingRenderer(inner) {
    override fun render(positionUs: Long, elapsedRealtimeUs: Long) {
        super.render(positionUs - delayMs() * 1000L, elapsedRealtimeUs)
    }
}
