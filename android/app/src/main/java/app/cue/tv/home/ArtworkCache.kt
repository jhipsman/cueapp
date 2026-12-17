package app.cue.tv.home

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit

/** Main-thread callers. Concurrent views of one title share a lookup. If its
 * owner scrolls away, a remaining viewer can take over without caching a miss. */
internal class ArtworkCache<T : Any>(private val capacity: Int = 256, maxConcurrent: Int = 3) {
    private val saved = LinkedHashMap<String, T>()
    private val pending = mutableMapOf<String, CompletableDeferred<T?>>()
    // A cancelled HTTP read can occupy an IO thread until its socket returns.
    // Limit distinct lookups too, so holding Right cannot flood the server.
    private val slots = Semaphore(maxConcurrent)

    fun peek(key: String): T? = saved[key]

    suspend fun get(key: String, load: suspend () -> T): T {
        while (true) {
            currentCoroutineContext().ensureActive()
            saved[key]?.let { return it }
            val other = pending[key]
            if (other != null) {
                other.await()?.let { return it }
                continue
            }
            val signal = CompletableDeferred<T?>()
            pending[key] = signal
            try {
                val result = slots.withPermit {
                    currentCoroutineContext().ensureActive()
                    load()
                }
                currentCoroutineContext().ensureActive()
                if (saved.size >= capacity) saved.remove(saved.keys.first())
                saved[key] = result
                return result
            } finally {
                pending.remove(key)
                signal.complete(saved[key])
            }
        }
    }
}
