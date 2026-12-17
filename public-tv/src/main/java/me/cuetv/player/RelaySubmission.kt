package me.cuetv.player

import com.google.gson.stream.JsonReader
import com.google.gson.stream.JsonToken
import java.io.StringReader

// Avoid a generated toString that could reveal a URL, password or API token.
internal class PhoneSubmission(
    val profile: String,
    val playlist: String?,
    val provider: String?,
    val token: String?
)

private inline fun JsonReader.fields(read: (String) -> Unit) {
    val seen = mutableSetOf<String>()
    beginObject()
    while (hasNext()) {
        val name = nextName()
        require(seen.add(name))
        read(name)
    }
    endObject()
}

private fun JsonReader.text(limit: Int, trim: Boolean = true): String {
    require(peek() == JsonToken.STRING)
    val text = nextString()
    require(text.length <= limit && text.isNotBlank() && text.none { it.isISOControl() })
    return if (trim) text.trim() else text
}

private fun JsonReader.playlist(): String {
    var kind: String? = null
    var url: String? = null
    var user: String? = null
    var pass: String? = null
    fields {
        when (it) {
            "kind" -> kind = text(1)
            "url" -> url = text(2048)
            "user" -> user = text(160)
            "pass" -> pass = text(256, trim = false)
            else -> throw IllegalArgumentException()
        }
    }
    val address = requireNotNull(url)
    return when (kind) {
        "m" -> {
            require(user == null && pass == null)
            sourceUrl(address)
        }
        "x" -> sourceUrl(address, requireNotNull(user), requireNotNull(pass))
        else -> throw IllegalArgumentException()
    }
}

// Streaming parsing rejects extra fields, duplicate keys, type coercion and
// nested input beyond the two levels of the phone protocol.
internal fun parseSubmission(message: String, demoOnly: Boolean): PhoneSubmission =
    JsonReader(StringReader(message)).use { json ->
        var profile: String? = null
        var demo = false
        var playlist: String? = null
        var provider: String? = null
        var token: String? = null
        json.fields { field ->
            when {
                field == "profile" -> profile = json.text(24)
                demoOnly && field == "kind" -> {
                    require(json.text(1) == "d")
                    demo = true
                }
                !demoOnly && field == "iptv" -> playlist = json.playlist()
                !demoOnly && field == "debrid" -> {
                    json.fields {
                        when (it) {
                            "provider" -> provider = json.text(64, trim = false)
                            "token" -> token = json.text(1024, trim = false).also { value ->
                                require(value.all { c -> c in '!'..'~' })
                            }
                            else -> throw IllegalArgumentException()
                        }
                    }
                    require(provider != null && token != null)
                }
                else -> throw IllegalArgumentException()
            }
        }
        require(json.peek() == JsonToken.END_DOCUMENT)
        require(demo || playlist != null || provider != null)
        PhoneSubmission(requireNotNull(profile), playlist, provider, token)
    }
