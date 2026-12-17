package me.cuetv.player

import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class PlaybackFormatTest {
    @Test fun acceptsOnlyFormatsWithBundledMedia3Modules() {
        for (path in listOf("show.mpd", "show.MPD?part=1", "show.ism/Manifest", "show.isml")) {
            assertFalse(supportedMediaType("https://example.test/$path"))
        }
        for (path in listOf("show.m3u8?part=1", "show.mp4", "show.mkv", "live/1")) {
            assertTrue(supportedMediaType("https://example.test/$path"))
        }
        assertTrue(supportedMediaType("asset:///test.mp4"))
    }
}
