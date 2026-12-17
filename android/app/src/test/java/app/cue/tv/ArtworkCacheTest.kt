package app.cue.tv

import app.cue.tv.home.ArtworkCache
import kotlinx.coroutines.*
import org.junit.Assert.*
import org.junit.Test

class ArtworkCacheTest {
    @Test fun cancellationHandsOffAndDoesNotPoisonNextVisit() = runBlocking {
        val cache = ArtworkCache<String>()
        val owner = launch(start = CoroutineStart.UNDISPATCHED) {
            cache.get("movie") { awaitCancellation() }
        }
        val viewer = async(start = CoroutineStart.UNDISPATCHED) { cache.get("movie") { "logo" } }
        owner.cancelAndJoin()
        assertEquals("logo", withTimeout(2000) { viewer.await() })
        assertEquals("logo", cache.get("movie") { error("duplicate lookup") })
    }

    @Test fun failedFetchCanRetryAndOldEntriesAreEvicted() = runBlocking {
        val cache = ArtworkCache<String>(2)
        assertTrue(runCatching { cache.get("1") { error("offline") } }.isFailure)
        assertEquals("one", cache.get("1") { "one" })
        cache.get("2") { "two" }
        cache.get("3") { "three" }
        assertNull(cache.peek("1"))
        assertEquals("three", cache.peek("3"))
    }
}
