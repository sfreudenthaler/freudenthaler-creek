package com.sfreudenthaler.creek

import androidx.compose.runtime.Composable
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEvent
import androidx.compose.ui.input.key.key

// CONTRACT (owner: ui agent). Shared UI bits used by every screen.

/** OK on the Fire TV remote is DPAD_CENTER. Enter covers emulators and keyboards. */
fun KeyEvent.isOk(): Boolean = key == Key.DirectionCenter || key == Key.Enter || key == Key.NumPadEnter

/** The ☰ button on the Fire TV remote. */
fun KeyEvent.isMenu(): Boolean = key == Key.Menu

/** A modal list of actions over the current screen. D-pad and OK choose; Back dismisses. Choosing an action also dismisses. */
@Composable
fun ActionMenu(title: String, actions: List<Pair<String, () -> Unit>>, onDismiss: () -> Unit): Unit = TODO()
