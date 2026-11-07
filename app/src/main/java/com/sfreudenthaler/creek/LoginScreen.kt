package com.sfreudenthaler.creek

import androidx.compose.runtime.Composable

// CONTRACT (owner: ui agent).

/** Server URL, username, password and "Allow invalid certificates". Calls app.signIn(Account(normalizeServer(url), ...)), then [onSignedIn]. */
@Composable
fun LoginScreen(app: App, onSignedIn: () -> Unit): Unit = TODO()
