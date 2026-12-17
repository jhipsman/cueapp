package app.cue.tv

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import app.cue.tv.home.CueApi
import app.cue.tv.home.browse
import app.cue.tv.home.savedBrowse
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockWebServer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config

// Screens kept on the TV: what a screen was last answered is there at once
// next time (so it opens on it instead of "Loading…"), and only for the
// profile that saw it.
@RunWith(AndroidJUnit4::class)
@Config(sdk = [35])
class KeptScreensTest {
    @Test
    fun aScreenIsKeptPerProfile() = runBlocking {
        val server = MockWebServer(); val fake = FakeCue(); server.dispatcher = fake; server.start()
        fake.base = server.url("/").toString().trimEnd('/')
        val ctx: Context = ApplicationProvider.getApplicationContext()
        ctx.getSharedPreferences("cue", Context.MODE_PRIVATE).edit().clear()
            .putString("profileToken", "t").putInt("profileId", 1).commit()
        val api = CueApi(ctx, fake.base)

        assertNull("nothing kept before the first visit", api.savedBrowse())
        val fresh = api.browse()
        val kept = api.savedBrowse()
        assertNotNull("kept after the first visit", kept)
        assertEquals(fresh, kept)

        assertNull("a different server must not inherit this profile", CueApi(ctx, "https://other.invalid").savedBrowse())
        api.profileId = 2
        assertNull("another profile doesn't see it", api.savedBrowse())
        api.profileId = 1
        assertEquals(fresh, api.savedBrowse())
        server.shutdown()
    }
}
