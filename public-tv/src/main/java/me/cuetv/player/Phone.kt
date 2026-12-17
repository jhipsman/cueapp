package me.cuetv.player

import android.content.Context
import android.net.ConnectivityManager
import android.os.SystemClock
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.*
import androidx.lifecycle.compose.LifecycleResumeEffect
import com.google.zxing.BarcodeFormat
import com.google.zxing.qrcode.QRCodeWriter
import java.net.Inet4Address
import kotlinx.coroutines.*

private class PhoneCode(val label: String, val image: ImageBitmap)

private fun qrImage(link: String, side: Int): ImageBitmap {
    val bits = QRCodeWriter().encode(link, BarcodeFormat.QR_CODE, side, side)
    val pixels = IntArray(bits.width * bits.height) { i ->
        if (bits[i % bits.width, i / bits.width]) android.graphics.Color.BLACK
        else android.graphics.Color.WHITE
    }
    return android.graphics.Bitmap.createBitmap(pixels, bits.width, bits.height,
        android.graphics.Bitmap.Config.ARGB_8888).asImageBitmap()
}

private suspend fun receiveDemo(context: Context, display: suspend (String, String) -> Unit): PhoneSubmission? {
    val cm = context.getSystemService(ConnectivityManager::class.java)
    val addr = cm.getLinkProperties(cm.activeNetwork)?.linkAddresses
        ?.map { it.address }?.filterIsInstance<Inet4Address>()?.firstOrNull { it.isSiteLocalAddress }
        ?: throw ImportError("Connect your TV to your home network.")
    val session = Pairing(context.assets.open("phone.html").use { it.readBytes() },
        context.assets.open("sjcl.js").use { it.readBytes() })
    val job = currentCoroutineContext()
    return session.receive(addr, { job.isActive }) { link -> display(link, session.code) }
}

@Composable
internal fun PhoneSetup(onReady: (PhoneSubmission) -> Unit, manual: () -> Unit) {
    val context = LocalContext.current
    val side = with(LocalDensity.current) { 244.dp.roundToPx() }
    val demoOnly = BuildConfig.CONNECT_ORIGIN.isEmpty()
    val scope = rememberCoroutineScope()
    val ready by rememberUpdatedState(onReady)
    var qr by remember { mutableStateOf<PhoneCode?>(null) }
    var error by remember { mutableStateOf("") }
    var attempt by remember { mutableIntStateOf(0) }
    var session by remember { mutableStateOf<Job?>(null) }

    fun stop() {
        session?.cancel()
        qr = null
    }

    // Back disposes the effect. Leaving the foreground invalidates the code
    // even if Compose retains the same screen for the next resume.
    LifecycleResumeEffect(attempt, side) {
        error = ""
        session = scope.launch {
            val started = SystemClock.elapsedRealtime()
            fun expired() = SystemClock.elapsedRealtime() - started >= PAIRING_MILLIS
            suspend fun display(link: String, label: String) {
                val code = PhoneCode(label, qrImage(link, side))
                withContext(Dispatchers.Main.immediate) {
                    if (!expired()) qr = code
                }
            }
            try {
                val submission = withTimeoutOrNull(PAIRING_MILLIS) {
                    withContext(Dispatchers.IO) {
                        if (demoOnly) receiveDemo(context, ::display)
                        else Relay(BuildConfig.CONNECT_ORIGIN).receive(::display)
                            ?.let { parseSubmission(it, demoOnly = false) }
                    }
                }
                ensureActive()
                qr = null
                if (submission == null || expired()) error = "Your code expired. Get a new one to continue."
                else ready(submission)
            } catch (cancel: CancellationException) { throw cancel }
            catch (e: Exception) {
                ensureActive()
                qr = null
                error = (e as? ImportError)?.message ?: "Couldn’t pair. Check your connection and try again."
            }
        }
        onPauseOrDispose { stop() }
    }
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f).padding(end = 24.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Heading(if (demoOnly) "Offline demo preview" else "Scan to set up")
            Copy(error.ifEmpty {
                if (demoOnly) "On trusted home Wi-Fi, scan for the demo only. To add an account, set up on TV."
                else "Scan with your phone’s camera. Match the code before sending your account details."
            })
            if (error.isEmpty()) {
                qr?.let {
                    Text(it.label, color = Color.White, fontSize = 24.sp, letterSpacing = 5.sp)
                    Copy("Valid for five minutes")
                } ?: Copy("Getting a code…")
            } else Action("New code", first = true) { attempt++ }
            Action("Set up on TV", first = error.isEmpty()) { stop(); manual() }
        }
        qr?.let {
            Box(Modifier.size(244.dp).background(Color.White, RoundedCornerShape(16.dp))) {
                Image(it.image, "Phone setup code", Modifier.fillMaxSize(), filterQuality = FilterQuality.None)
            }
        }
    }
}
