package app.cue.tv.home

import android.content.Context
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.unit.dp
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config

@RunWith(AndroidJUnit4::class)
@Config(sdk = [35])
class LightModeDrawingTest {
    @get:Rule val compose = createComposeRule()
    private val ctx: Context get() = ApplicationProvider.getApplicationContext()

    @Test fun lightModeUsesNewTintOnTheFirstFrame() {
        LightMode.set(ctx, true)
        val colour = mutableStateOf<Color?>(Color.Blue)
        // Record what was rendered in the first composition that actually
        // observed the new source. A clock tick can precede snapshot delivery.
        val samples = mutableListOf<Pair<Color?, Color>>()
        compose.setContent {
            CompositionLocalProvider(LocalTint provides colour) {
                val source = colour.value
                val current = tint()
                SideEffect { samples.add(source to current) }
            }
        }
        compose.runOnIdle {
            assertEquals(Color.Blue, samples.last().second)
            colour.value = Color.Red
        }
        compose.runOnIdle {
            assertEquals(Color.Red, samples.first { it.first == Color.Red }.second)
        }
    }

    @Test fun invisibleShadowsAndDisabledGlowDoNotSubscribeToArtwork() {
        // Reading this state would invalidate each card when the banner changes.
        val unused = object : MutableState<Color?> by mutableStateOf<Color?>(null) {
            override var value: Color?
                get() = error("An invisible effect is observing the backdrop tint")
                set(_) = error("Unexpected write")
        }
        LightMode.set(ctx, true)
        CueTheme.glow = "off"
        val focused = mutableStateOf(true)
        compose.setContent {
            CompositionLocalProvider(LocalTint provides unused) {
                AmbientBackground(null)
                Box(Modifier.size(120.dp).lift(focused.value, 1.08f, RectangleShape)) {
                    Sheen(focused.value)
                }
            }
        }
        compose.runOnIdle { focused.value = false }
        compose.runOnIdle { LightMode.set(ctx, false) }
        compose.waitForIdle()
    }
}
