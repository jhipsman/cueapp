package me.cuetv.player

import java.io.IOException
import java.util.concurrent.CancellationException
import okhttp3.CookieJar
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.Assert.*
import org.junit.Test

class DebridTest {
    private val token = "synthetic-test-credential"
    private val account = DebridAccount("real-debrid", token)
    private val direct = "https://cdn.example.org/d/file"
    private val row = """{"id":"abc12","filename":"Home movie.MKV","download":"$direct"}"""

    // Respond inside the application interceptor, before any DNS lookup or connection.
    private fun offline(json: String, status: Int = 200, checkActive: () -> Unit = {}): Library {
        val client = debridClient.newBuilder().addInterceptor { chain ->
            val request = chain.request()
            assertEquals("GET", request.method)
            assertEquals("https://api.real-debrid.com/rest/1.0/downloads?limit=100", request.url.toString())
            assertEquals("Bearer $token", request.header("Authorization"))
            assertNull(request.header("Cookie"))
            Response.Builder().request(request).protocol(Protocol.HTTP_1_1)
                .code(status).message("test").body(json.toResponseBody()).build()
        }.build()
        return fetchVideos(account, client, checkActive)
    }

    @Test fun restrictsCredentialsAndTransport() {
        assertFalse(debridClient.followRedirects)
        assertFalse(debridClient.followSslRedirects)
        assertSame(CookieJar.NO_COOKIES, debridClient.cookieJar)
        assertFalse(account.toString().contains(token))
        assertThrows(ImportError::class.java) { DebridAccount("Real-Debrid", token) }
        for (invalid in listOf("", " abc", "a b", "abc\n", "a\u007fb", "é", "a".repeat(1025))) {
            assertThrows(ImportError::class.java) { DebridAccount("real-debrid", invalid) }
        }
    }

    @Test fun importsOnlyExistingDirectHttpsVideos() {
        val library = offline("""[
            $row,
            {"filename":"source.mp4","link":"$direct"},
            {"filename":"archive.zip","download":"$direct"},
            {"filename":"plain.mp4","download":"http://example.org/movie"},
            {"filename":"port.mp4","download":"https://example.org:99999/movie"},
            {"filename":"embedded.mp4","download":"https://user:pw@example.org/movie"},
            {"filename":"$token.mp4","download":"$direct"},
            {"filename":"echo.mp4","download":"$direct?secret=$token"},
            {"filename":"encoded.mp4","download":"$direct?secret=%73ynthetic-test-credential"},
            {"filename":"bad.mp4","download":{"url":"$direct"}},
            null
        ]""")
        assertEquals(10, library.skipped)
        val video = library.channels.single()
        assertEquals("Home movie.MKV", video.name)
        assertEquals("Real-Debrid", video.group)
        assertEquals(direct, video.url)
        assertEquals("real-debrid:abc12", video.videoId)
        val rotated = offline("[$row]".replace(direct, "$direct?new")).channels.single()
        assertEquals(video.favoriteKey(), rotated.favoriteKey())
    }

    @Test fun fallsBackToAnOpaqueUrlDigest() {
        val json = """[{"filename":"test.webm","download":"$direct"}]"""
        val key = offline(json).channels.single().videoId
        assertTrue(key!!.matches(Regex("real-debrid:url:[0-9a-f]{64}")))
        assertEquals(key, offline(json).channels.single().videoId)
        assertNotEquals(key, offline(json.replace(direct, "$direct/2")).channels.single().videoId)
    }

    @Test fun acceptsEmptyHistoryAndPropagatesCancellation() {
        assertTrue(offline("", 204).channels.isEmpty())
        assertTrue(offline("[]").channels.isEmpty())
        var checks = 0
        assertThrows(CancellationException::class.java) {
            offline("[$row,$row]") { if (++checks == 4) throw CancellationException() }
        }
    }

    @Test fun boundsAllRowsAndDecodedBytes() {
        assertEquals(100, offline(List(100) { "null" }.toString()).skipped)
        assertThrows(ImportError::class.java) { offline(List(101) { "null" }.toString()) }
        assertTrue(offline("[]".padEnd(1024 * 1024)).channels.isEmpty())
        assertThrows(ImportError::class.java) { offline("[]".padEnd(1024 * 1024 + 1)) }
    }

    @Test fun errorsNeverIncludeProviderTextOrCredentials() {
        val errors = listOf(200, 302, 401, 403, 429, 500).map { code ->
            assertThrows(ImportError::class.java) { offline("[$row] $token", code) }
        }
        val client = debridClient.newBuilder().addInterceptor { throw IOException(token) }.build()
        val io = assertThrows(ImportError::class.java) { fetchVideos(account, client) }
        for (error in errors + io) {
            assertFalse(error.message!!.contains(token))
            assertFalse(error.message!!.contains(direct))
            assertNull(error.cause)
        }
    }
}
