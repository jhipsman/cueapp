package app.cue.tv

import android.content.Context
import android.content.Intent
import android.view.KeyEvent
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createEmptyComposeRule
import androidx.compose.ui.test.onRoot
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import app.cue.tv.home.PlannerActivity
import com.github.takahirom.roborazzi.captureRoboImage
import okhttp3.mockwebserver.MockWebServer
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.io.File

// The Planner and Multiview as pictures (app/build/screens), against the
// stand-in server, like ScreensTest.
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "w960dp-h540dp-land-television-xhdpi")
class PlannerMultiviewTest {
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
        ctx.getSharedPreferences("multiview", Context.MODE_PRIVATE).edit().clear().commit()
        // Light mode off (it's remembered for the whole run: another test may
        // have worked it out as on), so Multiview may show more than two.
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
    fun planner() {
        compose.mainClock.autoAdvance = false
        val scenario = ActivityScenario.launch(PlannerActivity::class.java)
        fun press(code: Int) {
            scenario.onActivity { a ->
                a.dispatchKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, code))
                a.dispatchKeyEvent(KeyEvent(KeyEvent.ACTION_UP, code))
            }
            compose.mainClock.advanceTimeBy(400)
        }
        see("Bills at Chiefs")
        see("overlap")
        compose.mainClock.advanceTimeBy(900)
        compose.onRoot().captureRoboImage("build/screens/planner-coming-up.png")
        // The highlight starts on the first line (the reminder); down to the
        // game, OK: what can be done with it.
        press(KeyEvent.KEYCODE_DPAD_DOWN)
        press(KeyEvent.KEYCODE_DPAD_CENTER)
        see("Record every episode")
        compose.mainClock.advanceTimeBy(900)
        compose.onRoot().captureRoboImage("build/screens/planner-actions.png")
        press(KeyEvent.KEYCODE_BACK)
        scenario.close()
    }

    @Test
    fun multiviewNine() {
        val channels = JSONArray()
        for (i in 0 until 9) channels.put(JSONObject().put("id", "c$i").put("num", "${i + 1}").put("name", "Channel ${i + 1}").put("now", "Show ${i + 1}"))
        val scene = JSONObject().put("name", "Test").put("layout", "nine")
            .put("slots", JSONArray().apply { for (i in 0 until 9) put("c$i") }).put("heard", 4).put("locked", true)
        val intent = Intent(ctx, MultiviewActivity::class.java)
            .putExtra(MultiviewActivity.EXTRA_SERVER, server.url("/").toString().trimEnd('/'))
            .putExtra(MultiviewActivity.EXTRA_JSON, JSONObject().put("token", "t").put("channels", channels).put("scene", scene).toString())
        val scenario = ActivityScenario.launch<MultiviewActivity>(intent)
        shadowOf(android.os.Looper.getMainLooper()).idleFor(java.time.Duration.ofSeconds(2))
        scenario.onActivity { a ->
            val v = a.window.decorView
            v.captureRoboImage("build/screens/multiview-nine.png")
        }
        // Leaving keeps it as the last Multiview.
        scenario.moveToState(androidx.lifecycle.Lifecycle.State.CREATED)
        val last = Scenes.last(ctx)
        assertEquals("nine", last?.optString("layout"))
        assertEquals(9, last?.optJSONArray("slots")?.length())
        assertEquals(true, last?.optBoolean("locked"))
        scenario.close()
    }

    @Test
    fun multiviewBigThree() {
        val channels = JSONArray()
        for (i in 0 until 6) channels.put(JSONObject().put("id", "c$i").put("num", "${i + 1}").put("name", "Channel ${i + 1}").put("now", "Show ${i + 1}"))
        val scene = JSONObject().put("name", "Test").put("layout", "big3").put("slots", JSONArray().put("c0").put("c1").put("c2").put("c3"))
        val intent = Intent(ctx, MultiviewActivity::class.java)
            .putExtra(MultiviewActivity.EXTRA_SERVER, server.url("/").toString().trimEnd('/'))
            .putExtra(MultiviewActivity.EXTRA_JSON, JSONObject().put("token", "t").put("channels", channels).put("scene", scene).toString())
        val scenario = ActivityScenario.launch<MultiviewActivity>(intent)
        shadowOf(android.os.Looper.getMainLooper()).idleFor(java.time.Duration.ofSeconds(2))
        scenario.onActivity { a -> a.window.decorView.captureRoboImage("build/screens/multiview-big3.png") }
        scenario.close()
    }
}
