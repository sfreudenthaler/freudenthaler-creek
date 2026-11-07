package com.sfreudenthaler.creek

import androidx.compose.runtime.Composable

// CONTRACT (owner: ui agent).

/**
 * Home screen: a rail (Settings, Search, Multi-view, Favorites, Recents, All, categories), a detail header and the EPG grid.
 * Normal mode: OK calls [onPlay] with the current category as the zap list. The ☰ menu has Favorite and Add to multi-view
 * (app.addToMulti, then [onMulti]). The rail's Multi-view item calls [onMulti] and Settings calls [onSettings].
 * Pick mode: OK calls [onPick]. The ☰ menu and the Settings/Multi-view rail items are hidden, and Back calls [onBack].
 */
@Composable
fun GuideScreen(
    app: App,
    onPlay: (zapList: List<Channel>, index: Int) -> Unit,
    onMulti: () -> Unit,
    onSettings: () -> Unit,
    pickMode: Boolean = false,
    onPick: (Channel) -> Unit = {},
    onBack: () -> Unit = {},
): Unit = TODO()
