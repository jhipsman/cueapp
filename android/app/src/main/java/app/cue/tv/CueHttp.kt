package app.cue.tv

import android.webkit.CookieManager
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL

// Asking the Cue server for something from the player's side (the player,
// Multiview, pausing live TV), signed in as this TV: its cookie and the
// profile. Blocking: call it off the main thread.
object CueHttp {
    /** GET server + path as JSON, or null when it doesn't answer 200. */
    fun json(server: String, path: String, profileToken: String, readTimeoutMs: Int = 15000): JSONObject? = try {
        val h = open(server, path, profileToken)
        h.readTimeout = readTimeoutMs
        val ok = h.responseCode == 200
        val body = if (ok) h.inputStream.bufferedReader().use { it.readText() } else ""
        h.disconnect()
        if (ok) JSONObject(body) else null
    } catch (_: Exception) {
        null
    }

    /** Sends body to server + path with method; the JSON answer (an error's
     *  too: {"error": …}), or null when the server can't be reached. */
    fun send(server: String, method: String, path: String, profileToken: String, body: JSONObject): JSONObject? = try {
        val h = open(server, path, profileToken)
        h.requestMethod = method
        h.doOutput = true
        h.setRequestProperty("Content-Type", "application/json")
        h.outputStream.use { it.write(body.toString().toByteArray()) }
        val code = h.responseCode
        val text = (if (code in 200..299) h.inputStream else h.errorStream)?.bufferedReader()?.use { it.readText() }.orEmpty()
        h.disconnect()
        runCatching { JSONObject(text) }.getOrDefault(JSONObject())
    } catch (_: Exception) {
        null
    }

    /** A connection to server + path, signed in as this TV and profile. */
    fun open(server: String, path: String, profileToken: String): HttpURLConnection {
        val h = URL(server + path).openConnection() as HttpURLConnection
        h.connectTimeout = 8000
        h.readTimeout = 15000
        h.setRequestProperty("User-Agent", "CueTV/1 (native)")
        CookieManager.getInstance().getCookie(server)?.let { h.setRequestProperty("Cookie", it) }
        if (profileToken.isNotEmpty()) h.setRequestProperty("X-Cue-Profile", profileToken)
        return h
    }

    /** A path part, escaped (a channel's id). */
    fun part(s: String): String = java.net.URLEncoder.encode(s, "UTF-8").replace("+", "%20")
}
