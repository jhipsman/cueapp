package app.cue.tv.home

import androidx.compose.runtime.Composable

// Cue Home: the same app as Cue for TV, built as the TV's home screen. What
// differs from the Cue build is here (the Cue build's is in src/tv): its
// Home page (what you were watching, from every app, Live TV, your apps),
// an Apps page, and its own updates.
object Flavor {
    /** This build is the TV's home screen. */
    const val launcher = true

    /** Where the newest APK and its build number are (Cue forwards these to the home-latest release). */
    fun updateApk(server: String) = "$server/home.apk"
    fun updateVersion(server: String) = "$server/home.version"

    @Composable
    fun HomePage(
        api: CueApi, playback: Playback, memory: FocusMemory, takeFocus: Boolean, tookFocus: () -> Unit,
        setAmbient: (Tile?) -> Unit, onCard: (Tile) -> Unit, openService: (BrowseService) -> Unit, openLive: () -> Unit,
    ) = LauncherHome(api, playback, memory, takeFocus, tookFocus, setAmbient, onCard, openService, openLive)

    @Composable
    fun AppsPage(memory: FocusMemory, takeFocus: Boolean, tookFocus: () -> Unit) = AppsScreen(memory, takeFocus, tookFocus)
}
