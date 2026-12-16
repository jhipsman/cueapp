package me.cuetv.player

/** null is the all-channels entry. A provider may itself have a group named All. */
internal class ChannelMenu(library: Library) {
    private val all = library.channels
    private val grouped = all.groupBy { it.group }
    val groups = listOf<String?>(null) + grouped.keys
    fun rows(group: String?): List<Channel> = if (group == null) all else grouped[group].orEmpty()
}
