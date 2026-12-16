package me.cuetv.player

import java.net.URI
import java.net.URLEncoder
import javax.net.ssl.HttpsURLConnection

class Channel(val name: String, val group: String, val url: String)
class Library(val channels: List<Channel>, val skipped: Int = 0)
class ImportError(message: String) : Exception(message)

private fun https(raw: String): URI? = runCatching {
    URI(raw).takeIf {
        it.scheme.equals("https", true) && it.host != null && it.userInfo == null
    }
}.getOrNull()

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
private val quoted = Regex(""""[^"]*"""")
private const val LIMIT = 8 * 1024 * 1024

fun parsePlaylist(base: URI, body: String): Library {
    val result = mutableListOf<Channel>()
    var title = ""
    var category = ""
    var skipped = 0
    for (raw in body.lineSequence()) {
        val line = raw.trim().removePrefix("\uFEFF")
        when {
            line.startsWith("#EXT-X-", true) ->
                throw ImportError("This is a single HLS stream. Enter a channel playlist instead.")
            line.startsWith("#EXTINF:", true) -> {
                category = groupTag.find(line)?.groupValues?.get(1)?.trim().orEmpty()
                val offset = quoted.replace(line) { " ".repeat(it.value.length) }.indexOf(',')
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
                if (uri == null || https(uri.toString()) == null) skipped++
                else result.add(Channel(title.take(160).ifEmpty { "Channel " + (result.size + 1) },
                    category.take(80).ifEmpty { "Other" }, uri.toASCIIString()))
                title = ""
                category = ""
            }
        }
    }
    if (result.isEmpty()) throw ImportError("No playable HTTPS channels found. Check your playlist.")
    return Library(result, skipped)
}

fun download(source: String): Library {
    var uri = https(source) ?: throw ImportError("Enter a full HTTPS address.")
    repeat(5) {
        val request = uri.toURL().openConnection() as HttpsURLConnection
        try {
            request.connectTimeout = 10000
            request.readTimeout = 15000
            request.instanceFollowRedirects = false
            request.useCaches = false
            when (request.responseCode) {
                200 -> {
                    val data = request.inputStream.use { stream ->
                        val out = java.io.ByteArrayOutputStream()
                        val chunk = ByteArray(8192)
                        while (true) {
                            val n = stream.read(chunk)
                            if (n < 0) break
                            if (out.size() + n > LIMIT) throw ImportError("Playlist exceeds 8 MB.")
                            out.write(chunk, 0, n)
                        }
                        out.toString("UTF-8")
                    }
                    return parsePlaylist(uri, data)
                }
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
