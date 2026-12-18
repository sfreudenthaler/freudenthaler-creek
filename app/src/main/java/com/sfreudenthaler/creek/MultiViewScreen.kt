package com.sfreudenthaler.creek

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.tv.material3.LocalContentColor
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import kotlinx.coroutines.delay

/**
 * Multi-view from [App.tiles] and [App.layout] (QUAD or PIP); see docs/spec.md.
 * OK on an empty tile calls [onPick] with that tile's index. OK on a filled tile calls [onFullscreen].
 * The ☰ menu has Change channel ([onPick]), Remove, Switch layout and Swap (PIP only). Back calls [onBack].
 */
@Composable
fun MultiViewScreen(
    app: App,
    onPick: (tile: Int) -> Unit,
    onFullscreen: (Channel) -> Unit,
    onBack: () -> Unit,
) {
    val context = LocalContext.current
    val players = remember { arrayOfNulls<LivePlayer>(4) }
    DisposableEffect(Unit) { onDispose { players.forEach { it?.release() } } }
    fun player(i: Int) = players[i] ?: LivePlayer(context, app.http, multi = true, pipDecoder = i > 0).also {
        if (broadcomPip && i == 1) it.leader = { players[0] }
        players[i] = it
    }
    // Free every connection before the next screen starts its own (4 streams per account, total).
    fun stopAll() = players.forEach { it?.stop() }

    // Broadcom (Bell Fibe) only shows its second hardware video window on top of the first, so PiP is the only layout there.
    val pip = app.layout == MultiLayout.PIP || broadcomPip
    // PIP plays tiles 0-1 only; either way never more than the account allows.
    val playable = if (pip) minOf(2, app.maxTiles()) else app.maxTiles()
    // Focused tile lives in App, so it survives a trip to the picker or full screen.
    var menu by remember { mutableStateOf(false) }
    var okDown by remember { mutableStateOf(false) }
    val focus = remember { FocusRequester() }

    // Focused tile gets the audio. Quad caps everything unfocused; PIP always caps the inset and never the main.
    // Reads state at call time, so it's safe from inside the delayed start below.
    fun tune(i: Int, p: LivePlayer) {
        p.muted = i != app.multiFocus
        p.capped = if (pip) i == 1 else i != app.multiFocus
    }
    LaunchedEffect(app.multiFocus, pip) { players.forEachIndexed { i, p -> if (p != null) tune(i, p) } }

    for (i in 0 until 4) {
        val ch = app.tiles[i]
        val on = ch != null && i < playable
        LaunchedEffect(ch, on) {
            if (on) {
                delay(i * 300L) // staggered start, easier on the decoder and the panel
                player(i).also { tune(i, it) }.play(app.xtream!!, ch, app.streamFormat())
            } else {
                players[i]?.stop()
            }
        }
    }

    fun activate(i: Int) {
        if (i >= playable) return
        val ch = app.tiles[i]
        stopAll()
        if (ch != null) onFullscreen(ch) else onPick(i)
    }

    LaunchedEffect(menu) { if (!menu) focus.requestFocus() }
    BackHandler(enabled = !menu) { stopAll(); onBack() }

    val tile: @Composable (Int, Modifier, Boolean) -> Unit = { i, mod, inset ->
        Tile(app.tiles[i], i < playable, i == app.multiFocus, inset, mod) { player(i) }
    }

    Box(Modifier.fillMaxSize()) {
        Box(
            Modifier
                .fillMaxSize()
                .background(Color.Black)
                .focusRequester(focus)
                .focusable()
                .onKeyEvent { e ->
                    if (e.isOk()) {
                        // Release opens the tile, hold opens the menu: acting on key-down would open the tile before a hold registers.
                        when {
                            e.isOkHold() -> { okDown = false; menu = true }
                            e.type == KeyEventType.KeyDown -> if (e.nativeKeyEvent.repeatCount == 0) okDown = true
                            okDown -> { okDown = false; activate(app.multiFocus) }
                        }
                        return@onKeyEvent true
                    }
                    if (e.type != KeyEventType.KeyDown) return@onKeyEvent false
                    val dir = e.key in listOf(Key.DirectionUp, Key.DirectionDown, Key.DirectionLeft, Key.DirectionRight)
                    when {
                        e.isMenu() -> menu = true
                        pip && dir -> app.multiFocus = 1 - app.multiFocus
                        // 2x2: index = row * 2 + col. Edges just stay put (and still eat the key).
                        e.key == Key.DirectionLeft -> if (app.multiFocus % 2 == 1) app.multiFocus--
                        e.key == Key.DirectionRight -> if (app.multiFocus % 2 == 0) app.multiFocus++
                        e.key == Key.DirectionUp -> if (app.multiFocus >= 2) app.multiFocus -= 2
                        e.key == Key.DirectionDown -> if (app.multiFocus < 2) app.multiFocus += 2
                        else -> return@onKeyEvent false
                    }
                    true
                },
        ) {
            CompositionLocalProvider(LocalContentColor provides Color.White) {
                if (pip) {
                    tile(0, Modifier.fillMaxSize(), false)
                    tile(
                        1,
                        Modifier.align(Alignment.BottomEnd).padding(32.dp).fillMaxWidth(0.3f).aspectRatio(16f / 9f),
                        true,
                    )
                } else {
                    Column(Modifier.fillMaxSize().padding(4.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        for (r in 0..1) Row(Modifier.weight(1f).fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                            for (c in 0..1) tile(r * 2 + c, Modifier.weight(1f).fillMaxHeight(), false)
                        }
                    }
                }
            }
        }
        if (menu) {
            val i = app.multiFocus
            val ch = app.tiles[i]
            ActionMenu(
                title = ch?.name ?: "Tile ${i + 1}",
                actions = buildList {
                    if (i < playable) add("Change channel" to { stopAll(); onPick(i) })
                    if (ch != null) add("Remove" to { app.tiles[i] = null })
                    if (pip) {
                        if (!broadcomPip) add("Switch to quad" to { app.layout = MultiLayout.QUAD })
                        add("Swap" to { val a = app.tiles[0]; app.tiles[0] = app.tiles[1]; app.tiles[1] = a })
                    } else {
                        add("Switch to picture-in-picture" to { app.layout = MultiLayout.PIP; if (app.multiFocus > 1) app.multiFocus = 0 })
                    }
                },
                onDismiss = { menu = false },
            )
        }
    }
}

/** [player] is only called for a filled, playable tile, so empty tiles never create one. */
@Composable
private fun Tile(ch: Channel?, playable: Boolean, focused: Boolean, inset: Boolean, modifier: Modifier, player: () -> LivePlayer) {
    // Channel name shows for 4 s, like the single view's banner: on open (the picker re-creates this screen) and when focus lands here.
    var label by remember { mutableStateOf(true) }
    LaunchedEffect(ch, focused) {
        if (focused || label) {
            label = true
            delay(4_000)
            label = false
        }
    }
    // The border sits in padding outside the video, so it never has to draw over a SurfaceView.
    Box(modifier.border(3.dp, if (focused) Color.White else Color.Transparent).padding(3.dp)) {
        val center = Modifier.align(Alignment.Center).padding(8.dp)
        val small = MaterialTheme.typography.bodySmall
        when {
            !playable -> Box(Modifier.fillMaxSize().background(Color(0xFF1A1A1A))) {
                Text("Connection limit", center, style = small, color = Color.Gray)
            }
            ch == null -> Box(Modifier.fillMaxSize().background(Color(0xFF1A1A1A))) {
                Text(if (inset) "OK to pick" else "Press OK to pick a channel", center, style = small, textAlign = TextAlign.Center)
            }
            else -> {
                val p = player()
                VideoSurface(p, Modifier.fillMaxSize(), overlay = inset)
                p.error?.let { Text(it, center, style = small, textAlign = TextAlign.Center) }
                if (label) Text(
                    ch.name,
                    Modifier.align(Alignment.BottomStart).padding(6.dp).background(Color.Black.copy(alpha = 0.6f)).padding(horizontal = 6.dp, vertical = 2.dp),
                    style = MaterialTheme.typography.labelSmall,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}
