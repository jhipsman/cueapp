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
}
