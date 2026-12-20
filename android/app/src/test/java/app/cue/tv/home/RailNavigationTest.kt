package app.cue.tv.home

import org.junit.Assert.assertEquals
import org.junit.Test

class RailNavigationTest {
    @Test fun shortcutsReturnToTheirParentInsteadOfProfile() {
        for (page in listOf(5, 6, 8)) {
            assertEquals(9, railOwner(page))
            assertEquals(railSlot(9), railSlot(page))
        }
        assertEquals(railSlot(3), railSlot(7))
        assertEquals(railSlot(4), railSlot(11))
    }

    @Test fun everyVisiblePageHasItsOwnSlotInBothFlavors() {
        val pages = listOf(4, 0, 2, 1, 3, 9) + (if (Flavor.launcher) listOf(13) else emptyList()) + listOf(12, 10)
        pages.forEachIndexed { index, page ->
            assertEquals(page, railOwner(page))
            assertEquals(index, railSlot(page))
        }
        assertEquals(railSlot(0), railSlot(-1))
    }
}
