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

// Your own collections and the finish-your-film tag, as pictures
// (app/build/screens/collections-*.png), against the stand-in server, the
// way ScreensTest does it.
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "w960dp-h540dp-land-television-xhdpi")
class CollectionsTest {
    @get:Rule
    val compose = createEmptyComposeRule()

    private lateinit var server: MockWebServer
    private lateinit var fake: FakeCue
    private lateinit var scenario: ActivityScenario<HomeActivity>
    private val ctx: Context get() = ApplicationProvider.getApplicationContext()
    private var n = 0

    @Before
    fun setUp() {
        server = MockWebServer()
        fake = FakeCue()
        server.dispatcher = fake
        server.start()
        fake.base = server.url("/").toString().trimEnd('/')
        ctx.getSharedPreferences("cue", Context.MODE_PRIVATE).edit().clear()
            .putString("server", server.url("/").toString().trimEnd('/'))
            .putString("profileToken", "test-profile").putInt("profileId", 1)
            .putString("profileName", "Sam").putString("profileAvatar", "teal")
            .putBoolean("tour.v1", true)
            .commit()
        File("build/screens").mkdirs()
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
                compose.onRoot().captureRoboImage("build/screens/never-saw-" + text.replace(Regex("[^A-Za-z0-9]+"), "-") + ".png")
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
                compose.onRoot().captureRoboImage("build/screens/not-focused-" + text.replace(Regex("[^A-Za-z0-9]+"), "-") + ".png")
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
        compose.onRoot().captureRoboImage("build/screens/collections-%02d-%s.png".format(n, name))
    }

    @Test
    fun collectionsAndFinishIt() {
        compose.mainClock.autoAdvance = false
        scenario = ActivityScenario.launch(HomeActivity::class.java)
        see("Continue watching")
        see("FINISH IT")
        see("48 min left")
        focusedOn("Play")
        press(KeyEvent.KEYCODE_DPAD_DOWN) // Continue watching
        press(KeyEvent.KEYCODE_DPAD_RIGHT) // the film you stopped
        shot("home-finish-it")

        // Its page: the collection button, two along from Play.
        press(KeyEvent.KEYCODE_DPAD_CENTER)
        see("Add to a collection")
        compose.mainClock.advanceTimeBy(800)
        focusedOn("Play")
        press(KeyEvent.KEYCODE_DPAD_RIGHT, 2)
        see("Add to a collection")
        press(KeyEvent.KEYCODE_DPAD_CENTER)
        see("New collection")
        see("Christmas films")
        shot("picker")
        press(KeyEvent.KEYCODE_DPAD_DOWN) // onto Christmas films
        focusedOn("Christmas films")
        press(KeyEvent.KEYCODE_DPAD_CENTER)
        val until = System.currentTimeMillis() + 5_000
        while (fake.asked.none { it == "PUT /api/watch/collections/1/titles/movie/105" } && System.currentTimeMillis() < until) {
            Thread.sleep(50); compose.mainClock.advanceTimeBy(100)
        }
        if (fake.asked.none { it == "PUT /api/watch/collections/1/titles/movie/105" }) throw AssertionError("not added: ${fake.asked.filter { "collections" in it }}")
        see("4 titles")
        shot("picker-added")
        press(KeyEvent.KEYCODE_BACK) // the panel
        compose.onNode(androidx.compose.ui.test.hasContentDescription("Add to a collection") and androidx.compose.ui.test.isFocused()).assertExists()
        press(KeyEvent.KEYCODE_BACK) // the page
        see("Continue watching")

        // Browse: Your collections, then one of them.
        press(KeyEvent.KEYCODE_BACK)
        focusedOn("Home")
        press(KeyEvent.KEYCODE_DPAD_DOWN, 4)
        see("Your collections")
        press(KeyEvent.KEYCODE_DPAD_RIGHT)
        focusedOn("Coming soon")
        press(KeyEvent.KEYCODE_DPAD_DOWN)
        focusedOn("Christmas films")
        shot("browse")
        press(KeyEvent.KEYCODE_DPAD_CENTER)
        see("Pin to the top of Home")
        focusedOn("Signal Fire") // its first title, as on Browse's other pages
        press(KeyEvent.KEYCODE_DPAD_UP)
        focusedOn("On Home")
        press(KeyEvent.KEYCODE_DPAD_RIGHT)
        press(KeyEvent.KEYCODE_DPAD_CENTER)
        see("Pinned to the top")
        shot("collection-page")
        if (fake.asked.none { it == "PUT /api/watch/collections/1" }) throw AssertionError("pin not sent")
    }
}
