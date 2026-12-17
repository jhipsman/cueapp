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
private enum class Page { Start, Search, Results, Favorites, Options, Welcome, Phone, Sources, M3U, Xtream, Loading, Ready, Groups, Browse, Forget, Retry }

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

class MainActivity : ComponentActivity() {
    internal var player: ExoPlayer? = null
        private set
    internal var stopped = false
        private set

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        setContent {
            MaterialTheme(typography = cueTypography(), colorScheme = darkColorScheme(primary = Color.White, onPrimary = ink)) {
                Cue(remember { Vault(applicationContext) }) { player = it }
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
private fun Cue(vault: Vault, active: (ExoPlayer?) -> Unit) {
    var page by remember { mutableStateOf(Page.Start) }
    var library by remember { mutableStateOf(Library(emptyList())) }
    var playing by remember { mutableStateOf<Channel?>(null) }
    var demo by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf("") }
    var address by remember { mutableStateOf("") }
    var user by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var job by remember { mutableStateOf<Job?>(null) }
    var previous by remember { mutableStateOf(Page.Welcome) }
    val scope = rememberCoroutineScope()
    val menu = library.menu
    var group by remember { mutableStateOf<String?>(null) }
    val position = remember(library) { MenuPosition() }
    var beforeForget by remember { mutableStateOf(Page.Browse) }
    // Record where an action came from without recomposing the old menu.
    val welcomeChoice = remember { mutableIntStateOf(0) }
    val sourceChoice = remember { mutableIntStateOf(0) }
    var demoOrigin by remember { mutableStateOf(Page.Welcome) }
    var committing by remember { mutableStateOf(false) }
    val ctx = LocalContext.current
    val bufferTarget = remember(ctx) {
        val manager = ctx.getSystemService(android.app.ActivityManager::class.java)
        constrainedBufferBytes(manager.memoryClass, manager.isLowRamDevice)
    }
    val lowMemory = bufferTarget != null
    val prefs = remember(ctx) { ctx.getSharedPreferences("display", 0) }
    var profile by remember { mutableStateOf(prefs.getString("profile", "Home") ?: "Home") }
    var query by remember(library) { mutableStateOf("") }
    var optionsFrom by remember { mutableStateOf(Page.Browse) }
    var option by remember(library) { mutableStateOf<Channel?>(null) }
    var savedKeys by remember(library) {
        mutableStateOf(if (demo) emptySet<String>() else prefs.getStringSet("favorites", null).orEmpty().toSet())
    }
    var subset by remember(library) { mutableStateOf<List<Channel>?>(null) }
    LaunchedEffect(page, library, savedKeys) {
        if (subset == null && (page == Page.Results || page == Page.Favorites)) {
            val favorites = page == Page.Favorites
            val keys = savedKeys
            val term = query
            val source = library
            subset = withContext(Dispatchers.Default) {
                if (!favorites) source.findChannels(term) { ensureActive() }
                else if (keys.isEmpty()) emptyList()
                else source.channels.filter { ensureActive(); it.favoriteKey() in keys }
            }
        }
    }
    fun showDemo() {
        demoOrigin = page
        group = null
        demo = true
        library = Library(listOf(Channel("Color and motion", "Local test clip", "asset:///test.mp4")))
        page = Page.Browse
    }
    fun clearForm() { address = ""; user = ""; password = "" }
    fun go(next: Page) { error = ""; page = next }
    fun openGroups() {
        position.cursor = menu.groups.indexOf(group).coerceAtLeast(0)
        go(Page.Groups)
    }
    fun options(channel: Channel) {
        option = channel
        optionsFrom = page
        go(Page.Options)
    }
    fun connect(saved: Boolean) {
        if (job?.isActive == true || committing) return
        previous = if (saved) Page.Retry else page
        go(Page.Loading)
        job = scope.launch {
            try {
                val source = if (saved) withContext(Dispatchers.IO) { vault.read() }
                    else sourceUrl(address, if (previous == Page.Xtream) user else null, password)
                if (source == null) { go(Page.Welcome); return@launch }
                val data = withContext(Dispatchers.IO) {
                    download(source) { ensureActive() }
                }
                if (!saved) {
                    committing = true
                    val name = profile
                    withContext(Dispatchers.IO) {
                        vault.write(source)
                        prefs.edit().putString("profile", name).apply()
                    }
                }
                clearForm()
                library = data
                demo = false
                group = null
                go(if (saved) Page.Browse else Page.Ready)
            } catch (cancel: CancellationException) { throw cancel }
            catch (e: Exception) {
                ensureActive()
                go(previous)
                error = (e as? ImportError)?.message ?: "Couldn’t open this source. Check your connection and try again."
            } finally {
                if (isActive) committing = false
            }
        }
    }
    LaunchedEffect(Unit) { connect(true) }
    BackHandler(playing != null || page !in listOf(Page.Welcome, Page.Retry, Page.Start) &&
        (page != Page.Browse || demo || group != null)) {
        when {
            committing -> Unit
            playing != null -> playing = null
            page == Page.Loading -> { job?.cancel(); go(previous) }
            page == Page.Groups || page == Page.Search || page == Page.Favorites -> go(Page.Browse)
            page == Page.Results -> go(Page.Search)
            page == Page.Options -> go(optionsFrom)
            page == Page.Browse && demo -> { demo = false; library = Library(emptyList()); go(demoOrigin) }
            page == Page.Browse -> group = null
            page == Page.Ready -> go(Page.Browse)
            page == Page.Forget -> go(beforeForget)
            page == Page.Sources || page == Page.Phone -> { clearForm(); go(Page.Welcome) }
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
                    Page.Sources -> "1  /  3"
                    Page.Phone, Page.M3U, Page.Xtream -> "2  /  3"
                    Page.Ready -> "3  /  3"
                    Page.Groups -> "CHANNEL GROUPS"
                    Page.Browse -> if (demo) "OFFLINE DEMO" else profile.take(18) + "  •  MY PLAYLIST"
                    else -> ""
                }, color = muted, fontSize = 13.sp, letterSpacing = 0.8.sp)
            }
            Spacer(Modifier.height(14.dp))
            if (playing == null) key(page) {
                val reveal = remember { androidx.compose.animation.core.Animatable(if (lowMemory) 1f else 0f) }
                if (!lowMemory && page != Page.Groups && page != Page.Browse && page != Page.Results && page != Page.Favorites) {
                    LaunchedEffect(Unit) { reveal.animateTo(1f, androidx.compose.animation.core.tween(180)) }
                }
                if (page == Page.Results || page == Page.Favorites) {
                    val favorites = page == Page.Favorites
                    Text(if (favorites) "Favorites" else "Search results", color = Color.White,
                        fontSize = 30.sp, lineHeight = 36.sp, letterSpacing = (-0.65).sp, fontWeight = FontWeight.Bold)
                    Spacer(Modifier.height(12.dp))
                    val matches = subset
                    when {
                        matches == null -> CircularProgressIndicator()
                        matches.isEmpty() -> {
                            Copy(if (favorites) "Press Right on any channel to add it here." else "No matching channels. Try a different name or group.")
                            Spacer(Modifier.height(16.dp))
                            Action(if (favorites) "Back to channels" else "Edit search", first = true) {
                                go(if (favorites) Page.Browse else Page.Search)
                            }
                        }
                        else -> MenuRows(matches.size, position.subsetIndex, { matches[it].name }, { matches[it].group },
                            { position.subsetIndex = it }, onRight = { options(matches[it]) }) { playing = matches[it] }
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
                        Text(if (demo) "Playback test" else group ?: "Channels",
                            Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.Ellipsis,
                            color = Color.White, fontSize = 30.sp, lineHeight = 36.sp, letterSpacing = (-0.65).sp, fontWeight = FontWeight.SemiBold)
                        Action("Search", Modifier.width(106.dp).focusRequester(search), first = restore == BrowserAction.Search) {
                            position.returnAction = BrowserAction.Search
                            go(Page.Search)
                        }
                        Spacer(Modifier.width(10.dp))
                        Action("Favorites", Modifier.width(122.dp), first = restore == BrowserAction.Favorites) {
                            position.returnAction = BrowserAction.Favorites
                            subset = null
                            position.subsetIndex = 0
                            go(Page.Favorites)
                        }
                        Spacer(Modifier.width(10.dp))
                        if (!demo && menu.groups.size > 2) {
                            Action("Groups", Modifier.width(136.dp), first = restore == BrowserAction.Groups) {
                                position.returnAction = BrowserAction.Groups
                                openGroups()
                            }
                            Spacer(Modifier.width(10.dp))
                        }
                        Action(if (demo) "Exit demo" else "Remove source", Modifier.width(180.dp), first = restore == BrowserAction.Remove) {
                            if (demo) { demo = false; library = Library(emptyList()); go(demoOrigin) }
                            else { position.returnAction = BrowserAction.Remove; beforeForget = page; go(Page.Forget) }
                        }
                    }
                    Spacer(Modifier.height(12.dp))
                    Copy(if (menu.groups.size > 2) "Left for groups    ·    Right for channel options" else "Press Right for channel options")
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
                            Heading("Search channels")
                            Field("Channel or group", query, first = true, keyboard = KeyboardType.Text) { query = it.take(80) }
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
                                Action("Search channels") { go(Page.Search) }
                                Action("Favorites") { subset = null; position.subsetIndex = 0; go(Page.Favorites) }
                            }
                            Action("Cancel") { go(optionsFrom) }
                        }
                        Page.Welcome -> {
                            Text("Welcome to Cue", color = Color.White, fontSize = 40.sp, lineHeight = 48.sp, letterSpacing = (-0.95).sp, fontWeight = FontWeight.Bold)
                            Copy("Connect your playlist to start watching.\nCue doesn’t include channels or subscriptions.")
                            Spacer(Modifier.height(10.dp))
                            Action("Set up with phone", icon = R.drawable.setup_phone, first = welcomeChoice.intValue == 0) { welcomeChoice.intValue = 0; go(Page.Phone) }
                            Action("Set up on TV", icon = R.drawable.setup_tv, first = welcomeChoice.intValue == 1) { welcomeChoice.intValue = 1; go(Page.Sources) }
                            Action("Try the offline demo", icon = R.drawable.setup_demo, first = welcomeChoice.intValue == 2) { welcomeChoice.intValue = 2; showDemo() }
                        }
                        Page.Phone -> {
                            if (error.isNotEmpty()) Copy(error)
                            PhoneSetup(onReady = { name, url ->
                                profile = name
                                if (url == null) showDemo() else {
                                    address = url
                                    connect(false)
                                }
                            }, manual = { clearForm(); go(Page.Sources) })
                        }
                        Page.Sources -> {
                            Heading("Add your playlist")
                            Copy("Choose the details your provider gave you.")
                            Action("Playlist URL", icon = R.drawable.setup_list, first = sourceChoice.intValue == 0) { sourceChoice.intValue = 0; go(Page.M3U) }
                            Action("Xtream login", icon = R.drawable.setup_lock, first = sourceChoice.intValue == 1) { sourceChoice.intValue = 1; go(Page.Xtream) }
                        }
                        Page.M3U, Page.Xtream -> {
                            val xtream = page == Page.Xtream
                            Heading(if (xtream) "Xtream login" else "Playlist URL")
                            Copy("Use HTTPS. Your login stays on this TV.")
                            Field(if (xtream) "Server address" else "Playlist link", address, true, !xtream) { address = it }
                            if (xtream) {
                                Field("Username", user) { user = it }
                                Field("Password", password, secret = true) { password = it }
                            }
                            if (error.isNotEmpty()) Copy(error)
                            Action("Import playlist") { connect(false) }
                        }
                        Page.Loading, Page.Start -> {
                            CircularProgressIndicator()
                            Heading("Opening your playlist…")
                            Copy(if (committing) "Saving this playlist…" else "Press Back to cancel.")
                        }
                        Page.Ready -> {
                            Heading("Welcome, " + profile)
                            Copy(library.channels.size.toString() + " channels imported." +
                                if (library.skipped > 0) " Skipped " + library.skipped + " unsupported entries." else "")
                            Action("View channels", first = true) { go(Page.Browse) }
                        }
                        Page.Retry -> {
                            val restore = remember { position.takeAction() }
                            Heading("Playlist unavailable")
                            Copy(error.ifEmpty { "Reconnect or remove the saved playlist." })
                            Action("Try again", first = restore == null) { connect(true) }
                            Action("Remove source", first = restore == BrowserAction.Remove) {
                                position.returnAction = BrowserAction.Remove
                                beforeForget = page
                                go(Page.Forget)
                            }
                        }
                        Page.Forget -> {
                            Heading("Remove this playlist?")
                            Copy("The saved login will be erased from this TV.")
                            if (committing) CircularProgressIndicator() else {
                                Action("Cancel", first = true) { go(beforeForget) }
                                Action("Remove playlist") {
                                    if (!committing) {
                                        committing = true
                                        scope.launch {
                                            try {
                                                withContext(Dispatchers.IO) {
                                                    vault.clear()
                                                    prefs.edit().clear().apply()
                                                }
                                                welcomeChoice.intValue = 0
                                                sourceChoice.intValue = 0
                                                profile = "Home"
                                                library = Library(emptyList())
                                                group = null
                                                clearForm()
                                                go(Page.Welcome)
                                            } catch (cancel: CancellationException) {
                                                throw cancel
                                            } catch (_: Exception) {
                                                error = "Couldn’t remove the source. Try again."
                                            } finally { committing = false }
                                        }
                                    }
                                }
                            }
                            if (error.isNotEmpty()) Copy(error)
                        }
                        else -> Unit
                    }
                }
            }
        }
        playing?.let { channel ->
            Playback(channel, bufferTarget, active, switch = { step ->
                val filtered = page == Page.Results || page == Page.Favorites
                val rows = if (filtered) subset.orEmpty() else menu.rows(group)
                val index = if (filtered) position.subsetIndex else position.selected(group)
                nextChannel(index, rows.size, step)?.let { next ->
                    if (filtered) position.subsetIndex = next else position.moved(group, next)
                    playing = rows[next]
                }
            }) { playing = null }
        }
    }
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
