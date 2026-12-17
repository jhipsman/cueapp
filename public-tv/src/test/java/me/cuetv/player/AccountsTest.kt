package me.cuetv.player

import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test

class AccountsTest {
    private val url = "https://playlist.example.test/stream.m3u?test=fixture"
    private val token = DebridAccount("real-debrid", "fixture-not-a-secret")
    private val accounts = Accounts("Sam", url, token)
    private val channel = Channel("Channel A", "News", "https://media.example.test/a")
    private val movie = Channel("North Star", "Real-Debrid", "https://media.example.test/b", "real-debrid:file1")

    @Test fun migrationAndRoundTrip() {
        val old = Accounts.decode(url, "Sam")
        assertEquals("Sam", old.profile)
        assertEquals(url, old.playlist)
        assertNull(old.debrid)
        val saved = Accounts.decode(old.merge(Accounts("TV", debrid = token)).encode(), "Other")
        assertEquals("TV", saved.profile)
        assertEquals(url, saved.playlist)
        assertEquals(token.token, saved.debrid?.token)
        assertFalse(saved.toString().contains("fixture"))
        assertTrue(Accounts.decode(null, "Sam").empty)
        assertThrows(ImportError::class.java) { Accounts.decode("http://example.test/", "Sam") }
        assertThrows(IllegalArgumentException::class.java) { Accounts.decode("""{"v":2}""", "Sam") }
    }

    @Test fun forgetAndReplaceAreServiceScoped() {
        val noVideo = accounts.without(true)
        val noIptv = accounts.without(false)
        assertEquals(url, noVideo.playlist)
        assertNull(noVideo.debrid)
        assertEquals(token, noIptv.debrid)
        assertNull(noIptv.playlist)
        assertTrue(accounts.retains(channel.favoriteKey(), noVideo))
        assertFalse(accounts.retains(movie.favoriteKey(), noVideo))
        assertTrue(accounts.retains(movie.favoriteKey(), noIptv))
        assertFalse(accounts.retains(channel.favoriteKey(), noIptv))
        val other = accounts.merge(Accounts("Sam", debrid = DebridAccount("real-debrid", "other")))
        assertTrue(accounts.retains(channel.favoriteKey(), other))
        assertFalse(accounts.retains(movie.favoriteKey(), other))
        assertTrue(noIptv.without(true).empty)
    }

    @Test fun combinedSearchAndResumeUseStableSeparateIdentities() {
        val fresh = Channel("North Star", "Real-Debrid", "https://media.example.test/new", movie.videoId)
        val all = combined(Shelf(Library(listOf(channel))), Shelf(Library(listOf(fresh))))
        assertEquals(listOf(channel), all.matching("news a") {})
        assertEquals(listOf(fresh), all.matching("real star") {})
        assertSame(fresh, all.resumeItem(movie.favoriteKey()) {})
        assertNotEquals(movie.favoriteKey(), Channel("B", "IPTV", movie.url).favoriteKey())
        assertSame(channel, all.resumeItem(channel.favoriteKey()) {})
    }

    @Test fun slowIPTVAndFailedIPTVNeverBlockTheVideoShelf() = runBlocking {
        val ready = CountDownLatch(1)
        val sources = Sources(live = { _, _ ->
            check(ready.await(4, TimeUnit.SECONDS))
            throw ImportError("Unavailable")
        }, video = { _, _ -> Library(listOf(movie)) })
        val events = mutableListOf<Boolean>()
        sources.refresh(accounts) { video, shelf ->
            events += video
            if (video) {
                assertEquals(listOf(movie), shelf.items)
                ready.countDown()
            } else assertEquals("Unavailable", shelf.issue)
        }
        assertEquals(listOf(true, false), events)
    }

    @Test fun failedJointUpdateCannotReplaceSavedAccounts() {
        val sources = Sources(live = { _, _ -> Library(listOf(channel)) },
            video = { _, _ -> throw ImportError("Unavailable") })
        assertThrows(ImportError::class.java) { runBlocking { sources.verify(accounts) } }
        val single = runBlocking { sources.verify(accounts.without(true)) }
        assertSame(channel, single.first!!.channels.single())
        assertNull(single.second)
    }
}
