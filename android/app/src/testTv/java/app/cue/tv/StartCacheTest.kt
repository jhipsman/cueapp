package app.cue.tv

import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSpec
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import okio.Buffer
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import java.util.Collections

// A title page fetches the start and end of the file ahead (StartCache.warm);
// the player then reads those from the TV and asks the server only for what
// comes after.
@androidx.annotation.OptIn(UnstableApi::class)
@RunWith(AndroidJUnit4::class)
@Config(sdk = [35])
class StartCacheTest {
    private val size = 40 shl 20
    private val file = ByteArray(size) { (it * 31 + 7).toByte() }
    private val ranges = Collections.synchronizedList(mutableListOf<String>())
    private val server = MockWebServer().apply {
        dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                val range = request.getHeader("Range") ?: "bytes=0-"
                ranges += range
                val (a, b) = range.removePrefix("bytes=").split("-")
                val from = a.toInt()
                val to = if (b.isEmpty()) size - 1 else minOf(b.toInt(), size - 1)
                return MockResponse().setResponseCode(206)
                    .setHeader("Content-Range", "bytes $from-$to/$size")
                    .setBody(Buffer().write(file, from, to - from + 1))
            }
        }
        start()
    }

    @After fun stop() = server.shutdown()

    @Test fun playerReadsTheWarmedStartFromTheTv() {
        val ctx = ApplicationProvider.getApplicationContext<android.content.Context>()
        val url = server.url("/film.mkv").toString()
        StartCache.warm(ctx, url, size.toLong(), resuming = false)
        val deadline = System.currentTimeMillis() + 20_000
        while (ranges.size < 2 && System.currentTimeMillis() < deadline) Thread.sleep(50)
        Thread.sleep(500) // the tail's write is committed
        val warmed = ranges.toList()
        assertTrue("warm asked for the start and the end: $warmed", warmed.any { it.startsWith("bytes=0-") } && warmed.any { it.startsWith("bytes=${size - (3 shl 20)}-") })

        // The player: its first 8 MB and the file's end come from the TV.
        ranges.clear()
        val source = StartCache.playerSource(ctx, "test").createDataSource()
        val got = ByteArray(8 shl 20)
        source.open(DataSpec.Builder().setUri(url).setPosition(0).setLength(got.size.toLong()).build())
        var n = 0
        while (n < got.size) { val r = source.read(got, n, got.size - n); if (r < 0) break; n += r }
        source.close()
        assertArrayEquals(file.copyOfRange(0, got.size), got)
        val tail = ByteArray(1 shl 20)
        source.open(DataSpec.Builder().setUri(url).setPosition((size - tail.size).toLong()).setLength(tail.size.toLong()).build())
        n = 0
        while (n < tail.size) { val r = source.read(tail, n, tail.size - n); if (r < 0) break; n += r }
        source.close()
        assertArrayEquals(file.copyOfRange(size - tail.size, size), tail)
        assertEquals("nothing warmed is asked of the server again", emptyList<String>(), ranges.toList())

        // Past the warmed start: from the server, and not written down.
        val more = ByteArray(1 shl 20)
        val at = 30 shl 20
        source.open(DataSpec.Builder().setUri(url).setPosition(at.toLong()).setLength(more.size.toLong()).build())
        n = 0
        while (n < more.size) { val r = source.read(more, n, more.size - n); if (r < 0) break; n += r }
        source.close()
        assertArrayEquals(file.copyOfRange(at, at + more.size), more)
        assertTrue("read past the warmed part from the server: $ranges", ranges.any { it.startsWith("bytes=$at-") })
    }
}
