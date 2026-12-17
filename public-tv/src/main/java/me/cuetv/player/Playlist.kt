package me.cuetv.player

import java.io.InputStream
import java.net.URI
import java.net.URLEncoder
import javax.net.ssl.HttpsURLConnection

class Channel(val name: String, val group: String, val url: String, val videoId: String? = null)
class Library(val channels: List<Channel>, val skipped: Int = 0) {
    // Built exactly once with the library on the import worker.
    internal val menu = ChannelMenu(this)
}
class ImportError(message: String) : Exception(message)

private fun URI.allowed() = scheme.equals("https", true) && host != null && userInfo == null
private fun https(raw: String): URI? = runCatching { URI(raw).takeIf { it.allowed() } }.getOrNull()

fun sourceUrl(server: String, user: String? = null, password: String = ""): String {
    val url = https(server.trim()) ?: throw ImportError("Enter a full HTTPS address.")
    if (user == null) return url.toASCIIString()
    if (user.isBlank() || password.isBlank() || url.query != null || url.fragment != null)
        throw ImportError("Enter the server address, username and password.")
    fun encode(s: String) = URLEncoder.encode(s, "UTF-8")
    return url.toASCIIString().trimEnd('/') + "/get.php?username=" + encode(user) +
        "&password=" + encode(password) + "&type=m3u_plus&output=m3u8"
}

private val groupTag = Regex("""(?i)\bgroup-title="([^"]*)"""")
private const val LIMIT = 8 * 1024 * 1024

// Avoid materializing the whole download as both an 8 MB byte array and a String.
internal fun parseStream(base: URI, stream: InputStream, checkActive: () -> Unit = {}): Library {
    val capped = object : InputStream() {
        private var remaining = LIMIT
        override fun read(): Int {
            checkActive()
            val value = stream.read()
            if (value >= 0 && --remaining < 0) throw ImportError("Playlist exceeds 8 MB.")
            return value
        }
        override fun read(buffer: ByteArray, off: Int, len: Int): Int {
            checkActive()
            val count = stream.read(buffer, off, minOf(len, remaining + 1))
            if (count > 0) {
                remaining -= count
                if (remaining < 0) throw ImportError("Playlist exceeds 8 MB.")
            }
            return count
        }
    }
    return capped.bufferedReader().useLines { parseLines(base, it, checkActive) }
}

fun parsePlaylist(base: URI, body: String) = parseLines(base, body.lineSequence()) {}

private fun parseLines(base: URI, lines: Sequence<String>, checkActive: () -> Unit): Library {
    val result = mutableListOf<Channel>()
    // Retain one copy per group across a large playlist, local to this import.
    val groups = mutableMapOf<String, String>()
    var title = ""
    var category = ""
    var skipped = 0
    for (raw in lines) {
        checkActive()
        val line = raw.trim().removePrefix("\uFEFF")
        when {
            line.startsWith("#EXT-X-", true) ->
                throw ImportError("This is a single HLS stream. Enter a channel playlist instead.")
            line.startsWith("#EXTINF:", true) -> {
                category = groupTag.find(line)?.groupValues?.get(1)?.trim().orEmpty()
                var inQuotes = false
                val offset = line.indexOfFirst {
                    if (it == '"') inQuotes = !inQuotes
                    it == ',' && !inQuotes
                }
                title = if (offset < 0) "" else line.substring(offset + 1).trim()
            }
            line.startsWith("#EXTGRP:", true) -> category = line.substringAfter(':').trim()
            line.isEmpty() || line.startsWith("#") -> continue
            else -> {
                if (title.isEmpty() && !line.startsWith("https://", true) && !line.startsWith("http://", true)) {
                    skipped++
                    category = ""
                    continue
                }
                val uri = runCatching { base.resolve(line) }.getOrNull()
                if (uri == null || !uri.allowed()) skipped++
                else {
                    val group = category.take(80).ifEmpty { "Other" }
                    result.add(Channel(title.take(160).ifEmpty { "Channel " + (result.size + 1) },
                        groups.getOrPut(group) { group }, uri.toASCIIString()))
                }
                title = ""
                category = ""
            }
        }
    }
    if (result.isEmpty()) throw ImportError("No playable HTTPS channels found. Check your playlist.")
    return Library(result, skipped)
}

fun download(source: String, checkActive: () -> Unit = {}): Library {
    var uri = https(source) ?: throw ImportError("Enter a full HTTPS address.")
    repeat(5) {
        checkActive()
        val request = uri.toURL().openConnection() as HttpsURLConnection
        try {
            request.connectTimeout = 10000
            request.readTimeout = 15000
            request.instanceFollowRedirects = false
            request.useCaches = false
            when (request.responseCode) {
                200 -> return request.inputStream.use { parseStream(uri, it, checkActive) }
                301, 302, 303, 307, 308 -> {
                    val next = request.getHeaderField("Location")?.let { uri.resolve(it) }
                    uri = next?.let { https(it.toString()) } ?: throw ImportError("Invalid HTTPS redirect.")
                }
                401, 403 -> throw ImportError("Access denied. Check your provider login.")
                else -> throw ImportError("Provider unavailable. Check the address and try again.")
            }
        } finally { request.disconnect() }
    }
    throw ImportError("Too many redirects. Check the playlist address.")
}
