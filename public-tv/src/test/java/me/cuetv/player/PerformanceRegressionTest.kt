package me.cuetv.player

import java.net.URI
import java.util.concurrent.CancellationException
import org.junit.Assert.*
import org.junit.Test

class PerformanceRegressionTest {
    private val base = URI("https://test.invalid/list/index.m3u")

    @Test fun streamedImportPreservesOrderAndQuotedNames() {
        val data = buildString {
            append("\uFEFF#EXTM3U\r\n")
            repeat(20_000) { i ->
                append("#EXTINF:-1 group-title=\"Local, " + i%20 + "\",TV, " + i + "\r\n")
                append(i.toString() + ".m3u8\r\n")
            }
        }
        val start = System.nanoTime()
        val library = parseStream(base, data.byteInputStream())
        println("20k channels parsed and grouped in " + (System.nanoTime()-start)/1000000 + " ms")
        assertEquals(20000,library.channels.size)
        assertEquals(21,library.menu.groups.size)
        assertEquals(1000,library.menu.rows("Local, 19").size)
        assertSame(library.channels[19].group, library.channels.last().group)
        assertEquals("TV, 19999",library.channels.last().name)
        assertEquals("https://test.invalid/list/19999.m3u8",library.channels.last().url)
        assertSame(library.menu,library.menu)
    }

    @Test fun playerUsesSmallerAllocatorTargetsOnlyOnConstrainedTvs() {
        val mb = 1024 * 1024
        assertNull(constrainedBufferBytes(256, false))
        assertEquals(24 * mb, constrainedBufferBytes(256, true))
        assertEquals(21 * mb, constrainedBufferBytes(128, false))
        assertEquals(16 * mb, constrainedBufferBytes(96, true))
        assertEquals(8 * mb, constrainedBufferBytes(32, true))
    }

    @Test fun cancelledReadStopsBeforeEnd() {
        val input = "https://test.invalid/1\n".repeat(2500).byteInputStream()
        var calls = 0
        assertThrows(CancellationException::class.java) {
            parseStream(base,input) { if (++calls >= 100) throw CancellationException() }
        }
        assertTrue(input.available() > 0)
    }

    @Test fun rejectOversizeResponseWithoutTrustingContentLength() {
        val input = ("#".repeat(1023) + "\n").repeat(8193).byteInputStream()
        val failure = assertThrows(ImportError::class.java) { parseStream(base,input) }
        assertTrue(failure.message!!.contains("8 MB"))
    }

    @Test fun restoresIndependentPositionsAndResetsForReplacement() {
        val position = MenuPosition()
        position.moved(null,900)
        position.moved("Sports",17)
        position.moved("Local",2)
        assertEquals(900,position.selected(null))
        assertEquals(17,position.selected("Sports"))
        assertEquals(0,MenuPosition().selected("Sports"))
    }
}
