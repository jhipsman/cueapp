package app.cue.tv.home

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineStart.UNDISPATCHED
import kotlinx.coroutines.async
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ArtworkConcurrencyTest {
    @Test fun scrollingPastAQueuedTitleSkipsItsRequest() = runBlocking {
        val cache = ArtworkCache<String>(maxConcurrent = 1)
        val release = CompletableDeferred<Unit>()
        val calls = mutableListOf<String>()
        val first = async(start = UNDISPATCHED) {
            cache.get("first") { calls.add("first"); release.await(); "one" }
        }
        val passed = async(start = UNDISPATCHED) {
            cache.get("passed") { calls.add("passed"); "two" }
        }
        val last = async(start = UNDISPATCHED) {
            cache.get("last") { calls.add("last"); "three" }
        }
        assertEquals(listOf("first"), calls)
        passed.cancelAndJoin()
        release.complete(Unit)
        withTimeout(2000) {
            assertEquals("one", first.await())
            assertEquals("three", last.await())
            assertEquals(listOf("first", "last"), calls)
            assertNull(cache.peek("passed"))
            assertEquals("retry", cache.get("passed") { "retry" })
        }
    }

    @Test fun duplicateViewersShareOneSlotAndCachedReadsNeverWait() = runBlocking {
        val cache = ArtworkCache<String>(maxConcurrent = 2)
        cache.get("cached") { "logo" }
        val release = CompletableDeferred<Unit>()
        val first = async(start = UNDISPATCHED) {
            cache.get("first") { release.await(); "one" }
        }
        val viewer = async(start = UNDISPATCHED) {
            cache.get("first") { error("duplicate") }
        }
        var secondStarted = false
        val second = async(start = UNDISPATCHED) {
            cache.get("second") { secondStarted = true; release.await(); "two" }
        }
        assertTrue(secondStarted)
        withTimeout(2000) {
            assertEquals("logo", cache.get("cached") { error("cache miss") })
            release.complete(Unit)
            assertEquals("one", first.await())
            assertEquals("one", viewer.await())
            assertEquals("two", second.await())
        }
    }
}
