package app.cue.tv

import org.junit.Assert.assertEquals
import org.junit.Test
import androidx.media3.exoplayer.Renderer
import java.lang.reflect.Proxy

class SubtitleLookTest {
    @Test fun timingReadsInPlainWords() {
        assertEquals("In sync", SubtitleLook.timingText(0))
        assertEquals("0.25 s later", SubtitleLook.timingText(250))
        assertEquals("0.5 s earlier", SubtitleLook.timingText(-500))
        assertEquals("2 s later", SubtitleLook.timingText(2000))
        assertEquals("1.75 s earlier", SubtitleLook.timingText(-1750))
    }

    @Test fun stepsStayWithinTenSeconds() {
        assertEquals(250L, SubtitleLook.nudge(0, later = true))
        assertEquals(-250L, SubtitleLook.nudge(0, later = false))
        assertEquals(10_000L, SubtitleLook.nudge(10_000, later = true))
        assertEquals(-10_000L, SubtitleLook.nudge(-10_000, later = false))
    }

    @Test fun choiceOnTheTvWinsOverWatch() {
        assertEquals("large", SubtitleLook.size(null, "large"))
        assertEquals("xlarge", SubtitleLook.size("xlarge", "small"))
        assertEquals("medium", SubtitleLook.size("bogus", ""))
        assertEquals("band", SubtitleLook.background(null, true))
        assertEquals("none", SubtitleLook.background(null, false))
        assertEquals("black", SubtitleLook.background("black", false))
    }

    @Test fun rendererIsToldTheShiftedTime() {
        val seen = mutableListOf<Long>()
        val inner = Proxy.newProxyInstance(Renderer::class.java.classLoader, arrayOf(Renderer::class.java)) { _, m, args ->
            if (m.name == "render") seen += args[0] as Long
            null
        } as Renderer
        var delay = 0L
        val shifted = ShiftedTextRenderer(inner) { delay }
        shifted.render(10_000_000L, 0L)
        delay = 500 // later: the lines of half a second ago
        shifted.render(10_000_000L, 0L)
        delay = -1_250 // earlier: read ahead
        shifted.render(10_000_000L, 0L)
        assertEquals(listOf(10_000_000L, 9_500_000L, 11_250_000L), seen)
    }
}
