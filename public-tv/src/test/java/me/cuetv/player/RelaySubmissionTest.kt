package me.cuetv.player

import org.junit.Assert.*
import org.junit.Test

class RelaySubmissionTest {
    private val m3u = """{"kind":"m","url":"https://example.test/playlist"}"""
    private val xtream = """{"kind":"x","url":"https://example.test","user":"joe","pass":" a+b "}"""
    private val debrid = """{"provider":"real-debrid","token":"fixture"}"""

    @Test fun playlistOrDebridOrBoth() {
        val list = parseSubmission("""{"profile":" Home ","iptv":$m3u}""", false)
        assertEquals("Home", list.profile)
        assertEquals("https://example.test/playlist", list.playlist)
        assertNull(list.provider)
        assertNull(list.token)

        val files = parseSubmission("""{"debrid":$debrid,"profile":"TV"}""", false)
        assertNull(files.playlist)
        assertEquals("real-debrid", files.provider)
        assertEquals("fixture", files.token)

        val both = parseSubmission("""{"profile":"TV","iptv":$xtream,"debrid":$debrid}""", false)
        assertEquals(sourceUrl("https://example.test", "joe", " a+b "), both.playlist)
        assertEquals("real-debrid", both.provider)
        assertEquals("fixture", both.token)
    }

    @Test fun localPhoneOnlyAcceptsTheDemo() {
        val demo = parseSubmission("""{"kind":"d","profile":"Demo"}""", true)
        assertEquals("Demo", demo.profile)
        assertNull(demo.playlist)
        assertNull(demo.provider)
        assertNull(demo.token)
        listOf(
            """{"kind":"m","profile":"TV","url":"https://example.test"}""",
            """{"kind":"d","profile":"TV","pass":"fixture"}""",
            """{"kind":"d","profile":"TV","debrid":$debrid}""",
            """{"profile":"TV","iptv":$m3u}""",
            """{"profile":"TV"}"""
        ).forEach { invalid ->
            assertThrows(Exception::class.java) { parseSubmission(invalid, true) }
        }
    }

    @Test fun rejectsBadStructureAndDisallowedFields() {
        listOf(
            """{"profile":"TV"}""",
            """{"kind":"d","profile":"TV"}""",
            """{"profile":"TV","debrid":null}""",
            """{"profile":"TV","debrid":{},"iptv":$m3u}""",
            """{"profile":"TV","debrid":{"provider":"real-debrid","token":123}}""",
            """{"profile":42,"iptv":$m3u}""",
            """{"profile":"TV","profile":"Other","iptv":$m3u}""",
            """{"profile":"TV","iptv":$m3u,"extra":false}""",
            """{"profile":"TV","iptv":$m3u}{}""",
            """{"profile":"TV","iptv":{"kind":"m","url":"https://example.test","pass":"fixture"}}""",
            """{"profile":"TV","iptv":{"kind":"x","url":"https://example.test","user":"joe"}}""",
            """{"profile":"TV","iptv":{"kind":"m","url":"http://example.test"}}""",
            """{"profile":"TV","iptv":{"kind":"m","url":"https://bad@example.test"}}"""
        ).forEach { invalid ->
            assertThrows(Exception::class.java) { parseSubmission(invalid, false) }
        }
    }

    @Test fun enforcesInputLimitsAndControlCharacters() {
        val valid = """{"profile":"Home","iptv":$xtream,"debrid":$debrid}"""
        listOf(
            "Home" to "a".repeat(25),
            "Home" to "  ",
            "Home" to "Home\\nTV",
            "https://example.test" to "https://example.test/" + "x".repeat(2048),
            "joe" to "x".repeat(161),
            " a+b " to "x".repeat(257),
            "fixture" to "x".repeat(1025),
            "fixture" to "fixture ",
            "fixture" to "ä",
            "fixture" to "a b"
        ).forEach { (field, bad) ->
            assertThrows(Exception::class.java) { parseSubmission(valid.replace(field, bad), false) }
        }
    }
}
