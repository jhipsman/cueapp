package app.cue.tv

import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.ui.AspectRatioFrameLayout
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

@OptIn(UnstableApi::class)
class PictureAdjustTest {
    private fun near(want: PictureAdjust, got: PictureAdjust) {
        assertEquals(want.sx, got.sx, 0.001f)
        assertEquals(want.sy, got.sy, 0.001f)
        assertEquals(want.tx, got.tx, 0.001f)
        assertEquals(want.ty, got.ty, 0.001f)
    }

    @Test fun startsFromWhereThePictureIsNow() {
        val screen = 16f / 9f
        // 4:3 fitted: bars at the sides.
        near(PictureAdjust(0.75f, 1f, 0f, 0f), PictureAdjust.fitted(4f / 3f, screen, AspectRatioFrameLayout.RESIZE_MODE_FIT))
        // A wide film fitted: bars top and bottom.
        near(PictureAdjust(1f, screen / 2.39f, 0f, 0f), PictureAdjust.fitted(2.39f, screen, AspectRatioFrameLayout.RESIZE_MODE_FIT))
        // Zoomed, 4:3 overflows top and bottom.
        near(PictureAdjust(1f, 4f / 3f, 0f, 0f), PictureAdjust.fitted(4f / 3f, screen, AspectRatioFrameLayout.RESIZE_MODE_ZOOM))
        near(PictureAdjust(1f, 1f, 0f, 0f), PictureAdjust.fitted(4f / 3f, screen, AspectRatioFrameLayout.RESIZE_MODE_FILL))
        // Size not known yet: the whole screen.
        near(PictureAdjust(1f, 1f, 0f, 0f), PictureAdjust.fitted(0f, screen, AspectRatioFrameLayout.RESIZE_MODE_FIT))
    }

    @Test fun arrowsSizeOrMoveWithinBounds() {
        val a = PictureAdjust(1f, 1f, 0f, 0f)
        near(PictureAdjust(1.01f, 1f, 0f, 0f), a.nudge(1, 0, moving = false, step = 0.01f))
        near(PictureAdjust(1f, 1.01f, 0f, 0f), a.nudge(0, 1, moving = false, step = 0.01f))
        // Up moves the picture up (a negative offset from the middle).
        near(PictureAdjust(1f, 1f, 0f, -0.01f), a.nudge(0, 1, moving = true, step = 0.01f))
        near(PictureAdjust(1f, 1f, -0.01f, 0f), a.nudge(-1, 0, moving = true, step = 0.01f))
        var b = a
        repeat(200) { b = b.nudge(1, -1, moving = false, step = 0.03f) }
        near(PictureAdjust(PictureAdjust.MAX, PictureAdjust.MIN, 0f, 0f), b)
    }

    @Test fun keptAsText() {
        val a = PictureAdjust(1.33f, 0.9f, 0.05f, -0.02f)
        near(a, PictureAdjust.parse(a.text())!!)
        assertNull(PictureAdjust.parse(null))
        assertNull(PictureAdjust.parse("1,2"))
        assertNull(PictureAdjust.parse("NaN,1,0,0"))
        near(PictureAdjust(PictureAdjust.MAX, 1f, 0.5f, 0f), PictureAdjust.parse("9,1,3,0")!!)
    }
}
