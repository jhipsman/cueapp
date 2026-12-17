package app.cue.tv

import android.animation.ValueAnimator
import android.content.Context
import android.os.Handler
import android.view.KeyEvent
import android.view.View
import android.widget.ImageView
import androidx.media3.common.Player

// Reapply the session to every player instance, including the replacement
// created when a receiver rejects the audio format.
internal fun Player.bindPlaybackSession(
    live: Boolean,
    catchup: Boolean,
    listenOnPhone: Boolean,
    screen: Player.Listener,
    party: Player.Listener,
) {
    if (listenOnPhone) volume = 0f
    if (!live) addListener(screen)
    if (!live && !catchup) addListener(party)
}

// The receiver may send a separate Play or Pause, even while buffering.
// Only the combined button toggles. An idle player needs Play to retry.
internal fun mediaKeyWantsPlay(key: Int, playWhenReady: Boolean, state: Int): Boolean? = when (key) {
    KeyEvent.KEYCODE_MEDIA_PLAY -> true
    KeyEvent.KEYCODE_MEDIA_PAUSE -> false
    KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE -> !playWhenReady || state == Player.STATE_IDLE
    else -> null
}

// The thumbnail endpoint works in ten-second steps. Collapse fast repeats
// before asking the server to extract a video frame.
internal class SeekPreviews(private val main: Handler, private val load: (Long) -> Unit) {
    private var wanted = -1L
    private val request = Runnable { load(wanted) }

    fun showAt(positionMs: Long) {
        val bucket = positionMs / 10_000 * 10
        if (bucket == wanted) return
        wanted = bucket
        main.removeCallbacks(request)
        main.postDelayed(request, 75)
    }

    fun clear() {
        wanted = -1L
        main.removeCallbacks(request)
    }
}

// Hiding a view does not stop a ValueAnimator. A running pulse schedules
// frames and holds on to the whole player, even after leaving the screen.
internal class LoadingMark(context: Context) {
    val view = ImageView(context).apply {
        setImageResource(R.drawable.ic_cue_mark)
        visibility = View.GONE
    }
    private val pulse = ValueAnimator.ofFloat(0f, 1f).apply {
        duration = 900
        repeatMode = ValueAnimator.REVERSE
        repeatCount = ValueAnimator.INFINITE
        interpolator = android.view.animation.AccelerateDecelerateInterpolator()
        addUpdateListener { a ->
            val t = a.animatedValue as Float
            view.alpha = 0.55f + 0.45f * t
            view.scaleX = 0.92f + 0.12f * t
            view.scaleY = 0.92f + 0.12f * t
        }
    }
    val animating get() = pulse.isStarted

    fun show(visible: Boolean) {
        view.visibility = if (visible) View.VISIBLE else View.GONE
        if (visible && !animating) pulse.start()
        if (!visible && animating) pulse.cancel()
    }
}
