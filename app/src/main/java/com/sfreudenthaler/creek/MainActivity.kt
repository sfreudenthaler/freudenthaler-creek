package com.sfreudenthaler.creek

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.tv.material3.Button
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.OutlinedButton
import androidx.tv.material3.Surface
import androidx.tv.material3.SurfaceDefaults
import androidx.tv.material3.Switch
import androidx.tv.material3.Text
import androidx.tv.material3.Typography
import androidx.tv.material3.darkColorScheme
import coil3.ImageLoader
import coil3.SingletonImageLoader
import coil3.annotation.DelicateCoilApi
import coil3.network.okhttp.OkHttpNetworkFetcherFactory
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import okhttp3.Call

// CONTRACT (owner: ui agent). Navigation state, theme, Coil ImageLoader on app.http, startup load + EPG refresh.
class MainActivity : ComponentActivity() {
    @OptIn(DelicateCoilApi::class) // setUnsafe: a recreated activity's new App must replace the old loader
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent {
            val app = remember {
                App(applicationContext).also { a ->
                    // Coil resolves callFactory once, so delegate per call: a TLS toggle swaps app.http and logos follow.
                    SingletonImageLoader.setUnsafe { ctx ->
                        ImageLoader.Builder(ctx)
                            .components { add(OkHttpNetworkFetcherFactory(callFactory = { Call.Factory { a.http.newCall(it) } })) }
                            .build()
                    }
                }
            }
            MaterialTheme(colorScheme = CreekColors, typography = CreekType) {
                Surface(
                    Modifier.fillMaxSize(),
                    shape = RectangleShape,
                    colors = SurfaceDefaults.colors(containerColor = MaterialTheme.colorScheme.background),
                ) { Root(app, ::finish) }
            }
        }
    }
}

private sealed interface Screen {
    data object Login : Screen
    data object Guide : Screen
    data class Player(val zapList: List<Channel>, val index: Int) : Screen
    data object Multi : Screen
    data class Pick(val tile: Int) : Screen
    data object Settings : Screen
    data object OnDemand : Screen
    data class Folder(val kind: VodKind, val category: Category) : Screen
    data class TitleDetails(val title: Title) : Screen
    data class VodPlayer(val items: List<Playable>, val index: Int, val startMs: Long) : Screen
}

@Composable
private fun Root(app: App, finish: () -> Unit) {
    val scope = rememberCoroutineScope()
    val stack = remember { mutableStateListOf<Screen>(if (app.signedIn) Screen.Guide else Screen.Login) }
    // Guide state (category, row, scroll) survives a trip to the player and back.
    val saved = rememberSaveableStateHolder()
    var loading by remember { mutableStateOf(app.signedIn) } // true from the first frame, so the guide never flashes empty
    var loadError by remember { mutableStateOf<String?>(null) }
    var loadRetryable by remember { mutableStateOf(false) }

    fun load() {
        loading = true
        loadError = null
        scope.launch {
            try {
                app.load()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                loadError = e.message ?: "Couldn't load channels"
                loadRetryable = (e as? XtreamException)?.retryable == true
                return@launch
            } finally {
                loading = false
            }
            app.refreshEpg()
        }
    }

    fun push(s: Screen) { stack.add(s) }
    val pop: () -> Unit = { if (stack.size > 1) stack.removeAt(stack.lastIndex) else finish() }
    fun reset(s: Screen) { stack.clear(); stack.add(s) }
    // Player -> Multi. If the player was opened from multi-view, just go back to it instead of stacking a second one.
    fun playerToMulti() {
        stack.removeAt(stack.lastIndex)
        if (stack.lastOrNull() != Screen.Multi) stack.add(Screen.Multi)
    }

    LaunchedEffect(Unit) { if (app.signedIn) load() }
    BackHandler(onBack = pop) // screens that handle Back themselves register later and win

    when (val s = stack.last()) {
        Screen.Login -> LoginScreen(app, onSignedIn = { reset(Screen.Guide); load() })

        Screen.Guide -> saved.SaveableStateProvider("guide") {
            when {
                loading -> Loading()
                loadError != null -> LoadError(app, loadError!!, loadRetryable, onRetry = ::load, onSettings = { push(Screen.Settings) })
                else -> GuideScreen(
                    app,
                    onPlay = { list, i -> push(Screen.Player(list, i)) },
                    onMulti = { push(Screen.Multi) },
                    onSettings = { push(Screen.Settings) },
                    onOnDemand = { push(Screen.OnDemand) },
                )
            }
        }

        is Screen.Player -> PlayerScreen(
            app, s.zapList, s.index,
            onBack = pop,
            onPip = { ch -> app.startPip(ch); playerToMulti(); push(Screen.Pick(1)) },
            onMulti = { ch -> app.addToMulti(ch); playerToMulti() },
        )

        Screen.Multi -> MultiViewScreen(
            app,
            onPick = { push(Screen.Pick(it)) },
            onFullscreen = { ch ->
                val i = app.channels.indexOfFirst { it.id == ch.id }
                push(if (i >= 0) Screen.Player(app.channels, i) else Screen.Player(listOf(ch), 0))
            },
            onBack = pop,
        )

        is Screen.Pick -> saved.SaveableStateProvider("pick") {
            GuideScreen(
                app, onPlay = { _, _ -> }, onMulti = {}, onSettings = {},
                pickMode = true,
                onPick = { app.tiles[s.tile] = it; pop() },
                onBack = pop,
            )
        }

        Screen.Settings -> SettingsScreen(app, onBack = pop, onSignedOut = {
            saved.removeState("guide")
            saved.removeState("pick")
            saved.removeState("ondemand")
            loadError = null
            reset(Screen.Login)
        })

        // On Demand's place (tab, scroll, focused poster) is kept the same way as the guide's.
        Screen.OnDemand -> saved.SaveableStateProvider("ondemand") {
            OnDemandScreen(
                app,
                onOpen = { push(Screen.TitleDetails(it)) },
                onFolder = { kind, c -> push(Screen.Folder(kind, c)) },
                onIndex = { scope.launch { app.refreshTitles() } }, // Root's scope: it carries on behind the player
                onBack = pop,
            )
        }

        is Screen.Folder -> saved.SaveableStateProvider("folder:${s.kind}:${s.category.id}") {
            FolderScreen(app, s.kind, s.category, onOpen = { push(Screen.TitleDetails(it)) })
        }

        is Screen.TitleDetails -> TitleScreen(app, s.title, onPlay = { items, i, ms -> push(Screen.VodPlayer(items, i, ms)) })

        is Screen.VodPlayer -> VodPlayerScreen(app, s.items, s.index, s.startMs, onBack = pop)
    }
}

@Composable
private fun Loading() {
    Column(
        Modifier.fillMaxSize(),
        verticalArrangement = Arrangement.spacedBy(20.dp, Alignment.CenterVertically),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Spinner()
        Text("Loading channels…", style = MaterialTheme.typography.bodyLarge)
    }
}

@Composable
private fun LoadError(app: App, message: String, retryable: Boolean, onRetry: () -> Unit, onSettings: () -> Unit) {
    val retry = remember { FocusRequester() }
    LaunchedEffect(Unit) { retry.requestFocus() }
    var auto by remember { mutableStateOf(app.store.autoRetry) }
    val counting = retryable && auto
    var left by remember(counting) { mutableIntStateOf(AUTO_RETRY_SECONDS) }
    // Retry shows the spinner, so a failed retry composes this screen afresh and the countdown starts over.
    // ponytail: keeps polling while the app is in the background too; gate on lifecycle if that ever matters.
    if (counting) LaunchedEffect(Unit) {
        while (left > 0) { delay(1_000); left-- }
        onRetry()
    }
    Column(
        Modifier.fillMaxSize().padding(48.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp, Alignment.CenterVertically),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text("Couldn't load channels", style = MaterialTheme.typography.headlineSmall)
        Text(
            message,
            style = MaterialTheme.typography.bodyLarge,
            color = MaterialTheme.colorScheme.error,
            textAlign = TextAlign.Center,
            modifier = Modifier.widthIn(max = 640.dp),
        )
        Text(
            if (counting) "Retrying in $left s" else "Press OK to retry",
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        // Settings is the way out for TLS or account problems (certificate toggle, sign out).
        Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            Button(onClick = onRetry, modifier = Modifier.focusRequester(retry)) { Text("Retry") }
            // Only 5xx: the server is struggling and may recover. Retrying a wrong password just repeats the error.
            if (retryable) OutlinedButton(onClick = { auto = !auto; app.store.autoRetry = auto }) {
                Text("Auto-retry")
                Spacer(Modifier.width(12.dp))
                Switch(checked = auto, onCheckedChange = null, modifier = Modifier.focusProperties { canFocus = false })
            }
            OutlinedButton(onClick = onSettings) { Text("Settings") }
        }
    }
}

@Composable
internal fun Spinner() {
    val color = MaterialTheme.colorScheme.primary
    val angle = rememberInfiniteTransition(label = "spinner")
        .animateFloat(0f, 360f, infiniteRepeatable(tween(1000, easing = LinearEasing)), label = "angle")
    // Rotation in the graphics layer, so the animation never recomposes.
    Canvas(Modifier.size(48.dp).graphicsLayer { rotationZ = angle.value }) {
        drawArc(color, 0f, 270f, useCenter = false, style = Stroke(4.dp.toPx(), cap = StrokeCap.Round))
    }
}

// Gentle on a panel that's already struggling; the user can still press Retry any time.
private const val AUTO_RETRY_SECONDS = 30

private val CreekColors = darkColorScheme(
    primary = Color(0xFF3FA7D6),
    onPrimary = Color(0xFF00202E),
    primaryContainer = Color(0xFF0D3B52),
    onPrimaryContainer = Color(0xFFCDEBF9),
    secondary = Color(0xFF9CCBE0),
    onSecondary = Color(0xFF062433),
    secondaryContainer = Color(0xFF1C2B34),
    onSecondaryContainer = Color(0xFFD6E7F0),
    background = Color(0xFF080B0D),
    onBackground = Color(0xFFE3E8EC),
    surface = Color(0xFF11171B),
    onSurface = Color(0xFFE3E8EC),
    surfaceVariant = Color(0xFF1B242A),
    onSurfaceVariant = Color(0xFFA3B0B9),
    inverseSurface = Color(0xFFD4ECF7),
    inverseOnSurface = Color(0xFF0B1A22),
    error = Color(0xFFFF8A80),
    onError = Color(0xFF3B0907),
    border = Color(0xFF3A4852),
    borderVariant = Color(0xFF26323A),
)

// 10-foot sizes: tv-material's small body/label styles (11-12sp) are too small across a room.
private val CreekType = Typography().run {
    copy(
        bodyLarge = bodyLarge.copy(fontSize = 18.sp, lineHeight = 24.sp),
        bodyMedium = bodyMedium.copy(fontSize = 16.sp, lineHeight = 22.sp),
        bodySmall = bodySmall.copy(fontSize = 16.sp, lineHeight = 20.sp),
        labelLarge = labelLarge.copy(fontSize = 16.sp),
        labelMedium = labelMedium.copy(fontSize = 14.sp),
        labelSmall = labelSmall.copy(fontSize = 14.sp),
    )
}
