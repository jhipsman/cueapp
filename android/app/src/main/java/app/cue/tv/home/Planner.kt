@file:OptIn(androidx.tv.material3.ExperimentalTvMaterial3Api::class)

package app.cue.tv.home

import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.tv.material3.Border
import androidx.tv.material3.Card
import androidx.tv.material3.CardDefaults
import androidx.tv.material3.Text
import app.cue.tv.PlayerActivity
import app.cue.tv.Server
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.json.JSONArray
import org.json.JSONObject

// The Planner on the TV: every recording and reminder in one place, as on
// the web's Recordings. Coming up (recordings with their padding, a warning
// where too many overlap, reminders), Recorded (to play or delete) and
// Repeats (a show every time it airs, or a channel's time slot). OK on any
// line opens what can be done with it beside the list; Back closes it.
class PlannerActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val server = Server.address(this) ?: run { finish(); return }
        val api = CueApi(this, server)
        FrameStats.track(this)
        FrameStats.screen = "planner"
        setContent {
            remember { CueTheme.from(api); true }
            val accent = CueTheme.accent
            androidx.tv.material3.MaterialTheme(
                colorScheme = androidx.tv.material3.darkColorScheme(primary = accent, onPrimary = Color.Black, surface = Panel, background = Background),
            ) {
                CompositionLocalProvider(LocalAccent provides accent, LocalApi provides api) {
                    androidx.tv.material3.ProvideTextStyle(androidx.compose.ui.text.TextStyle(fontFamily = Type.text(), fontFeatureSettings = "tnum")) {
                        Box(Modifier.fillMaxSize().background(Background)) {
                            PlannerScreen(api, play = { json ->
                                startActivity(Intent(this@PlannerActivity, PlayerActivity::class.java)
                                    .putExtra(PlayerActivity.EXTRA_JSON, json)
                                    .putExtra(PlayerActivity.EXTRA_SERVER, server))
                            }, close = { finish() })
                        }
                    }
                }
            }
        }
    }

    override fun onDestroy() {
        FrameStats.untrack(this)
        super.onDestroy()
    }
}

// ---- What the server says

data class PlanRecording(
    val id: Long, val channelId: String, val channel: String, val title: String, val start: Long, val stop: Long,
    val status: String, val size: Long, val problem: String, val padBefore: Int, val padAfter: Int, val ruleId: Long,
    val clash: String, val startText: String, val stopText: String,
)

data class PlanReminder(val channelId: String, val channel: String, val title: String, val start: Long, val stop: Long,
    val switch: Boolean, val startText: String, val stopText: String)

data class PlanRepeat(
    val id: Long, val kind: String, val title: String, val channelId: String, val channel: String, val anyChannel: Boolean,
    val days: Int, val time: String, val minutes: Int, val padBefore: Int, val padAfter: Int, val next: Long, val coming: Int,
)

data class Plan(val recordings: List<PlanRecording>, val reminders: List<PlanReminder>, val repeats: List<PlanRepeat>,
    val connections: Int, val canRecord: Boolean)

private fun JSONArray?.each(): List<JSONObject> = if (this == null) emptyList() else (0 until length()).mapNotNull { optJSONObject(it) }

private fun planFrom(o: JSONObject) = Plan(
    o.optJSONArray("recordings").each().map {
        PlanRecording(it.optLong("id"), it.optString("channelId"), it.optString("channel"), it.optString("title"),
            Show.parseTime(it.optString("start")), Show.parseTime(it.optString("stop")), it.optString("status"), it.optLong("size"),
            it.optString("problem"), it.optInt("padBefore"), it.optInt("padAfter"), it.optLong("ruleId"), it.optString("clash"),
            it.optString("start"), it.optString("stop"))
    },
    o.optJSONArray("reminders").each().map {
        PlanReminder(it.optString("channelId"), it.optString("channel"), it.optString("title"), Show.parseTime(it.optString("start")),
            Show.parseTime(it.optString("stop")), it.optBoolean("switch"), it.optString("start"), it.optString("stop"))
    },
    o.optJSONArray("repeats").each().map {
        PlanRepeat(it.optLong("id"), it.optString("kind"), it.optString("title"), it.optString("channelId"), it.optString("channel"),
            it.optBoolean("anyChannel"), it.optInt("days"), it.optString("time"), it.optInt("minutes"), it.optInt("padBefore"),
            it.optInt("padAfter"), it.optString("next").takeIf { s -> s.isNotEmpty() }?.let { s -> Show.parseTime(s) } ?: 0L, it.optInt("coming"))
    },
    o.optInt("connections", 1),
    o.optBoolean("canRecord", true),
)

private const val PLANNER = "/api/live/planner"
suspend fun CueApi.planner(): Plan = planFrom(JSONObject(keptGet(PLANNER).ifEmpty { "{}" }))
fun CueApi.savedPlanner(): Plan? = kept(PLANNER)?.let { runCatching { planFrom(JSONObject(it)) }.getOrNull() }

private suspend fun CueApi.recordAgain(r: PlanRecording, early: Int, late: Int) {
    request("PUT", "/api/live/recordings", JSONObject().put("channelId", r.channelId).put("title", r.title)
        .put("start", r.startText).put("stop", r.stopText).put("earlyMin", early).put("lateMin", late))
}

private suspend fun CueApi.addRepeat(body: JSONObject) {
    request("PUT", "/api/live/recording-rules", body)
}

// ---- The screen

private enum class PlanTab(val label: String) { Coming("Coming up"), Recorded("Recorded"), Repeats("Repeats") }

// One line of the list: what it is, and what OK offers for it.
private sealed class PlanLine(val key: String) {
    class Rec(val r: PlanRecording) : PlanLine("r${r.id}")
    class Rem(val m: PlanReminder) : PlanLine("m${m.channelId}|${m.start}")
    class Rep(val x: PlanRepeat) : PlanLine("x${x.id}")
    object AddSlot : PlanLine("add-slot")
}

private val EarlySteps = listOf(0, 1, 2, 5, 10, 15, 30)
private val LateSteps = listOf(0, 2, 5, 10, 15, 30, 60, 120)
private val LengthSteps = listOf(30, 60, 90, 120, 150, 180, 240)
private fun next(list: List<Int>, now: Int): Int = list.firstOrNull { it > now } ?: list.first()

private fun minutesOf(sec: Int) = (sec + 30) / 60

private fun dayAndTime(ms: Long): String {
    if (ms == 0L) return ""
    val cal = java.util.Calendar.getInstance()
    val today = cal.get(java.util.Calendar.DAY_OF_YEAR) to cal.get(java.util.Calendar.YEAR)
    cal.timeInMillis = ms
    val day = cal.get(java.util.Calendar.DAY_OF_YEAR) to cal.get(java.util.Calendar.YEAR)
    cal.add(java.util.Calendar.DAY_OF_YEAR, -1)
    val dayBefore = cal.get(java.util.Calendar.DAY_OF_YEAR) to cal.get(java.util.Calendar.YEAR)
    val name = when (today) {
        day -> "Today"
        dayBefore -> "Tomorrow"
        else -> java.text.SimpleDateFormat("EEE d MMM", java.util.Locale.getDefault()).format(java.util.Date(ms))
    }
    return "$name ${clockTime(ms)}"
}

private val DayNames = listOf("Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat")
private fun daysText(days: Int): String = when (days and 127) {
    127 -> "Every day"
    0b0111110 -> "Weekdays"
    0b1000001 -> "Weekends"
    else -> DayNames.filterIndexed { i, _ -> days and (1 shl i) != 0 }.joinToString(", ")
}

private fun sizeText(bytes: Long): String =
    if (bytes >= 1L shl 30) "%.1f GB".format(bytes / (1L shl 30).toDouble()) else "${maxOf(1, bytes / (1L shl 20))} MB"

@Composable
fun PlannerScreen(api: CueApi, play: (String) -> Unit, close: () -> Unit) {
    val scope = rememberCoroutineScope()
    var plan by remember { mutableStateOf(api.savedPlanner()) }
    var problem by remember { mutableStateOf("") }
    var tab by remember { mutableStateOf(PlanTab.Coming) }
    var open by remember { mutableStateOf<PlanLine?>(null) } // the line whose actions show
    var note by remember { mutableStateOf("") } // what just happened
    var refresh by remember { mutableStateOf(0) }
    val actionFocus = remember { FocusRequester() }
    val tabFocus = remember { FocusRequester() }
    val rowFocus = remember { mutableMapOf<String, FocusRequester>() }
    var back by remember { mutableStateOf<String?>(null) } // the line to highlight again when the actions close

    LaunchedEffect(refresh) {
        while (true) {
            try {
                plan = api.planner()
                problem = ""
            } catch (e: Exception) {
                if (plan == null) problem = e.message ?: "Couldn't load the Planner."
            }
            delay(30_000)
        }
    }
    // Does something, then loads the Planner again and closes the actions.
    fun act(done: String, f: suspend () -> Unit) {
        scope.launch {
            try {
                f()
                note = done
            } catch (e: Exception) {
                note = e.message ?: "That didn't work."
            }
            back = open?.key
            open = null
            refresh++
        }
    }
    BackHandler {
        if (open != null) {
            back = open?.key
            open = null
        } else close()
    }

    val now = System.currentTimeMillis()
    val p = plan
    val lines: List<PlanLine> = when (tab) {
        PlanTab.Coming -> {
            val recs = p?.recordings.orEmpty()
                .filter { (it.status == "scheduled" || it.status == "recording" || it.status == "skipped") && it.stop > now }
                .map { PlanLine.Rec(it) to it.start }
            val rems = p?.reminders.orEmpty().map { PlanLine.Rem(it) to it.start }
            (recs + rems).sortedBy { it.second }.map { it.first }
        }
        PlanTab.Recorded -> p?.recordings.orEmpty().filter { it.status == "done" || it.status == "failed" }.map { PlanLine.Rec(it) }
        PlanTab.Repeats -> p?.repeats.orEmpty().map { PlanLine.Rep(it) } + PlanLine.AddSlot
    }
    val clashes = p?.recordings.orEmpty().count { it.clash.isNotEmpty() && it.status != "skipped" && it.stop > now }

    // The highlight: into the actions when they open; back on the line they
    // were for when they close (or the first line, or the tabs when the
    // list is empty), once the list is there.
    val firstKey = lines.firstOrNull()?.key
    LaunchedEffect(open, firstKey, tab) {
        if (open != null) {
            runCatching { actionFocus.requestFocus() }
            return@LaunchedEffect
        }
        delay(50) // the list drawn first
        val target = back?.takeIf { k -> lines.any { it.key == k } } ?: firstKey
        val ok = target?.let { k -> rowFocus[k]?.let { f -> runCatching { f.requestFocus() }.isSuccess } } ?: false
        if (!ok) runCatching { tabFocus.requestFocus() }
    }

    Row(Modifier.fillMaxSize()) {
        Column(Modifier.weight(1f).fillMaxHeight().padding(start = Gutter, end = 24.dp, top = 36.dp)) {
            Text("Planner", fontSize = 30.sp, fontWeight = FontWeight.Bold, color = Color.White)
            Text("Recordings and reminders, here and on every Cue", fontSize = 13.sp, color = Dim)
            Spacer(Modifier.height(16.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                PlanTab.values().forEach { t ->
                    val count = when (t) {
                        PlanTab.Coming -> p?.let { it.recordings.count { r -> (r.status == "scheduled" || r.status == "recording") && r.stop > now } + it.reminders.size }
                        PlanTab.Recorded -> p?.recordings?.count { it.status == "done" }
                        PlanTab.Repeats -> p?.repeats?.size
                    }
                    ChoiceTab(if (count != null && count > 0) "${t.label}  $count" else t.label, tab == t,
                        modifier = if (tab == t) Modifier.focusRequester(tabFocus) else Modifier) {
                        tab = t
                        open = null
                        back = null
                    }
                }
            }
            if (clashes > 0) {
                Spacer(Modifier.height(12.dp))
                Row(Modifier.clip(RoundedCornerShape(10.dp)).background(Color(0x26F59E0B)).padding(horizontal = 14.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    Text("⚠", fontSize = 16.sp, color = Color(0xFFFCD34D))
                    Spacer(Modifier.width(10.dp))
                    val plays = if ((p?.connections ?: 1) == 1) "one channel" else "${p?.connections} channels"
                    Text("${if (clashes == 1) "A recording overlaps others" else "$clashes recordings overlap others"}: your provider plays $plays at a time, and watching takes one too.",
                        fontSize = 13.sp, color = Color(0xFFFCD34D))
                }
            }
            if (p?.canRecord == false) {
                Spacer(Modifier.height(10.dp))
                Text("This server can't record (ffmpeg isn't installed). Reminders still work.", fontSize = 13.sp, color = Color(0xFFFCA5A5))
            }
            if (note.isNotEmpty()) {
                Spacer(Modifier.height(10.dp))
                Text(note, fontSize = 13.sp, color = Dim)
            }
            Spacer(Modifier.height(14.dp))
            when {
                p == null && problem.isNotEmpty() -> Text(problem, fontSize = 15.sp, color = Color.White)
                p == null -> Text("Loading…", fontSize = 15.sp, color = Dim)
                lines.isEmpty() -> Text(
                    when (tab) {
                        PlanTab.Coming -> "Nothing coming up. Pick a show in the guide to record it or be reminded, or add a repeat."
                        PlanTab.Recorded -> "Nothing recorded yet. Recordings are kept for 30 days."
                        PlanTab.Repeats -> ""
                    }, fontSize = 15.sp, color = Dim,
                )
                else -> LazyColumn(
                    Modifier.fillMaxWidth(),
                    contentPadding = PaddingValues(bottom = 40.dp, top = 4.dp, end = 8.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    items(lines, key = { it.key }) { line ->
                        val f = rowFocus.getOrPut(line.key) { FocusRequester() }
                        PlanRow(line, selected = open?.key == line.key, modifier = Modifier.focusRequester(f)) { open = line }
                    }
                }
            }
        }
        // What can be done with the line picked.
        val o = open
        if (o != null) {
            Column(
                Modifier.width(360.dp).fillMaxHeight().background(Panel).padding(horizontal = 24.dp, vertical = 36.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                PlanActions(api, o, p, actionFocus, play, ::act)
            }
        }
    }
}

@Composable
private fun PlanRow(line: PlanLine, selected: Boolean, modifier: Modifier = Modifier, onClick: () -> Unit) {
    val shape = RoundedCornerShape(12.dp)
    Card(
        onClick = onClick,
        modifier = modifier.fillMaxWidth().height(72.dp),
        shape = CardDefaults.shape(shape),
        scale = CardDefaults.scale(focusedScale = 1.02f),
        border = CardDefaults.border(
            border = Border(BorderStroke(if (selected) 2.dp else 1.dp, if (selected) Color(0x99FFFFFF) else Color(0x14FFFFFF)), shape = shape),
            focusedBorder = Border(BorderStroke(2.dp, Color.White), shape = shape),
        ),
        colors = CardDefaults.colors(containerColor = Color(0x14FFFFFF), focusedContainerColor = Color(0x2EFFFFFF)),
    ) {
        Row(Modifier.fillMaxSize().padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
            val (title, sub, status, statusColor) = when (line) {
                is PlanLine.Rec -> {
                    val r = line.r
                    val mins = ((r.stop - r.start) / 60_000).toInt()
                    val st = when (r.status) {
                        "recording" -> "● Recording now"
                        "scheduled" -> if (r.ruleId != 0L) "Recording · repeat" else "Recording"
                        "skipped" -> "Skipped"
                        "done" -> "Recorded · ${sizeText(r.size)}"
                        else -> "Didn't record" + if (r.problem.isNotEmpty()) ": ${r.problem}" else ""
                    }
                    val col = when {
                        r.clash.isNotEmpty() && r.status == "scheduled" -> Color(0xFFFCD34D)
                        r.status == "recording" -> Color(0xFFF87171)
                        r.status == "failed" -> Color(0xFFFCA5A5)
                        else -> Dim
                    }
                    Quad(r.title, "${r.channel} · ${dayAndTime(r.start)} · $mins min", if (r.clash.isNotEmpty() && r.status == "scheduled") "⚠ $st · clashes" else st, col)
                }
                is PlanLine.Rem -> Quad(line.m.title, "${line.m.channel} · ${dayAndTime(line.m.start)}",
                    if (line.m.switch) "Reminder · switches to it" else "Reminder", Dim)
                is PlanLine.Rep -> {
                    val x = line.x
                    val what = if (x.kind == "show") (if (x.anyChannel) "Every episode, any channel" else "Every episode on ${x.channel}")
                    else "${x.channel} · ${daysText(x.days)} at ${x.time} · ${x.minutes} min"
                    Quad(x.title.ifEmpty { x.channel }, what,
                        if (x.next > 0) "Next: ${dayAndTime(x.next)}" + (if (x.coming > 1) " · ${x.coming} coming up" else "") else "Nothing in the guide yet", Dim)
                }
                PlanLine.AddSlot -> Quad("＋  Record a time slot", "A channel at the same time on the days you pick", "", Dim)
            }
            Column(Modifier.weight(1f)) {
                Text(title, fontSize = 16.sp, fontWeight = FontWeight.SemiBold, color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(sub, fontSize = 12.sp, color = Dim, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            if (status.isNotEmpty()) {
                Spacer(Modifier.width(12.dp))
                Text(status, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = statusColor, maxLines = 1)
            }
        }
    }
}

private data class Quad(val a: String, val b: String, val c: String, val d: Color)

@Composable
private fun PlanActions(api: CueApi, line: PlanLine, plan: Plan?, first: FocusRequester, play: (String) -> Unit, act: (String, suspend () -> Unit) -> Unit) {
    val focus = Modifier.focusRequester(first)
    when (line) {
        is PlanLine.Rec -> {
            val r = line.r
            Text(r.title, fontSize = 20.sp, fontWeight = FontWeight.Bold, color = Color.White, maxLines = 2, overflow = TextOverflow.Ellipsis)
            Text("${r.channel} · ${dayAndTime(r.start)}", fontSize = 13.sp, color = Dim)
            if (r.clash.isNotEmpty() && r.status == "scheduled") Text(r.clash, fontSize = 13.sp, color = Color(0xFFFCD34D))
            when (r.status) {
                "done" -> {
                    Pill("Play", primary = true, modifier = focus) {
                        act("") {
                            val o = api.obj("/api/live/recordings/${r.id}/play")
                            val json = JSONObject()
                                .put("url", api.server + o.optString("url"))
                                .put("title", r.title)
                                .put("subtitle", "${r.channel} · recorded ${dayAndTime(r.start)}")
                                .put("startSec", 0)
                                .put("kind", "recording")
                                .put("thumbs", o.optString("convert"))
                                .put("token", api.profileToken)
                                .put("accent", api.accent)
                            play(json.toString())
                        }
                    }
                    Pill("Delete") { act("Deleted ${r.title}.") { api.request("DELETE", "/api/live/recordings/${r.id}") } }
                }
                "failed" -> Pill("Delete", modifier = focus) { act("Deleted ${r.title}.") { api.request("DELETE", "/api/live/recordings/${r.id}") } }
                "skipped" -> Pill("Record it after all", primary = true, modifier = focus) {
                    act("${r.title} will record.") { api.recordAgain(r, minutesOf(r.padBefore), minutesOf(r.padAfter)) }
                }
                "recording" -> {
                    Text("Recording now, until ${clockTime(r.stop + r.padAfter * 1000L)}.", fontSize = 13.sp, color = Dim)
                    Pill("Run on longer: ${minutesOf(r.padAfter)} min late", modifier = focus) {
                        act("") { api.recordAgain(r, minutesOf(r.padBefore), next(LateSteps, minutesOf(r.padAfter))) }
                    }
                    Pill("Stop recording") { act("Stopped ${r.title}.") { api.request("DELETE", "/api/live/recordings/${r.id}") } }
                }
                else -> {
                    Pill("Start early: ${minutesOf(r.padBefore)} min", modifier = focus) {
                        act("") { api.recordAgain(r, next(EarlySteps, minutesOf(r.padBefore)), minutesOf(r.padAfter)) }
                    }
                    Pill("Run on late: ${minutesOf(r.padAfter)} min") {
                        act("") { api.recordAgain(r, minutesOf(r.padBefore), next(LateSteps, minutesOf(r.padAfter))) }
                    }
                    if (r.ruleId == 0L) Pill("Record every episode") {
                        act("Every ${r.title} will record, on any channel.") {
                            api.addRepeat(JSONObject().put("kind", "show").put("title", r.title).put("channelId", r.channelId)
                                .put("earlyMin", minutesOf(r.padBefore)).put("lateMin", minutesOf(r.padAfter)))
                        }
                    }
                    Pill(if (r.ruleId != 0L) "Skip this episode" else "Cancel recording") {
                        act(if (r.ruleId != 0L) "Skipped this ${r.title}." else "Cancelled ${r.title}.") { api.request("DELETE", "/api/live/recordings/${r.id}") }
                    }
                }
            }
        }
        is PlanLine.Rem -> {
            val m = line.m
            Text(m.title, fontSize = 20.sp, fontWeight = FontWeight.Bold, color = Color.White, maxLines = 2, overflow = TextOverflow.Ellipsis)
            Text("${m.channel} · ${dayAndTime(m.start)}", fontSize = 13.sp, color = Dim)
            Pill(if (m.switch) "Switches to it: on" else "Switch to it when it starts: off", modifier = focus) {
                act("") {
                    api.request("PUT", "/api/live/reminders", JSONObject().put("channelId", m.channelId).put("title", m.title)
                        .put("start", m.startText).put("stop", m.stopText).put("switch", !m.switch))
                }
            }
            if (plan?.canRecord != false) Pill("Record it instead") {
                act("${m.title} will record.") {
                    api.request("PUT", "/api/live/recordings", JSONObject().put("channelId", m.channelId).put("title", m.title)
                        .put("start", m.startText).put("stop", m.stopText))
                }
            }
            Pill("Remove reminder") {
                act("Reminder removed.") { api.request("DELETE", "/api/live/reminders?channel=${api.q(m.channelId)}&start=${api.q(m.startText)}") }
            }
        }
        is PlanLine.Rep -> {
            val x = line.x
            Text(x.title.ifEmpty { x.channel }, fontSize = 20.sp, fontWeight = FontWeight.Bold, color = Color.White, maxLines = 2, overflow = TextOverflow.Ellipsis)
            fun body(early: Int = minutesOf(x.padBefore), late: Int = minutesOf(x.padAfter), any: Boolean = x.anyChannel): JSONObject {
                val o = JSONObject().put("kind", x.kind).put("title", x.title).put("channelId", x.channelId).put("earlyMin", early).put("lateMin", late)
                if (x.kind == "show") o.put("anyChannel", any)
                else o.put("days", x.days).put("time", x.time).put("minutes", x.minutes).put("tz", java.util.TimeZone.getDefault().id)
                return o
            }
            Pill("Start early: ${minutesOf(x.padBefore)} min", modifier = focus) { act("") { api.addRepeat(body(early = next(EarlySteps, minutesOf(x.padBefore)))) } }
            Pill("Run on late: ${minutesOf(x.padAfter)} min") { act("") { api.addRepeat(body(late = next(LateSteps, minutesOf(x.padAfter)))) } }
            if (x.kind == "show" && x.channel.isNotEmpty()) {
                Pill(if (x.anyChannel) "On any channel" else "Only on ${x.channel}") { act("") { api.addRepeat(body(any = !x.anyChannel)) } }
            }
            Pill("Stop this repeat") { act("Stopped. What's recorded stays.") { api.request("DELETE", "/api/live/recording-rules/${x.id}") } }
        }
        PlanLine.AddSlot -> SlotMaker(api, first, act)
    }
}

// Making a time slot with the remote: each button steps through its
// choices; the channel opens a list.
@Composable
private fun SlotMaker(api: CueApi, first: FocusRequester, act: (String, suspend () -> Unit) -> Unit) {
    var channels by remember { mutableStateOf(api.savedChannels()?.channels.orEmpty().filter { !it.divider && !it.copy }) }
    LaunchedEffect(Unit) {
        runCatching { api.channels() }.getOrNull()?.let { l -> channels = l.channels.filter { !it.divider && !it.copy } }
    }
    var channel by remember { mutableStateOf<Channel?>(null) }
    var picking by remember { mutableStateOf(false) }
    val dayChoices = remember {
        val today = java.util.Calendar.getInstance().get(java.util.Calendar.DAY_OF_WEEK) - 1
        listOf(127, 0b0111110, 0b1000001, 1 shl today)
    }
    var days by remember { mutableStateOf(127) }
    var at by remember { mutableStateOf(20 * 60) } // minutes past midnight
    var length by remember { mutableStateOf(60) }
    val pickFocus = remember { FocusRequester() }
    LaunchedEffect(picking) { if (picking) runCatching { pickFocus.requestFocus() } }

    if (picking) {
        Text("Pick a channel", fontSize = 18.sp, fontWeight = FontWeight.Bold, color = Color.White)
        LazyColumn(Modifier.fillMaxWidth().focusRequester(pickFocus), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            items(channels, key = { it.id }) { c ->
                Pill((if (c.num > 0) "${c.num}  " else "") + c.name, modifier = Modifier.fillMaxWidth()) {
                    channel = c
                    picking = false
                }
            }
        }
        return
    }
    Text("Record a time slot", fontSize = 20.sp, fontWeight = FontWeight.Bold, color = Color.White)
    Text("The same channel at the same time, on the days you pick.", fontSize = 13.sp, color = Dim)
    Pill(channel?.let { (if (it.num > 0) "${it.num}  " else "") + it.name } ?: "Pick a channel", primary = channel == null, modifier = Modifier.focusRequester(first)) { picking = true }
    Pill(daysText(days)) { days = dayChoices[(dayChoices.indexOf(days) + 1) % dayChoices.size] }
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        Pill("−15") { at = (at - 15 + 24 * 60) % (24 * 60) }
        Text("%02d:%02d".format(at / 60, at % 60), fontSize = 18.sp, fontWeight = FontWeight.Bold, color = Color.White)
        Pill("+15") { at = (at + 15) % (24 * 60) }
    }
    Pill("For ${if (length < 60) "$length min" else if (length % 60 == 0) "${length / 60} h" else "${length / 60} h ${length % 60} min"}") { length = next(LengthSteps, length) }
    val c = channel
    if (c != null) {
        Spacer(Modifier.height(6.dp))
        Pill("Record it", primary = true) {
            act("${c.name} will record ${daysText(days).lowercase()} at %02d:%02d.".format(at / 60, at % 60)) {
                api.addRepeat(JSONObject().put("kind", "slot").put("channelId", c.id).put("days", days)
                    .put("time", "%02d:%02d".format(at / 60, at % 60)).put("minutes", length).put("tz", java.util.TimeZone.getDefault().id))
            }
        }
    }
}
