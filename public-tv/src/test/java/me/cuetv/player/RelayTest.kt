package me.cuetv.player

import com.google.gson.JsonParser
import java.io.Closeable
import java.util.concurrent.ConcurrentLinkedQueue
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec
import kotlinx.coroutines.*
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.Buffer
import org.junit.Assert.*
import org.junit.Test

private const val ORIGIN = "https://relay.example.test"
private const val SETUP = """{"profile":"TV","iptv":{"kind":"m","url":"https://example.test"}}"""

@OptIn(ExperimentalStdlibApi::class)
private fun encrypt(key: String): String {
    val nonce = ByteArray(12) { 1 }
    val cipher = Cipher.getInstance("AES/GCM/NoPadding")
    cipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(key.hexToByteArray(), "AES"), GCMParameterSpec(128, nonce))
    return (nonce + cipher.doFinal(SETUP.toByteArray())).hex()
}

// Intercept before DNS. Exercise OkHttp request construction and response reads
// with a deterministic clock and no live service, account or QR.
private class Fixture(val respond: Fixture.(String) -> Pair<Int, String>) : Closeable {
    private val cancelled = CountDownLatch(1)
    private val requests = ConcurrentLinkedQueue<Request>()
    val delays = mutableListOf<Long>()
    @Volatile var now = 0L
    private val client = OkHttpClient.Builder().addInterceptor { chain ->
        val request = chain.request()
        requests.add(request)
        val action = request.url.pathSegments.last()
        val (status, body) = if (action == "cancel") {
            cancelled.countDown()
            204 to ""
        } else respond(action)
        Response.Builder().request(request).protocol(Protocol.HTTP_1_1)
            .code(status).message("fixture").body(body.toResponseBody()).build()
    }.build()

    val relay = Relay(ORIGIN, client, { now }) { delays.add(it); now += it }

    fun captured(): List<Request> {
        assertTrue(cancelled.await(3, TimeUnit.SECONDS))
        return requests.toList()
    }

    override fun close() {
        client.dispatcher.executorService.shutdown()
    }
}

class RelayTest {
    @Test fun restrictsOrigins() {
        listOf("http://host.test", "https://user@host.test", "https://host.test/path",
            "https://host.test?query", "https://host.test/#key", "https://host.test:99999").forEach {
            assertThrows(IllegalArgumentException::class.java) { Relay(it) }
        }
    }

    @Test fun separatesSecretsAndTakesOneEnvelope() = runBlocking {
        var qrKey = ""
        var qrWrite = ""
        var pending = true
        Fixture { action ->
            when {
                action == "open" -> 201 to ""
                pending -> { pending = false; 204 to "" }
                else -> 200 to encrypt(qrKey)
            }
        }.use { fixture ->
            val decoded = fixture.relay.receive { url, code ->
                assertTrue(url.startsWith("$ORIGIN/#"))
                qrWrite = url.substringAfter("#").substringBefore(".")
                qrKey = url.substringAfter("#").substringAfter(".")
                assertEquals(qrWrite.take(6).uppercase(), code)
            }
            assertEquals(SETUP, decoded)
            assertEquals(listOf(2000L, 2000L), fixture.delays)
            val requests = fixture.captured()
            assertEquals(listOf("open", "take", "take", "cancel").map { "$ORIGIN/v1/$it" },
                requests.map { it.url.toString() })
            val bodies = requests.map { request ->
                assertEquals("POST", request.method)
                assertNull(request.header("Cookie"))
                assertNull(request.header("Authorization"))
                val body = request.body!!
                assertTrue(body.isOneShot())
                assertEquals("application/json", body.contentType().toString())
                val buffer = Buffer()
                body.writeTo(buffer)
                JsonParser.parseString(buffer.readUtf8()).asJsonObject
            }
            val read = bodies.first()["read"].asString
            assertEquals(setOf("read", "write"), bodies.first().keySet())
            assertEquals(qrWrite, bodies.first()["write"].asString)
            assertEquals(3, setOf(read, qrWrite, qrKey).size)
            listOf(read, qrWrite, qrKey).forEach { assertTrue(it.matches(Regex("[a-f0-9]{64}"))) }
            bodies.drop(1).forEach {
                assertEquals(setOf("read"), it.keySet())
                assertEquals(read, it["read"].asString)
            }
        }
    }

    @Test fun expiredResponsesAreDiscardedEvenAfterNetworkWaits() = runBlocking {
        for (expiredAt in listOf("open", "take")) {
            var shown = false
            Fixture { action ->
                if (action == expiredAt) now = PAIRING_MILLIS
                if (action == "open") 201 to "" else 200 to "must not decrypt"
            }.use { fixture ->
                assertNull(fixture.relay.receive { _, _ -> shown = true })
                assertEquals(expiredAt == "take", shown)
                fixture.captured()
            }
        }
    }

    @Test fun stopsOnGoneOrTimeLimit() = runBlocking {
        for (status in listOf(410, 204)) {
            Fixture { if (it == "open") 201 to "" else status to "" }.use { fixture ->
                assertNull(fixture.relay.receive { _, _ -> })
                assertEquals(if (status == 410) 2000L else PAIRING_MILLIS, fixture.now)
                fixture.captured()
            }
        }
    }

    @Test fun rejectsOversizedOrMalformedEnvelopesAndCancels() {
        for (bad in listOf("x".repeat(58), "a".repeat(MAX_ENVELOPE + 1))) {
            Fixture { if (it == "open") 201 to "" else 200 to bad }.use { fixture ->
                assertThrows(IllegalArgumentException::class.java) {
                    runBlocking { fixture.relay.receive { _, _ -> } }
                }
                fixture.captured()
            }
        }
    }

    @Test fun cancellationDuringNetworkWaitClosesSession() = runBlocking {
        val taking = CompletableDeferred<Unit>()
        val release = CountDownLatch(1)
        Fixture { action ->
            if (action == "open") 201 to "" else {
                taking.complete(Unit)
                release.await(3, TimeUnit.SECONDS)
                200 to "must not decrypt"
            }
        }.use { fixture ->
            val task = async { fixture.relay.receive { _, _ -> } }
            withTimeout(3000L) { taking.await() }
            task.cancelAndJoin()
            assertTrue(task.isCancelled)
            fixture.captured()
            release.countDown()
        }
    }
}
