package com.sfreudenthaler.creek

import androidx.compose.runtime.Composable

// CONTRACT (owner: playback agent).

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
): Unit = TODO()
