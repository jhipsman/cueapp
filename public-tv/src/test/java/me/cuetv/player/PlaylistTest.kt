package me.cuetv.player

import java.net.URI
import org.junit.Assert.*
import org.junit.Test

class PlaylistTest {
    private val base = URI("https://example.org/tv/list.m3u")
    @Test fun parsesMetadataAndResetsGroup() {
        val library = parsePlaylist(base, """
            #EXTM3U
            #EXTINF:-1 group-title="Sports, US",Ball, live
            game.m3u8
            http://example.org/plain
            https://example.org/next
        """.trimIndent())
        assertEquals(1, library.skipped)
        assertEquals(2, library.channels.size)
        assertEquals("Sports, US", library.channels.first().group)
        assertEquals("Ball, live", library.channels.first().name)
        assertEquals("https://example.org/tv/game.m3u8", library.channels.first().url)
        assertEquals("Other", library.channels.last().group)
    }
    @Test fun encodesXtream() {
        assertEquals("https://example.org/get.php?username=a%2Bb&password=c%26d&type=m3u_plus&output=m3u8",
            sourceUrl("https://example.org/", "a+b", "c&d"))
    }
    @Test fun rejectsUnsupportedSources() {
        for (raw in listOf("file:///test", "http://example.org", "https://u:p@example.org", ""))
            assertThrows(ImportError::class.java) { sourceUrl(raw) }
    }
    @Test fun rejectsEmptyAndSegmentLists() {
        for (raw in listOf("", "#EXTM3U\n#EXT-X-TARGETDURATION:3\na.ts", "file:///test"))
            assertThrows(ImportError::class.java) { parsePlaylist(base, raw) }
    }
}
