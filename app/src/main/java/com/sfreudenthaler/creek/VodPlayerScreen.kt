package com.sfreudenthaler.creek

import android.view.View
import androidx.activity.compose.BackHandler
import androidx.annotation.OptIn
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.Timeline
import androidx.media3.common.Tracks
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.ui.PlayerView
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import kotlinx.coroutines.delay

/**
 * Plays [items] (a movie, or a series' episodes) from [index] at [startMs], one after the other, and saves progress as it goes.
 * The controls are Media3's own: seek bar, ±10 s, next episode, subtitles, audio track and speed, all on the D-pad.
 * Back hides the controls first, then calls [onBack], which also happens when the last item ends.
 */
@OptIn(UnstableApi::class)
@Composable
fun VodPlayerScreen(app: App, items: List<Playable>, index: Int, startMs: Long, onBack: () -> Unit) {
    val context = LocalContext.current
    val done by rememberUpdatedState(onBack)
    var error by remember { mutableStateOf<String?>(null) }
    var silent by remember { mutableStateOf(false) }
    var controls by remember { mutableStateOf(true) }
    var current by remember { mutableIntStateOf(index) }
    var view by remember { mutableStateOf<PlayerView?>(null) }
    // Something actually played. Until then there's no progress worth saving (a broken file must not wipe the old position).
    var played by remember { mutableStateOf(false) }

    val exo = remember {
        ExoPlayer.Builder(context, DefaultRenderersFactory(context).setEnableDecoderFallback(true))
            .setMediaSourceFactory(DefaultMediaSourceFactory(OkHttpDataSource.Factory(app.http)).setLoadErrorHandlingPolicy(VodRetryPolicy()))
            .setSeekBackIncrementMs(10_000)
            .setSeekForwardIncrementMs(10_000)
            .build()
    }

    fun save(i: Int = exo.currentMediaItemIndex, posMs: Long = exo.currentPosition, finished: Boolean = false) {
        if (!played) return
        val dur = if (i < exo.currentTimeline.windowCount) exo.currentTimeline.getWindow(i, Timeline.Window()).durationMs else C.TIME_UNSET
        app.vod.saveProgress(items[i], posMs, if (dur == C.TIME_UNSET) 0 else dur, finished)
    }

    DisposableEffect(exo) {
        val listener = object : Player.Listener {
            override fun onPlaybackStateChanged(state: Int) {
                if (state == Player.STATE_BUFFERING || state == Player.STATE_READY) error = null
                if (state == Player.STATE_READY) played = true
                if (state == Player.STATE_ENDED) { save(finished = true); played = false; done() }
            }

            override fun onPositionDiscontinuity(old: Player.PositionInfo, new: Player.PositionInfo, reason: Int) {
                if (old.mediaItemIndex == new.mediaItemIndex) return
                // Record the new episode right away, so Continue watching points at it even if we stop here.
                save(old.mediaItemIndex, old.positionMs, finished = reason == Player.DISCONTINUITY_REASON_AUTO_TRANSITION)
                save(new.mediaItemIndex, new.positionMs)
                current = new.mediaItemIndex
            }

            override fun onTracksChanged(tracks: Tracks) {
                silent = tracks.containsType(C.TRACK_TYPE_AUDIO) && !tracks.isTypeSupported(C.TRACK_TYPE_AUDIO)
            }

            override fun onIsPlayingChanged(isPlaying: Boolean) {
                view?.keepScreenOn = isPlaying // a paused movie may let the screensaver in
            }

            // Never the exception message: it can carry the URL, which has the credentials in it.
            override fun onPlayerError(e: PlaybackException) {
                error = when (e.errorCode) {
                    in 3000..4999 -> "This device can't play this file (${e.errorCodeName})"
                    else -> "Video unavailable (${e.errorCodeName})"
                }
                view?.showController()
            }
        }
        exo.addListener(listener)
        val x = app.xtream
        if (x != null) {
            exo.setMediaItems(
                items.map { MediaItem.fromUri(x.vodUrl(it.title.kind, if (it.title.kind == VodKind.MOVIE) it.title.id else it.episodeId, it.ext)) },
                index, startMs,
            )
            exo.prepare()
            exo.playWhenReady = true
        }
        onDispose {
            if (exo.playbackState != Player.STATE_ENDED) save()
            exo.release()
        }
    }
    LaunchedEffect(exo) {
        while (true) { delay(10_000); if (exo.isPlaying) save() }
    }
    // Home or another app: give the connection back, and come back paused at the same spot.
    LifecycleEventEffect(Lifecycle.Event.ON_STOP) { save(); exo.pause(); exo.stop() }
    LifecycleEventEffect(Lifecycle.Event.ON_START) {
        if (played && exo.playbackState == Player.STATE_IDLE) exo.prepare()
        view?.focusPlay()
    }
    BackHandler { if (error == null && view?.isControllerFullyVisible == true) view?.hideController() else onBack() }

    Box(Modifier.fillMaxSize().background(Color.Black)) {
        AndroidView(
            factory = { ctx ->
                PlayerView(ctx).apply {
                    player = exo
                    isFocusable = true
                    keepScreenOn = true
                    setShowBuffering(PlayerView.SHOW_BUFFERING_ALWAYS)
                    setShowSubtitleButton(true)
                    setShowPreviousButton(items.size > 1)
                    setShowNextButton(items.size > 1)
                    setControllerVisibilityListener(PlayerView.ControllerVisibilityListener {
                        controls = it == View.VISIBLE
                        // The button that had focus is gone with the controls: keep the remote's keys coming here.
                        if (it != View.VISIBLE) requestFocus()
                    })
                    view = this
                    focusPlay()
                }
            },
            modifier = Modifier.fillMaxSize(),
            onRelease = { it.player = null; view = null },
        )
        if (controls || error != null) Column(
            Modifier.align(Alignment.TopStart).fillMaxWidth()
                .background(Brush.verticalGradient(listOf(Color.Black.copy(alpha = 0.8f), Color.Transparent)))
                .padding(start = 48.dp, end = 48.dp, top = 28.dp, bottom = 40.dp),
        ) {
            val it = items[current]
            Text(it.title.name, style = MaterialTheme.typography.headlineSmall, color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis)
            it.label?.let { l -> Text(l, style = MaterialTheme.typography.bodyLarge, color = Color.White.copy(alpha = 0.8f), maxLines = 1, overflow = TextOverflow.Ellipsis) }
            val problem = error?.let { e -> "$e. Press play to try again" } ?: if (silent) "This device can't play this file's sound" else null
            if (problem != null) Text(problem, style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.error, modifier = Modifier.padding(top = 8.dp))
        }
    }
}

/** Focus on play/pause, so OK pauses. Left alone, focus lands on the settings gear. Delayed, to come after the window's own focus pass. */
private fun PlayerView.focusPlay() {
    postDelayed({ findViewById<View>(androidx.media3.ui.R.id.exo_play_pause)?.requestFocus() }, 150)
}
