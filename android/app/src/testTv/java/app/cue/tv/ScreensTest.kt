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
// through it, and each screen is saved to app/build/screens at a 1080p TV's
// size. For looking at the screens without a TV; the walk-through on the
// emulator (app/src/androidTest) is what tests the remote end to end.
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "w960dp-h540dp-land-television-xhdpi")
class ScreensTest {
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
        compose.onRoot().captureRoboImage("build/screens/%02d-%s.png".format(n, name))
    }

    @Test
    fun browseBackReturnsToCardThenServiceTileBeforeRail() {
        compose.mainClock.autoAdvance = false
        scenario = ActivityScenario.launch(HomeActivity::class.java)
        see("Continue watching")
        focusedOn("Play")
        press(KeyEvent.KEYCODE_BACK)
        focusedOn("Home")
        press(KeyEvent.KEYCODE_DPAD_DOWN, 4)
        see("Streaming services")
        press(KeyEvent.KEYCODE_DPAD_RIGHT)
        focusedOn("Coming soon")
        press(KeyEvent.KEYCODE_DPAD_DOWN) // past Your collections
        focusedOn("Christmas films")
        press(KeyEvent.KEYCODE_DPAD_DOWN)
        focusedOn("Netflix")
        press(KeyEvent.KEYCODE_DPAD_RIGHT)
        focusedOn("Prime Video")
        press(KeyEvent.KEYCODE_DPAD_CENTER)
        // FakeCue serves the same shelves for every service.
        see("Netflix originals")
        focusedOn("Paper Moons")
        // Move beyond the initial viewport before opening the title.
        press(KeyEvent.KEYCODE_DPAD_RIGHT, 8)
        focusedOn("Orbit")
        press(KeyEvent.KEYCODE_DPAD_CENTER)
        see("Add to My List")
        compose.mainClock.advanceTimeBy(800)
        press(KeyEvent.KEYCODE_BACK)
        see("Netflix originals")
        focusedOn("Orbit")
        press(KeyEvent.KEYCODE_BACK)
        see("Streaming services")
        focusedOn("Prime Video")
        press(KeyEvent.KEYCODE_BACK)
        focusedOn("Browse")
        press(KeyEvent.KEYCODE_BACK)
        focusedOn("Home")
    }

    // A film in a series: which part, how many were seen, Continue to the
    // right film, and the series' films with a tick on the ones seen.
    @Test
    fun filmSeriesProgress() {
        compose.mainClock.autoAdvance = false
        scenario = ActivityScenario.launch(HomeActivity::class.java)
        see("Continue watching")
        focusedOn("Play")
        press(KeyEvent.KEYCODE_BACK)
        focusedOn("Home")
        press(KeyEvent.KEYCODE_DPAD_DOWN, 4)
        see("Streaming services")
        press(KeyEvent.KEYCODE_DPAD_RIGHT)
        focusedOn("Coming soon")
        press(KeyEvent.KEYCODE_DPAD_DOWN) // Your collections
        focusedOn("Christmas films")
        press(KeyEvent.KEYCODE_DPAD_DOWN)
        focusedOn("Netflix")
        press(KeyEvent.KEYCODE_DPAD_RIGHT)
        focusedOn("Prime Video")
        press(KeyEvent.KEYCODE_DPAD_CENTER)
        focusedOn("Paper Moons") // a film: Part 2 of the stand-in series
        press(KeyEvent.KEYCODE_DPAD_CENTER)
        see("Part 2 of 5 · 3 watched")
        see("Continue with Part 4")
        shot("film-series-title")
        press(KeyEvent.KEYCODE_DPAD_UP)
        focusedOn("Continue with Part 4")
        press(KeyEvent.KEYCODE_DPAD_DOWN, 3) // the buttons, the cast, the series
        see("✓ WATCHED")
        shot("film-series-row")
    }

    // A cast member's page: awards, every role by year, and the In Cue filter.
    @Test
    fun actorPage() {
        compose.mainClock.autoAdvance = false
        scenario = ActivityScenario.launch(HomeActivity::class.java)
        see("Continue watching")
        focusedOn("Play")
        press(KeyEvent.KEYCODE_DPAD_DOWN) // Continue watching's show
        press(KeyEvent.KEYCODE_DPAD_CENTER)
        see("Add to My List")
        compose.mainClock.advanceTimeBy(800)
        // Down to the cast: the seasons, the episodes (once they've come),
        // then Ana Reyes, pressing again until the highlight is on her.
        val onAna = androidx.compose.ui.test.hasContentDescription("Ana Reyes", substring = true) and androidx.compose.ui.test.isFocused()
        val until = System.currentTimeMillis() + 10_000
        while (compose.onAllNodes(onAna, useUnmergedTree = true).fetchSemanticsNodes().isEmpty()) {
            if (System.currentTimeMillis() > until) {
                compose.onRoot().captureRoboImage("build/screens/not-focused-Ana-Reyes.png")
                throw AssertionError("the highlight never reached Ana Reyes in the cast")
            }
            press(KeyEvent.KEYCODE_DPAD_DOWN)
            compose.mainClock.advanceTimeBy(300)
        }
        press(KeyEvent.KEYCODE_DPAD_CENTER)
        see("Won 1 BAFTA")
        see("In Cue · 3")
        shot("actor-page")
        press(KeyEvent.KEYCODE_DPAD_DOWN, 4) // awards, known for, coming, 2024
        see("Captain Rhee")
        shot("actor-roles")
        press(KeyEvent.KEYCODE_DPAD_UP, 6)
        focusedOn("In Cue · 3")
        press(KeyEvent.KEYCODE_DPAD_CENTER)
        see("2021")
        shot("actor-in-cue")
    }

    // A show's episodes not out yet: their day, and OK is Notify me (not Play).
    @Test
    fun episodesNotOutYetOfferNotifyMe() {
        compose.mainClock.autoAdvance = false
        scenario = ActivityScenario.launch(HomeActivity::class.java)
        see("Continue watching")
        focusedOn("Play")
        press(KeyEvent.KEYCODE_DPAD_DOWN) // Continue watching's show
        press(KeyEvent.KEYCODE_DPAD_CENTER)
        see("Next: S01E05 · The Long Night · Coming Friday")
        shot("title-next-episode")
        // Down to the episodes, then along to episode 6.
        press(KeyEvent.KEYCODE_DPAD_DOWN, 2) // the seasons, then the episodes
        press(KeyEvent.KEYCODE_DPAD_RIGHT, 5)
        see("COMING JAN 9")
        see("OK: notify me when it's ready")
        shot("episodes-not-out-yet")
        press(KeyEvent.KEYCODE_DPAD_CENTER)
        see("We'll tell you when it's ready · OK to stop")
        val until = System.currentTimeMillis() + 5_000
        while (fake.asked.none { it == "PUT /api/watch/notify/tv/101/1/6" } && System.currentTimeMillis() < until) {
            Thread.sleep(50); compose.mainClock.advanceTimeBy(100)
        }
        if (fake.asked.none { it == "PUT /api/watch/notify/tv/101/1/6" }) throw AssertionError("Notify me not sent: ${fake.asked.filter { "notify" in it || "play" in it }}")
        if (fake.asked.any { it.contains("/api/play/") && it.endsWith("/1/6") }) throw AssertionError("an episode not out yet was played")
        shot("episode-notify-on")
    }

    @Test
    fun backOnRailGoesHomeEvenWhenAskCueIsStillVisible() {
        compose.mainClock.autoAdvance = false
        scenario = ActivityScenario.launch(HomeActivity::class.java)
        see("Continue watching")
        focusedOn("Play")
        press(KeyEvent.KEYCODE_BACK)
        focusedOn("Home")
        press(KeyEvent.KEYCODE_SEARCH)
        see("Search from your phone")
        focusedOn("Search")
        press(KeyEvent.KEYCODE_DPAD_RIGHT)
        focusedOn("Ask Cue")
        press(KeyEvent.KEYCODE_DPAD_CENTER)
        focusedOn("Something funny for tonight")
        press(KeyEvent.KEYCODE_BACK)
        focusedOn("Ask Cue")
        // Re-open straight away. Once the suggestion has focus the
        // viewer must be able to move straight back to the rail.
        press(KeyEvent.KEYCODE_DPAD_CENTER)
        focusedOn("Something funny for tonight")
        press(KeyEvent.KEYCODE_DPAD_LEFT)
        focusedOn("Search")
        press(KeyEvent.KEYCODE_BACK)
        focusedOn("Home")
        see("Continue watching")
    }

    // Each guide row reads out as one, with the guide's shows once they
    // arrive (not only what the channel list says is on): a screen reader,
    // and the nightly walk on the emulator, see the row change.
    @Test
    fun guideRowsReadOutTheirShows() {
        compose.mainClock.autoAdvance = false
        scenario = ActivityScenario.launch(HomeActivity::class.java)
        see("Continue watching")
        press(KeyEvent.KEYCODE_DPAD_LEFT, 3)
        see("Browse")
        press(KeyEvent.KEYCODE_DPAD_DOWN, 3)
        see("2 World News: The World Tonight, then The Week Ahead")
        see("1 News 24: Evening Report, then Late Night Live")
    }

    // Home's quick tiles, each page in its own colour.
    @Test
    fun homeTiles() {
        compose.mainClock.autoAdvance = false
        scenario = ActivityScenario.launch(HomeActivity::class.java)
        see("Continue watching")
        focusedOn("Play")
        press(KeyEvent.KEYCODE_DPAD_DOWN, 2)
        see("Browse movies")
        compose.mainClock.advanceTimeBy(800)
        compose.onRoot().captureRoboImage("build/screens/home-tiles.png")
    }

    @Test
    fun screens() {
        compose.mainClock.autoAdvance = false
        scenario = ActivityScenario.launch(HomeActivity::class.java)
        see("Continue watching")
        shot("home")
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
        shot("live-tv-lists")
        press(KeyEvent.KEYCODE_DPAD_RIGHT) // from the lists into the guide
        shot("live-tv-channels")
        press(KeyEvent.KEYCODE_BACK)
        press(KeyEvent.KEYCODE_DPAD_UP, 4)
        see("Search from your phone")
        // Before anything's typed: picks for the profile, and the genres as tiles.
        see("Recommended for you")
        see("Browse by genre")
        see("Documentary")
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
        press(KeyEvent.KEYCODE_DPAD_RIGHT) // into Home: the featured title's Play
        press(KeyEvent.KEYCODE_DPAD_DOWN) // its first card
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
