package me.cuetv.player

import org.junit.Assert.*
import org.junit.Test

class ChannelMenuTest {
    private val rows = listOf(Channel("A","Local","a"), Channel("B","All channels","b"),
        Channel("C","Local","c"), Channel("D","Sports","d"))
    private val menu = ChannelMenu(Library(rows))
    @Test fun orderAndGrouping() {
        assertEquals(listOf(null, "Local", "All channels", "Sports"), menu.groups)
        assertEquals(listOf(rows[0],rows[2]),menu.rows("Local"))
    }
    @Test fun providerCannotShadowAll() {
        assertEquals(rows,menu.rows(null))
        assertEquals(listOf(rows[1]),menu.rows("All channels"))
    }
    @Test fun missingGroupIsSafe() { assertTrue(menu.rows("gone").isEmpty()) }
    @Test fun searchAcrossNameAndGroup() {
        val library = Library(rows)
        assertEquals(listOf(rows.last()),library.findChannels(" sports   d "))
        assertEquals(listOf(rows[0],rows[2]),library.findChannels("LOCAL"))
        assertEquals(rows,library.findChannels("   "))
        assertTrue(library.findChannels("missing").isEmpty())
    }
    @Test fun favoriteFollowsStreamWhenReordered() {
        val saved = rows[0].favoriteKey()
        assertEquals(saved,Channel("Renamed","Other","a").favoriteKey())
        assertNotEquals(saved,rows[1].favoriteKey())
        assertTrue(saved.length in 60..64)
    }
}
