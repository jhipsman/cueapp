package app.cue.tv

import app.cue.tv.home.guideStart
import org.junit.Assert.*
import org.junit.Test

class GuideWindowTest {
    @Test fun selectedChannelIsIncludedOnLongLists() {
        for (size in listOf(1, 399, 400, 401, 20_000)) {
            for (i in 0 until size) {
                val first = guideStart(size, i)
                assertTrue(first >= 0 && i in first until minOf(size, first + 400))
            }
        }
        assertEquals(0, guideStart(0, -1))
    }
}
