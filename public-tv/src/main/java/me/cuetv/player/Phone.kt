package me.cuetv.player

import android.net.ConnectivityManager
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.*
import com.google.zxing.BarcodeFormat
import com.google.zxing.qrcode.QRCodeWriter
import java.net.Inet4Address
import kotlinx.coroutines.*
import org.json.JSONObject

@Composable
internal fun PhoneSetup(onReady: (String, String?) -> Unit, manual: () -> Unit) {
    val context = LocalContext.current
    var url by remember { mutableStateOf("") }
    var code by remember { mutableStateOf("") }
    var error by remember { mutableStateOf("") }
    var attempt by remember { mutableIntStateOf(0) }
    LaunchedEffect(attempt) {
        url = ""
        error = ""
        try {
            val message = withContext(Dispatchers.IO) {
                val cm = context.getSystemService(ConnectivityManager::class.java)
                val addr = cm.getLinkProperties(cm.activeNetwork)?.linkAddresses
                    ?.map { it.address }?.filterIsInstance<Inet4Address>()?.firstOrNull { it.isSiteLocalAddress }
                    ?: throw ImportError("Connect your TV to your home network.")
                val session = Pairing(context.assets.open("phone.html").use { it.readBytes() },
                    context.assets.open("sjcl.js").use { it.readBytes() })
                session.receive(addr, { isActive }) { link ->
                    code = session.code
                    url = link
                }
            } ?: throw ImportError("Your code expired. Get a new one to continue.")
            val data = JSONObject(message)
            val source = when (data.getString("kind")) {
                "m" -> sourceUrl(data.getString("url"))
                "x" -> sourceUrl(data.getString("url"), data.getString("user"), data.getString("pass"))
                "d" -> null
                else -> throw IllegalArgumentException()
            }
            onReady(data.getString("profile").trim().take(24).ifEmpty { "Home" }, source)
        } catch (cancel: CancellationException) { throw cancel }
        catch (e: Exception) { error = (e as? ImportError)?.message ?: "Couldn’t pair. Check your network." }
    }
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f).padding(end = 24.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Heading("Scan to set up")
            Copy(error.ifEmpty { "Use your phone’s camera on the same trusted home Wi-Fi. Match the code before sending." })
            if (error.isEmpty()) {
                Text(code, color = Color.White, fontSize = 24.sp, letterSpacing = 5.sp)
                Copy("Valid for five minutes")
            } else Action("New code", first = true) { attempt++ }
            Action("Set up on TV", first = error.isEmpty(), click = manual)
        }
        if (url.isNotEmpty() && error.isEmpty()) {
            val side = with(LocalDensity.current) { 244.dp.roundToPx() }
            key(url, side) {
                val qr by produceState<androidx.compose.ui.graphics.ImageBitmap?>(null) {
                    value = withContext(Dispatchers.Default) {
                        val bits = QRCodeWriter().encode(url, BarcodeFormat.QR_CODE, side, side)
                        val pixels = IntArray(bits.width * bits.height) { i ->
                            if (bits[i % bits.width, i / bits.width]) android.graphics.Color.BLACK
                            else android.graphics.Color.WHITE
                        }
                        android.graphics.Bitmap.createBitmap(pixels, bits.width, bits.height,
                            android.graphics.Bitmap.Config.ARGB_8888).asImageBitmap()
                    }
                }
                Box(Modifier.size(244.dp).background(Color.White, RoundedCornerShape(16.dp))) {
                    qr?.let { Image(it, "Phone setup code", Modifier.fillMaxSize(), filterQuality = FilterQuality.None) }
                }
            }
        }
    }
}
