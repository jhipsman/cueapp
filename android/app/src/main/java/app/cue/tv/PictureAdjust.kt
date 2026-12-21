package app.cue.tv

import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.ui.AspectRatioFrameLayout

// A picture adjusted by hand, for a channel (or a film) with odd black bars
// or a squashed picture: its width and height as shares of the player's
// (1 = the whole width), and how far it's moved from the middle (shares of
// the player's width and height). Kept per live channel, or per show or
// film, on this TV ("picture-adjust" preferences).
data class PictureAdjust(val sx: Float, val sy: Float, val tx: Float, val ty: Float) {
    fun text() = "$sx,$sy,$tx,$ty"

    // nudge: one press of an arrow while sizing (moving = false) or moving
    // the picture. Right is wider (or further right), up is taller (or
    // higher). Kept within sensible bounds.
    fun nudge(dx: Int, dy: Int, moving: Boolean, step: Float): PictureAdjust {
        val next = if (moving) copy(tx = tx + dx * step, ty = ty - dy * step) else copy(sx = sx + dx * step, sy = sy + dy * step)
        return PictureAdjust(
            next.sx.coerceIn(MIN, MAX), next.sy.coerceIn(MIN, MAX),
            next.tx.coerceIn(-0.5f, 0.5f), next.ty.coerceIn(-0.5f, 0.5f),
        )
    }

    companion object {
        const val MIN = 0.5f
        const val MAX = 2.5f

        fun parse(text: String?): PictureAdjust? {
            val f = text?.split(",")?.mapNotNull { it.toFloatOrNull() } ?: return null
            if (f.size != 4 || f.any { it.isNaN() || it.isInfinite() }) return null
            return PictureAdjust(f[0].coerceIn(MIN, MAX), f[1].coerceIn(MIN, MAX), f[2].coerceIn(-0.5f, 0.5f), f[3].coerceIn(-0.5f, 0.5f))
        }

        // fitted: where a picture of aspect (width over height) sits now in a
        // player of the given aspect, in a Media3 resize mode: the place to
        // start adjusting from.
        @OptIn(UnstableApi::class)
        fun fitted(video: Float, player: Float, mode: Int): PictureAdjust {
            if (video <= 0f || player <= 0f || video.isNaN() || player.isNaN()) return PictureAdjust(1f, 1f, 0f, 0f)
            val wider = video > player
            return when (mode) {
                AspectRatioFrameLayout.RESIZE_MODE_FILL -> PictureAdjust(1f, 1f, 0f, 0f)
                AspectRatioFrameLayout.RESIZE_MODE_ZOOM ->
                    if (wider) PictureAdjust(video / player, 1f, 0f, 0f) else PictureAdjust(1f, player / video, 0f, 0f)
                else -> if (wider) PictureAdjust(1f, player / video, 0f, 0f) else PictureAdjust(video / player, 1f, 0f, 0f)
            }.let { PictureAdjust(it.sx.coerceIn(MIN, MAX), it.sy.coerceIn(MIN, MAX), 0f, 0f) }
        }
    }
}
