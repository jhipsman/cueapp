package app.cue.tv

import android.content.Context
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createEmptyComposeRule
import androidx.lifecycle.Lifecycle
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import app.cue.tv.home.HomeActivity
import okhttp3.mockwebserver.MockWebServer
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

// Home stays open the whole time (Cue Home is the TV's home screen), so
// coming back to it, from the player or another app, it must ask again:
// something started meanwhile shows up in Continue watching.
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "w960dp-h540dp-land-television-xhdpi")
class HomeRefreshTest {
    @get:Rule val compose = createEmptyComposeRule()

    @Test
    fun somethingStartedShowsUpOnComingBack() {
        val server = MockWebServer(); val fake = FakeCue(); server.dispatcher = fake; server.start()
        fake.base = server.url("/").toString().trimEnd('/')
        val ctx: Context = ApplicationProvider.getApplicationContext()
        ctx.getSharedPreferences("cue", Context.MODE_PRIVATE).edit().clear().putString("server", fake.base)
            .putString("profileToken", "t").putInt("profileId", 1).putString("profileName", "Sam").putBoolean("tour.v1", true).commit()
        compose.mainClock.autoAdvance = false
        val sc = ActivityScenario.launch(HomeActivity::class.java)
        fun shows(t: String) = compose.onAllNodes(hasText(t, substring = true) or hasContentDescription(t, substring = true))
            .fetchSemanticsNodes().isNotEmpty()
        fun waitFor(t: String) {
            repeat(600) { if (shows(t)) return; Thread.sleep(50); compose.mainClock.advanceTimeBy(100) }
            throw AssertionError("never saw \"$t\"")
        }
        waitFor("Continue watching")
        check(!shows("Brand New Film")) { "shown before it was started" }

        // Watched something (the player is another activity), then back to Home.
        fake.startWatching("Brand New Film")
        sc.moveToState(Lifecycle.State.CREATED)
        sc.moveToState(Lifecycle.State.RESUMED)
        waitFor("Brand New Film")
        sc.close()
        server.shutdown()
    }
}
