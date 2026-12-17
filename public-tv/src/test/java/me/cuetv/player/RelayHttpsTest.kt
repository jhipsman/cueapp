package me.cuetv.player

import java.io.File
import java.net.Proxy
import java.security.KeyStore
import java.security.cert.CertificateFactory
import java.util.Base64
import javax.net.ssl.SSLContext
import javax.net.ssl.TrustManagerFactory
import javax.net.ssl.X509TrustManager
import kotlinx.coroutines.*
import okhttp3.OkHttpClient
import org.junit.Test

// Run from the repository root with JDK 17 and Node 22+.
// bash android/gradlew -p public-tv testDebugUnitTest --tests me.cuetv.player.RelayHttpsTest --rerun
class RelayHttpsTest {
    private fun clientFor(certificate: String): OkHttpClient {
        val der = Base64.getDecoder().decode(certificate)
        val cert = CertificateFactory.getInstance("X.509").generateCertificate(der.inputStream())
        val anchors = KeyStore.getInstance("PKCS12").apply {
            load(null, null)
            setCertificateEntry("loopback", cert)
        }
        val trust = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm())
        trust.init(anchors)
        val tls = SSLContext.getInstance("TLS").apply { init(null, trust.trustManagers, null) }
        return OkHttpClient.Builder()
            .proxy(Proxy.NO_PROXY)
            .sslSocketFactory(tls.socketFactory, trust.trustManagers.single() as X509TrustManager)
            .followRedirects(false)
            .retryOnConnectionFailure(false)
            .build()
    }

    @Test(timeout = 45_000)
    fun encryptedSetupIsDeliveredOnceAndCancellationRevokesAnUnusedCode() {
        val script = File("checks/relay-https.mjs")
        check(script.isFile)
        val node = ProcessBuilder("node", script.path, System.getProperty("java.home")).start()
        try {
            val input = node.inputStream.bufferedReader()
            val output = node.outputStream.bufferedWriter()
            val port = requireNotNull(input.readLine()) { "Loopback HTTPS server failed to start" }.toInt()
            require(port in 1..65535)
            val origin = "https://127.0.0.1:$port"
            val client = clientFor(requireNotNull(input.readLine()))
            val relay = Relay(origin, client, elapsed = { System.nanoTime() / 1_000_000 })
            fun scan(link: String, code: String) {
                check(link.startsWith("$origin/#"))
                val fragment = link.removePrefix("$origin/#")
                check(fragment.matches(Regex("[0-9a-f]{64}\\.[0-9a-f]{64}")))
                check(code == fragment.take(6).uppercase())
                // Transfer the synthetic QR only through this process's anonymous pipe.
                output.write(fragment)
                output.newLine()
                output.flush()
            }
            try {
                runBlocking {
                    val message = withTimeout(12_000) {
                        relay.receive { link, code ->
                            scan(link, code)
                            check(input.readLine() == "sent")
                        }
                    }
                    val setup = parseSubmission(requireNotNull(message), demoOnly = false)
                    check(setup.profile == "Test TV")
                    check(setup.playlist == sourceUrl("https://example.test", "fixture", " a+b "))
                    check(setup.provider == "real-debrid" && setup.token == "synthetic-token")
                    check(input.readLine() == "consumed")

                    val displayed = CompletableDeferred<Unit>()
                    val waiting = launch {
                        relay.receive { link, code ->
                            scan(link, code)
                            displayed.complete(Unit)
                            awaitCancellation()
                        }
                    }
                    displayed.await()
                    waiting.cancelAndJoin()
                    check(input.readLine() == "revoked")
                }
                check(node.waitFor() == 0)
            } finally {
                client.connectionPool.evictAll()
                client.dispatcher.executorService.shutdown()
            }
        } finally {
            node.destroyForcibly()
        }
    }
}
