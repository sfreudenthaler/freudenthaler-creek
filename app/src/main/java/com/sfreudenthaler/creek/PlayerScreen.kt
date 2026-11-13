package com.sfreudenthaler.creek

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.tv.material3.LocalContentColor
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import coil3.compose.AsyncImage
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter

/**
 * Full-screen player. Up/Down (and CH+/CH−) zap through [zapList], or all channels if it holds just one, and wrap around. The banner shows on start, on zap and on OK/Left/Right.
 * The ☰ menu has Favorite, Picture-in-picture (calls [onPip] with the current channel) and Add to multi-view ([onMulti]).
 * Back calls [onBack]. Every played channel goes into recents.
 */
@Composable
fun PlayerScreen(
    app: App,
    zapList: List<Channel>,
    startIndex: Int,
    onBack: () -> Unit,
    onPip: (Channel) -> Unit,
    onMulti: (Channel) -> Unit,
) {
    val context = LocalContext.current
    val player = remember { LivePlayer(context, app.http) }
    DisposableEffect(player) { onDispose { player.release() } }

    // Opened from a one-channel list (a single favorite, one search match): zapping through it would go nowhere,
    // so zap through all channels from that channel instead.
    val list = remember(zapList) {
        val start = zapList[startIndex]
        if (zapList.size > 1 || app.channels.none { it.id == start.id }) zapList else app.channels
    }
    var index by remember { mutableIntStateOf(list.indexOfFirst { it.id == zapList[startIndex].id }.coerceAtLeast(0)) }
    val ch = list[index]
    var bannerTick by remember { mutableIntStateOf(0) }
    var bannerVisible by remember { mutableStateOf(true) }
    var menu by remember { mutableStateOf(false) }
    val focus = remember { FocusRequester() }

    fun play() = player.play(app.xtream!!, ch, app.streamFormat())

    LaunchedEffect(index) {
        play()
        app.store.addRecent(ch.id)
        bannerTick++
    }
    LaunchedEffect(bannerTick) {
        bannerVisible = true
        delay(4_000)
        bannerVisible = false
    }
    LaunchedEffect(menu) { if (!menu) focus.requestFocus() }
    BackHandler(enabled = !menu) { onBack() }

    Box(Modifier.fillMaxSize()) {
        Box(
            Modifier
                .fillMaxSize()
                .background(Color.Black)
                .focusRequester(focus)
                .focusable()
                .onKeyEvent { e ->
                    if (e.type != KeyEventType.KeyDown) return@onKeyEvent false
                    val n = list.size
                    when {
                        // Down = next in the list, matching the guide's top-to-bottom order. CH+ goes up in channel number.
                        e.key == Key.DirectionDown || e.key == Key.ChannelUp -> index = (index + 1) % n
                        e.key == Key.DirectionUp || e.key == Key.ChannelDown -> index = (index - 1 + n) % n
                        e.opensMenu() -> menu = true
                        e.isOk() && e.nativeKeyEvent.repeatCount > 0 -> Unit // rest of a held OK
                        e.isOk() && player.error != null -> play()
                        e.isOk() || e.key == Key.DirectionLeft || e.key == Key.DirectionRight -> bannerTick++
                        else -> return@onKeyEvent false
                    }
                    true
                },
        ) {
            VideoSurface(player, Modifier.fillMaxSize())
            CompositionLocalProvider(LocalContentColor provides Color.White) {
                player.error?.let { msg ->
                    Column(
                        Modifier.align(Alignment.Center).background(Color.Black.copy(alpha = 0.7f)).padding(24.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                    ) {
                        Text(msg, style = MaterialTheme.typography.titleMedium)
                        Text("Press OK to retry", style = MaterialTheme.typography.bodyMedium)
                    }
                }
                if (bannerVisible) Banner(app, ch, Modifier.align(Alignment.BottomCenter))
            }
        }
        // Sibling of the focusable root, so keys the menu doesn't use never bubble into zapping.
        if (menu) ActionMenu(
            title = ch.name,
            actions = listOf(
                (if (ch.id in app.store.favorites) "Remove favorite" else "Add favorite") to { app.store.toggleFavorite(ch.id) },
                "Picture-in-picture" to { player.stop(); onPip(ch) },
                "Add to multi-view" to { player.stop(); onMulti(ch) },
            ),
            onDismiss = { menu = false },
        )
    }
}

@Composable
private fun Banner(app: App, ch: Channel, modifier: Modifier) {
    // null while loading; queried each time the banner shows, so "now" stays fresh.
    val progs by produceState<List<Programme>?>(null, ch, app.epgVersion) {
        val id = ch.epgId
        value = if (id == null) emptyList() else withContext(Dispatchers.IO) {
            val now = System.currentTimeMillis()
            app.epg.programmes(listOf(id), now, now + 12 * App.HOUR)[id].orEmpty()
        }
    }
    val now = System.currentTimeMillis()
    val current = progs?.firstOrNull { it.start <= now && now < it.end }
    val next = progs?.firstOrNull { it.start >= (current?.end ?: now) }

    Row(
        modifier
            .fillMaxWidth()
            .background(Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.9f))))
            .padding(start = 48.dp, end = 48.dp, top = 64.dp, bottom = 32.dp),
        horizontalArrangement = Arrangement.spacedBy(20.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(ch.num.toString(), style = MaterialTheme.typography.headlineMedium)
        AsyncImage(model = ch.icon, contentDescription = null, modifier = Modifier.size(width = 96.dp, height = 64.dp))
        Column(Modifier.weight(1f)) {
            Text(ch.name, style = MaterialTheme.typography.titleLarge, maxLines = 1, overflow = TextOverflow.Ellipsis)
            when {
                progs == null -> {}
                current == null && next == null -> Text("No guide information", style = MaterialTheme.typography.bodyMedium)
                else -> {
                    current?.let { p ->
                        Text("${hm(p.start)}–${hm(p.end)}  ${p.title}", style = MaterialTheme.typography.bodyLarge, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Spacer(Modifier.height(6.dp))
                        val f = ((now - p.start).toFloat() / (p.end - p.start).coerceAtLeast(1)).coerceIn(0f, 1f)
                        Box(Modifier.width(360.dp).height(4.dp).background(Color.White.copy(alpha = 0.3f))) {
                            Box(Modifier.fillMaxWidth(f).height(4.dp).background(Color.White))
                        }
                        Spacer(Modifier.height(6.dp))
                    }
                    next?.let { p ->
                        Text(
                            "Next  ${hm(p.start)}–${hm(p.end)}  ${p.title}",
                            style = MaterialTheme.typography.bodyMedium,
                            color = Color.White.copy(alpha = 0.7f),
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }
        }
    }
}

private val HM = DateTimeFormatter.ofPattern("HH:mm")
private fun hm(ms: Long): String = Instant.ofEpochMilli(ms).atZone(ZoneId.systemDefault()).format(HM)
