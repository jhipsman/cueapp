package app.cue.tv.home

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONArray
import org.json.JSONObject

// Playing from the app's own screens, in PlayerActivity (the native player
// that plays every format): it finds the version to play, where to carry
// on from and the skip times, opens the player, and acts on how it ended
// (the next episode, another version, another channel), as Watch's page
// does in the web view.
// Logcat tag for how long a film or episode takes to start (adb logcat -s CueStart).
const val START_TAG = "CueStart"

private data class Opened(val answer: JSONObject, val start: Double, val skips: JSONObject, val backdrop: String)

class Playback(
    private val api: CueApi,
    private val scope: CoroutineScope,
    // Fetches the start and end of a file onto the TV ahead of Play (StartCache.warm).
    private val warm: (url: String, sizeBytes: Long, resuming: Boolean) -> Unit = { _, _, _ -> },
    private val open: (json: String) -> Unit,
) {
    var note by mutableStateOf("") // shown over the screens while a version is found
        private set

    // The episode that comes next, offered full screen when one ends.
    data class UpNext(val showId: Int, val show: String, val backdrop: String?, val episode: Episode)
    var upNext by mutableStateOf<UpNext?>(null)
        private set

    // The next episode while its version is found: its picture and name fill
    // the screen (instead of the menus showing) until the player opens.
    // episode is null for the moment it's still being looked up.
    data class Starting(val showId: Int, val show: String, val backdrop: String?, val episode: Episode?, val failed: Boolean = false)
    var starting by mutableStateOf<Starting?>(null)
        private set
    private var startJob: kotlinx.coroutines.Job? = null

    // True from Play until the player opens (or it fails): a title page's
    // moving preview stops at once, so the player has the TV's decoder and
    // the connection to itself.
    var opening by mutableStateOf(false)
        private set

    // The version list (Settings > Playback > Pick version myself): every
    // version found, to pick from, as Play is pressed and from the player's
    // Other version (VersionPicker in Versions.kt). rows is null while
    // they're found.
    data class Picker(val title: String, val rows: List<VersionRow>?, val current: Int, val problem: String = "")
    var picker by mutableStateOf<Picker?>(null)
        private set
    private var pickVod: Vod? = null
    private var pickStart: Double? = null

    fun cancelStarting() {
        startJob?.cancel()
        starting = null
        note = ""
        opening = false
    }

    fun playUpNext() {
        val u = upNext ?: return
        upNext = null
        starting = Starting(u.showId, u.show, u.backdrop, u.episode)
        playTitle("tv", u.showId, u.episode.season, u.episode.episode, 0.0, party = upNextParty)
    }

    fun dismissUpNext() {
        upNext = null
    }

    private data class Vod(val kind: String, val id: Int, var season: Int, var episode: Int, var option: Int = 1, var options: Int = 1, var silent: Int = 0, var party: String = "", var pick: String = "")

    private var vod: Vod? = null
    private var upNextParty = ""
    private var live: Channel? = null
    private var liveList: List<Channel> = emptyList()

    // The version list for a title, whatever the setting (the title page's
    // Choose a version).
    fun chooseVersion(kind: String, id: Int, season: Int, episode: Int, startSec: Double? = null) {
        startJob?.cancel()
        val v = Vod(kind, id, if (kind == "tv") season else 0, if (kind == "tv") episode else 0)
        live = null
        startJob = scope.launch { showPicker(v, startSec) }
    }

    fun play(card: Tile) = playTitle(card.kind, card.tmdbId, card.season ?: 1, card.episode ?: 1, choose = true)

    // party: a watch party's code (joined from Home, or carried on to the next episode).
    // choose: pressed by someone (not the next episode playing on), so with
    // Pick version myself on, the version list comes first.
    fun playTitle(kind: String, id: Int, season: Int, episode: Int, startSec: Double? = null, party: String = "", choose: Boolean = false) {
        startJob?.cancel()
        picker = null
        // The player has the connection to itself from now.
        app.cue.tv.StartCache.stopWarming()
        val v = Vod(kind, id, if (kind == "tv") season else 0, if (kind == "tv") episode else 0, party = party)
        vod = v
        live = null
        opening = true
        startJob = scope.launch {
            try {
                if (choose && party.isEmpty() && api.pickVersionList()) {
                    showPicker(v, startSec)
                    return@launch
                }
                openVod(v, startSec)
            } finally {
                if (vod === v) opening = false
            }
        }
    }

    // A title's page looks ahead: the version Play will use is found and its
    // link opened on the server now, so Play answers at once.
    // Asked once every few minutes per title (the server keeps it for ten).
    // The answer's file then has its start (or, resuming, its header) and its
    // end fetched onto the TV (warm), so Play reads those from here.
    fun lookAhead(kind: String, id: Int, season: Int, episode: Int, resuming: Boolean = false) {
        val path = if (kind == "tv") "/api/play/tmdb/tv/$id/$season/$episode" else "/api/play/tmdb/movie/$id"
        val now = android.os.SystemClock.elapsedRealtime()
        if ((lookedAhead[path] ?: Long.MIN_VALUE / 2) > now - 5 * 60_000L) return
        if (lookedAhead.size > 64) lookedAhead.clear()
        lookedAhead[path] = now
        scope.launch {
            // The same answer Play gets (the server works it out once and
            // keeps it), so the file warmed is the one Play opens.
            val a = runCatching { api.obj("$path?option=1") }.getOrNull() ?: return@launch
            if (opening || a.optString("youtube").isNotEmpty()) return@launch
            warm(a.optString("url"), a.optLong("sizeBytes", 0L), resuming)
        }
    }
    private val lookedAhead = HashMap<String, Long>()

    fun clearNote() {
        note = ""
    }

    private suspend fun openVod(v: Vod, startSec: Double?) {
        note = if (v.option > 1) "Trying version ${v.option}…" else "Finding a version…"
        val pressed = android.os.SystemClock.elapsedRealtime()
        try {
            val path = if (v.kind == "tv") "/api/play/tmdb/tv/${v.id}/${v.season}/${v.episode}" else "/api/play/tmdb/movie/${v.id}"
            // Where to start, the skip times and the picture are asked at
            // the same time as the version (each is a trip to the server;
            // one after another they added seconds before the player opened).
            val (a, start, skips, backdrop) = coroutineScope {
                val startAt = async {
                    var start = startSec ?: 0.0
                    if (startSec == null && v.party.isNotEmpty()) {
                        // A party: start where it is now.
                        start = runCatching { api.obj("/api/party/${v.party}").optDouble("pos", 0.0) }.getOrDefault(0.0)
                    } else if (startSec == null) {
                        val p = withTimeoutOrNull(3000) {
                            runCatching { api.obj("/api/watch/progress/${v.kind}/${v.id}?season=${v.season}&episode=${v.episode}") }.getOrNull()
                        }
                        if (p != null && !p.optBoolean("finished") && p.optDouble("position", 0.0) > 30) start = p.optDouble("position")
                    }
                    start
                }
                val skipTimes = async {
                    withTimeoutOrNull(2000) {
                        runCatching { api.obj("/api/watch/skips/${v.kind}/${v.id}?season=${v.season}&episode=${v.episode}&duration=0") }.getOrNull()
                    } ?: JSONObject()
                }
                val picture = async { withTimeoutOrNull(1500) { runCatching { api.title(v.kind, v.id).card.backdrop }.getOrNull() } ?: "" }
                // In a party: the party's version, the same for everyone.
                val answer = api.obj("$path?option=${v.option}" + (if (v.party.isNotEmpty()) "&party=${v.party}" else "") +
                    (if (v.pick.isNotEmpty()) "&pick=${v.pick}" else ""))
                android.util.Log.i(START_TAG, "answer ${android.os.SystemClock.elapsedRealtime() - pressed} ms (${v.kind} ${v.id} option ${v.option})")
                if (answer.optString("youtube").isNotEmpty()) {
                    startAt.cancel(); skipTimes.cancel(); picture.cancel()
                    Opened(answer, 0.0, JSONObject(), "")
                } else Opened(answer, startAt.await(), skipTimes.await(), picture.await())
            }
            v.options = maxOf(a.optInt("options", 1), 1)
            // The one picked may not have opened: the one after it played.
            v.option = maxOf(a.optInt("option", v.option), 1)
            v.pick = ""
            if (a.optString("youtube").isNotEmpty()) {
                if (v.option < v.options) {
                    v.option++
                    openVod(v, startSec)
                } else {
                    note = "Only a YouTube version was found, which plays in the web version of Cue."
                }
                return
            }
            android.util.Log.i(START_TAG, "player opening ${android.os.SystemClock.elapsedRealtime() - pressed} ms after Play")
            val label = if (v.kind == "tv") "S${v.season}:E${v.episode}" else ""
            val json = JSONObject()
                .put("url", a.optString("url"))
                .put("title", a.optString("title"))
                .put("subtitle", listOf(label, a.optString("quality"), a.optString("source").takeIf { it.isNotEmpty() }?.let { "via $it" } ?: "")
                    .filter { it.isNotEmpty() }.joinToString(" · "))
                .put("startSec", start)
                .put("hasOther", v.option < v.options)
                .put("kind", v.kind)
                .put("tmdbId", v.id)
                .put("season", v.season)
                .put("episode", v.episode)
                .put("token", api.profileToken)
                .put("accent", api.accent)
                .put("introStart", skips.optJSONObject("intro")?.optDouble("start", 0.0) ?: 0.0)
                .put("introEnd", skips.optJSONObject("intro")?.optDouble("end", 0.0) ?: 0.0)
                .put("recapStart", skips.optJSONObject("recap")?.optDouble("start", 0.0) ?: 0.0)
                .put("recapEnd", skips.optJSONObject("recap")?.optDouble("end", 0.0) ?: 0.0)
                .put("creditsStart", skips.optDouble("creditsStart", 0.0))
                .put("creditsFromEnd", skips.optDouble("creditsFromEnd", 0.0))
                .put("backdrop", backdrop)
                .put("thumbs", a.optString("thumbs"))
                .put("release", a.optString("release"))
                .put("party", v.party)
                .put("pressedAt", pressed)
            kotlinx.coroutines.currentCoroutineContext().ensureActive()
            note = ""
            starting = null
            open(json.toString())
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Exception) {
            val why = e.message ?: "That didn't play."
            // A new release, found but not in Premiumize's cloud yet: get it
            // ready there and play it when it is (no button to press: Play
            // was pressed already).
            if (why.contains("Get it ready") && v.option == 1) {
                getItReady(v, startSec)
                return
            }
            note = why
            starting = starting?.copy(failed = true)
        }
    }

    // Day one: sends the best version to Premiumize, shows how far it's got,
    // and plays it once it's there, unless something else was picked
    // meanwhile. (The phone is told it's ready, too.)
    private suspend fun getItReady(v: Vod, startSec: Double?) {
        val path = if (v.kind == "tv") "/api/play/prepare/tv/${v.id}/${v.season}/${v.episode}" else "/api/play/prepare/movie/${v.id}"
        note = "It's out, but not ready to stream yet. Getting it ready…"
        var st = try {
            JSONObject(api.request("POST", path, JSONObject()).ifEmpty { "{}" })
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Exception) {
            note = e.message ?: "Couldn't get it ready."
            starting = starting?.copy(failed = true)
            return
        }
        val started = System.currentTimeMillis()
        while (vod === v && st.optString("state") == "preparing" && System.currentTimeMillis() - started < 30 * 60_000L) {
            val pct = (st.optDouble("progress", 0.0) * 100).toInt()
            note = "Getting it ready on Premiumize" + (if (pct > 0) " · $pct%" else "…") +
                "  It plays as soon as it's ready (your phone hears too)."
            kotlinx.coroutines.delay(5000)
            st = runCatching { api.obj(path) }.getOrDefault(st)
        }
        if (vod !== v) return // something else was picked
        when (st.optString("state")) {
            "ready" -> openVod(v, startSec)
            "preparing" -> note = "Still getting it ready. Your phone will hear when it's ready to watch."
            else -> {
                note = st.optString("message").ifEmpty { "Couldn't get it ready. Try again later." }
                starting = starting?.copy(failed = true)
            }
        }
    }

    // A live channel; list is the channels to move through with up and down.
    fun playLive(ch: Channel, list: List<Channel>) {
        startJob?.cancel()
        live = ch
        liveList = list
        vod = null
        opening = false
        starting = null
        startJob = scope.launch {
            note = "Tuning in…"
            try {
                // The preview already asked for this channel: no second wait.
                val p = LiveResolved.fresh(ch.id) ?: api.livePlay(ch.id)
                val direct = p.optString("direct")
                val url = direct.ifEmpty { api.server + p.optString("url") }
                val channels = JSONArray()
                // Bound the Intent while keeping even a deep selection in the guide.
                val selected = list.indexOfFirst { it.id == ch.id }
                val first = guideStart(list.size, selected)
                list.subList(first, minOf(first + 400, list.size)).forEach { c ->
                    channels.put(JSONObject().put("id", c.id).put("num", if (c.num > 0) "${c.num}" else "").put("name", c.name)
                        .put("now", c.now?.title ?: "").put("until", c.now?.let { clock(it.stop) } ?: ""))
                }
                val json = JSONObject()
                    .put("url", url)
                    .put("alts", p.optJSONArray("directAlts") ?: JSONArray())
                    .put("title", (if (ch.num > 0) "${ch.num}  " else "") + ch.name)
                    .put("subtitle", ch.now?.let { "${it.title} · until ${clock(it.stop)}" } ?: "")
                    .put("live", true)
                    .put("timeshift", p.optString("timeshift"))
                    .put("id", ch.id)
                    .put("channels", channels)
                    .put("token", api.profileToken)
                    .put("accent", api.accent)
                ensureActive()
                note = ""
                open(json.toString())
            } catch (e: kotlinx.coroutines.CancellationException) {
                throw e
            } catch (e: Exception) {
                note = e.message ?: "This channel won't play."
            }
        }
    }

    // How the player ended: reason (ended, next, other, nosound, error, back,
    // channel-up, channel-down, channel), where it was, and a message.
    fun ended(reason: String, position: Long, message: String, episodeNow: String = "") {
        // The player moved on to later episodes itself: what follows (Other
        // version, Next, Up next) is about the one it ended on.
        episodeNow.split('|').takeIf { it.size == 2 }?.let { p ->
            vod?.let { v ->
                v.season = p[0].toIntOrNull() ?: v.season
                v.episode = p[1].toIntOrNull() ?: v.episode
                v.option = 1
                v.options = 1
                v.silent = 0
            }
        }
        // Sent from a phone while something played: "kind|id|season|episode".
        if (reason == "remote-play") {
            message.split('|').takeIf { it.size == 4 }?.let { p ->
                val id = p[1].toIntOrNull() ?: return
                playTitle(p[0], id, p[2].toIntOrNull() ?: 0, p[3].toIntOrNull() ?: 0)
            }
            return
        }
        live?.let { ch ->
            val list = liveList
            val i = list.indexOfFirst { it.id == ch.id }
            when (reason) {
                "channel-up", "channel-down" -> if (list.size > 1) {
                    val n = list[((if (i < 0) 0 else i) + (if (reason == "channel-up") 1 else -1) + list.size) % list.size]
                    playLive(n, list)
                }
                "channel" -> list.firstOrNull { it.id == message }?.let { playLive(it, list) }
                "error" -> note = "This channel won't play.${if (message.isNotEmpty()) " $message" else ""}"
            }
            return
        }
        val v = vod ?: return
        when (reason) {
            // Next pressed: straight on. The episode ended by itself: the Up
            // next screen, which counts down and plays it (or Back stays).
            // The party moved to another episode, or this TV moves to the
            // party's version: "CODE|id|season|episode" (and "|kind" for a film).
            "party" -> message.split('|').takeIf { it.size >= 4 }?.let { p ->
                playTitle(p.getOrNull(4) ?: "tv", p[1].toIntOrNull() ?: v.id, p[2].toIntOrNull() ?: 1, p[3].toIntOrNull() ?: 1, null, party = p[0])
            }
            "next" -> if (v.kind == "tv") {
                starting = Starting(v.id, "", null, null)
                startJob = scope.launch {
                    try {
                        val n = api.next(v.id, v.season, v.episode)
                        val show = runCatching { api.title("tv", v.id).card }.getOrNull()
                        starting = Starting(v.id, show?.title ?: "", show?.backdrop, n)
                        playTitle("tv", v.id, n.season, n.episode, 0.0, party = message)
                    } catch (e: kotlinx.coroutines.CancellationException) {
                        throw e
                    } catch (e: Exception) {
                        starting = null // the last episode
                    }
                }
            }
            "ended" -> if (v.kind == "tv") {
                upNextParty = message // a party carries on to the next episode
                // Covered while the next one is looked up, then the Up next screen.
                starting = Starting(v.id, "", null, null)
                startJob = scope.launch {
                    try {
                        val n = api.next(v.id, v.season, v.episode)
                        val show = runCatching { api.title("tv", v.id).card }.getOrNull()
                        upNext = UpNext(v.id, show?.title ?: "", show?.backdrop, n)
                    } catch (e: kotlinx.coroutines.CancellationException) {
                        throw e
                    } catch (e: Exception) {
                        // the last episode
                    } finally {
                        starting = null
                    }
                }
            }
            "other" -> startJob = scope.launch {
                if (v.party.isEmpty() && api.pickVersionList()) showPicker(v, position.toDouble()) else nextVersion(v, position.toDouble(), "")
            }
            // The wrong video for this title: never this version again; the
            // same number is now the next one.
            "wrong" -> startJob = scope.launch {
                note = "Got it: that version won't be used for this again. Trying the next one…"
                runCatching {
                    api.request("POST", "/api/play/wrong", JSONObject()
                        .put("kind", v.kind).put("tmdbId", v.id).put("season", v.season).put("episode", v.episode).put("release", message))
                }
                openVod(v, 0.0)
            }
            "nosound" -> if (v.silent < 2) {
                v.silent++
                nextVersion(v, position.toDouble(), "Version ${v.option} had no sound on this TV.")
            } else {
                note = "The versions found have sound this TV can't play. Try again later for others."
            }
            "error" -> nextVersion(v, position.toDouble(), "Version ${v.option} wouldn't play.")
        }
    }

    // The version list for v, then the one picked plays from start.
    private suspend fun showPicker(v: Vod, start: Double?) {
        pickVod = v
        pickStart = start
        opening = false
        val title = if (v.kind == "tv") "S${v.season}:E${v.episode}" else ""
        picker = Picker(title, null, if (vod === v && v.options > 1) v.option else 0)
        val path = if (v.kind == "tv") "/api/play/versions/tv/${v.id}/${v.season}/${v.episode}" else "/api/play/versions/movie/${v.id}"
        try {
            val a = api.obj(path)
            val rows = VersionRow.list(a.optJSONArray("versions") ?: JSONArray())
            if (pickVod !== v) return
            picker = picker?.copy(title = a.optString("title").ifEmpty { title }, rows = rows,
                problem = if (rows.isEmpty()) "No versions were found." else "")
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Exception) {
            if (pickVod === v) picker = picker?.copy(rows = emptyList(), problem = e.message ?: "Couldn't find the versions.")
        }
    }

    fun pickVersion(row: VersionRow) {
        val v = pickVod ?: return
        picker = null
        pickVod = null
        v.option = row.option
        v.pick = row.id
        vod = v
        opening = true
        startJob?.cancel()
        startJob = scope.launch {
            try {
                openVod(v, pickStart)
            } finally {
                if (vod === v) opening = false
            }
        }
    }

    fun closePicker() {
        picker = null
        pickVod = null
    }

    private fun nextVersion(v: Vod, position: Double, why: String) {
        if (v.option < v.options) {
            v.option++
            startJob = scope.launch {
                if (why.isNotEmpty()) note = why
                openVod(v, position)
            }
        } else {
            note = "None of the versions found would play."
            starting = starting?.copy(failed = true)
        }
    }

    private fun clock(ms: Long): String =
        java.text.DateFormat.getTimeInstance(java.text.DateFormat.SHORT).format(java.util.Date(ms))
}

internal fun guideStart(size: Int, selected: Int): Int =
    (selected - 200).coerceIn(0, (size - 400).coerceAtLeast(0))
