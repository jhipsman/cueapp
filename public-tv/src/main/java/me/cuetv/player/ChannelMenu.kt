package me.cuetv.player

/** null is the all-channels entry. A provider may itself have a group named All. */
internal class ChannelMenu(library: Library) {
    private val all = library.channels
    private val grouped = all.groupBy { it.group }
    val groups = listOf<String?>(null) + grouped.keys
    fun rows(group: String?): List<Channel> = if (group == null) all else grouped[group].orEmpty()
}

// No Compose state here. Moving the remote should redraw the two affected rows,
// not invalidate the entire browser. A new library gets fresh positions.
internal class MenuPosition {
    private val positions = mutableMapOf<String?, Int>()
    var cursor = 0
    fun selected(group: String?) = positions[group] ?: 0
    fun moved(group: String?, row: Int) { positions[group] = row }
}
