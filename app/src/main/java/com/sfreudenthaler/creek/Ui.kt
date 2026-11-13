package com.sfreudenthaler.creek

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusDirection
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEvent
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.tv.material3.ListItem
import androidx.tv.material3.ListItemDefaults
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text

// CONTRACT (owner: ui agent). Shared UI bits used by every screen.

/** OK on the Fire TV remote is DPAD_CENTER. Enter covers emulators and keyboards. */
fun KeyEvent.isOk(): Boolean = key == Key.DirectionCenter || key == Key.Enter || key == Key.NumPadEnter

/** The ☰ button on the Fire TV remote. */
fun KeyEvent.isMenu(): Boolean = key == Key.Menu

/** OK held down: the first auto-repeat, which Android sends at the long-press timeout. */
fun KeyEvent.isOkHold(): Boolean = isOk() && type == KeyEventType.KeyDown && nativeKeyEvent.repeatCount == 1

/** ☰, or OK held for remotes without ☰ (most Android TV remotes, e.g. Bell Fibe). */
fun KeyEvent.opensMenu(): Boolean = isMenu() || isOkHold()

/** A modal list of actions over the current screen. D-pad and OK choose; Back dismisses. Choosing an action also dismisses. */
@Composable
fun ActionMenu(title: String, actions: List<Pair<String, () -> Unit>>, onDismiss: () -> Unit) {
    val first = remember { FocusRequester() }
    val focusManager = LocalFocusManager.current
    val colors = MaterialTheme.colorScheme
    val shape = RoundedCornerShape(16.dp)
    BackHandler(onBack = onDismiss)
    LaunchedEffect(Unit) { if (actions.isNotEmpty()) first.requestFocus() }
    // When OK-hold opened the menu, that OK is still down: its repeats and release must not click the first item.
    // Ignore OK until a fresh key press arrives.
    var armed by remember { mutableStateOf(false) }

    Box(
        Modifier
            .fillMaxSize()
            .background(Color.Black.copy(alpha = 0.65f))
            // Move focus ourselves and swallow every other key, so nothing leaks to the screen underneath
            // (its zapping or grid handlers). Back is left alone for BackHandler; OK reaches the items.
            .onPreviewKeyEvent { e ->
                if (!armed) {
                    if (e.type == KeyEventType.KeyDown && e.nativeKeyEvent.repeatCount == 0) armed = true
                    else if (e.isOk()) return@onPreviewKeyEvent true
                }
                when (e.key) {
                    Key.DirectionUp, Key.DirectionDown -> {
                        if (e.type == KeyEventType.KeyDown) {
                            focusManager.moveFocus(if (e.key == Key.DirectionUp) FocusDirection.Up else FocusDirection.Down)
                        }
                        true
                    }
                    Key.DirectionLeft, Key.DirectionRight -> true
                    else -> false
                }
            }
            .onKeyEvent { it.key != Key.Back },
        contentAlignment = Alignment.Center,
    ) {
        Column(
            Modifier
                .width(440.dp)
                .background(colors.surface, shape)
                .border(1.dp, colors.border, shape)
                .padding(horizontal = 12.dp, vertical = 16.dp)
                .focusProperties { onExit = { cancelFocusChange() } }
                .focusGroup(),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Text(
                title,
                style = MaterialTheme.typography.titleLarge,
                color = colors.onSurface,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(start = 12.dp, end = 12.dp, bottom = 8.dp),
            )
            actions.forEachIndexed { i, (label, action) ->
                ListItem(
                    selected = false,
                    onClick = { action(); onDismiss() },
                    headlineContent = { Text(label) },
                    modifier = if (i == 0) Modifier.focusRequester(first) else Modifier,
                    colors = ListItemDefaults.colors(
                        containerColor = Color.Transparent,
                        contentColor = colors.onSurface,
                        focusedContainerColor = colors.primary,
                        focusedContentColor = colors.onPrimary,
                    ),
                    scale = ListItemDefaults.scale(focusedScale = 1.02f),
                )
            }
        }
    }
}
