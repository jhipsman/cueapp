package me.cuetv.player

import android.os.Bundle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontVariation
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.*
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.*
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import androidx.media3.exoplayer.ExoPlayer
import kotlinx.coroutines.*

private val ink = Color(0xff091824)
private val muted = Color(0xffd4dae7)
private enum class Page { Start, Search, Results, Favorites, Options, Welcome, Phone, Sources, M3U, Xtream, Loading, Home, Accounts, Confirm, Debrid, Groups, Browse, Forget, Retry }

@OptIn(androidx.compose.ui.text.ExperimentalTextApi::class)
@Composable
private fun cueTypography(): Typography {
    val assets = LocalContext.current.assets
    return remember(assets) {
        val family = FontFamily(listOf(400, 500, 600, 700).map { weight ->
            Font("fonts/InterVariable.ttf", assets, FontWeight(weight),
                variationSettings = FontVariation.Settings(FontVariation.weight(weight)))
        })
        val base = Typography()
        Typography(
            bodyLarge = base.bodyLarge.copy(fontFamily = family, letterSpacing = 0.sp),
            bodyMedium = base.bodyMedium.copy(fontFamily = family, letterSpacing = 0.sp),
            bodySmall = base.bodySmall.copy(fontFamily = family, letterSpacing = 0.sp),
            labelLarge = base.labelLarge.copy(fontFamily = family, letterSpacing = 0.sp),
            labelSmall = base.labelSmall.copy(fontFamily = family, letterSpacing = 0.sp)
        )
    }
}

@Composable
internal fun CueTheme(content: @Composable () -> Unit) {
    MaterialTheme(typography = cueTypography(), colorScheme = darkColorScheme(primary = Color.White, onPrimary = ink),
        content = content)
}

class MainActivity : ComponentActivity() {
    internal var player: ExoPlayer? = null
        private set
    internal var stopped = false
        private set

    @androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Media3 can log malformed HLS lines containing signed URLs before
        // dispatching the sanitized error to the playback UI.
        androidx.media3.common.util.Log.setLogLevel(androidx.media3.common.util.Log.LOG_LEVEL_OFF)
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        setContent {
            CueTheme {
                Cue(remember { Vault(applicationContext) }, remember { Sources() },
                    remember { getSharedPreferences("display", 0) }) { player = it }
            }
        }
    }

    override fun onStart() {
        super.onStart()
        stopped = false
    }

    override fun onStop() {
        stopped = true
        player?.pause()
        super.onStop()
    }
}

@Composable
internal fun Cue(
    vault: Vault,
    sources: Sources,
    prefs: android.content.SharedPreferences,
    phone: @Composable ((PhoneSubmission) -> Unit, () -> Unit) -> Unit = { ready, manual ->
        PhoneSetup(ready, manual)
    },
    active: (ExoPlayer?) -> Unit
) {
    val ctx = LocalContext.current
    val bufferTarget = remember(ctx) {
        val manager = ctx.getSystemService(android.app.ActivityManager::class.java)
        constrainedBufferBytes(manager.memoryClass, manager.isLowRamDevice)
    }
    val scope = rememberCoroutineScope()
    var page by remember { mutableStateOf(Page.Start) }
    var accounts by remember { mutableStateOf(Accounts()) }
    var live by remember { mutableStateOf(Shelf()) }
    var videos by remember { mutableStateOf(Shelf()) }
    var demo by remember { mutableStateOf(false) }
    var homePosition by remember { mutableStateOf(HomePosition()) }
    var library by remember { mutableStateOf(Library(emptyList())) }
    var browsingVideos by remember { mutableStateOf(false) }
    var playing by remember { mutableStateOf<Channel?>(null) }
    var error by remember { mutableStateOf("") }
    var address by remember { mutableStateOf("") }
    var user by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var update by remember { mutableStateOf<Accounts?>(null) }
    var job by remember { mutableStateOf<Job?>(null) }
    var refresh by remember { mutableStateOf<Job?>(null) }
    var committing by remember { mutableStateOf(false) }
    var previous by remember { mutableStateOf(Page.Welcome) }
    var forgetVideo by remember { mutableStateOf(false) }
    var setupFrom by remember { mutableStateOf(Page.Welcome) }
    var optionsFrom by remember { mutableStateOf(Page.Browse) }
    var searchFrom by remember { mutableStateOf(Page.Home) }
    var option by remember { mutableStateOf<Channel?>(null) }
    var query by remember { mutableStateOf("") }
    var subset by remember { mutableStateOf<List<Channel>?>(null) }
    var filterDirty by remember { mutableStateOf(false) }
    var resume by remember(live, videos) { mutableStateOf<Channel?>(null) }
    var savedKeys by remember { mutableStateOf(prefs.getStringSet("favorites", null).orEmpty().toSet()) }
    var group by remember { mutableStateOf<String?>(null) }
    val position = remember(library) { MenuPosition() }
    val menu = library.menu
    val welcomeChoice = remember { mutableIntStateOf(0) }
    val sourceChoice = remember { mutableIntStateOf(0) }

    fun go(next: Page) { error = ""; page = next }
    fun clearForm() { address = ""; user = ""; password = ""; update = null }
    fun resetMenus() {
        library = Library(emptyList())
        query = ""; subset = null; group = null; option = null
        homePosition = HomePosition()
    }
    fun refreshHome() {
        refresh?.cancel()
        resetMenus()
        val saved = accounts
        live = Shelf(loading = saved.playlist != null)
        videos = Shelf(loading = saved.debrid != null)
        go(Page.Home)
        refresh = scope.launch {
            sources.refresh(saved) { video, shelf ->
                if (video) videos = shelf else live = shelf
                filterDirty = true
            }
        }
    }
    fun start() {
        go(Page.Start)
        job = scope.launch {
            try {
                val saved = withContext(Dispatchers.IO) {
                    Accounts.decode(vault.read(), prefs.getString("profile", null) ?: "Home")
                }
                accounts = saved
                if (saved.empty) go(Page.Welcome) else refreshHome()
            } catch (cancel: CancellationException) { throw cancel }
            catch (_: Exception) { go(Page.Retry) }
        }
    }

    // An omitted service keeps its own favorites and playback checkpoint.
    // Changing an account must also remove any old in-memory media URLs.
    suspend fun persist(next: Accounts) {
        val old = accounts
        val keys = savedKeys.filterTo(mutableSetOf()) { old.retains(it, next) }
        committing = true
        try {
            withContext(Dispatchers.IO) {
                if (next.empty) vault.clear() else vault.write(next.encode())
                val edit = prefs.edit().remove("profile")
                if (next.empty) edit.clear() else {
                    edit.putStringSet("favorites", keys)
                    val last = prefs.getString("lastVideo", null)
                    if (last != null && !old.retains(last, next)) edit.remove("lastVideo").remove("lastPosition")
                }
                edit.apply()
            }
            savedKeys = keys
            accounts = next
            clearForm()
            resetMenus()
        } finally { committing = false }
    }

    fun importAccounts(change: Accounts) {
        if (job?.isActive == true || committing) return
        val next = accounts.merge(change)
        previous = page
        go(Page.Loading)
        job = scope.launch {
            try {
                val (channels, files) = sources.verify(change)
                ensureActive()
                persist(next)
                refresh?.cancel()
                if (channels != null) live = Shelf(channels)
                if (files != null) videos = Shelf(files)
                if (live.loading || videos.loading) refreshHome() else go(Page.Home)
            } catch (cancel: CancellationException) { throw cancel }
            catch (e: Exception) {
                ensureActive()
                go(previous)
                error = (e as? ImportError)?.message ?: "Couldn’t save these accounts. Check your connection and try again."
            }
        }
    }
    fun remove() {
        if (committing) return
        val reset = previous == Page.Retry
        job = scope.launch {
            try {
                val next = if (reset) Accounts() else accounts.without(forgetVideo)
                persist(next)
                refresh?.cancel()
                if (reset || forgetVideo) videos = Shelf()
                if (reset || !forgetVideo) live = Shelf()
                if (next.empty) {
                    welcomeChoice.intValue = 0; sourceChoice.intValue = 0
                    go(Page.Welcome)
                } else if (live.loading || videos.loading) refreshHome() else go(Page.Home)
            } catch (cancel: CancellationException) { throw cancel }
            catch (_: Exception) { error = "Couldn’t remove this account. Try again." }
        }
    }
    fun manual() {
        try {
            importAccounts(if (page == Page.Debrid) Accounts(accounts.profile, debrid = DebridAccount("real-debrid", password.trim()))
                else Accounts(accounts.profile, sourceUrl(address, if (page == Page.Xtream) user else null, password)))
        } catch (e: ImportError) { error = e.message.orEmpty() }
    }
    fun received(data: PhoneSubmission) {
        if (page != Page.Phone) return
        try {
            val debrid = data.provider?.let { DebridAccount(it, data.token.orEmpty()) }
            update = Accounts(data.profile, data.playlist, debrid)
            go(Page.Confirm)
        } catch (_: ImportError) {
            clearForm(); go(setupFrom); error = "Unsupported account. Scan a new code to try again."
        }
    }
    fun showDemo() {
        clearForm(); resetMenus()
        demo = true
        savedKeys = emptySet()
        live = Shelf(Library(listOf(
            Channel("Color and motion", "Sample channel", "asset:///test.mp4"),
            Channel("Blue lagoon", "Sample channel", "asset:///lagoon.mp4"),
            Channel("Night bloom", "Sample channel", "asset:///bloom.mp4")
        )))
        videos = Shelf(Library(listOf(
            Channel("Test reel", "Sample video", "asset:///test.mp4", "sample:reel"),
            Channel("Solar flare", "Sample video", "asset:///flare.mp4", "sample:flare"),
            Channel("Silk ribbon", "Sample video", "asset:///ribbon.mp4", "sample:ribbon")
        )))
        go(Page.Home)
    }
    fun exitDemo() {
        demo = false; savedKeys = prefs.getStringSet("favorites", null).orEmpty().toSet()
        resetMenus(); live = Shelf(); videos = Shelf()
        go(Page.Welcome)
    }
    fun browse(video: Boolean) {
        browsingVideos = video
        library = (if (video) videos else live).library ?: return
        group = null
        go(Page.Browse)
    }
    fun openGroups() {
        position.cursor = menu.groups.indexOf(group).coerceAtLeast(0)
        go(Page.Groups)
    }
    fun options(channel: Channel) {
        option = channel; optionsFrom = page
        go(Page.Options)
    }
    fun openFilter(favorites: Boolean, from: Page) {
        searchFrom = from; subset = null; position.subsetIndex = 0
        go(if (favorites) Page.Favorites else Page.Search)
    }
    LaunchedEffect(page, playing, live, videos, savedKeys) {
        // A second service may finish loading while the viewer is already
        // browsing the first. Keep playback and its queue stable until Back.
        if (playing != null || page != Page.Results && page != Page.Favorites) return@LaunchedEffect
        if (subset != null && !filterDirty) return@LaunchedEffect
        val favorites = page == Page.Favorites
        val keys = savedKeys
        val term = query
        val channels = live
        val files = videos
        val matches = withContext(Dispatchers.Default) {
            val items = combined(channels, files)
            if (!favorites) items.matching(term) { ensureActive() }
            else if (keys.isEmpty()) emptyList()
            else items.filter { ensureActive(); it.favoriteKey() in keys }
        }
        subset?.getOrNull(position.subsetIndex)?.let { selected ->
            position.subsetIndex = matches.indexOf(selected).coerceAtLeast(0)
        }
        subset = matches
        filterDirty = false
    }
    LaunchedEffect(Unit) { start() }
    BackHandler(playing != null || page !in listOf(Page.Welcome, Page.Start, Page.Retry) && (page != Page.Home || demo)) {
        when {
            committing -> Unit
            playing != null -> playing = null
            page == Page.Loading -> { job?.cancel(); go(previous) }
            page == Page.Groups -> go(Page.Browse)
            page == Page.Search || page == Page.Favorites -> go(searchFrom)
            page == Page.Results -> go(Page.Search)
            page == Page.Options -> go(optionsFrom)
            page == Page.Browse && group != null -> group = null
            page == Page.Browse || page == Page.Accounts -> go(Page.Home)
            page == Page.Home -> exitDemo()
            page == Page.Forget -> go(previous)
            page in listOf(Page.Sources, Page.Phone, Page.Confirm) -> { clearForm(); go(setupFrom) }
            else -> { clearForm(); go(Page.Sources) }
        }
    }
    Box(Modifier.fillMaxSize().background(Brush.linearGradient(listOf(ink, Color(0xff10172a))))) {
        if (playing == null && page != Page.Browse && page != Page.Groups && page != Page.Results && page != Page.Favorites) Sunset()
        Column(Modifier.fillMaxSize().padding(horizontal = 54.dp, vertical = 24.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Image(painterResource(R.drawable.mark), null, Modifier.size(30.dp))
                Text(" Cue", fontSize = 23.sp, letterSpacing = (-0.5).sp, color = Color.White, fontWeight = FontWeight.Bold)
                Spacer(Modifier.weight(1f))
                Text(when (page) {
                    Page.Sources -> "SETUP"
                    Page.Phone, Page.M3U, Page.Xtream, Page.Debrid -> "CONNECT"
                    Page.Confirm -> "REVIEW"
                    Page.Groups -> "CHANNEL GROUPS"
                    Page.Home, Page.Browse -> if (demo) "OFFLINE DEMO" else accounts.profile.take(18)
                    else -> ""
                }, color = muted, fontSize = 13.sp, letterSpacing = 0.8.sp)
            }
            Spacer(Modifier.height(14.dp))
            if (playing == null) key(page) {
                val lowMemory = bufferTarget != null
                val reveal = remember { androidx.compose.animation.core.Animatable(if (lowMemory) 1f else 0f) }
                if (!lowMemory && page != Page.Groups && page != Page.Browse && page != Page.Results && page != Page.Favorites) {
                    LaunchedEffect(Unit) { reveal.animateTo(1f, androidx.compose.animation.core.tween(180)) }
                }
                if (page == Page.Home) {
                    LaunchedEffect(live, videos) {
                        val id = if (demo) null else prefs.getString("lastVideo", null)
                        val items = if (id?.startsWith("v:") == true) videos.items else live.items
                        resume = if (id == null) null else withContext(Dispatchers.Default) {
                            items.resumeItem(id) { ensureActive() }
                        }
                    }
                    HomeScreen(live, videos, demo || accounts.playlist != null, demo || accounts.debrid != null,
                        resume, homePosition, demo, browse = ::browse, play = { playing = it },
                        search = { openFilter(false, page) }, favorites = { openFilter(true, page) },
                        accounts = { if (demo) exitDemo() else go(Page.Accounts) })
                } else if (page == Page.Results || page == Page.Favorites) {
                    val favorites = page == Page.Favorites
                    Text(if (favorites) "Favorites" else "Search results", color = Color.White,
                        fontSize = 30.sp, lineHeight = 36.sp, letterSpacing = (-0.65).sp, fontWeight = FontWeight.Bold)
                    Spacer(Modifier.height(12.dp))
                    val matches = subset
                    when {
                        matches == null -> CircularProgressIndicator()
                        matches.isEmpty() -> {
                            Copy(if (favorites) "Press Right on a channel or video in the list to add it here." else "No matches. Try a different title, channel or group.")
                            Spacer(Modifier.height(16.dp))
                            Action(when {
                                !favorites -> "Edit search"
                                searchFrom == Page.Home -> "Back to Home"
                                browsingVideos -> "Back to videos"
                                else -> "Back to channels"
                            }, first = true) {
                                go(if (favorites) searchFrom else Page.Search)
                            }
                        }
                        else -> key(matches) {
                            MenuRows(matches.size, position.subsetIndex, { matches[it].name }, { matches[it].group },
                                { position.subsetIndex = it }, onRight = { options(matches[it]) }) { playing = matches[it] }
                        }
                    }
                } else if (page == Page.Groups) {
                    Heading("Choose a group")
                    Spacer(Modifier.height(12.dp))
                    MenuRows(menu.groups.size, position.cursor,
                        { menu.groups[it] ?: "All channels" },
                        { menu.rows(menu.groups[it]).size.toString() },
                        { position.cursor = it }) { i ->
                        position.returnAction = null
                        group = menu.groups[i]
                        go(Page.Browse)
                    }
                } else if (page == Page.Browse) {
                    val restore = remember(group) { position.takeAction() }
                    val search = remember { FocusRequester() }
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(if (browsingVideos) "My videos" else group ?: "Channels",
                            Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.Ellipsis,
                            color = Color.White, fontSize = 30.sp, lineHeight = 36.sp, letterSpacing = (-0.65).sp, fontWeight = FontWeight.SemiBold)
                        Action("Search", Modifier.width(106.dp).focusRequester(search), first = restore == BrowserAction.Search) {
                            position.returnAction = BrowserAction.Search
                            openFilter(false, page)
                        }
                        Spacer(Modifier.width(10.dp))
                        Action("Favorites", Modifier.width(122.dp), first = restore == BrowserAction.Favorites) {
                            position.returnAction = BrowserAction.Favorites
                            openFilter(true, page)
                        }
                        Spacer(Modifier.width(10.dp))
                        if (!demo && menu.groups.size > 2) {
                            Action("Groups", Modifier.width(136.dp), first = restore == BrowserAction.Groups) {
                                position.returnAction = BrowserAction.Groups
                                openGroups()
                            }
                            Spacer(Modifier.width(10.dp))
                        }
                        Action("Home", Modifier.width(105.dp)) { go(Page.Home) }
                    }
                    Spacer(Modifier.height(12.dp))
                    Copy(when {
                        browsingVideos -> "Press Right for video options"
                        menu.groups.size > 2 -> "Left for groups    ·    Right for channel options"
                        else -> "Press Right for channel options"
                    })
                    Spacer(Modifier.height(10.dp))
                    val rows = menu.rows(group)
                    key(group) {
                        MenuRows(rows.size, position.selected(group), { rows[it].name }, { rows[it].group },
                            { position.moved(group, it) },
                            onLeft = if (menu.groups.size > 2) ({ openGroups() }) else null,
                            onRight = { options(rows[it]) }, focusList = restore == null, firstUp = search) { playing = rows[it] }
                    }
                } else Column(Modifier.fillMaxSize().then(if (lowMemory) Modifier else Modifier.graphicsLayer { alpha = reveal.value; translationY = 24f * (1f-reveal.value) }).verticalScroll(rememberScrollState()),
                    verticalArrangement = Arrangement.spacedBy(10.dp, Alignment.CenterVertically)) {
                    when (page) {
                        Page.Search -> {
                            Heading("Search")
                            Field("Channel, group or video", query, first = true, keyboard = KeyboardType.Text) { query = it.take(80) }
                            Action("Show results") { subset = null; position.subsetIndex = 0; go(Page.Results) }
                        }
                        Page.Options -> option?.let { channel ->
                            val id = remember(channel) { channel.favoriteKey() }
                            val saved = id in savedKeys
                            Text(channel.name, color = Color.White, fontSize = 30.sp, lineHeight = 36.sp, letterSpacing = (-0.65).sp, maxLines = 2,
                                overflow = TextOverflow.Ellipsis, fontWeight = FontWeight.Bold)
                            Copy(channel.group)
                            Action(if (saved) "Remove from favorites" else "Add to favorites", first = true) {
                                savedKeys = if (saved) savedKeys - id else savedKeys + id
                                if (!demo) prefs.edit().putStringSet("favorites", savedKeys).apply()
                                if (optionsFrom == Page.Favorites) {
                                    // The current subset is already in playlist order. Avoid a full
                                    // SHA-256 scan of every provider URL on each removal.
                                    subset = subset?.let { position.removeFavorite(it, channel) }
                                }
                                go(optionsFrom)
                            }
                            if (optionsFrom == Page.Browse) {
                                Action(if (browsingVideos) "Search videos" else "Search channels") { openFilter(false, optionsFrom) }
                                Action("Favorites") { openFilter(true, optionsFrom) }
                            }
                            Action("Cancel") { go(optionsFrom) }
                        }
                        Page.Welcome -> {
                            Heading("Welcome to Cue")
                            Copy("Your IPTV and Real-Debrid videos, together.\nBring your own accounts. No content is included.")
                            if (error.isNotEmpty()) Copy(error)
                            Spacer(Modifier.height(6.dp))
                            Action("Set up with phone", icon = R.drawable.setup_phone, first = welcomeChoice.intValue == 0) {
                                welcomeChoice.intValue = 0; setupFrom = page; go(Page.Phone)
                            }
                            Action("Set up on TV", icon = R.drawable.setup_tv, first = welcomeChoice.intValue == 1) {
                                welcomeChoice.intValue = 1; setupFrom = page; go(Page.Sources)
                            }
                            Action("Try the offline demo", icon = R.drawable.setup_demo, first = welcomeChoice.intValue == 2) {
                                welcomeChoice.intValue = 2; showDemo()
                            }
                            if (BuildConfig.CONNECT_ORIGIN.isEmpty()) Copy("Preview build · Phone setup opens the offline demo only.")
                        }
                        Page.Phone -> {
                            phone({ data ->
                                if (page == Page.Phone) {
                                    if (data.playlist == null && data.provider == null) showDemo()
                                    else received(data)
                                }
                            }, { clearForm(); go(Page.Sources) })
                        }
                        Page.Confirm -> update?.let { incoming ->
                            Heading("Connect to this TV?")
                            Copy("Only accept if you just sent these details from your phone.")
                            Copy("Profile  ·  " + incoming.profile)
                            incoming.playlist?.let {
                                val action = if (accounts.playlist == null) "Add IPTV" else "Replace IPTV"
                                Copy(action + "  ·  " + java.net.URI(it).host)
                            }
                            if (incoming.debrid != null) Copy(if (accounts.debrid == null) "Add Real-Debrid" else "Replace Real-Debrid account")
                            if (error.isNotEmpty()) Copy(error)
                            Action("Connect accounts", first = true) { importAccounts(incoming) }
                            Action("Discard") { clearForm(); go(setupFrom) }
                        }
                        Page.Accounts -> {
                            Heading("Accounts")
                            Copy("IPTV   ·   " + sourceStatus(live, accounts.playlist != null))
                            Copy("Real-Debrid   ·   " + sourceStatus(videos, accounts.debrid != null))
                            if (error.isNotEmpty()) Copy(error)
                            val canPair = BuildConfig.CONNECT_ORIGIN.isNotEmpty()
                            if (canPair) Action("Connect with phone", first = true, icon = R.drawable.setup_phone) {
                                setupFrom = page; go(Page.Phone)
                            }
                            Action("Set up on TV", first = !canPair, icon = R.drawable.setup_tv) {
                                setupFrom = page; go(Page.Sources)
                            }
                            Action("Refresh Home") { refreshHome() }
                            if (accounts.playlist != null) Action("Remove IPTV") {
                                previous = page; forgetVideo = false; go(Page.Forget)
                            }
                            if (accounts.debrid != null) Action("Remove Real-Debrid") {
                                previous = page; forgetVideo = true; go(Page.Forget)
                            }
                        }
                        Page.Sources -> {
                            Heading("Choose a service")
                            Copy("Connect either service now. Add the other from Accounts.")
                            Action("Playlist URL", icon = R.drawable.setup_list, first = sourceChoice.intValue == 0) {
                                sourceChoice.intValue = 0; go(Page.M3U)
                            }
                            Action("Xtream login", icon = R.drawable.setup_lock, first = sourceChoice.intValue == 1) {
                                sourceChoice.intValue = 1; go(Page.Xtream)
                            }
                            Action("Real-Debrid", icon = R.drawable.setup_demo, first = sourceChoice.intValue == 2) {
                                sourceChoice.intValue = 2; go(Page.Debrid)
                            }
                        }
                        Page.Debrid -> {
                            Heading("Real-Debrid")
                            Copy("Use your personal token from real-debrid.com/apitoken.\nCue reads playable videos in your 100 most recent downloads.")
                            Field("API token", password, first = true, secret = true) { password = it.take(1024) }
                            if (error.isNotEmpty()) Copy(error)
                            Action(if (accounts.debrid == null) "Connect Real-Debrid" else "Replace Real-Debrid") { manual() }
                        }
                        Page.M3U, Page.Xtream -> {
                            val xtream = page == Page.Xtream
                            Heading(if (xtream) "Xtream login" else "Playlist URL")
                            Copy("Use your provider’s HTTPS address.")
                            Field(if (xtream) "Server address" else "Playlist link", address, true, !xtream) { address = it.take(2048) }
                            if (xtream) {
                                Field("Username", user) { user = it.take(160) }
                                Field("Password", password, secret = true) { password = it.take(256) }
                            }
                            if (error.isNotEmpty()) Copy(error)
                            Action(if (accounts.playlist == null) "Import playlist" else "Replace IPTV playlist") { manual() }
                        }
                        Page.Loading, Page.Start -> {
                            CircularProgressIndicator()
                            Heading(if (page == Page.Start) "Opening Cue…" else "Checking your accounts…")
                            Copy(when { committing -> "Saving on this TV…"; page == Page.Start -> ""; else -> "Press Back to cancel." })
                        }
                        Page.Retry -> {
                            Heading("Couldn’t open saved accounts")
                            Copy("Retry or erase this TV’s saved data to set up again.")
                            Action("Try again", first = true) { start() }
                            Action("Reset accounts") { previous = page; go(Page.Forget) }
                        }
                        Page.Forget -> {
                            val service = if (previous == Page.Retry) "all accounts" else if (forgetVideo) "Real-Debrid" else "IPTV"
                            Heading("Remove $service?")
                            Copy("This erases its saved login, favorites and progress from this TV.")
                            if (committing) CircularProgressIndicator() else {
                                Action("Cancel", first = true) { go(previous) }
                                Action("Remove $service") { remove() }
                            }
                            if (error.isNotEmpty()) Copy(error)
                        }
                        else -> Unit
                    }
                }
            }
        }
        playing?.let { channel ->
            Playback(channel, demo, bufferTarget, prefs, active, switch = { step ->
                val filtered = page == Page.Results || page == Page.Favorites
                val rows = when {
                    page == Page.Home -> if (channel.videoId != null) videos.items else live.items
                    filtered -> subset.orEmpty()
                    else -> menu.rows(group)
                }
                val index = when {
                    page == Page.Home -> rows.indexOf(channel)
                    filtered -> position.subsetIndex
                    else -> position.selected(group)
                }
                if (index >= 0) nextChannel(index, rows.size, step)?.let { next ->
                    when {
                        filtered -> position.subsetIndex = next
                        page == Page.Home -> {
                            val key = if (channel.videoId == null) "live" else "videos"
                            homePosition.focus = if (next < 3) "$key.$next" else key
                        }
                        else -> position.moved(group, next)
                    }
                    playing = rows[next]
                }
            }) { playing = null }
        }
    }
}

private fun sourceStatus(shelf: Shelf, connected: Boolean) = when {
    !connected -> "Not connected"
    shelf.loading -> "Refreshing…"
    shelf.issue != null -> shelf.issue
    else -> "Connected  ·  " + shelf.items.size + " available" +
        (shelf.library?.skipped?.takeIf { it > 0 }?.let { "  ·  $it skipped" } ?: "")
}

@Composable internal fun Heading(label: String) = Text(label, color = Color.White,
    fontSize = 36.sp, lineHeight = 42.sp, fontWeight = FontWeight.Bold, letterSpacing = (-0.85).sp)

@Composable internal fun Copy(label: String) = Text(label, color = muted, fontSize = 16.sp, lineHeight = 23.sp, letterSpacing = (-0.1).sp)

@Composable
internal fun Action(label: String, modifier: Modifier = Modifier, first: Boolean = false,
                   detail: String = "", wide: Boolean = false, icon: Int? = null, click: () -> Unit) {
    val focus = remember { FocusRequester() }
    var focused by remember { mutableStateOf(false) }
    val shape = RoundedCornerShape(if (wide) 12.dp else 15.dp)
    val inkColor = if (focused) ink else Color.White
    Row(modifier.then(if (wide) Modifier.fillMaxWidth() else Modifier.width(296.dp))
        .focusRequester(focus).onFocusChanged { focused = it.isFocused }
        .clip(shape).background(if (focused) Color.White else Color(0xad333849))
        .border(1.dp, if (focused) Color.White else Color(0x2effffff), shape)
        .clickable(onClick = click)
        .heightIn(min = if (wide) 48.dp else 50.dp)
        .padding(horizontal = 18.dp, vertical = 9.dp), verticalAlignment = Alignment.CenterVertically) {
        if (icon != null) {
            Icon(painterResource(icon), null, Modifier.size(21.dp), tint = inkColor)
            Spacer(Modifier.width(14.dp))
        }
        Text(label, Modifier.weight(1f), color = inkColor,
            fontSize = 16.sp, lineHeight = 21.sp, letterSpacing = (-0.2).sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
        if (detail.isNotEmpty()) Text(detail, Modifier.widthIn(max = 210.dp).padding(start = 14.dp),
            color = if (focused) ink else muted, fontSize = 14.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        if (icon != null || wide) {
            Spacer(Modifier.width(12.dp))
            Icon(painterResource(R.drawable.setup_next), null, Modifier.size(15.dp), tint = inkColor.copy(alpha = .78f))
        }
    }
    if (first) LaunchedEffect(Unit) { focus.requestFocus() }
}

@Composable
private fun Field(label: String, value: String, first: Boolean = false,
                  secret: Boolean = false, keyboard: KeyboardType = KeyboardType.Uri, change: (String) -> Unit) {
    val focus = remember { FocusRequester() }
    OutlinedTextField(value, change, Modifier.width(500.dp).focusRequester(focus),
        label = { Text(label) }, singleLine = true,
        visualTransformation = if (secret) PasswordVisualTransformation() else VisualTransformation.None,
        keyboardOptions = KeyboardOptions(keyboardType = if (secret) KeyboardType.Password else keyboard))
    if (first) LaunchedEffect(Unit) { focus.requestFocus() }
}
