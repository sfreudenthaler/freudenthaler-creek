package com.sfreudenthaler.creek

import androidx.compose.runtime.Composable

// CONTRACT (owner: playback agent).

/**
 * Full-screen player. Up/Down zaps through [zapList] and wraps around. The banner shows on start, on zap and on OK/Left/Right.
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
): Unit = TODO()
