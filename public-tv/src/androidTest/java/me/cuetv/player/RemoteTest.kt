package me.cuetv.player

import android.os.SystemClock
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.By
import androidx.test.uiautomator.UiDevice
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class RemoteTest {
    private val device = UiDevice.getInstance(InstrumentationRegistry.getInstrumentation())

    private fun expectFocus(label: String) {
        val deadline = SystemClock.elapsedRealtime() + 12000
        while (SystemClock.elapsedRealtime() < deadline) {
            val current = device.findObject(By.focused(true))
            if (current != null && (current.text == label || current.findObject(By.text(label)) != null)) return
            SystemClock.sleep(120)
        }
        throw AssertionError("Expected focus on " + label + ", got " + device.findObject(By.focused(true))?.text)
    }

    private fun preview(name: String) {
        device.waitForIdle()
        SystemClock.sleep(400)
        device.executeShellCommand("screencap -p /data/local/tmp/cue-public/$name.png")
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
            device.pressBack()
            expectFocus("Set up on TV")
            device.pressDPadDown()
            expectFocus("Try the offline demo")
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
            expectFocus("Try the offline demo")
        }
    }
}
