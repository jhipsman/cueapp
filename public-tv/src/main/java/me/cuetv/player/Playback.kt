package me.cuetv.player

import android.net.Uri
import android.view.KeyEvent
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.media3.common.*
import androidx.media3.common.util.Util
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.ResolvingDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.ui.PlayerView
import java.io.IOException
import java.net.URI
import java.net.URISyntaxException
import kotlinx.coroutines.*

private val demoClips = setOf("asset:///test.mp4", "asset:///lagoon.mp4", "asset:///bloom.mp4",
    "asset:///flare.mp4", "asset:///ribbon.mp4")

internal fun allowedMediaRequest(url: String, demo: Boolean): Boolean {
    if (demo) return url in demoClips
    val uri = try { URI(url) } catch (_: URISyntaxException) { return false }
    return uri.scheme.equals("https", true) && uri.host != null && uri.userInfo == null &&
        (uri.port == -1 || uri.port in 1..65535)
}

// Match the factory's own URI inference. Missing optional modules throw
// synchronously in setMediaItem, before a Player.Listener can report an error.
@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
internal fun supportedMediaType(url: String): Boolean = when (Util.inferContentType(Uri.parse(url))) {
    C.CONTENT_TYPE_HLS, C.CONTENT_TYPE_OTHER -> true
    else -> false
}

/** Keep a single decoder and surface through channel changes. A listener and
 * its retry task belong only to the current media item. */
@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
@Composable
internal fun Playback(channel: Channel, demo: Boolean, bufferTarget: Int?, prefs: android.content.SharedPreferences,
                      active: (ExoPlayer?) -> Unit,
                      switch: (Int) -> Unit, close: () -> Unit) {
    val context = LocalContext.current
    val player = remember(demo) {
        val upstream: DataSource.Factory = if (demo) DefaultDataSource.Factory(context)
            else DefaultHttpDataSource.Factory().setAllowCrossProtocolRedirects(false)
        // A manifest can reference additional playlists, encryption keys and segments.
        val checked = ResolvingDataSource.Factory(upstream) { spec ->
            if (!allowedMediaRequest(spec.uri.toString(), demo)) throw IOException("Invalid media address")
            spec
        }
        ExoPlayer.Builder(context).apply {
            setMediaSourceFactory(DefaultMediaSourceFactory(checked))
            if (bufferTarget != null) {
                // Keep Media3's time thresholds, but allow high-bitrate streams
                // to start once the smaller allocator target has been reached.
                setLoadControl(DefaultLoadControl.Builder()
                    .setTargetBufferBytes(bufferTarget)
                    .setPrioritizeTimeOverSizeThresholds(false)
                    .build())
            }
        }.build()
    }
    val scope = rememberCoroutineScope()
    val recovery = remember(channel) { StreamRecovery() }
    var failure by remember(channel) { mutableStateOf<String?>(null) }
    var waiting by remember(channel) { mutableStateOf(false) }
    val item = if (channel.videoId == null) "channel" else "video"
    val supported = remember(channel, demo) {
        allowedMediaRequest(channel.url, demo) && supportedMediaType(channel.url)
    }
    val key = remember(channel) { channel.favoriteKey() }

    fun checkpoint() {
        if (demo || player.currentMediaItem?.mediaId != key || !player.isCurrentMediaItemSeekable ||
            player.isCurrentMediaItemLive || player.duration < 60_000L) return
        val pos = player.currentPosition
        if (resumable(false, player.duration, pos)) {
            prefs.edit().putString("lastVideo", key).putLong("lastPosition", pos).apply()
        } else if (prefs.getString("lastVideo", null) == key && pos >= player.duration - 15_000) {
            prefs.edit().remove("lastVideo").remove("lastPosition").apply()
        }
    }

    DisposableEffect(player) {
        active(player)
        onDispose { active(null); player.release() }
    }
    DisposableEffect(channel, player) {
        if (!supported) {
            player.stop()
            player.clearMediaItems()
            return@DisposableEffect onDispose {}
        }
        var retry: Job? = null
        var restore = !demo && prefs.getString("lastVideo", null) == key
        val listener = object : Player.Listener {
            override fun onPlaybackStateChanged(state: Int) {
                if (state == Player.STATE_READY && restore) {
                    restore = false
                    val pos = prefs.getLong("lastPosition", 0)
                    if (player.isCurrentMediaItemSeekable && resumable(player.isCurrentMediaItemLive, player.duration, pos))
                        player.seekTo(pos)
                }
                if (state == Player.STATE_ENDED) checkpoint()
            }

            override fun onIsPlayingChanged(isPlaying: Boolean) {
                if (!isPlaying && !restore) checkpoint()
            }

            override fun onPlayerError(error: PlaybackException) {
                retry?.cancel()
                val http = (error.cause as? HttpDataSource.InvalidResponseCodeException)?.responseCode
                val behind = error.errorCode == PlaybackException.ERROR_CODE_BEHIND_LIVE_WINDOW
                val live = player.isCurrentMediaItemLive || behind
                val wait = recovery.delayMs(error.errorCode, http, live, android.os.SystemClock.elapsedRealtime())
                if (wait == null || !player.playWhenReady) {
                    waiting = false
                    failure = when (http) {
                        401, 403 -> "Your provider denied access to this $item"
                        404, 410 -> "This $item is unavailable"
                        else -> "Unable to play this $item"
                    }
                    return
                }
                waiting = true
                retry = scope.launch {
                    delay(wait)
                    waiting = false
                    if (player.playerError !== error || player.currentMediaItem?.mediaId != key) return@launch
                    if (!player.playWhenReady) {
                        failure = "Playback interrupted"
                        return@launch
                    }
                    if (live) player.seekToDefaultPosition()
                    player.prepare()
                }
            }
        }
        player.setMediaItem(MediaItem.Builder().setMediaId(key).setUri(channel.url).build())
        player.repeatMode = if (demo) Player.REPEAT_MODE_ONE else Player.REPEAT_MODE_OFF
        player.addListener(listener)
        player.prepare()
        player.playWhenReady = (context as? MainActivity)?.stopped != true
        onDispose {
            retry?.cancel()
            player.removeListener(listener)
            if (!restore) checkpoint()
        }
    }
    LaunchedEffect(channel) {
        if (!demo && supported) while (isActive) {
            delay(20_000)
            if (player.isPlaying) checkpoint()
        }
    }
    Box(Modifier.fillMaxSize().background(Color.Black).onPreviewKeyEvent {
        val event = it.nativeKeyEvent
        val step = when (event.keyCode) {
            KeyEvent.KEYCODE_CHANNEL_UP, KeyEvent.KEYCODE_MEDIA_NEXT -> 1
            KeyEvent.KEYCODE_CHANNEL_DOWN, KeyEvent.KEYCODE_MEDIA_PREVIOUS -> -1
            else -> return@onPreviewKeyEvent false
        }
        if (event.action == KeyEvent.ACTION_DOWN && event.repeatCount == 0) switch(step)
        true
    }, contentAlignment = Alignment.Center) {
        if (!supported || failure != null) Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Heading(failure ?: "Unsupported $item format")
            if (supported) Action("Try again", first = true) {
                recovery.reset()
                failure = null
                if (player.isCurrentMediaItemLive) player.seekToDefaultPosition()
                player.prepare()
                player.play()
            }
            Action("Go back", first = !supported) { close() }
        } else AndroidView(factory = { ctx ->
            PlayerView(ctx).apply {
                this.player = player
                setShowBuffering(PlayerView.SHOW_BUFFERING_WHEN_PLAYING)
                requestFocus()
            }
        }, modifier = Modifier.fillMaxSize(), onReset = null, onRelease = { it.player = null })
        if (waiting) Copy("Reconnecting…")
    }
}
