package com.sfreudenthaler.creek

import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.lifecycleScope
import androidx.tv.material3.ListItem
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Switch
import androidx.tv.material3.Text
import kotlinx.coroutines.launch
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter

// CONTRACT (owner: ui agent).

/** Account info, stream format, EPG offset, invalid certificates, refresh guide, sign out. See docs/spec.md. */
@Composable
fun SettingsScreen(app: App, onBack: () -> Unit, onSignedOut: () -> Unit) {
    BackHandler(onBack = onBack)
    // Activity scope: an EPG refresh keeps going after the user leaves Settings.
    val activityScope = LocalLifecycleOwner.current.lifecycleScope
    var format by remember { mutableStateOf(app.store.streamFormat) }
    var offset by remember { mutableIntStateOf(app.store.epgOffsetHours) }
    var insecure by remember { mutableStateOf(app.store.insecureTls) }
    var confirm by remember { mutableStateOf(false) }
    var confirmedOnce by remember { mutableStateOf(false) }
    val firstRow = remember { FocusRequester() }
    val signOutRow = remember { FocusRequester() }
    val lastRefresh = remember(app.epgVersion, app.epgRefreshing) { app.epg.lastRefresh() }

    // Initial focus, and back to "Sign out" after its confirm menu closes.
    LaunchedEffect(confirm) { if (!confirm) (if (confirmedOnce) signOutRow else firstRow).requestFocus() }

    val info = app.info
    val host = app.xtream?.account?.server?.let { Uri.parse(it).host ?: it } ?: "—"

    Box(Modifier.fillMaxSize()) {
        Column(Modifier.fillMaxSize().padding(horizontal = 64.dp, vertical = 32.dp)) {
            Text("Settings", style = MaterialTheme.typography.headlineMedium, modifier = Modifier.padding(bottom = 16.dp))
            Column(Modifier.width(680.dp).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                SettingRow(
                    "Account",
                    if (info == null) "Not loaded" else
                        "${info.status} · expires ${info.expiresAt?.let { date(it) } ?: "Never"} · " +
                            "${info.activeConnections}/${info.maxConnections} connections · $host",
                    Modifier.focusRequester(firstRow),
                ) {}
                SettingRow(
                    "Stream format", "OK to change. Auto tries HLS and falls back to TS.",
                    trailing = { Text(FORMATS[format] ?: format) },
                ) {
                    format = FORMATS.keys.toList().let { it[(it.indexOf(format) + 1) % it.size] }
                    app.store.streamFormat = format
                }
                SettingRow(
                    "EPG time offset", "Left/Right to adjust, if guide times are off.",
                    Modifier.onPreviewKeyEvent { e ->
                        val step = when (e.key) { Key.DirectionLeft -> -1; Key.DirectionRight -> 1; else -> 0 }
                        if (step != 0 && e.type == KeyEventType.KeyDown) {
                            val v = (offset + step).coerceIn(-12, 12)
                            if (v != offset) { offset = v; app.setEpgOffset(v) }
                        }
                        step != 0
                    },
                    trailing = { Text("‹  ${if (offset > 0) "+" else ""}$offset h  ›") },
                ) {}
                SettingRow(
                    "Allow invalid certificates", "Only for servers you trust",
                    trailing = {
                        Switch(checked = insecure, onCheckedChange = null, modifier = Modifier.focusProperties { canFocus = false })
                    },
                ) { insecure = !insecure; app.setInsecureTls(insecure) }
                SettingRow(
                    "Refresh guide now",
                    when {
                        app.epgRefreshing -> "Refreshing…"
                        app.epgError != null -> "Failed: ${app.epgError}"
                        lastRefresh > 0 -> "Last refreshed ${dateTime(lastRefresh)}"
                        else -> "Never refreshed"
                    },
                ) { activityScope.launch { app.refreshEpg(force = true) } }
                SettingRow("Sign out", "Removes the account, guide and watch progress from this device", Modifier.focusRequester(signOutRow)) {
                    confirmedOnce = true
                    confirm = true
                }
            }
        }
        if (confirm) {
            ActionMenu(
                "Sign out?",
                listOf("Cancel" to {}, "Sign out" to { app.signOut(); onSignedOut() }),
                onDismiss = { confirm = false },
            )
        }
    }
}

@Composable
private fun SettingRow(
    title: String,
    detail: String,
    modifier: Modifier = Modifier,
    trailing: (@Composable () -> Unit)? = null,
    onClick: () -> Unit,
) {
    ListItem(
        selected = false,
        onClick = onClick,
        headlineContent = { Text(title) },
        supportingContent = { Text(detail, maxLines = 2) },
        trailingContent = trailing,
        modifier = modifier,
    )
}

private val FORMATS = linkedMapOf("auto" to "Auto", "m3u8" to "HLS", "ts" to "TS")

private val DATE = DateTimeFormatter.ofPattern("d MMM yyyy")
private val DATE_TIME = DateTimeFormatter.ofPattern("d MMM HH:mm")
private fun date(ms: Long) = Instant.ofEpochMilli(ms).atZone(ZoneId.systemDefault()).format(DATE)
private fun dateTime(ms: Long) = Instant.ofEpochMilli(ms).atZone(ZoneId.systemDefault()).format(DATE_TIME)
