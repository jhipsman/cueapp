package me.cuetv.player

import androidx.media3.common.PlaybackException
import org.junit.Assert.*
import org.junit.Test

class StreamRecoveryTest {
    private val network = PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED
    private val retry = StreamRecovery()
    @Test fun stopsAfterBudgetAndResetsOnNextChannel() {
        assertEquals(700L, retry.delayMs(network, null, true, 0))
        assertEquals(1400L, retry.delayMs(network, null, true, 700))
        assertEquals(2800L, retry.delayMs(network, null, true, 2100))
        assertNull(retry.delayMs(network, null, true, 4900))
        retry.reset()
        assertEquals(700L, retry.delayMs(network, null, true, 5000))
    }
    @Test fun permanentAndRateLimitErrorsDoNotRetry() {
        for (status in listOf(401,403,404,410,429)) assertNull(retry.delayMs(network, status, false, 0))
        assertNull(retry.delayMs(PlaybackException.ERROR_CODE_DECODING_FAILED, null, false, 0))
        assertNull(retry.delayMs(PlaybackException.ERROR_CODE_BEHIND_LIVE_WINDOW, null, false, 0))
        assertEquals(700L, retry.delayMs(network, 503, false, 0))
    }
    @Test fun notImplementedDoesNotRetryOrSpendTheTransientBudget() {
        for (live in listOf(false, true)) {
            retry.reset()
            assertNull(retry.delayMs(network, 501, live, 0))
            assertEquals(700L, retry.delayMs(network, 500, live, 100))
            assertEquals(1400L, retry.delayMs(network, 502, live, 800))
        }
    }
    @Test fun videoBudgetRenewsFollowingQuietPeriod() {
        assertEquals(700L, retry.delayMs(network, null, false, 0))
        assertEquals(1400L, retry.delayMs(network, null, false, 1000))
        assertNull(retry.delayMs(network, null, false, 3000))
        assertEquals(700L, retry.delayMs(network, null, false, 62000))
    }
    @Test fun skipLiveShortAndFinishedPositions() {
        assertFalse(resumable(true, 900_000, 30_000))
        assertFalse(resumable(false, -1, 30_000))
        assertFalse(resumable(false, 45_000, 30_000))
        assertFalse(resumable(false, 300_000, 299_000))
        assertTrue(resumable(false, 300_000, 60_000))
    }
    @Test fun switchingStaysInsideCurrentGroup() {
        assertNull(nextChannel(0,1,1))
        assertNull(nextChannel(2,3,1))
        assertNull(nextChannel(0,3,-1))
        assertEquals(7, nextChannel(8,20_000,-1))
    }
}
