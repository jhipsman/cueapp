package app.cue.tv

import android.content.Context
import android.view.KeyEvent
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createEmptyComposeRule
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performTextClearance
import androidx.compose.ui.test.performTextInput
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import app.cue.tv.home.HomeActivity
import com.github.takahirom.roborazzi.captureRoboImage
import okhttp3.mockwebserver.MockWebServer
import org.junit.After
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.io.File

// Every main screen of the TV app as a picture, taken on the build machine:
// Robolectric runs the real app (drawing with Android's own graphics) against
// the stand-in server the emulator walk-through uses, the remote's keys move
// through it, and each screen is saved to app/build/screens-home at a 1080p TV's
// size. For looking at the screens without a TV; the walk-through on the
// emulator (app/src/androidTest) is what tests the remote end to end.
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "w960dp-h540dp-land-television-xhdpi")
class HomeScreensTest {
    @get:Rule
    val compose = createEmptyComposeRule()

    private lateinit var server: MockWebServer
    private lateinit var scenario: ActivityScenario<HomeActivity>
    private val ctx: Context get() = ApplicationProvider.getApplicationContext()
    private var n = 0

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
            .putString("profileName", "Sam").putString("profileAvatar", "teal")
            .putBoolean("tour.v1", true)
            .commit()
        File("build/screens-home").mkdirs()
        // A few apps on the TV, for the Apps row.
        val pm = org.robolectric.Shadows.shadowOf(ctx.packageManager)
        for ((pkg, label) in listOf("com.netflix.ninja" to "Netflix", "com.google.android.youtube.tv" to "YouTube", "com.plexapp.android" to "Plex", "com.example.weather" to "Weather")) {
            val ri = android.content.pm.ResolveInfo().apply {
                activityInfo = android.content.pm.ActivityInfo().apply {
                    packageName = pkg
                    name = "$pkg.Main"
                    nonLocalizedLabel = label
                    applicationInfo = android.content.pm.ApplicationInfo().apply { packageName = pkg }
                }
                nonLocalizedLabel = label
            }
            pm.addResolveInfoForIntent(android.content.Intent(android.content.Intent.ACTION_MAIN).addCategory(android.content.Intent.CATEGORY_LEANBACK_LAUNCHER), ri)
        }
        app.cue.tv.home.TvApps.refresh()
    }

    @After
    fun tearDown() {
        runCatching { scenario.close() }
        server.shutdown()
    }

    // The clock moves only when told: some screens never stop moving (Live
    // TV's Featured games turn over every few seconds), so waiting for
    // them to be still would wait forever.
    private fun see(text: String) {
        val until = System.currentTimeMillis() + 15_000
        // Its words, or an icon button's name.
        val node = hasText(text, substring = true) or androidx.compose.ui.test.hasContentDescription(text, substring = true)
        while (compose.onAllNodes(node).fetchSemanticsNodes().isEmpty()) {
            if (System.currentTimeMillis() > until) {
                compose.onRoot().captureRoboImage("build/screens-home/never-saw-" + text.replace(Regex("[^A-Za-z0-9]+"), "-") + ".png")
                // Where it got to, and the words showing instead.
                val words = compose.onAllNodes(hasText("", substring = true), useUnmergedTree = true).fetchSemanticsNodes()
                    .flatMap { node -> val key = androidx.compose.ui.semantics.SemanticsProperties.Text; if (key in node.config) node.config[key].map { t -> t.text } else emptyList() }
                    .distinct().take(30)
                throw AssertionError("never saw \"$text\" (after shot $n). On screen: $words")
            }
            Thread.sleep(50) // the stand-in server answers on its own thread
            compose.mainClock.advanceTimeBy(100)
        }
    }

    private fun press(code: Int, times: Int = 1) = repeat(times) {
        scenario.onActivity { a ->
            a.dispatchKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, code))
        }
        // A real remote holds OK across frames, including the pressed state.
        if (code == KeyEvent.KEYCODE_DPAD_CENTER) compose.mainClock.advanceTimeBy(64)
        scenario.onActivity { a ->
            a.dispatchKeyEvent(KeyEvent(KeyEvent.ACTION_UP, code))
        }
        compose.mainClock.advanceTimeBy(400)
    }

    // Waits for the highlight to be on something with this text.
    private fun focusedOn(text: String) {
        val until = System.currentTimeMillis() + 5_000
        val node = androidx.compose.ui.test.hasText(text, substring = true) and androidx.compose.ui.test.isFocused()
        val inside = node or androidx.compose.ui.test.hasAnyDescendant(node) or
            (androidx.compose.ui.test.isFocused() and androidx.compose.ui.test.hasAnyDescendant(androidx.compose.ui.test.hasText(text, substring = true)))
        while (compose.onAllNodes(inside, useUnmergedTree = true).fetchSemanticsNodes().isEmpty()) {
            if (System.currentTimeMillis() > until) {
                compose.onRoot().captureRoboImage("build/screens-home/not-focused-" + text.replace(Regex("[^A-Za-z0-9]+"), "-") + ".png")
                val focused = compose.onAllNodes(androidx.compose.ui.test.isFocused(), useUnmergedTree = true).fetchSemanticsNodes()
                throw AssertionError("the highlight isn't on \"$text\"; focused: ${focused.map { it.config }}")
            }
            Thread.sleep(50)
            compose.mainClock.advanceTimeBy(100)
        }
    }

    private fun shot(name: String) {
        compose.mainClock.advanceTimeBy(900) // let it settle
        n++
        compose.onRoot().captureRoboImage("build/screens-home/%02d-%s.png".format(n, name))
    }

    @Test
    fun screens() {
        compose.mainClock.autoAdvance = false
        scenario = ActivityScenario.launch(HomeActivity::class.java)
        see("Continue watching")
        shot("home")
        // Down Cue Home: Live TV, the services, the apps.
        press(KeyEvent.KEYCODE_DPAD_DOWN, 3)
        see("Apps")
        shot("home-lower")
        press(KeyEvent.KEYCODE_DPAD_UP, 3)
        press(KeyEvent.KEYCODE_DPAD_LEFT, 3)
        see("Browse")
        shot("side-menu")
        for ((place, marker) in listOf("movies" to "Top 10 on Netflix", "shows" to "Series", "live-tv" to "Late Night Live", "browse" to "Streaming services")) {
            press(KeyEvent.KEYCODE_DPAD_DOWN)
            see(marker)
            shot(place)
        }
        // Live TV with the highlight in the guide, the menu closed: past the
        // game on now and the topics, onto the second channel.
        press(KeyEvent.KEYCODE_DPAD_UP)
        see("Late Night Live")
        press(KeyEvent.KEYCODE_DPAD_RIGHT)
        see("Bills")
        press(KeyEvent.KEYCODE_DPAD_DOWN, 3)
        shot("live-tv-channels")
        press(KeyEvent.KEYCODE_BACK)
        press(KeyEvent.KEYCODE_DPAD_UP, 4)
        see("Search from your phone")
        shot("search")
        // A search that describes something: its answers as rows.
        compose.onNode(androidx.compose.ui.test.hasSetTextAction()).performTextInput("comedy")
        see("With Ana Reyes")
        shot("search-results")
        compose.onNode(androidx.compose.ui.test.hasSetTextAction()).performTextClearance()
        see("Search from your phone")
        press(KeyEvent.KEYCODE_BACK) // the keyboard
        // Ask Cue, from its button on Search.
        press(KeyEvent.KEYCODE_DPAD_RIGHT) // onto Ask Cue
        // Wait for the rail to hand off focus before sending OK.
        focusedOn("Ask Cue")
        compose.mainClock.advanceTimeBy(160)
        press(KeyEvent.KEYCODE_DPAD_CENTER)
        see("Something funny for tonight")
        focusedOn("Something funny for tonight")
        shot("ask-cue")
        press(KeyEvent.KEYCODE_DPAD_CENTER)
        see("easy laughs")
        shot("ask-cue-answer")
        // A title, from Home's first row.
        press(KeyEvent.KEYCODE_BACK) // Ask Cue to Search
        see("Search from your phone")
        // The highlight back on Ask Cue's button (as on the emulator walk-through).
        focusedOn("Ask Cue")
        press(KeyEvent.KEYCODE_BACK) // to the menu
        press(KeyEvent.KEYCODE_BACK) // Home
        see("Continue watching")
        press(KeyEvent.KEYCODE_DPAD_RIGHT) // into Home: its first card
        press(KeyEvent.KEYCODE_DPAD_CENTER)
        see("Add to My List")
        shot("title")
        // Down to More Like This, into one of them, and Back: the title
        // before, its name in view at the top again.
        repeat(8) {
            if (compose.onAllNodes(hasText("More Like This")).fetchSemanticsNodes().isEmpty()) press(KeyEvent.KEYCODE_DPAD_DOWN)
        }
        see("More Like This")
        press(KeyEvent.KEYCODE_DPAD_DOWN)
        shot("more-like-this")
        press(KeyEvent.KEYCODE_DPAD_CENTER)
        compose.mainClock.advanceTimeBy(1500)
        shot("from-more-like-this")
        press(KeyEvent.KEYCODE_BACK)
        see("Paper Moons")
        repeat(10) { press(KeyEvent.KEYCODE_DPAD_UP) }
        see("Add to My List")
        shot("back-to-the-title")
    }
}
