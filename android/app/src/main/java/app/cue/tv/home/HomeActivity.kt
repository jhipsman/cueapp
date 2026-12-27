package app.cue.tv.home

import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.launch
import app.cue.tv.CrashLog
import app.cue.tv.MainActivity
import app.cue.tv.PlayerActivity
import app.cue.tv.Server
import app.cue.tv.SetupActivity

// Cue on the TV: the app's own screens (Compose for TV), playing in
// PlayerActivity. What isn't native yet (the full Live TV guide, settings)
// opens in the web view (MainActivity), signed in and on the same profile.
class HomeActivity : ComponentActivity() {
    companion object {
        /** Set by the Home button service: back to the home screen. */
        const val GO_HOME = "app.cue.home.GO_HOME"
    }

    // Cue Home is the TV's home screen: pressing Home while it's open (or the
    // Home button service sending it) goes back to the home screen.
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (intent.getBooleanExtra(GO_HOME, false) || intent.hasCategory(Intent.CATEGORY_HOME)) HomeSignal.press()
    }

    override fun onDestroy() {
        FrameStats.untrack(this)
        if (isFinishing) app.cue.tv.ScreenLink.stop()
        app.cue.tv.ScreenLink.onPlay = null
        super.onDestroy()
    }

    private lateinit var api: CueApi
    private lateinit var playback: Playback

    private val player = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { res ->
        val d = res.data
        playback.ended(
            d?.getStringExtra(PlayerActivity.RESULT_REASON) ?: "back",
            d?.getLongExtra(PlayerActivity.RESULT_POSITION, 0L) ?: 0L,
            d?.getStringExtra(PlayerActivity.RESULT_MESSAGE) ?: "",
            d?.getStringExtra(PlayerActivity.RESULT_EPISODE) ?: "",
        )
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        CrashLog.install(this)
        Pictures.install(this)
        val server = Server.address(this)
        if (server == null) {
            startActivity(Intent(this, SetupActivity::class.java))
            finish()
            return
        }
        // A home screen has nowhere to go back to: Back on it does nothing
        // (the screens' own Back handlers come first).
        if (Flavor.launcher) onBackPressedDispatcher.addCallback(this, object : androidx.activity.OnBackPressedCallback(true) {
            override fun handleOnBackPressed() {}
        })
        api = CueApi(this, server)
        lifecycleScope.launch { CrashLog.sendSaved(this@HomeActivity, api) }
        playback = Playback(api, lifecycleScope, warm = { url, size, resuming -> app.cue.tv.StartCache.warm(this, url, size, resuming) }) { json ->
            player.launch(
                Intent(this, PlayerActivity::class.java)
                    .putExtra(PlayerActivity.EXTRA_JSON, json)
                    .putExtra(PlayerActivity.EXTRA_SERVER, server),
                // The player fades in, rather than the TV's own window switch.
                androidx.core.app.ActivityOptionsCompat.makeCustomAnimation(this, android.R.anim.fade_in, android.R.anim.fade_out),
            )
        }
        // Live TV reminders while Cue's screens are in front (the player
        // checks its own): one set to switch starts its channel, the others
        // say the show is on.
        lifecycleScope.launch {
            repeatOnLifecycle(androidx.lifecycle.Lifecycle.State.STARTED) {
                while (true) {
                    kotlinx.coroutines.delay(30_000)
                    val due = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) { app.cue.tv.LiveReminders.check(api.server, api.profileToken) } ?: continue
                    val ch = if (due.switch && due.started) runCatching { api.channels().channels.firstOrNull { it.id == due.channelId } }.getOrNull() else null
                    if (ch != null) {
                        android.widget.Toast.makeText(this@HomeActivity, "Switching to ${ch.name}: ${due.title}", android.widget.Toast.LENGTH_LONG).show()
                        playback.playLive(ch, listOf(ch))
                    } else {
                        android.widget.Toast.makeText(this@HomeActivity, app.cue.tv.LiveReminders.words(due), android.widget.Toast.LENGTH_LONG).show()
                    }
                }
            }
        }
        // Send to TV: a phone can see this TV and send it a title to play.
        app.cue.tv.ScreenLink.start(this, server) { api.profileToken }
        app.cue.tv.ScreenLink.onPlay = { t ->
            playback.playTitle(t.optString("kind"), t.optInt("tmdbId"), t.optInt("season"), t.optInt("episode"))
        }
        // How smoothly each screen draws on this TV, for Settings > Problems
        // on the server (FrameStats): counted while Cue is in front, sent on
        // leaving it and every ten minutes of use.
        FrameStats.track(this)
        setContent {
            CueRoot(
                api,
                playback,
                openWeb = { path ->
                    startActivity(
                        Intent(this, MainActivity::class.java)
                            .putExtra(MainActivity.EXTRA_PATH, path)
                            .putExtra(MainActivity.EXTRA_PROFILE, api.profileToken),
                    )
                },
                changeServer = {
                    startActivity(Intent(this, SetupActivity::class.java).putExtra(SetupActivity.EXTRA_ADDRESS, server))
                    finish()
                },
            )
        }
    }

    private val frameReports = object : Runnable {
        override fun run() {
            if (::api.isInitialized) FrameStats.send(api.server, api.profileToken)
            window.decorView.postDelayed(this, 10 * 60_000L)
        }
    }

    override fun onResume() {
        super.onResume()
        if (FrameStats.homeScreen.isNotEmpty()) FrameStats.screen = FrameStats.homeScreen // back from the player
        FrameStats.inFront(this, true)
        window.decorView.removeCallbacks(frameReports)
        window.decorView.postDelayed(frameReports, 10 * 60_000L)
    }

    override fun onPause() {
        FrameStats.inFront(this, false)
        window.decorView.removeCallbacks(frameReports)
        if (::api.isInitialized) FrameStats.send(api.server, api.profileToken)
        super.onPause()
    }
}
