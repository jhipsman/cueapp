package me.cuetv.player

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.key.*
import androidx.compose.ui.focus.*
import androidx.compose.ui.unit.dp

/** Attach the request to the actual composed row, even on a long playlist. */
@Composable
internal fun MenuRows(count: Int, initial: Int, label: (Int) -> String, detail: (Int) -> String,
                      rememberIndex: (Int) -> Unit, onLeft: (() -> Unit)? = null, onRight: ((Int) -> Unit)? = null,
                      focusList: Boolean = true, firstUp: FocusRequester = FocusRequester.Default, choose: (Int) -> Unit) {
    if (count == 0) return
    val start = remember { initial.coerceIn(0, count - 1) }
    val state = rememberLazyListState(initialFirstVisibleItemIndex = start)
    val cursor = remember { mutableIntStateOf(start) }
    var restored by remember { mutableStateOf(!focusList) }
    LazyColumn(modifier = Modifier.onPreviewKeyEvent { event ->
        if (onLeft != null && event.key == Key.DirectionLeft && event.type == KeyEventType.KeyDown) {
            onLeft()
            true
        } else if (onRight != null && event.key == Key.DirectionRight && event.type == KeyEventType.KeyDown) {
            onRight(cursor.intValue)
            true
        } else false
    }, state = state, verticalArrangement = Arrangement.spacedBy(6.dp)) {
        items(count) { i ->
            val requester = remember { FocusRequester() }
            // A full-width row's nearest toolbar button varies with screen size.
            val rowFocus = if (i == 0) Modifier.focusProperties { up = firstUp } else Modifier
            Action(label(i), rowFocus.focusRequester(requester).onFocusChanged {
                if (it.isFocused) {
                    restored = true
                    cursor.intValue = i
                    rememberIndex(i)
                }
            }, detail = detail(i), wide = true) { rememberIndex(i); choose(i) }
            if (i == start && !restored) LaunchedEffect(Unit) {
                withFrameNanos { }
                if (!restored) requester.requestFocus()
            }
        }
    }
}
