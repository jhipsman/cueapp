package app.cue.tv.home

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.setValue

/** The Home button was pressed (Cue Home, the TV's home screen): the main screen goes back to Home. */
object HomeSignal {
    var presses by mutableIntStateOf(0)
        private set

    fun press() {
        presses++
    }
}
