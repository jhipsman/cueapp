package me.cuetv.player

import com.google.gson.JsonObject
import com.google.gson.JsonParser
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

// Written as one encrypted record. Do not use data classes for credentials.
internal class Accounts(
    val profile: String = "Home",
    val playlist: String? = null,
    val debrid: DebridAccount? = null
) {
    val empty get() = playlist == null && debrid == null

    fun merge(update: Accounts) = Accounts(update.profile, update.playlist ?: playlist, update.debrid ?: debrid)

    fun without(video: Boolean) = if (video) Accounts(profile, playlist) else Accounts(profile, debrid = debrid)

    fun retains(key: String, next: Accounts): Boolean = if (key.startsWith("v:")) {
        next.debrid != null && debrid?.provider == next.debrid.provider && debrid.token == next.debrid.token
    } else next.playlist != null && playlist == next.playlist

    fun encode(): String {
        require(!empty)
        return JsonObject().apply {
            addProperty("v", 1)
            addProperty("profile", profile)
            playlist?.let { addProperty("playlist", it) }
            debrid?.let { addProperty("provider", it.provider); addProperty("token", it.token) }
        }.toString()
    }

    companion object {
        fun decode(stored: String?, legacyName: String): Accounts {
            if (stored == null) return Accounts()
            if (!stored.startsWith("{")) return Accounts(legacyName, sourceUrl(stored))
            val json = JsonParser.parseString(stored).asJsonObject
            require(json.get("v").asInt == 1)
            val result = Accounts(
                json.get("profile").asString.take(24),
                json.get("playlist")?.asString?.let { sourceUrl(it) },
                json.get("provider")?.asString?.let { DebridAccount(it, json.get("token").asString) }
            )
            require(!result.empty)
            return result
        }
    }
}

internal class Shelf(val library: Library? = null, val issue: String? = null, val loading: Boolean = false) {
    val items get() = library?.channels.orEmpty()
}

// Make only the requested calls. Refreshes are independent, so a slow playlist
// or an expired video login can't block the other source from appearing.
internal class Sources(
    private val live: (String, () -> Unit) -> Library = ::download,
    private val video: (DebridAccount, () -> Unit) -> Library = ::loadVideos
) {
    suspend fun refresh(accounts: Accounts, publish: (Boolean, Shelf) -> Unit) = coroutineScope {
        suspend fun load(videos: Boolean, read: (() -> Unit) -> Library) {
            val shelf = try {
                withContext(Dispatchers.IO) { Shelf(read { ensureActive() }) }
            } catch (cancel: CancellationException) {
                throw cancel
            } catch (e: Exception) {
                Shelf(issue = (e as? ImportError)?.message ?: "Couldn’t refresh. Check the connection.")
            }
            ensureActive()
            publish(videos, shelf)
        }
        accounts.playlist?.let { launch { load(false) { check -> live(it, check) } } }
        accounts.debrid?.let { launch { load(true) { check -> video(it, check) } } }
        Unit
    }

    // Both checks must pass before replacing either saved account. Existing
    // services omitted by the phone are left untouched, even if offline.
    suspend fun verify(update: Accounts): Pair<Library?, Library?> = coroutineScope {
        require(!update.empty)
        val channels = async(Dispatchers.IO) { update.playlist?.let { live(it) { ensureActive() } } }
        val files = async(Dispatchers.IO) { update.debrid?.let { video(it) { ensureActive() } } }
        channels.await() to files.await()
    }
}

internal fun combined(live: Shelf, videos: Shelf): List<Channel> = when {
    live.items.isEmpty() -> videos.items
    videos.items.isEmpty() -> live.items
    else -> live.items + videos.items
}

internal fun List<Channel>.resumeItem(id: String?, check: () -> Unit): Channel? {
    if (id == null) return null
    return firstOrNull {
        check()
        (it.videoId != null) == id.startsWith("v:") && it.favoriteKey() == id
    }
}
