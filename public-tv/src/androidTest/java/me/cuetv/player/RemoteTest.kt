package me.cuetv.player

import android.os.SystemClock
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.key
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.By
import androidx.test.uiautomator.UiDevice
import androidx.test.uiautomator.Until
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class RemoteTest {
    private val device = UiDevice.getInstance(InstrumentationRegistry.getInstrumentation())

    private fun expectFocus(label: String) {
        val deadline = SystemClock.elapsedRealtime() + 12000
        while (SystemClock.elapsedRealtime() < deadline) {
            val current = device.findObject(By.focused(true))
            if (current != null && (current.text?.lines()?.contains(label) == true || current.findObject(By.text(label)) != null)) return
            SystemClock.sleep(120)
        }
        throw AssertionError("Expected focus on " + label + ", got " + device.findObject(By.focused(true))?.text)
    }

    private fun preview(name: String) {
        device.waitForIdle()
        SystemClock.sleep(400)
        device.executeShellCommand("screencap -p /data/local/tmp/cue-public/$name.png")
    }

    @Test fun reviewBothServicesAndReopenEncryptedAccounts() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val vault = Vault(context, "synthetic")
        val prefs = context.getSharedPreferences("synthetic", 0)
        val submission = parseSubmission("""
            {"profile":"Sam","iptv":{"kind":"m","url":"https://iptv.example.test/playlist"},
             "debrid":{"provider":"real-debrid","token":"synthetic-token"}}
        """.trimIndent(), demoOnly = false)
        val sources = Sources(live = { url, _ ->
            check(url == submission.playlist)
            Library(listOf(
                Channel("Daybreak", "News", "https://example.test/news"),
                Channel("Field Notes", "Nature", "https://example.test/nature"),
                Channel("Matchday", "Sports", "https://example.test/sport")
            ))
        }, video = { account, _ ->
            check(account.token == submission.token)
            Library(listOf("After the Rain", "Under the Ice", "Northern Lights").mapIndexed { i, name ->
                Channel(name, "Real-Debrid", "https://example.test/$i.mp4", "real-debrid:$i")
            })
        })
        try {
            ActivityScenario.launch(MainActivity::class.java).use { scenario ->
                expectFocus("Set up with phone")
                fun openFixture(round: Int) {
                    val marker = "Offline session $round"
                    scenario.onActivity { activity ->
                        activity.setContent {
                            key(round) {
                                Box(Modifier.semantics { contentDescription = marker }) {
                                    CueTheme {
                                        Cue(vault, sources, prefs, phone = { submit, _ ->
                                            Action("Send sample setup", first = true) { submit(submission) }
                                        }) {}
                                    }
                                }
                            }
                        }
                    }
                    // Both compositions display identical labels. Wait until the
                    // new tree is visible before sending input or checking focus.
                    check(device.wait(Until.hasObject(By.desc(marker)), 12000))
                }
                openFixture(1)
                expectFocus("Set up with phone")
                device.pressDPadCenter()
                expectFocus("Send sample setup")
                device.pressDPadCenter()
                expectFocus("Connect accounts")
                check(vault.read() == null)
                device.pressDPadCenter()
                expectFocus("All channels")
                check(device.wait(Until.hasObject(By.text("After the Rain")), 6000))
                check(Accounts.decode(vault.read(), "").debrid?.token == submission.token)
                val encrypted = context.noBackupFilesDir.resolve("synthetic.bin").readBytes().decodeToString()
                check("synthetic-token" !in encrypted && "iptv.example.test" !in encrypted)
                // Force a new composition with no in-memory copies of either shelf.
                openFixture(2)
                expectFocus("All channels")
                check(device.wait(Until.hasObject(By.text("Daybreak")), 6000))
                check(device.wait(Until.hasObject(By.text("After the Rain")), 6000))
                // Network access and the phone are both replaced by fixtures.
                scenario.onActivity { it.window.clearFlags(android.view.WindowManager.LayoutParams.FLAG_SECURE) }
                device.executeShellCommand("mkdir -p /data/local/tmp/cue-public")
                preview("paired")
                device.pressDPadDown()
                expectFocus("All videos")
                device.pressDPadCenter()
                expectFocus("After the Rain")
                device.pressBack()
                expectFocus("All videos")
            }
        } finally {
            vault.clear()
            prefs.edit().clear().apply()
        }
    }

    @Test fun setupAndDemoRestoreTheirLaunchButtons() {
        ActivityScenario.launch(MainActivity::class.java).use {
            expectFocus("Set up with phone")
            // Only the offline test fixture. Installed builds retain FLAG_SECURE.
            it.onActivity { activity -> activity.window.clearFlags(android.view.WindowManager.LayoutParams.FLAG_SECURE) }
            device.executeShellCommand("mkdir -p /data/local/tmp/cue-public")
            preview("welcome")
            device.pressDPadDown()
            expectFocus("Set up on TV")
            device.pressDPadCenter()
            expectFocus("Playlist URL")
            preview("source")
            device.pressDPadDown()
            expectFocus("Xtream login")
            device.pressDPadDown()
            expectFocus("Real-Debrid")
            device.pressBack()
            expectFocus("Set up on TV")
            device.pressDPadDown()
            expectFocus("Try the offline demo")
            device.pressDPadCenter()
            expectFocus("All channels")
            preview("home")
            device.pressDPadDown()
            expectFocus("All videos")
            device.pressDPadRight()
            expectFocus("Test reel")
            device.pressDPadCenter()
            check(device.wait(androidx.test.uiautomator.Until.gone(By.text("Test reel")), 6000))
            device.pressBack()
            expectFocus("Test reel")
            device.pressDPadLeft()
            expectFocus("All videos")
            device.pressDPadCenter()
            expectFocus("Test reel")
            device.pressBack()
            expectFocus("All videos")
            device.pressDPadUp()
            expectFocus("All channels")
            device.pressDPadCenter()
            expectFocus("Color and motion")
            preview("channels")
            device.pressDPadRight()
            expectFocus("Add to favorites")
            preview("options")
            device.pressDPadCenter()
            expectFocus("Color and motion")
            device.pressDPadRight()
            expectFocus("Remove from favorites")
            device.pressBack()
            expectFocus("Color and motion")
            device.pressDPadCenter()
            check(device.wait(androidx.test.uiautomator.Until.gone(By.text("Color and motion")), 6000))
            device.pressBack()
            expectFocus("Color and motion")
            // A second playback/disposal cycle catches stale listeners and lost focus.
            device.pressDPadCenter()
            check(device.wait(androidx.test.uiautomator.Until.gone(By.text("Color and motion")), 6000))
            // Confirm the bundled video advances, then make the TV leave
            // and return to the app. Background audio must not restart.
            var advanced = false
            val deadline = SystemClock.elapsedRealtime() + 15_000
            while (!advanced && SystemClock.elapsedRealtime() < deadline) {
                it.onActivity { activity ->
                    val p = activity.player
                    advanced = p != null && p.isPlaying && p.currentPosition > 100
                }
                if (!advanced) SystemClock.sleep(100)
            }
            check(advanced) { "Offline video never advanced" }
            it.moveToState(androidx.lifecycle.Lifecycle.State.CREATED)
            it.moveToState(androidx.lifecycle.Lifecycle.State.RESUMED)
            it.onActivity { activity -> check(activity.player?.playWhenReady == false) }
            device.pressBack()
            expectFocus("Color and motion")
            device.pressDPadRight()
            expectFocus("Remove from favorites")
            device.pressDPadDown()
            expectFocus("Search channels")
            device.pressDPadDown()
            expectFocus("Favorites")
            device.pressDPadCenter()
            expectFocus("Color and motion")
            device.pressDPadRight()
            expectFocus("Remove from favorites")
            device.pressDPadCenter()
            expectFocus("Back to channels")
            device.pressBack()
            expectFocus("Color and motion")
            // Arriving via channel options restores the channel. Arriving
            // via the toolbar restores that button instead of stealing focus.
            device.pressDPadUp()
            expectFocus("Search")
            device.pressDPadRight()
            expectFocus("Favorites")
            device.pressDPadCenter()
            expectFocus("Back to channels")
            device.pressBack()
            expectFocus("Favorites")
            device.pressDPadDown()
            expectFocus("Color and motion")
            device.pressBack()
            expectFocus("All channels")
            device.pressBack()
            expectFocus("Try the offline demo")
        }
    }
}
