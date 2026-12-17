package app.cue.tv

import android.os.Handler
import android.os.Looper
import android.view.KeyEvent
import android.view.View
import androidx.media3.common.Player
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.LooperMode
import java.lang.reflect.Proxy
import java.util.concurrent.TimeUnit

@RunWith(AndroidJUnit4::class)
@Config(sdk = [35])
@LooperMode(LooperMode.Mode.PAUSED)
class PlayerControlsTest {
    @Test fun replacementPlayerKeepsPhoneAudioMutedAndReattachesOnlyApplicableListeners() {
        val screen = object : Player.Listener {}
        val party = object : Player.Listener {}
        val listeners = mutableListOf<Player.Listener>()
        var volume = 1f
        // A new decoder starts with audible output and no listeners.
        fun freshPlayer(): Player {
            listeners.clear()
            volume = 1f
            val type = Player::class.java
            return Proxy.newProxyInstance(type.classLoader, arrayOf(type)) { _, method, args ->
                when (method.name) {
                    "addListener" -> listeners.add(args[0] as Player.Listener)
                    "setVolume" -> volume = args[0] as Float
                    else -> error("Unexpected request to player: ${method.name}")
                }
                null
            } as Player
        }
        freshPlayer().bindPlaybackSession(false, false, true, screen, party)
        assertEquals(0f, volume, 0f)
        assertEquals(listOf(screen, party), listeners)
        freshPlayer().bindPlaybackSession(false, true, false, screen, party)
        assertEquals(1f, volume, 0f)
        assertEquals(listOf(screen), listeners)
        freshPlayer().bindPlaybackSession(true, false, false, screen, party)
        assertTrue(listeners.isEmpty())
    }

    @Test fun restoringAnySavedSceneRespectsTheLightModeDecoderLimit() {
        for (layout in MultiviewActivity.Layouts) {
            assertSame(layout, MultiviewActivity.sceneLayout(layout.key, light = false))
            assertEquals(2, MultiviewActivity.sceneLayout(layout.key, light = true).size)
        }
        assertEquals(2, MultiviewActivity.sceneLayout("unknown", light = false).size)
    }

    @Test fun loadingMarkDoesNotAnimateWhileHidden() {
        val mark = LoadingMark(ApplicationProvider.getApplicationContext())
        assertFalse(mark.animating)
        repeat(2) {
            mark.show(true)
            assertEquals(View.VISIBLE, mark.view.visibility)
            assertTrue(mark.animating)
            mark.show(false)
            assertEquals(View.GONE, mark.view.visibility)
            assertFalse(mark.animating)
        }
    }

    @Test fun explicitMediaKeysAreIdempotentAndToggleCanPauseBufferingOrRetryIdle() {
        for (state in listOf(Player.STATE_BUFFERING, Player.STATE_IDLE, Player.STATE_READY)) {
            for (playing in listOf(true, false)) {
                assertEquals(true, mediaKeyWantsPlay(KeyEvent.KEYCODE_MEDIA_PLAY, playing, state))
                assertEquals(false, mediaKeyWantsPlay(KeyEvent.KEYCODE_MEDIA_PAUSE, playing, state))
                assertNull(mediaKeyWantsPlay(KeyEvent.KEYCODE_DPAD_RIGHT, playing, state))
            }
        }
        val toggle = KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE
        assertEquals(false, mediaKeyWantsPlay(toggle, true, Player.STATE_BUFFERING))
        assertEquals(true, mediaKeyWantsPlay(toggle, false, Player.STATE_READY))
        assertEquals(true, mediaKeyWantsPlay(toggle, true, Player.STATE_IDLE))
    }

    @Test fun fastSeekingLoadsOnlyTheLastFrameAndClearingDropsOldEpisodeRequests() {
        val looper = Looper.getMainLooper()
        val loads = mutableListOf<Long>()
        val previews = SeekPreviews(Handler(looper)) { loads.add(it) }
        repeat(20) {
            previews.showAt(it * 10_000L)
            shadowOf(looper).idleFor(25, TimeUnit.MILLISECONDS)
        }
        assertTrue(loads.isEmpty())
        shadowOf(looper).idleFor(100, TimeUnit.MILLISECONDS)
        assertEquals(listOf(190L), loads)
        previews.showAt(199_000)
        shadowOf(looper).idleFor(100, TimeUnit.MILLISECONDS)
        assertEquals(listOf(190L), loads)
        previews.showAt(200_000)
        previews.clear()
        shadowOf(looper).idleFor(100, TimeUnit.MILLISECONDS)
        assertEquals(listOf(190L), loads)
        previews.showAt(200_000)
        shadowOf(looper).idleFor(100, TimeUnit.MILLISECONDS)
        assertEquals(listOf(190L, 200L), loads)
    }
}
