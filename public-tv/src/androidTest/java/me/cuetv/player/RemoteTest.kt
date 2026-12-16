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
        val app = InstrumentationRegistry.getInstrumentation().targetContext
        check(device.takeScreenshot(java.io.File(app.filesDir, "$name.png")))
    }

    @Test fun setupAndDemoRestoreTheirLaunchButtons() {
        ActivityScenario.launch(MainActivity::class.java).use {
            expectFocus("Set up with phone")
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
            device.pressBack()
            expectFocus("Try the offline demo")
        }
    }
}
