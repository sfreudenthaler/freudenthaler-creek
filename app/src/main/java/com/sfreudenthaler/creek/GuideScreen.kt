package com.sfreudenthaler.creek

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.focus.FocusDirection
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.focusRestorer
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEvent
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.tv.material3.ListItem
import androidx.tv.material3.ListItemDefaults
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import coil3.compose.AsyncImage
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit

// CONTRACT (owner: ui agent).

private const val SLOT = 30 * 60_000L
private const val SPAN = 5 * SLOT // 2.5 h visible
private const val AHEAD = 36 * App.HOUR // the window may end at most this far after its earliest start
private const val BUCKET = 20 // EPG is queried per bucket of rows...
private const val BUFFER = 30 // ...plus this many rows either side
private const val PAGE = 7 // FF/RW jump: the remote has no number keys, so paging is how you cross 10k channels
private val RAIL_W = 176.dp
private val CHANNEL_W = 200.dp
private val ROW_H = 52.dp
private val HEADER_H = 132.dp

// Rail keys. Categories are "cat:<id>".
private const val SETTINGS = "settings"
private const val SEARCH = "search"
private const val ON_DEMAND = "ondemand"
private const val MULTI = "multi"
private const val FAV = "fav"
private const val RECENT = "recent"
private const val ALL = "all"

/** One block in a row: a programme, or a gap with no data ([p] null). Gaps are open-ended at the edges of the data. */
private class Cell(val start: Long, val end: Long, val p: Programme?)

/** Programmes for the rows around the viewport. Rows whose epgId isn't in [progs] haven't loaded yet. Data ends at [to]. */
private class Loaded(val progs: Map<String, List<Programme>>, val to: Long)

/**
 * Home screen: a rail (Settings, Search, On Demand, Multi-view, Favorites, Recents, All, categories), a detail header and the EPG grid.
 * Normal mode: OK calls [onPlay] with the current category as the zap list. The ☰ menu has Favorite and Add to multi-view
 * (app.addToMulti, then [onMulti]). The rail's Multi-view, Settings and On Demand items call [onMulti], [onSettings] and [onOnDemand].
 * Pick mode: OK calls [onPick]. The ☰ menu and the Settings/On Demand/Multi-view rail items are hidden, and Back calls [onBack].
 */
@Composable
fun GuideScreen(
    app: App,
    onPlay: (zapList: List<Channel>, index: Int) -> Unit,
    onMulti: () -> Unit,
    onSettings: () -> Unit,
    onOnDemand: () -> Unit = {},
    pickMode: Boolean = false,
    onPick: (Channel) -> Unit = {},
    onBack: () -> Unit = {},
) {
    if (pickMode) BackHandler(onBack = onBack)
    val scope = rememberCoroutineScope()
    val focusManager = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current

    // Saveable, so MainActivity's SaveableStateHolder brings it back after the player.
    var catKey by rememberSaveable { mutableStateOf(ALL) }
    var row by rememberSaveable { mutableIntStateOf(0) }
    var focusTime by rememberSaveable { mutableLongStateOf(System.currentTimeMillis()) }
    var windowStart by rememberSaveable { mutableLongStateOf(0L) }
    var query by rememberSaveable { mutableStateOf("") }
    val listState = rememberLazyListState()

    var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
    var loaded by remember { mutableStateOf(Loaded(emptyMap(), 0)) }
    var gridFocused by remember { mutableStateOf(false) }
    var okDown by remember { mutableStateOf(false) }
    var menuFor by remember { mutableStateOf<Channel?>(null) }
    val gridFocus = remember { FocusRequester() }
    val railFocus = remember { FocusRequester() }
    val railSelected = remember { FocusRequester() }
    val searchFocus = remember { FocusRequester() }

    LaunchedEffect(Unit) {
        while (true) { delay(15_000); now = System.currentTimeMillis() }
    }

    // Lists. Grouping and id lookup are built once per channel load.
    val channels = app.channels
    val byId = remember(channels) { channels.associateBy { it.id } }
    val byCat = remember(channels) { channels.groupBy { it.categoryId } }
    val favorites = app.store.favorites
    val recents = app.store.recents
    val list: List<Channel> = remember(catKey, channels, favorites, recents) {
        when (catKey) {
            ALL -> channels
            FAV -> favorites.mapNotNull { byId[it] }.sortedBy { it.num }
            RECENT -> recents.mapNotNull { byId[it] }
            else -> byCat[catKey.removePrefix("cat:")].orEmpty()
        }
    }
    val search = catKey == SEARCH
    val results = remember(query, channels) {
        val q = query.trim()
        if (q.isEmpty()) emptyList() else channels.asSequence().filter { it.name.contains(q, ignoreCase = true) }.take(200).toList()
    }
    // Shows matching the query by title or description, each on the lowest-numbered channel carrying its EPG id.
    // ponytail: SD/HD twins that share an EPG id list once; show every channel if that turns out to matter.
    val byEpg = remember(channels) {
        buildMap { channels.sortedBy { it.num }.forEach { c -> c.epgId?.let { putIfAbsent(it, c) } } }
    }
    var shows by remember { mutableStateOf<List<Pair<Programme, Channel>>>(emptyList()) }
    LaunchedEffect(query, search, byEpg, app.epgVersion) {
        if (!search) return@LaunchedEffect
        delay(300) // debounce typing: each search scans the guide table
        val found = withContext(Dispatchers.IO) { app.epg.search(query, System.currentTimeMillis()) }
        shows = found.mapNotNull { p -> byEpg[p.epgId]?.let { p to it } }
    }
    val rail = remember(app.categories, pickMode) {
        buildList {
            if (!pickMode) add(SETTINGS to "Settings")
            add(SEARCH to "Search")
            if (!pickMode) add(ON_DEMAND to "On Demand")
            if (!pickMode) add(MULTI to "Multi-view")
            add(FAV to "Favorites")
            add(RECENT to "Recents")
            add(ALL to "All channels")
            app.categories.forEach { add("cat:${it.id}" to it.name) }
        }
    }

    // Time window: starts at now rounded down to 30 min, may scroll right until it ends at +36 h.
    // ponytail: rounds in UTC, which is only exact for zones on a :00/:30 offset (not Nepal's +5:45). Round in ZoneId if that matters.
    val base = now - now % SLOT
    val maxStart = base + AHEAD - SPAN
    val ws = windowStart.coerceIn(base, maxStart)
    val t = focusTime.coerceIn(ws, ws + SPAN - 1)
    val r = row.coerceIn(0, (list.size - 1).coerceAtLeast(0))
    val showGrid = !search && list.isNotEmpty()

    fun progsOf(ch: Channel): List<Programme> = ch.epgId?.let { loaded.progs[it] }.orEmpty()

    fun select(key: String) {
        if (key == catKey) return
        catKey = key
        row = 0
        listState.requestScrollToItem(0)
    }

    // Keep the focused row on screen. Animate single steps, jump while a key auto-repeats.
    fun reveal(i: Int, animate: Boolean) {
        val info = listState.layoutInfo
        val first = info.visibleItemsInfo.firstOrNull { it.offset >= info.viewportStartOffset }?.index
        val last = info.visibleItemsInfo.lastOrNull { it.offset + it.size <= info.viewportEndOffset }?.index
        if (first == null || last == null) return listState.requestScrollToItem(i)
        val target = when {
            i < first -> i
            i > last -> i - (last - first)
            else -> return
        }
        if (animate) scope.launch { listState.animateScrollToItem(target) } else listState.requestScrollToItem(target)
    }

    fun moveRow(delta: Int, fast: Boolean) {
        if (list.isEmpty()) return
        val n = (row.coerceIn(0, list.lastIndex) + delta).coerceIn(0, list.lastIndex)
        if (n != row) { row = n; reveal(n, animate = !fast) }
    }

    // Left/right read the state fresh (not the composition's copies), so fast key repeat can't act on stale values.
    fun right(ch: Channel) {
        val ws0 = windowStart.coerceIn(base, maxStart)
        val we0 = ws0 + SPAN
        val c = cellAt(progsOf(ch), focusTime.coerceIn(ws0, we0 - 1))
        when {
            c.end < we0 -> focusTime = c.end // next block is on screen
            ws0 < maxStart -> {
                val n = ws0 + SLOT
                windowStart = n
                focusTime = if (c.end == we0) c.end else maxOf(c.start, n) // step onto the next block, or reveal more of this one
            }
        }
    }

    /** False when already at the earliest block: the caller moves focus to the rail. */
    fun left(ch: Channel): Boolean {
        val ws0 = windowStart.coerceIn(base, maxStart)
        val progs = progsOf(ch)
        val c = cellAt(progs, focusTime.coerceIn(ws0, ws0 + SPAN - 1))
        when {
            c.start > ws0 -> focusTime = maxOf(cellAt(progs, c.start - 1).start, ws0)
            ws0 > base -> {
                val n = ws0 - SLOT
                windowStart = n
                focusTime = maxOf(if (c.start == ws0) cellAt(progs, c.start - 1).start else c.start, n)
            }
            else -> return false
        }
        return true
    }

    fun gridKey(e: KeyEvent): Boolean {
        val i = row.coerceIn(0, (list.size - 1).coerceAtLeast(0))
        val ch = list.getOrNull(i) ?: return false
        if (e.isOk()) {
            // Act on key-up after our own key-down, so the next screen never gets half a press.
            // Holding OK opens the menu instead (pick mode has none, so there the release still picks).
            when {
                e.isOkHold() && !pickMode -> { okDown = false; menuFor = ch }
                e.type == KeyEventType.KeyDown -> if (e.nativeKeyEvent.repeatCount == 0) okDown = true
                okDown -> {
                    okDown = false
                    if (pickMode) onPick(ch) else onPlay(list, i)
                }
            }
            return true
        }
        if (e.type != KeyEventType.KeyDown) return false
        val fast = e.nativeKeyEvent.repeatCount > 0
        when {
            e.key == Key.DirectionUp -> moveRow(-1, fast)
            e.key == Key.DirectionDown -> moveRow(1, fast)
            e.key == Key.MediaRewind -> moveRow(-PAGE, true)
            e.key == Key.MediaFastForward -> moveRow(PAGE, true)
            e.key == Key.DirectionRight -> right(ch)
            e.key == Key.DirectionLeft -> if (!left(ch)) focusManager.moveFocus(FocusDirection.Left)
            e.isMenu() && !pickMode -> menuFor = ch
            else -> return false
        }
        return true
    }

    // EPG for the rows around the viewport only; a category can hold 10k channels.
    val bucket by remember { derivedStateOf { listState.firstVisibleItemIndex / BUCKET } }
    LaunchedEffect(list, bucket, ws, app.epgVersion, search) {
        if (search || list.isEmpty()) return@LaunchedEffect
        delay(60) // debounce: holding a key restarts this before it ever hits SQLite
        val from = (bucket * BUCKET - BUFFER).coerceAtLeast(0)
        val to = (bucket * BUCKET + BUCKET + BUFFER).coerceAtMost(list.size)
        val ids = HashSet<String>()
        for (i in from until to) list[i].epgId?.let(ids::add)
        val end = ws + SPAN
        val result = if (ids.isEmpty()) emptyMap() else withContext(Dispatchers.IO) { app.epg.programmes(ids, ws - App.HOUR, end) }
        loaded = Loaded(ids.associateWith { result[it].orEmpty() }, end)
    }

    // Initial focus, and again after the ☰ menu closes (its items took focus and are gone now).
    LaunchedEffect(menuFor == null) {
        if (menuFor == null) runCatching { (if (search) searchFocus else if (showGrid) gridFocus else railFocus).requestFocus() }
    }

    val colors = MaterialTheme.colorScheme
    val focusedCh = if (showGrid) list[r] else null
    val focusedProg = focusedCh?.let { cellAt(progsOf(it), t).p }
    val rightOfRail = when {
        search -> searchFocus
        showGrid -> gridFocus
        else -> FocusRequester.Cancel
    }

    Box(Modifier.fillMaxSize()) {
        Row(Modifier.fillMaxSize().padding(start = 16.dp, end = 24.dp, top = 16.dp, bottom = 8.dp)) {
            // Rail
            LazyColumn(
                Modifier
                    .width(RAIL_W)
                    .fillMaxHeight()
                    .focusRequester(railFocus)
                    .focusRestorer(railSelected)
                    .focusGroup(),
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                items(rail) { (key, label) ->
                    val action = key == SETTINGS || key == ON_DEMAND || key == MULTI
                    ListItem(
                        selected = key == catKey,
                        onClick = {
                            when (key) {
                                SETTINGS -> onSettings()
                                ON_DEMAND -> onOnDemand()
                                MULTI -> onMulti()
                                SEARCH -> { select(key); runCatching { searchFocus.requestFocus() }; keyboard?.show() }
                                else -> { select(key); runCatching { gridFocus.requestFocus() } }
                            }
                        },
                        headlineContent = { Text(label, maxLines = 1, overflow = TextOverflow.Ellipsis) },
                        modifier = Modifier
                            .then(if (key == catKey) Modifier.focusRequester(railSelected) else Modifier)
                            .onFocusChanged { if (it.isFocused && !action) select(key) }
                            .focusProperties { right = rightOfRail },
                        colors = ListItemDefaults.colors(
                            containerColor = Color.Transparent,
                            contentColor = colors.onSurfaceVariant,
                            focusedContainerColor = colors.primary,
                            focusedContentColor = colors.onPrimary,
                            selectedContainerColor = colors.surfaceVariant,
                            selectedContentColor = colors.onSurface,
                            focusedSelectedContainerColor = colors.primary,
                            focusedSelectedContentColor = colors.onPrimary,
                        ),
                        scale = ListItemDefaults.scale(focusedScale = 1.02f),
                    )
                }
            }
            Spacer(Modifier.width(12.dp))

            Column(Modifier.weight(1f).fillMaxHeight()) {
                Row(Modifier.fillMaxWidth().height(HEADER_H)) {
                    Box(Modifier.weight(1f).fillMaxHeight()) {
                        if (search) {
                            SearchField(query, { query = it }, searchFocus, onDone = {
                                keyboard?.hide()
                                focusManager.moveFocus(FocusDirection.Down)
                            })
                        } else {
                            Detail(focusedCh, focusedProg, pickMode)
                        }
                    }
                    Column(horizontalAlignment = Alignment.End) {
                        Text(hhmm(now), style = MaterialTheme.typography.headlineSmall)
                        if (app.epgRefreshing) Text("Updating guide…", style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
                    }
                }
                when {
                    search -> SearchResults(
                        query, results, shows, now,
                        onChannel = { i -> if (pickMode) onPick(results[i]) else onPlay(results, i) },
                        onShow = { ch ->
                            val i = channels.indexOf(ch)
                            when {
                                pickMode -> onPick(ch)
                                i >= 0 -> onPlay(channels, i) // zap from here through the full list
                                else -> onPlay(listOf(ch), 0)
                            }
                        },
                    )
                    list.isEmpty() -> Message(
                        when (catKey) {
                            FAV -> if (pickMode) "No favorites yet" else "No favorites yet — press ☰ on a channel"
                            RECENT -> "Nothing watched yet"
                            else -> "No channels"
                        },
                    )
                    else -> BoxWithConstraints(Modifier.fillMaxSize()) {
                        val dpPerMs = (maxWidth - CHANNEL_W).value / SPAN
                        Column(Modifier.fillMaxSize()) {
                            TimeHeader(ws, dpPerMs)
                            Box(
                                Modifier
                                    .weight(1f)
                                    .fillMaxWidth()
                                    .focusRequester(gridFocus)
                                    .onFocusChanged { gridFocused = it.isFocused }
                                    .onKeyEvent(::gridKey)
                                    .focusable(),
                            ) {
                                // ponytail: one LazyColumn of rows that each lay out their own cells; fine for ~7 visible rows.
                                // If it stutters on the stick, draw cells with a single Canvas per row.
                                LazyColumn(state = listState, userScrollEnabled = false, modifier = Modifier.fillMaxSize()) {
                                    items(list.size) { i ->
                                        val ch = list[i]
                                        val focused = i == r
                                        ChannelRow(
                                            ch = ch,
                                            progs = if (ch.epgId == null) emptyList() else loaded.progs[ch.epgId],
                                            ws = ws,
                                            dpPerMs = dpPerMs,
                                            loadedTo = loaded.to,
                                            now = now,
                                            focusT = if (focused) t else -1,
                                            level = if (!focused) 0 else if (gridFocused) 2 else 1,
                                        )
                                    }
                                }
                                if (now >= ws && now < ws + SPAN) {
                                    Box(
                                        Modifier
                                            .padding(start = CHANNEL_W)
                                            .offset(x = ((now - ws) * dpPerMs).dp)
                                            .width(2.dp)
                                            .fillMaxHeight()
                                            .background(colors.primary),
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }

        menuFor?.let { ch ->
            val fav = ch.id in app.store.favorites
            ActionMenu(
                ch.name,
                listOf(
                    (if (fav) "Remove from favorites" else "Add to favorites") to { app.store.toggleFavorite(ch.id) },
                    "Add to multi-view" to { app.addToMulti(ch); onMulti() },
                ),
                onDismiss = { menuFor = null },
            )
        }
    }
}

@Composable
private fun Detail(ch: Channel?, p: Programme?, pickMode: Boolean) {
    val colors = MaterialTheme.colorScheme
    Column(Modifier.fillMaxSize().padding(end = 16.dp)) {
        if (pickMode) Text("Pick a channel", style = MaterialTheme.typography.titleLarge, color = colors.primary)
        if (ch == null) return@Column
        Text("${ch.num}  ${ch.name}", style = MaterialTheme.typography.bodyMedium, color = colors.primary, maxLines = 1, overflow = TextOverflow.Ellipsis)
        Text(
            p?.title ?: "No information",
            style = MaterialTheme.typography.headlineSmall,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        if (p != null) {
            Text("${hhmm(p.start)}–${hhmm(p.end)}", style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
            Text(
                p.description,
                style = MaterialTheme.typography.bodyMedium,
                color = colors.onSurfaceVariant,
                maxLines = if (pickMode) 1 else 2,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

@Composable
private fun TimeHeader(ws: Long, dpPerMs: Float) {
    val muted = MaterialTheme.colorScheme.onSurfaceVariant
    Row(Modifier.fillMaxWidth().height(32.dp)) {
        Text(DAY.format(zoned(ws)), Modifier.width(CHANNEL_W).padding(start = 8.dp), style = MaterialTheme.typography.bodyMedium, color = muted)
        Box(Modifier.weight(1f).fillMaxHeight().clipToBounds()) {
            for (i in 0 until (SPAN / SLOT).toInt()) {
                val x = (i * SLOT * dpPerMs).dp
                Box(Modifier.offset(x = x).width(1.dp).fillMaxHeight().background(MaterialTheme.colorScheme.border))
                Text(hhmm(ws + i * SLOT), Modifier.offset(x = x + 8.dp), style = MaterialTheme.typography.bodyMedium, color = muted)
            }
        }
    }
}

@Composable
private fun ChannelRow(ch: Channel, progs: List<Programme>?, ws: Long, dpPerMs: Float, loadedTo: Long, now: Long, focusT: Long, level: Int) {
    val colors = MaterialTheme.colorScheme
    val shape = RoundedCornerShape(4.dp)
    val we = ws + SPAN
    Row(Modifier.fillMaxWidth().height(ROW_H).padding(vertical = 2.dp)) {
        Row(
            Modifier
                .width(CHANNEL_W)
                .fillMaxHeight()
                .padding(end = 4.dp)
                .background(if (level > 0) colors.surfaceVariant else colors.surface, shape)
                .padding(horizontal = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text("${ch.num}", Modifier.width(44.dp), style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant, maxLines = 1)
            AsyncImage(model = ch.icon, contentDescription = null, modifier = Modifier.size(40.dp, 30.dp), contentScale = ContentScale.Fit)
            Spacer(Modifier.width(8.dp))
            Text(ch.name, fontSize = 16.sp, lineHeight = 18.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
        Box(Modifier.weight(1f).fillMaxHeight().clipToBounds()) {
            if (progs == null) return@Box // not loaded yet
            for (c in rowCells(progs, ws, we)) {
                val focused = level > 0 && focusT >= c.start && focusT < c.end
                val airing = c.p != null && c.p.start <= now && now < c.p.end
                val bg = when {
                    focused && level == 2 -> colors.primary
                    focused -> colors.primaryContainer
                    c.p == null -> colors.background
                    airing -> colors.secondaryContainer
                    else -> colors.surface
                }
                val label = when {
                    c.p != null -> c.p.title
                    c.start >= loadedTo -> "" // past the loaded range: data is on its way
                    else -> "No information"
                }
                ProgCell(
                    x = ((c.start - ws) * dpPerMs).dp,
                    w = ((minOf(c.end, we) - c.start) * dpPerMs).dp,
                    label = label,
                    bg = bg,
                    fg = if (focused && level == 2) colors.onPrimary else if (c.p == null) colors.onSurfaceVariant else colors.onSurface,
                )
            }
        }
    }
}

@Composable
private fun ProgCell(x: Dp, w: Dp, label: String, bg: Color, fg: Color) {
    Box(
        Modifier
            .offset(x = x)
            .width(w)
            .fillMaxHeight()
            .padding(end = 2.dp)
            .background(bg, RoundedCornerShape(4.dp))
            .padding(horizontal = 8.dp),
        contentAlignment = Alignment.CenterStart,
    ) {
        if (w > 24.dp) Text(label, fontSize = 16.sp, color = fg, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

@Composable
internal fun SearchField(
    query: String,
    onChange: (String) -> Unit,
    focus: FocusRequester,
    hint: String = "Channel or show — press OK to type",
    onDone: () -> Unit,
) {
    val keyboard = LocalSoftwareKeyboardController.current
    val focusManager = LocalFocusManager.current
    val colors = MaterialTheme.colorScheme
    val shape = RoundedCornerShape(8.dp)
    var focused by remember { mutableStateOf(false) }
    Column(Modifier.fillMaxWidth().padding(end = 16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text("Search", style = MaterialTheme.typography.titleLarge)
        BasicTextField(
            value = query,
            onValueChange = onChange,
            modifier = Modifier
                .fillMaxWidth()
                .focusRequester(focus)
                .onFocusChanged { focused = it.isFocused }
                .onPreviewKeyEvent { e ->
                    // OK opens the keyboard; Up/Down/Left leave the field (Left goes back to the rail).
                    if (e.key == Key.DirectionCenter) {
                        if (e.type == KeyEventType.KeyDown) keyboard?.show()
                        return@onPreviewKeyEvent true
                    }
                    if (e.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                    when (e.key) {
                        Key.DirectionUp -> focusManager.moveFocus(FocusDirection.Up)
                        Key.DirectionDown -> focusManager.moveFocus(FocusDirection.Down)
                        Key.DirectionLeft -> focusManager.moveFocus(FocusDirection.Left)
                        else -> false
                    }
                }
                .background(colors.surfaceVariant, shape)
                .border(2.dp, if (focused) colors.primary else colors.border, shape)
                .padding(horizontal = 14.dp, vertical = 12.dp),
            singleLine = true,
            textStyle = TextStyle(color = colors.onSurface, fontSize = 18.sp),
            cursorBrush = SolidColor(colors.primary),
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search, autoCorrectEnabled = false, showKeyboardOnFocus = false),
            keyboardActions = KeyboardActions(onSearch = { onDone() }, onDone = { onDone() }),
            decorationBox = { inner ->
                if (query.isEmpty()) Text(hint, fontSize = 18.sp, color = colors.onSurfaceVariant)
                inner()
            },
        )
    }
}

@Composable
private fun SearchResults(
    query: String,
    channels: List<Channel>,
    shows: List<Pair<Programme, Channel>>,
    now: Long,
    onChannel: (Int) -> Unit,
    onShow: (Channel) -> Unit,
) {
    when {
        query.isBlank() -> Message("Type to search channels and shows")
        channels.isEmpty() && shows.isEmpty() -> Message("No matches")
        else -> LazyColumn(Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            if (channels.isNotEmpty()) item { SectionHeader("Channels") }
            itemsIndexed(channels) { i, ch ->
                ListItem(
                    selected = false,
                    onClick = { onChannel(i) },
                    headlineContent = { Text(ch.name, maxLines = 1, overflow = TextOverflow.Ellipsis) },
                    leadingContent = { Logo(ch) },
                    trailingContent = { Text("${ch.num}") },
                    scale = ListItemDefaults.scale(focusedScale = 1.01f),
                )
            }
            if (shows.isNotEmpty()) item { SectionHeader("Shows") }
            items(shows) { (p, ch) ->
                ListItem(
                    selected = false,
                    onClick = { onShow(ch) },
                    headlineContent = { Text(p.title, maxLines = 1, overflow = TextOverflow.Ellipsis) },
                    supportingContent = { Text("${showTime(p, now)} · ${ch.name}", maxLines = 1, overflow = TextOverflow.Ellipsis) },
                    leadingContent = { Logo(ch) },
                    trailingContent = { Text("${ch.num}") },
                    scale = ListItemDefaults.scale(focusedScale = 1.01f),
                )
            }
        }
    }
}

@Composable
private fun SectionHeader(title: String) {
    Text(
        title,
        style = MaterialTheme.typography.titleMedium,
        color = MaterialTheme.colorScheme.primary,
        modifier = Modifier.padding(start = 12.dp, top = 12.dp, bottom = 4.dp),
    )
}

@Composable
private fun Logo(ch: Channel) {
    AsyncImage(model = ch.icon, contentDescription = null, modifier = Modifier.size(40.dp, 30.dp), contentScale = ContentScale.Fit)
}

/** "On now · 19:00–20:00", "Today 21:00–22:00", "Tomorrow 13:00–15:30", or "Mon 9 Nov 13:00–15:30". */
private fun showTime(p: Programme, now: Long): String {
    val range = "${hhmm(p.start)}–${hhmm(p.end)}"
    if (p.start <= now) return "On now · $range"
    val day = when (ChronoUnit.DAYS.between(zoned(now).toLocalDate(), zoned(p.start).toLocalDate())) {
        0L -> "Today"
        1L -> "Tomorrow"
        else -> DAY.format(zoned(p.start))
    }
    return "$day $range"
}

@Composable
private fun Message(text: String) {
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        Text(text, style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

/** The programme covering [t] in a start-sorted list, or the gap around it. */
private fun cellAt(progs: List<Programme>, t: Long): Cell {
    var prevEnd = Long.MIN_VALUE
    for (p in progs) {
        if (p.end <= t) { prevEnd = maxOf(prevEnd, p.end); continue }
        return if (p.start <= t) Cell(p.start, p.end, p) else Cell(prevEnd, p.start, null)
    }
    return Cell(prevEnd, Long.MAX_VALUE, null)
}

/** Blocks covering [ws, we): programmes clipped to the window (and to each other if the data overlaps), with gaps between. */
private fun rowCells(progs: List<Programme>, ws: Long, we: Long): List<Cell> {
    val out = ArrayList<Cell>()
    var t = ws
    for (p in progs) {
        if (p.end <= t) continue
        if (p.start >= we) break
        if (p.start > t) out += Cell(t, p.start, null)
        out += Cell(maxOf(p.start, t), p.end, p)
        t = p.end
        if (t >= we) break
    }
    if (t < we) out += Cell(t, Long.MAX_VALUE, null)
    return out
}

private val HHMM = DateTimeFormatter.ofPattern("HH:mm")
private val DAY = DateTimeFormatter.ofPattern("EEE d MMM")
private fun zoned(ms: Long) = Instant.ofEpochMilli(ms).atZone(ZoneId.systemDefault())
private fun hhmm(ms: Long) = HHMM.format(zoned(ms))
