package app.cue.tv

import app.cue.tv.home.FrameStats
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.robolectric.annotation.Config

// Frames are counted per screen, with Android's "janky" count and frame-time
// percentiles from buckets; too little to say sends nothing, and each report
// starts again from zero.
@RunWith(AndroidJUnit4::class)
@Config(sdk = [35])
class FrameStatsTest {
    @Test fun countsPerScreen() {
        FrameStats.screen = "home"
        repeat(90) { FrameStats.add(10_000_000, false) }  // 10 ms
        repeat(10) { FrameStats.add(120_000_000, true) }  // 120 ms, late
        FrameStats.screen = "title"
        repeat(10) { FrameStats.add(30_000_000, false) }
        assertNull("110 frames is too few to report", FrameStats.take().also { if (it != null) error("sent $it") })

        // Not reported, so not cleared: 10 more and it goes.
        repeat(10) { FrameStats.add(30_000_000, false) }
        val screens = FrameStats.take()!!
        val byName = (0 until screens.length()).associate { screens.getJSONObject(it).let { o -> o.getString("screen") to o } }
        val home = byName.getValue("home")
        assertEquals(100, home.getInt("frames"))
        assertEquals(10, home.getInt("janky"))
        assertEquals(12, home.getInt("p50ms")) // the 10 ms frames fall in the 8-12 ms bucket
        assertEquals(12, home.getInt("p90ms"))
        assertEquals(150, home.getInt("p99ms")) // the 120 ms frames: 100-150
        assertEquals(20, byName.getValue("title").getInt("frames"))
        assertNull("starts again from zero", FrameStats.take())
    }
}
