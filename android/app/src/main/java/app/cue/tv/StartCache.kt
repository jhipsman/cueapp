package app.cue.tv

import android.content.Context
import android.util.Log
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.database.StandaloneDatabaseProvider
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.cache.CacheDataSource
import androidx.media3.datasource.cache.CacheWriter
import androidx.media3.datasource.cache.LeastRecentlyUsedCacheEvictor
import androidx.media3.datasource.cache.SimpleCache
import androidx.media3.datasource.okhttp.OkHttpDataSource
import okhttp3.ConnectionPool
import okhttp3.OkHttpClient
import java.io.File
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import kotlin.concurrent.thread

// Starting a film or episode fast.
//
// Pressing Play used to open the file from scratch: a new connection to the
// file's server (seconds, with the handshake) for its first bytes, another
// for the index at its end, another for where to start. Two things now
// happen while a title's page is open instead:
//
// - The start of the file and its end (where the index usually is) are
//   fetched onto the TV (warm). The player reads those from here, so it only
//   goes to the internet for the picture after them.
// - Every film and episode is fetched through one shared HTTP client (http),
//   which keeps its connections to a server open for a few minutes and, where
//   the server speaks HTTP/2, runs several requests over one connection. The
//   player's requests then reuse the connection the page already opened.
//
// Only what the page fetches is kept (a few tens of MB per title, at most
// CACHE_BYTES in all, oldest first out); what the player itself plays isn't
// written down, so the TV's storage isn't worn by whole films.
@OptIn(UnstableApi::class)
object StartCache {
    private const val TAG = "CueStart"
    private const val CACHE_BYTES = 192L shl 20

    // From the start: enough for the first few seconds of a 4K film (about
    // 60 Mbit/s), so it starts and keeps going while the rest comes.
    private const val HEAD_BYTES = 24L shl 20
    // Resuming: only the file's header from the start.
    private const val HEAD_RESUME_BYTES = 4L shl 20
    // The end of the file: Matroska's index (Cues) and many MP4s' moov.
    private const val TAIL_BYTES = 3L shl 20

    /** One client for every film and episode: connections are kept and shared. */
    val http: OkHttpClient by lazy {
        OkHttpClient.Builder()
            .connectionPool(ConnectionPool(6, 5, TimeUnit.MINUTES))
            .connectTimeout(15, TimeUnit.SECONDS)
            .readTimeout(30, TimeUnit.SECONDS)
            .followRedirects(true)
            .followSslRedirects(true) // debrid links often go from http to https
            .build()
    }

    @Volatile private var cache: SimpleCache? = null

    private fun cache(ctx: Context): SimpleCache = cache ?: synchronized(this) {
        cache ?: SimpleCache(
            File(ctx.applicationContext.cacheDir, "start"),
            LeastRecentlyUsedCacheEvictor(CACHE_BYTES),
            StandaloneDatabaseProvider(ctx.applicationContext),
        ).also { cache = it }
    }

    private fun upstream(userAgent: String): OkHttpDataSource.Factory =
        OkHttpDataSource.Factory(http).setUserAgent(userAgent)

    /**
     * What the player reads films and episodes through: what the page fetched
     * ahead from the TV, the rest from the internet over the shared client.
     * Nothing it reads is written down.
     */
    fun playerSource(ctx: Context, userAgent: String): DataSource.Factory =
        CacheDataSource.Factory()
            .setCache(cache(ctx))
            .setUpstreamDataSourceFactory(upstream(userAgent))
            .setCacheWriteDataSinkFactory(null)
            .setFlags(CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR)

    /** The shared client alone, for a preview (which isn't kept either). */
    fun previewSource(userAgent: String): DataSource.Factory = upstream(userAgent)

    // One warm at a time: a newer title (or Play) stops the one before.
    private val generation = AtomicInteger()
    @Volatile private var running: CacheWriter? = null

    /**
     * Fetches the start and end of [url] onto the TV, in the background, for
     * the title whose page is open. [sizeBytes] is the file's size (0 when not
     * known: then only its start). [resuming]: it will start where it was
     * left, so only the file's header is needed from the start.
     */
    fun warm(ctx: Context, url: String, sizeBytes: Long, resuming: Boolean) {
        if (url.isEmpty() || !url.startsWith("http")) return
        val gen = generation.incrementAndGet()
        running?.cancel()
        val app = ctx.applicationContext
        thread(name = "cue-start-warm", isDaemon = true, priority = Thread.MIN_PRIORITY) {
            val source = CacheDataSource.Factory()
                .setCache(cache(app))
                .setUpstreamDataSourceFactory(upstream("CueTV/1"))
                .createDataSource()
            val head = if (resuming) HEAD_RESUME_BYTES else HEAD_BYTES
            val ranges = buildList {
                add(0L to if (sizeBytes > 0) minOf(head, sizeBytes) else head)
                if (sizeBytes > head + TAIL_BYTES) add(sizeBytes - TAIL_BYTES to TAIL_BYTES)
            }
            val started = System.currentTimeMillis()
            for ((at, length) in ranges) {
                if (generation.get() != gen) return@thread
                val spec = DataSpec.Builder().setUri(url).setPosition(at).setLength(length).build()
                val writer = CacheWriter(source, spec, null, null)
                running = writer
                try {
                    writer.cache()
                } catch (e: Exception) {
                    // Cancelled (another title, or Play), or the server said no:
                    // the player then simply reads it from the internet.
                    if (generation.get() == gen) Log.i(TAG, "warm stopped: ${e.javaClass.simpleName}")
                    return@thread
                } finally {
                    if (running === writer) running = null
                }
            }
            Log.i(TAG, "warmed ${ranges.sumOf { it.second } shr 20} MB in ${System.currentTimeMillis() - started} ms")
        }
    }

    /** Play was pressed (or the page left): the warm stops, the player has the line. */
    fun stopWarming() {
        generation.incrementAndGet()
        running?.cancel()
    }
}
