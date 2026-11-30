package app.cue.tv.home

import androidx.compose.runtime.Composable

// Cue for TV (Fire TV, Google TV, Android TV): an app among the others. The
// Cue Home build (src/home) is the same app as the TV's home screen.
object Flavor {
    const val launcher = false

    /** Where the newest APK and its build number are (Cue forwards them to the tv-latest release). */
    fun updateApk(server: String) = "$server/tv.apk"
    fun updateVersion(server: String) = "$server/tv.version"

    @Composable
    fun HomePage(
        api: CueApi, playback: Playback, memory: FocusMemory, takeFocus: Boolean, tookFocus: () -> Unit,
        setAmbient: (Tile?) -> Unit, onCard: (Tile) -> Unit, openService: (BrowseService) -> Unit, openLive: () -> Unit,
    ) = HomeScreen(api, null, memory, takeFocus, tookFocus, setAmbient, onCard, playback)

    @Composable
    fun AppsPage(memory: FocusMemory, takeFocus: Boolean, tookFocus: () -> Unit) {}
}
