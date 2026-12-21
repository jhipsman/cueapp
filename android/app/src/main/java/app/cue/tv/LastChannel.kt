package app.cue.tv

import android.content.Context

// The channel last watched on this TV: Live TV opens on it, and the player
// keeps it as you change channel. The last dozen are kept too, newest
// first, for Live TV's Recent list.
object LastChannel {
    private const val KEY = "lastLiveChannel"
    private const val RECENT = "recentLiveChannels"
    private const val KEEP = 12

    fun save(ctx: Context, id: String) {
        if (id.isEmpty()) return
        val prefs = ctx.getSharedPreferences("cue", Context.MODE_PRIVATE)
        val recent = (listOf(id) + recent(ctx).filter { it != id }).take(KEEP)
        prefs.edit().putString(KEY, id).putString(RECENT, recent.joinToString("\n")).apply()
    }

    fun get(ctx: Context): String? = ctx.getSharedPreferences("cue", Context.MODE_PRIVATE).getString(KEY, null)

    // Newest first; the last channel alone for a TV that kept only that.
    fun recent(ctx: Context): List<String> {
        val prefs = ctx.getSharedPreferences("cue", Context.MODE_PRIVATE)
        val kept = prefs.getString(RECENT, null)?.split("\n")?.filter { it.isNotEmpty() }
        return kept ?: listOfNotNull(prefs.getString(KEY, null))
    }
}
