package com.sfreudenthaler.creek

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.focusGroup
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
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusDirection
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.focusRestorer
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.tv.material3.Border
import androidx.tv.material3.Button
import androidx.tv.material3.ButtonDefaults
import androidx.tv.material3.Card
import androidx.tv.material3.CardDefaults
import androidx.tv.material3.ListItem
import androidx.tv.material3.ListItemDefaults
import androidx.tv.material3.LocalContentColor
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.OutlinedButton
import androidx.tv.material3.Text
import coil3.compose.AsyncImage
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

private val EDGE = 40.dp
private val POSTER_W = 116.dp
private val POSTER_H = 174.dp
private const val SEARCH_TAB = "Search"
private val TABS = VodKind.entries.map { it.label } + SEARCH_TAB

/** On Demand's own look: warm on near-black, against live TV's blue. */
@Composable
private fun OnDemandTheme(content: @Composable () -> Unit) {
    val colors = MaterialTheme.colorScheme.copy(
        primary = Color(0xFFF2B84B),
        onPrimary = Color(0xFF241800),
        background = Color(0xFF0C0A0F),
        surface = Color(0xFF17141C),
        surfaceVariant = Color(0xFF25212C),
        onSurfaceVariant = Color(0xFFB4ACBD),
        border = Color(0xFF463F50),
    )
    MaterialTheme(colorScheme = colors, typography = MaterialTheme.typography) {
        CompositionLocalProvider(LocalContentColor provides colors.onSurface) {
            Box(Modifier.fillMaxSize().background(colors.background)) { content() }
        }
    }
}

/** Remembers which poster had focus, and gives it back when the screen returns from a title or the player. */
@Stable
private class PosterFocus(val saved: String, val onFocus: (String) -> Unit) {
    var restored = saved.isEmpty()
}

@Composable
private fun rememberPosterFocus(): PosterFocus {
    var last by rememberSaveable { mutableStateOf("") }
    return remember { PosterFocus(last) { last = it } }
}

/** What a load produced: null while loading. */
private class Load<T>(val value: T? = null, val error: String? = null)

/** Runs [block] when [key] or [attempt] changes, unless [cached] already has the answer. */
@Composable
private fun <T : Any> rememberLoad(key: Any?, attempt: Int = 0, cached: () -> T? = { null }, block: suspend () -> T): Load<T>? {
    var load by remember(key, attempt) { mutableStateOf(cached()?.let { Load(it) }) }
    LaunchedEffect(key, attempt) {
        if (load != null) return@LaunchedEffect
        load = try {
            Load(block())
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            Load(error = (e as? XtreamException)?.message ?: "Couldn't load")
        }
    }
    return load
}

/**
 * On Demand's home: Movies, Shows and Search tabs over rows of posters, one row per provider category.
 * Rows load as they scroll into view. OK opens a title ([onOpen]); "See all" opens the whole category ([onFolder]).
 * [onIndex] starts the search index refresh. Back goes up to the tabs first, then leaves.
 */
@Composable
fun OnDemandScreen(
    app: App,
    onOpen: (Title) -> Unit,
    onFolder: (VodKind, Category) -> Unit,
    onIndex: () -> Unit,
    onBack: () -> Unit,
) = OnDemandTheme {
    var tab by rememberSaveable { mutableStateOf(TABS[0]) }
    var query by rememberSaveable { mutableStateOf("") }
    val focus = rememberPosterFocus()
    val tabFocus = remember { FocusRequester() }
    var tabsFocused by remember { mutableStateOf(false) }
    var forget by remember { mutableStateOf<Title?>(null) }

    LaunchedEffect(Unit) {
        // The poster takes focus back itself once it's composed. If it's gone, start at the tabs.
        if (!focus.restored) delay(600)
        if (!focus.restored || focus.saved.isEmpty()) {
            focus.restored = true
            runCatching { tabFocus.requestFocus() }
        }
    }
    BackHandler { if (tabsFocused || runCatching { tabFocus.requestFocus() }.isFailure) onBack() }

    Column(Modifier.fillMaxSize()) {
        Row(
            Modifier.fillMaxWidth().padding(start = EDGE, end = EDGE, top = 20.dp, bottom = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text("On Demand", style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold, color = MaterialTheme.colorScheme.primary)
            Spacer(Modifier.width(32.dp))
            Row(
                Modifier.onFocusChanged { tabsFocused = it.hasFocus }.focusRestorer(tabFocus).focusGroup(),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                TABS.forEach { Chip(it, it == tab, if (it == tab) Modifier.focusRequester(tabFocus) else Modifier) { tab = it } }
            }
        }
        if (tab == SEARCH_TAB) {
            SearchTab(app, query, { query = it }, focus, onOpen, onFolder, onIndex)
        } else {
            val kind = VodKind.entries.first { it.label == tab }
            // Keyed, so each tab has its own scroll position.
            key(kind) { BrowseTab(app, kind, focus, onOpen, onFolder) { forget = it } }
        }
    }

    forget?.let { t ->
        ActionMenu(t.name, listOf("Remove from Continue watching" to { app.vod.forget(t) })) {
            forget = null
            runCatching { tabFocus.requestFocus() } // the card the menu came from may be gone
        }
    }
}

/** A tab or season pill. Moving onto it selects it. */
@Composable
private fun Chip(label: String, selected: Boolean, modifier: Modifier, onSelect: () -> Unit) {
    val m = modifier.onFocusChanged { if (it.isFocused) onSelect() }
    val accent = MaterialTheme.colorScheme.primary
    if (selected) Button(onClick = onSelect, modifier = m, colors = ButtonDefaults.colors(containerColor = accent.copy(alpha = 0.25f), contentColor = accent)) { Text(label) }
    else OutlinedButton(onClick = onSelect, modifier = m) { Text(label) }
}

@Composable
private fun BrowseTab(
    app: App,
    kind: VodKind,
    focus: PosterFocus,
    onOpen: (Title) -> Unit,
    onFolder: (VodKind, Category) -> Unit,
    onForget: (Title) -> Unit,
) {
    val x = app.xtream ?: return
    var attempt by remember { mutableIntStateOf(0) }
    val load = rememberLoad(kind, attempt, { app.vod.cachedCategories(kind) }) { app.vod.categories(x, kind) }
    val resume = remember(kind, app.vod.watchVersion) { app.vod.continueWatching(kind) }
    val categories = load?.value
    when {
        load == null -> Centered { Spinner() }
        load.error != null -> LoadFailed(load.error) { attempt++ }
        categories.isNullOrEmpty() && resume.isEmpty() -> Centered { Text("Your provider has no ${kind.label.lowercase()}") }
        else -> LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 32.dp)) {
            if (resume.isNotEmpty()) item(key = "resume") {
                PosterRow("Continue watching", "resume", resume.map { it.title }, focus, onOpen, resume.map { it.fraction }, onForget)
            }
            items(categories.orEmpty(), key = { it.id }) { c -> CategoryRow(app, x, kind, c, focus, onOpen) { onFolder(kind, c) } }
        }
    }
}

@Composable
private fun CategoryRow(app: App, x: Xtream, kind: VodKind, c: Category, focus: PosterFocus, onOpen: (Title) -> Unit, onAll: () -> Unit) {
    var attempt by remember { mutableIntStateOf(0) }
    val load = rememberLoad(c.id, attempt, { app.vod.cachedPreview(kind, c.id) }) {
        delay(250) // a row that's only scrolling past never asks the panel
        app.vod.preview(x, kind, c.id)
    }
    if (load?.error != null) {
        Column(Modifier.padding(start = EDGE, top = 12.dp)) {
            RowTitle(c.name)
            OutlinedButton(onClick = { attempt++ }) { Text("${load.error}. Press OK to retry", maxLines = 1) }
        }
    } else {
        PosterRow(c.name, c.id, load?.value, focus, onOpen, onAll = onAll)
    }
}

@Composable
private fun RowTitle(text: String) =
    Text(text, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(bottom = 8.dp))

/**
 * One row of posters. [titles] null means loading: blank cards hold the places, and keep focus when the real ones arrive
 * because items are keyed by position. "See all" sits left of the first poster, where it's always one press away.
 */
@Composable
private fun PosterRow(
    title: String,
    rowKey: String,
    titles: List<Title>?,
    focus: PosterFocus,
    onOpen: (Title) -> Unit,
    progress: List<Float>? = null,
    onMenu: ((Title) -> Unit)? = null,
    onAll: (() -> Unit)? = null,
) {
    val first = remember { FocusRequester() }
    Column(Modifier.padding(top = 12.dp)) {
        Box(Modifier.padding(horizontal = EDGE)) { RowTitle(title) }
        if (titles != null && titles.isEmpty()) {
            Box(Modifier.padding(horizontal = EDGE)) { OutlinedButton(onClick = {}) { Text("Nothing here") } }
            return@Column
        }
        LazyRow(
            Modifier.fillMaxWidth().focusRestorer(first).focusGroup(),
            contentPadding = PaddingValues(horizontal = EDGE, vertical = 6.dp),
            horizontalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            if (onAll != null) item(key = "all") {
                Card(onClick = onAll, modifier = Modifier.size(64.dp, POSTER_H), colors = cardColors(), border = cardBorder()) {
                    Centered { Text("See all", textAlign = TextAlign.Center, style = MaterialTheme.typography.labelLarge) }
                }
            }
            items(titles?.size ?: 8) { i ->
                Poster(
                    titles?.getOrNull(i), "$rowKey#$i", focus, onOpen,
                    if (i == 0) Modifier.focusRequester(first) else Modifier, progress?.getOrNull(i), onMenu,
                )
            }
        }
    }
}

@Composable private fun cardColors() = CardDefaults.colors(
    containerColor = MaterialTheme.colorScheme.surfaceVariant,
    contentColor = MaterialTheme.colorScheme.onSurface,
)

@Composable private fun cardBorder() =
    CardDefaults.border(focusedBorder = Border(BorderStroke(3.dp, MaterialTheme.colorScheme.primary), shape = RoundedCornerShape(8.dp)))

@Composable
private fun Poster(
    t: Title?,
    key: String,
    focus: PosterFocus,
    onOpen: (Title) -> Unit,
    modifier: Modifier = Modifier,
    progress: Float? = null,
    onMenu: ((Title) -> Unit)? = null,
) {
    val me = remember { FocusRequester() }
    LaunchedEffect(Unit) {
        if (!focus.restored && focus.saved == key) {
            focus.restored = true
            runCatching { me.requestFocus() }
        }
    }
    Column(modifier.width(POSTER_W)) {
        Card(
            onClick = { t?.let(onOpen) },
            onLongClick = if (t != null && onMenu != null) ({ onMenu(t) }) else null,
            modifier = Modifier
                .size(POSTER_W, POSTER_H)
                .focusRequester(me)
                .onFocusChanged { if (it.isFocused) focus.onFocus(key) }
                .onPreviewKeyEvent { e ->
                    if (e.isMenu() && t != null && onMenu != null) { if (e.type == KeyEventType.KeyDown) onMenu(t); true } else false
                },
            colors = cardColors(),
            border = cardBorder(),
            scale = CardDefaults.scale(focusedScale = 1.05f),
        ) {
            Box(Modifier.fillMaxSize()) {
                if (t != null) {
                    // Behind the poster, so it shows only when there's no picture.
                    Text(
                        t.name, Modifier.align(Alignment.Center).padding(8.dp), fontSize = 14.sp, textAlign = TextAlign.Center,
                        maxLines = 5, overflow = TextOverflow.Ellipsis,
                    )
                    AsyncImage(t.poster, contentDescription = null, modifier = Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                    t.rating?.let {
                        Text(
                            "★ $it", fontSize = 12.sp, color = Color.White,
                            modifier = Modifier.align(Alignment.TopEnd).padding(6.dp).clip(RoundedCornerShape(4.dp))
                                .background(Color.Black.copy(alpha = 0.7f)).padding(horizontal = 5.dp, vertical = 1.dp),
                        )
                    }
                }
                if (progress != null) ProgressBar(progress, Modifier.align(Alignment.BottomCenter).fillMaxWidth())
            }
        }
        Text(
            t?.name.orEmpty(), fontSize = 14.sp, maxLines = 1, overflow = TextOverflow.Ellipsis,
            color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(top = 8.dp),
        )
    }
}

@Composable
private fun ProgressBar(fraction: Float, modifier: Modifier) {
    Box(modifier.height(5.dp).background(Color.Black.copy(alpha = 0.6f))) {
        Box(Modifier.fillMaxWidth(fraction).fillMaxHeight().background(MaterialTheme.colorScheme.primary))
    }
}

@Composable
private fun SearchTab(
    app: App,
    query: String,
    onQuery: (String) -> Unit,
    focus: PosterFocus,
    onOpen: (Title) -> Unit,
    onFolder: (VodKind, Category) -> Unit,
    onIndex: () -> Unit,
) {
    val x = app.xtream ?: return
    val vod = app.vod
    val field = remember { FocusRequester() }
    val focusManager = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current
    var results by remember { mutableStateOf<Map<VodKind, List<Title>>?>(null) }
    var folders by remember { mutableStateOf<List<Pair<VodKind, Category>>>(emptyList()) }

    LaunchedEffect(Unit) { onIndex() }
    LaunchedEffect(Unit) {
        // Folder names match too ("netflix"). Without them, search still finds titles.
        folders = VodKind.entries.flatMap { k ->
            try {
                vod.categories(x, k).map { k to it }
            } catch (e: XtreamException) {
                emptyList()
            }
        }
    }
    // Searches again every 10k titles while the index fills, and once when it's done.
    LaunchedEffect(query, vod.indexed / 10_000, vod.indexing) {
        if (results != null) delay(300) // debounce typing, but show a returning screen's results at once
        results = withContext(Dispatchers.IO) { VodKind.entries.associateWith { vod.search(it, query) } }
    }
    val q = searchable(query)
    val hits = remember(q, folders) {
        if (q.length < 2) emptyList() else folders.filter { (_, c) -> searchable(c.name).let { n -> q.split(' ').all { it in n } } }.take(20)
    }

    Column(Modifier.fillMaxSize()) {
        Column(Modifier.padding(horizontal = EDGE)) {
            SearchField(query, onQuery, field, "Movie, show or folder — press OK to type") {
                keyboard?.hide()
                focusManager.moveFocus(FocusDirection.Down)
            }
            val status = when {
                vod.indexing -> "Updating the search list… ${"%,d".format(vod.indexed)} titles"
                vod.indexError != null -> "Couldn't update the search list: ${vod.indexError}"
                else -> null
            }
            Row(Modifier.padding(top = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                if (status != null) Text(status, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                if (!vod.indexing && vod.indexError != null) {
                    Spacer(Modifier.width(12.dp))
                    OutlinedButton(onClick = onIndex) { Text("Retry") }
                }
            }
        }
        val found = results
        when {
            q.length < 2 -> Centered { Text("Search every movie and show", color = MaterialTheme.colorScheme.onSurfaceVariant) }
            found == null -> {}
            hits.isEmpty() && found.values.all { it.isEmpty() } ->
                Centered { Text(if (vod.indexing) "No matches yet" else "No matches", color = MaterialTheme.colorScheme.onSurfaceVariant) }
            else -> LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 32.dp)) {
                if (hits.isNotEmpty()) item(key = "folders") {
                    Column(Modifier.padding(top = 12.dp)) {
                        Box(Modifier.padding(horizontal = EDGE)) { RowTitle("Folders") }
                        val first = remember { FocusRequester() }
                        LazyRow(
                            Modifier.focusRestorer(first).focusGroup(),
                            contentPadding = PaddingValues(horizontal = EDGE), horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            itemsIndexed(hits) { i, (k, c) ->
                                OutlinedButton(onClick = { onFolder(k, c) }, modifier = if (i == 0) Modifier.focusRequester(first) else Modifier) {
                                    Text("${c.name} · ${k.label}", maxLines = 1)
                                }
                            }
                        }
                    }
                }
                found.forEach { (k, list) ->
                    if (list.isNotEmpty()) item(key = k.name) { PosterRow(k.label, "search-${k.name}", list, focus, onOpen) }
                }
            }
        }
    }
}

/** A whole category as a grid. Only this screen ever holds a full category in memory. */
@Composable
fun FolderScreen(app: App, kind: VodKind, category: Category, onOpen: (Title) -> Unit) = OnDemandTheme {
    val x = app.xtream ?: return@OnDemandTheme
    val focus = rememberPosterFocus()
    val first = remember { FocusRequester() }
    var attempt by remember { mutableIntStateOf(0) }
    val load = rememberLoad(category.id, attempt, { app.vod.folder?.takeIf { it.first == kind to category.id }?.second }) {
        buildList { x.titles(kind, category.id) { add(it) } }.also { app.vod.folder = (kind to category.id) to it }
    }
    val titles = load?.value
    LaunchedEffect(load) { if (focus.restored) runCatching { first.requestFocus() } }
    Column(Modifier.fillMaxSize()) {
        Row(Modifier.padding(start = EDGE, end = EDGE, top = 24.dp, bottom = 8.dp), verticalAlignment = Alignment.Bottom) {
            Text(category.name, style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Spacer(Modifier.width(16.dp))
            if (titles != null) Text("%,d".format(titles.size), color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        when {
            load?.error != null -> LoadFailed(load.error) { attempt++ }
            titles == null -> Centered { Spinner() }
            titles.isEmpty() -> Centered { Text("Nothing here") }
            else -> LazyVerticalGrid(
                GridCells.Adaptive(POSTER_W),
                contentPadding = PaddingValues(start = EDGE, end = EDGE, top = 8.dp, bottom = 32.dp),
                horizontalArrangement = Arrangement.spacedBy(14.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                items(titles.size) { i -> Poster(titles[i], "$i", focus, onOpen, if (i == 0) Modifier.focusRequester(first) else Modifier) }
            }
        }
    }
}

/** A movie or a series: what it is, Play or Resume, and a series' episodes by season. */
@Composable
fun TitleScreen(app: App, title: Title, onPlay: (List<Playable>, index: Int, startMs: Long) -> Unit) = OnDemandTheme {
    val x = app.xtream ?: return@OnDemandTheme
    val movie = title.kind == VodKind.MOVIE
    var attempt by remember { mutableIntStateOf(0) }
    val load = rememberLoad(title, attempt) { if (movie) x.movieDetails(title.id) else x.seriesDetails(title.id) }
    val d = load?.value
    val watched = remember(title, app.vod.watchVersion) { app.vod.watched(title) }
    val seen = remember(watched) { watched.associateBy { it.episodeId } }
    val episodes = d?.episodes.orEmpty()
    val items = remember(title, episodes) {
        if (movie) listOf(Playable(title, 0, null, title.ext))
        else episodes.map { Playable(title, it.id, "S${it.season} E${it.number} · ${it.name}", it.ext) }
    }
    val next = if (movie) 0 else nextEpisode(episodes, watched)
    // Where the main button starts: a finished title starts over.
    val resumeAt = items.getOrNull(next)?.let { seen[it.episodeId] }?.takeIf { !it.done }?.posMs ?: 0
    val seasons = remember(episodes) { episodes.map { it.season }.distinct() }
    var picked by rememberSaveable { mutableStateOf<Int?>(null) }
    val season = picked ?: episodes.getOrNull(next)?.season
    val play = remember { FocusRequester() }
    val seasonFocus = remember { FocusRequester() }
    val state = rememberLazyListState()
    val colors = MaterialTheme.colorScheme

    LaunchedEffect(items.isNotEmpty()) { if (items.isNotEmpty()) runCatching { play.requestFocus() } }

    // The details' wide picture, faded into the background so text stays readable.
    AsyncImage(d?.backdrop, contentDescription = null, modifier = Modifier.fillMaxSize(), contentScale = ContentScale.Crop, alpha = 0.45f)
    Box(Modifier.fillMaxSize().background(Brush.horizontalGradient(listOf(colors.background, colors.background.copy(alpha = 0.3f)))))

    LazyColumn(Modifier.fillMaxSize(), state, contentPadding = PaddingValues(horizontal = EDGE, vertical = 32.dp)) {
        item {
            Row(horizontalArrangement = Arrangement.spacedBy(28.dp)) {
                AsyncImage(
                    title.poster, contentDescription = null, contentScale = ContentScale.Crop,
                    modifier = Modifier.size(180.dp, 270.dp).clip(RoundedCornerShape(10.dp)).background(colors.surfaceVariant),
                )
                Column(Modifier.widthIn(max = 600.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text(title.name, style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.Bold, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    Text(
                        listOfNotNull(
                            d?.year,
                            d?.durationSecs?.takeIf { it > 0 }?.let(::duration),
                            title.rating?.let { "★ $it" },
                            seasons.size.takeIf { it > 0 }?.let { if (it == 1) "1 season" else "$it seasons" },
                            d?.genre,
                        ).joinToString("  ·  "),
                        color = colors.primary, maxLines = 1, overflow = TextOverflow.Ellipsis,
                    )
                    if (items.isNotEmpty()) Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        val ep = episodes.getOrNull(next)?.let { " S${it.season} E${it.number}" }.orEmpty()
                        Button(onClick = { onPlay(items, next, resumeAt) }, modifier = Modifier.focusRequester(play)) {
                            Text(if (resumeAt > 0) "Resume$ep from ${clock(resumeAt)}" else "Play$ep")
                        }
                        if (resumeAt > 0) OutlinedButton(onClick = { onPlay(items, next, 0) }) { Text("Start over") }
                    }
                    // Below the buttons: focusing a button further down would scroll the title off the top.
                    d?.plot?.let { Text(it, style = MaterialTheme.typography.bodyLarge, maxLines = 4, overflow = TextOverflow.Ellipsis) }
                    when {
                        load == null && !movie -> Spinner()
                        // A movie plays without its details, so only a series needs the error.
                        load?.error != null && !movie -> OutlinedButton(onClick = { attempt++ }) { Text("${load.error}. Press OK to retry") }
                        load != null && !movie && episodes.isEmpty() -> Text("No episodes")
                    }
                }
            }
        }
        if (seasons.size > 1) item {
            LazyRow(
                Modifier.padding(top = 20.dp).focusRestorer(seasonFocus).focusGroup(),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                items(seasons) { s ->
                    Chip(if (s == 0) "Specials" else "Season $s", s == season, if (s == season) Modifier.focusRequester(seasonFocus) else Modifier) { picked = s }
                }
            }
        }
        items(episodes.withIndex().filter { it.value.season == season }) { (i, e) ->
            EpisodeRow(e, seen[e.id]) { onPlay(items, i, seen[e.id]?.takeIf { !it.done }?.posMs ?: 0) }
        }
    }
}

@Composable
private fun EpisodeRow(e: Episode, seen: Watched?, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    ListItem(
        selected = false,
        onClick = onClick,
        modifier = Modifier.padding(top = 6.dp),
        headlineContent = { Text("${e.number}.  ${e.name}", maxLines = 1, overflow = TextOverflow.Ellipsis) },
        supportingContent = {
            Column {
                e.plot?.let { Text(it, maxLines = 2, overflow = TextOverflow.Ellipsis) }
                if (seen != null && !seen.done) ProgressBar(seen.fraction, Modifier.padding(top = 6.dp).width(200.dp))
            }
        },
        trailingContent = {
            Text(listOfNotNull(if (seen?.done == true) "✓ Watched" else null, e.durationSecs.takeIf { it > 0 }?.let(::duration)).joinToString("  "))
        },
        colors = ListItemDefaults.colors(
            containerColor = colors.surface.copy(alpha = 0.8f),
            focusedContainerColor = colors.primary,
            focusedContentColor = colors.onPrimary,
        ),
        scale = ListItemDefaults.scale(focusedScale = 1.01f),
    )
}

private fun duration(secs: Int): String = (secs + 30).let { if (it >= 3600) "${it / 3600} h ${it % 3600 / 60} min" else "${it / 60} min" }

private fun clock(ms: Long): String = (ms / 1000).let {
    if (it >= 3600) "%d:%02d:%02d".format(it / 3600, it % 3600 / 60, it % 60) else "%d:%02d".format(it / 60, it % 60)
}

@Composable
private fun Centered(content: @Composable () -> Unit) = Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { content() }

@Composable
private fun LoadFailed(message: String, onRetry: () -> Unit) = Centered {
    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(16.dp)) {
        Text(message, color = MaterialTheme.colorScheme.error)
        Button(onClick = onRetry) { Text("Retry") }
    }
}
