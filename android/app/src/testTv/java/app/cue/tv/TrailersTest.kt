package app.cue.tv

import android.content.Context
import android.view.KeyEvent
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createEmptyComposeRule
import androidx.compose.ui.test.onRoot
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import app.cue.tv.home.TrailersActivity
import com.github.takahirom.roborazzi.captureRoboImage
import okhttp3.mockwebserver.MockWebServer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.io.File

// The trailer feed against the stand-in server: it opens on a mix, flips
// with Down, remembers where it was, and lists the mixes. (YouTube's player
// itself can't run here: these pictures show the title's still.)
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "w960dp-h540dp-land-television-xhdpi")
class TrailersTest {
    @get:Rule
    val compose = createEmptyComposeRule()

    private lateinit var server: MockWebServer
    private val ctx: Context get() = ApplicationProvider.getApplicationContext()

    @Before
    fun setUp() {
        server = MockWebServer()
        val fake = FakeCue()
        server.dispatcher = fake
        server.start()
        fake.base = server.url("/").toString().trimEnd('/')
        ctx.getSharedPreferences("cue", Context.MODE_PRIVATE).edit().clear()
            .putString("server", server.url("/").toString().trimEnd('/'))
            .putString("profileToken", "test-profile").putInt("profileId", 1)
            .putBoolean("lightMode", false)
            .commit()
        ctx.getSharedPreferences("trailers", Context.MODE_PRIVATE).edit().clear().commit()
        app.cue.tv.home.LightMode.set(ctx, false)
        File("build/screens").mkdirs()
    }

    @After
    fun tearDown() {
        server.shutdown()
    }

    private fun see(text: String) {
        val until = System.currentTimeMillis() + 15_000
        while (compose.onAllNodes(hasText(text, substring = true)).fetchSemanticsNodes().isEmpty()) {
            if (System.currentTimeMillis() > until) {
                compose.onRoot().captureRoboImage("build/screens/never-saw-" + text.replace(Regex("[^A-Za-z0-9]+"), "-") + ".png")
                throw AssertionError("never saw \"$text\"")
            }
            Thread.sleep(50)
            compose.mainClock.advanceTimeBy(100)
        }
    }

    @Test
    fun feed() {
        compose.mainClock.autoAdvance = false
        val scenario = ActivityScenario.launch(TrailersActivity::class.java)
        fun press(code: Int) {
            scenario.onActivity { a ->
                a.dispatchKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, code))
                a.dispatchKeyEvent(KeyEvent(KeyEvent.ACTION_UP, code))
            }
            compose.mainClock.advanceTimeBy(400)
        }
        see("1 of 8")
        see("Watch")
        compose.mainClock.advanceTimeBy(1200)
        compose.onRoot().captureRoboImage("build/screens/trailers-feed.png")

        press(KeyEvent.KEYCODE_DPAD_DOWN)
        see("2 of 8")
        val saved = ctx.getSharedPreferences("trailers", Context.MODE_PRIVATE)
        assertEquals("for-you", saved.getString("mix", null))
        assertEquals(true, saved.getString("at-for-you", null)?.isNotEmpty())

        // The mixes, from the Mix button (Right past Watch, My List, Not interested).
        repeat(3) { press(KeyEvent.KEYCODE_DPAD_RIGHT) }
        press(KeyEvent.KEYCODE_DPAD_CENTER)
        see("Mixes")
        compose.mainClock.advanceTimeBy(600)
        compose.onRoot().captureRoboImage("build/screens/trailers-mixes.png")
    }
}
