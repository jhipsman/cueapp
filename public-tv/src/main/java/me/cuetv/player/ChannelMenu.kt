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
    var subsetIndex = 0
    var returnAction: BrowserAction? = null
    fun selected(group: String?) = positions[group] ?: 0
    fun moved(group: String?, row: Int) { positions[group] = row }

    // Restoring a toolbar button should only override list focus on the return trip.
    fun takeAction(): BrowserAction? = returnAction.also { returnAction = null }

    // Removing a favorite can also remove other provider entries with the
    // same stream. Keep the next surviving neighbor, or the previous at end.
    fun removeFavorite(rows: List<Channel>, channel: Channel): List<Channel> {
        var preceding = 0
        val kept = rows.filterIndexed { i, row ->
            val keep = if (channel.videoId != null) row.videoId != channel.videoId
                else row.videoId != null || row.url != channel.url
            if (keep && i < subsetIndex) preceding++
            keep
        }
        subsetIndex = preceding.coerceAtMost(kept.lastIndex).coerceAtLeast(0)
        return kept
    }
}

internal enum class BrowserAction { Search, Favorites, Groups, Remove }

// Store opaque digests only. Stream URLs can contain login details.
internal fun Channel.favoriteKey(): String {
    val digest = java.security.MessageDigest.getInstance("SHA-256").digest((videoId ?: url).toByteArray())
    val id = java.math.BigInteger(1, digest).toString(16)
    return if (videoId == null) id else "v:$id"
}

internal fun Library.findChannels(query: String, check: () -> Unit = {}): List<Channel> = channels.matching(query, check)

internal fun List<Channel>.matching(query: String, check: () -> Unit): List<Channel> {
    val terms = query.trim().split(Regex("\\s+")).filter { it.isNotBlank() }
    if (terms.isEmpty()) return this
    return filter { row ->
        check()
        terms.all { row.name.contains(it, true) || row.group.contains(it, true) }
    }
}
