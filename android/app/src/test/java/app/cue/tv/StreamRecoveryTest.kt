package app.cue.tv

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
    @Test fun videoBudgetRenewsFollowingQuietPeriod() {
        assertEquals(700L, retry.delayMs(network, null, false, 0))
        assertEquals(1400L, retry.delayMs(network, null, false, 1000))
        assertNull(retry.delayMs(network, null, false, 3000))
        assertEquals(700L, retry.delayMs(network, null, false, 62000))
    }
    @Test fun ignoresStaleAndRepeatedChannelRequests() {
        val queue = TuneSequence()
        val a = queue.advance()
        val b = queue.advance()
        val nextA = queue.advance()
        assertFalse(queue.current(a))
        assertFalse(queue.current(b))
        assertTrue(queue.current(nextA))
        queue.advance()
        assertFalse(queue.current(nextA))
    }
}
