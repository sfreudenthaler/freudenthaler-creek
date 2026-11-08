package com.sfreudenthaler.creek

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusDirection
import androidx.compose.ui.focus.FocusManager
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEvent
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.SoftwareKeyboardController
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.tv.material3.Button
import androidx.tv.material3.ListItem
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Switch
import androidx.tv.material3.Text
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

// CONTRACT (owner: ui agent).

/** Server URL, username, password and "Allow invalid certificates". Calls app.signIn(Account(normalizeServer(url), ...)), then [onSignedIn]. */
@Composable
fun LoginScreen(app: App, onSignedIn: () -> Unit) {
    var url by rememberSaveable { mutableStateOf("https://") }
    var user by rememberSaveable { mutableStateOf("") }
    var pass by remember { mutableStateOf("") } // not rememberSaveable: keep the password out of the state bundle
    var insecure by remember { mutableStateOf(app.store.insecureTls) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    val focusManager = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current
    val first = remember { FocusRequester() }
    val signInButton = remember { FocusRequester() }

    LaunchedEffect(Unit) { first.requestFocus() }
    // A disabled button drops focus; put it back once the attempt fails.
    LaunchedEffect(busy) { if (!busy && error != null) signInButton.requestFocus() }

    fun signIn() {
        if (busy) return
        if (url.trim().removePrefix("https://").removePrefix("http://").isEmpty() || user.isBlank() || pass.isEmpty()) {
            error = "Enter the server URL, username and password."
            return
        }
        // End the text session before leaving: a lingering one made the emulator's TV keyboard swallow D-pad keys.
        keyboard?.hide()
        focusManager.clearFocus(force = true)
        busy = true
        error = null
        scope.launch {
            try {
                app.signIn(Account(normalizeServer(url), user.trim(), pass))
                onSignedIn()
            } catch (e: CancellationException) {
                throw e
            } catch (e: XtreamException) {
                error = e.message
            } catch (e: Exception) {
                error = e.message ?: "Sign in failed"
            } finally {
                busy = false
            }
        }
    }

    Row(Modifier.fillMaxSize().padding(horizontal = 56.dp, vertical = 32.dp)) {
        Column(Modifier.weight(1f).fillMaxHeight(), verticalArrangement = Arrangement.Center) {
            Text("BonairTV", style = MaterialTheme.typography.displaySmall, color = MaterialTheme.colorScheme.primary)
            Text(
                "Sign in to your Xtream Codes server.",
                style = MaterialTheme.typography.bodyLarge,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(top = 12.dp),
            )
        }
        Box(Modifier.width(440.dp).fillMaxHeight(), contentAlignment = Alignment.Center) {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Field(
                    "Server URL", url, { url = it }, Modifier.focusRequester(first),
                    KeyboardType.Uri, ImeAction.Next, onIme = { focusManager.moveFocus(FocusDirection.Down) },
                )
                Field(
                    "Username", user, { user = it }, Modifier,
                    KeyboardType.Ascii, ImeAction.Next, onIme = { focusManager.moveFocus(FocusDirection.Down) },
                )
                Field(
                    "Password", pass, { pass = it }, Modifier,
                    KeyboardType.Password, ImeAction.Done, onIme = { signIn() }, // Done = submit, the TV-keyboard norm
                    password = true,
                )
                ListItem(
                    selected = false,
                    onClick = { insecure = !insecure; app.setInsecureTls(insecure) },
                    headlineContent = { Text("Allow invalid certificates") },
                    trailingContent = { Switch(checked = insecure, onCheckedChange = null, modifier = Modifier.focusProperties { canFocus = false }) },
                )
                if (insecure) {
                    Text(
                        "Certificate checks are off. Only use this for servers you trust.",
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.error,
                    )
                }
                error?.let { Text(it, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.error) }
                Button(onClick = ::signIn, enabled = !busy, modifier = Modifier.focusRequester(signInButton)) {
                    Text(if (busy) "Signing in…" else "Sign in")
                }
            }
        }
    }
}

/** A D-pad friendly text field: focus doesn't pop the keyboard, OK does; the D-pad moves focus out. */
@Composable
private fun Field(
    label: String,
    value: String,
    onChange: (String) -> Unit,
    modifier: Modifier,
    type: KeyboardType,
    ime: ImeAction,
    onIme: () -> Unit,
    password: Boolean = false,
) {
    val keyboard = LocalSoftwareKeyboardController.current
    val focusManager = LocalFocusManager.current
    val colors = MaterialTheme.colorScheme
    val shape = RoundedCornerShape(8.dp)
    var focused by remember { mutableStateOf(false) }
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(label, style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
        BasicTextField(
            value = value,
            onValueChange = onChange,
            modifier = modifier
                .fillMaxWidth()
                .onFocusChanged { focused = it.isFocused }
                .onPreviewKeyEvent { fieldKeys(it, keyboard, focusManager) }
                .background(colors.surfaceVariant, shape)
                .border(2.dp, if (focused) colors.primary else colors.border, shape)
                .padding(horizontal = 14.dp, vertical = 12.dp),
            singleLine = true,
            textStyle = TextStyle(color = colors.onSurface, fontSize = 18.sp),
            cursorBrush = SolidColor(colors.primary),
            visualTransformation = if (password) PasswordVisualTransformation() else VisualTransformation.None,
            keyboardOptions = KeyboardOptions(
                keyboardType = type,
                imeAction = ime,
                autoCorrectEnabled = false,
                showKeyboardOnFocus = false,
            ),
            keyboardActions = KeyboardActions(onNext = { onIme() }, onDone = { onIme() }),
        )
    }
}

private fun fieldKeys(e: KeyEvent, keyboard: SoftwareKeyboardController?, focusManager: FocusManager): Boolean {
    if (e.key == Key.DirectionCenter) {
        if (e.type == KeyEventType.KeyDown) keyboard?.show()
        return true
    }
    if (e.type != KeyEventType.KeyDown) return false
    return when (e.key) {
        Key.DirectionUp -> focusManager.moveFocus(FocusDirection.Up)
        Key.DirectionDown -> focusManager.moveFocus(FocusDirection.Down)
        else -> false
    }
}
