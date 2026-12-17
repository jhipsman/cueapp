package me.cuetv.player

import org.junit.Assert.*
import org.junit.Test

class PlaybackTest {
    @Test fun remoteMediaOnlyOpensHttpsWithoutEmbeddedLogins() {
        val playlist = "https://example.test/catalog.m3u8"
        val segment = "https://cdn.example.test:8443/segment.ts?part=3"
        assertTrue(allowedMediaRequest(playlist, demo = false))
        assertTrue(allowedMediaRequest(segment, demo = false))
        assertFalse(allowedMediaRequest(playlist, demo = true))
        for (url in listOf("http://example.test/key", "https://user@example.test/path",
            "https://example.test:99999/path", "https:///bad-host", "https://host.test/bad path",
            "file:///clip.ts", "asset:///test.mp4", "content://example/clip",
            "udp://example.test:1234", "data:text/plain,example")) {
            assertFalse(allowedMediaRequest(url, demo = false))
        }
    }

    @Test fun demoCannotLeaveBundledClips() {
        for (clip in listOf("test", "lagoon", "bloom", "flare", "ribbon")) {
            assertTrue(allowedMediaRequest("asset:///$clip.mp4", demo = true))
            assertFalse(allowedMediaRequest("asset:///$clip.mp4", demo = false))
        }
        for (url in listOf("asset:///other.mp4", "asset:///test.mp4?x=1", "asset:///../test.mp4",
            "file:///android_asset/test.mp4", "https://example.test/test.mp4")) {
            assertFalse(allowedMediaRequest(url, demo = true))
        }
    }
}
