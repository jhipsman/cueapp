package me.cuetv.player

import android.os.SystemClock
import java.io.IOException
import java.net.URI
import java.security.SecureRandom
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.suspendCancellableCoroutine
import okhttp3.Call
import okhttp3.Callback
import okhttp3.CookieJar
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.Response
import okio.BufferedSink

// Independent of provider traffic, system cookies, caches and authenticators.
private val relayClient by lazy {
    OkHttpClient.Builder()
        .cookieJar(CookieJar.NO_COOKIES)
        .followRedirects(false)
        .followSslRedirects(false)
        .retryOnConnectionFailure(false)
        .callTimeout(8, TimeUnit.SECONDS)
        .build()
}

private class Reply(val status: Int, val envelope: String?)

private suspend fun Call.send(): Reply = suspendCancellableCoroutine { result ->
    result.invokeOnCancellation { cancel() }
    enqueue(object : Callback {
        override fun onFailure(call: Call, e: IOException) = result.resumeWithException(e)
        override fun onResponse(call: Call, response: Response) {
            result.resumeWith(runCatching {
                response.use {
                    val envelope = if (it.code == 200) {
                        val source = requireNotNull(it.body).source()
                        require(!source.request(MAX_ENVELOPE + 1L))
                        source.readUtf8()
                    } else null
                    Reply(it.code, envelope)
                }
            })
        }
    })
}

internal class Relay(
    origin: String,
    private val calls: Call.Factory = relayClient,
    private val elapsed: () -> Long = SystemClock::elapsedRealtime,
    private val wait: suspend (Long) -> Unit = { delay(it) }
) {
    private val origin = origin.removeSuffix("/").also {
        val uri = URI(it)
        require(uri.scheme == "https" && uri.host != null && uri.userInfo == null)
        require(uri.rawPath.isEmpty() && uri.rawQuery == null && uri.rawFragment == null)
        require(uri.port == -1 || uri.port in 1..65535)
    }

    private fun request(action: String, json: String): Call {
        val body = object : RequestBody() {
            override fun contentType() = "application/json".toMediaType()
            override fun contentLength() = json.length.toLong() // ASCII hex and fixed JSON keys only.
            override fun isOneShot() = true
            override fun writeTo(sink: BufferedSink) { sink.writeUtf8(json) }
        }
        return calls.newCall(Request.Builder().url("$origin/v1/$action").post(body).build())
    }

    suspend fun receive(display: suspend (String, String) -> Unit): String? {
        val context = currentCoroutineContext()
        val started = elapsed()
        fun remaining(): Long {
            context.ensureActive()
            return PAIRING_MILLIS - (elapsed() - started)
        }
        val random = SecureRandom()
        fun secret() = ByteArray(32).also(random::nextBytes)
        val read = secret().hex()
        val write = secret().hex()
        val key = secret()
        val reader = """{"read":"$read"}"""
        try {
            if (remaining() <= 0) return null
            val opened = request("open", """{"read":"$read","write":"$write"}""").send()
            if (remaining() <= 0) return null
            check(opened.status == 201)
            display("$origin/#$write.${key.hex()}", write.take(6).uppercase())
            while (remaining() > 0) {
                wait(minOf(2000L, remaining()))
                if (remaining() <= 0) return null
                val reply = request("take", reader).send()
                if (remaining() <= 0) return null
                when (reply.status) {
                    204 -> continue
                    410 -> return null
                    200 -> return decryptSetup(key, requireNotNull(reply.envelope)).takeIf { remaining() > 0 }
                    else -> throw IOException()
                }
            }
            return null
        } finally {
            key.fill(0)
            // Best effort even if the coroutine was cancelled during /open.
            // The service also expires the record if the TV loses connectivity.
            request("cancel", reader).enqueue(object : Callback {
                override fun onFailure(call: Call, e: IOException) = Unit
                override fun onResponse(call: Call, response: Response) = response.close()
            })
        }
    }
}
