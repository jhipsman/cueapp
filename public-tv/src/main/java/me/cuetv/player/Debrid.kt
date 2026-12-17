package me.cuetv.player

import com.google.gson.stream.JsonReader
import com.google.gson.stream.JsonToken
import java.net.URI
import java.security.MessageDigest
import java.util.concurrent.CancellationException
import java.util.concurrent.TimeUnit
import okhttp3.Call
import okhttp3.CookieJar
import okhttp3.OkHttpClient
import okhttp3.Request
import okio.Buffer

internal class DebridAccount(val provider: String, val token: String) {
    init {
        if (provider != "real-debrid" || token.length !in 1..1024 || token.any { it !in '!'..'~' })
            throw ImportError("Check your Real-Debrid access token.")
    }
}

private const val MAX_DOWNLOADS = 100
private const val MAX_BYTES = 1024 * 1024L
private val videoTypes = setOf("mp4", "m4v", "mkv", "webm", "mov", "avi", "ts", "m2ts", "mpg", "mpeg", "3gp")
private val downloadId = Regex("[A-Za-z0-9_-]{1,128}")

internal val debridClient by lazy {
    OkHttpClient.Builder()
        .cookieJar(CookieJar.NO_COOKIES)
        .followRedirects(false)
        .followSslRedirects(false)
        .callTimeout(25, TimeUnit.SECONDS)
        .build()
}

// Called on the import worker. Only the account history request receives the bearer token.
internal fun loadVideos(account: DebridAccount, checkActive: () -> Unit = {}): Library =
    fetchVideos(account, debridClient, checkActive)

internal fun fetchVideos(account: DebridAccount, calls: Call.Factory, checkActive: () -> Unit = {}): Library {
    checkActive()
    val request = Request.Builder()
        .url("https://api.real-debrid.com/rest/1.0/downloads?limit=$MAX_DOWNLOADS")
        .header("Authorization", "Bearer ${account.token}")
        .build()
    try {
        calls.newCall(request).execute().use { response ->
            checkActive()
            when (response.code) {
                204 -> return Library(emptyList())
                401, 403 -> throw ImportError("Real-Debrid denied access. Check your token.")
                429 -> throw ImportError("Too many Real-Debrid requests. Try again later.")
                200 -> Unit
                else -> throw ImportError("Real-Debrid is unavailable. Try again later.")
            }
            // Bound the decoded body, including gzip and responses without Content-Length.
            val source = requireNotNull(response.body).source()
            val body = Buffer()
            while (source.read(body, minOf(8192L, MAX_BYTES + 1 - body.size)) != -1L) {
                checkActive()
                if (body.size > MAX_BYTES) throw ImportError("The Real-Debrid list is too large.")
            }
            val reader = JsonReader(body.inputStream().reader())
            val videos = mutableListOf<Channel>()
            var count = 0
            reader.beginArray()
            while (reader.hasNext()) {
                checkActive()
                if (++count > MAX_DOWNLOADS) throw ImportError("The Real-Debrid list is too large.")
                reader.video(account.token)?.let(videos::add)
            }
            reader.endArray()
            require(reader.peek() == JsonToken.END_DOCUMENT)
            return Library(videos, count - videos.size)
        }
    } catch (e: CancellationException) {
        throw e
    } catch (e: ImportError) {
        throw e
    } catch (_: Exception) {
        // Never surface provider responses, parser details or network exception text.
        throw ImportError("Couldn’t load Real-Debrid videos. Check your connection and try again.")
    }
}

private fun JsonReader.video(token: String): Channel? {
    if (peek() != JsonToken.BEGIN_OBJECT) {
        skipValue()
        return null
    }
    var name = ""
    var url = ""
    var id = ""
    beginObject()
    while (hasNext()) {
        val field = nextName()
        when {
            field == "filename" && peek() == JsonToken.STRING -> name = nextString().trim()
            field == "download" && peek() == JsonToken.STRING -> url = nextString()
            field == "id" && (peek() == JsonToken.STRING || peek() == JsonToken.NUMBER) -> id = nextString()
            else -> skipValue()
        }
    }
    endObject()
    if (name.substringAfterLast('.', "").lowercase() !in videoTypes ||
        token in name || name.any { it.isISOControl() } || "://" in name) return null
    val uri = runCatching { URI(url) }.getOrNull() ?: return null
    if (!uri.scheme.equals("https", true) || uri.host == null || uri.userInfo != null ||
        (uri.port != -1 && uri.port !in 1..65535) || uri.fragment != null ||
        token in url || token in uri.schemeSpecificPart) return null
    val key = if (downloadId.matches(id) && token !in id) id
        else "url:" + MessageDigest.getInstance("SHA-256").digest(url.toByteArray()).hex()
    return Channel(name.take(160), "Real-Debrid", uri.toASCIIString(), "real-debrid:$key")
}
