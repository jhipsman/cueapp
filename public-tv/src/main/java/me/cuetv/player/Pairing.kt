package me.cuetv.player

import java.net.*
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

private fun ByteArray.hex() = joinToString("") { "%02x".format(it) }

internal fun decryptSetup(key: ByteArray, data: String): String {
    require(data.length in 58..24000 && data.length % 2 == 0)
    val raw = ByteArray(data.length / 2) { data.substring(2 * it, 2 * it + 2).toInt(16).toByte() }
    val cipher = Cipher.getInstance("AES/GCM/NoPadding")
    cipher.init(Cipher.DECRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, raw, 0, 12))
    return String(cipher.doFinal(raw, 12, raw.size - 12), Charsets.UTF_8)
}

// One local session on the active private network. No persistent service.
internal class Pairing(private val html: ByteArray, private val js: ByteArray) {
    private val random = SecureRandom()
    private val key = ByteArray(32).also(random::nextBytes)
    private val path = "/" + ByteArray(20).also(random::nextBytes).hex() + "/"
    val code = path.substring(1, 7).uppercase()

    fun receive(address: Inet4Address, alive: () -> Boolean, display: (String) -> Unit): String? {
        require(address.isSiteLocalAddress)
        ServerSocket(0, 4, address).use { server ->
            server.soTimeout = 400
            val host = requireNotNull(address.hostAddress) + ":" + server.localPort
            display("http://" + host + path + "#" + key.hex())
            val limit = System.nanoTime() + 300_000_000_000L
            fun valid() = alive() && System.nanoTime() < limit
            while (valid()) {
                val client = try { server.accept() } catch (_: SocketTimeoutException) { continue }
                client.use { socket ->
                    try {
                        socket.soTimeout = 2000
                        val input = socket.getInputStream().buffered()
                        var budget = 8192
                        fun line(): String = buildString {
                            while (true) {
                                require(--budget >= 0 && valid())
                                val c = input.read()
                                require(c >= 0)
                                if (c == 10) break
                                if (c != 13) append(c.toChar())
                            }
                        }
                        val action = line().substringBefore(" HTTP/")
                        val headers = mutableMapOf<String, String>()
                        while (true) {
                            val h = line()
                            if (h.isEmpty()) break
                            headers[h.substringBefore(':').lowercase()] = h.substringAfter(':').trim()
                        }
                        require(headers["host"] == host)
                        fun respond(type: String, bytes: ByteArray) {
                            val head = "HTTP/1.1 200 OK\r\nContent-Type: " + type +
                                "\r\nCache-Control: no-store\r\nX-Frame-Options: DENY\r\nConnection: close\r\nContent-Length: " +
                                bytes.size + "\r\n\r\n"
                            socket.getOutputStream().apply { write(head.toByteArray()); write(bytes); flush() }
                        }
                        when (action) {
                            "GET " + path -> respond("text/html; charset=utf-8", html)
                            "GET " + path + "sjcl.js" -> respond("text/javascript", js)
                            "POST " + path -> {
                                require(headers["origin"] == "http://" + host)
                                val n = headers["content-length"]!!.toInt()
                                require(n in 58..24000)
                                val body = ByteArray(n)
                                var at = 0
                                while (at < n && valid()) {
                                    val count = input.read(body, at, n-at)
                                    require(count > 0)
                                    at += count
                                }
                                require(valid())
                                val message = decryptSetup(key, String(body, Charsets.US_ASCII))
                                respond("text/plain", "OK".toByteArray())
                                return message
                            }
                        }
                    } catch (_: Exception) { /* Ignore incomplete requests and invalid envelopes. */ }
                }
            }
        }
        return null
    }
}
