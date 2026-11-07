package com.sfreudenthaler.creek

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.view.SurfaceView
import androidx.annotation.OptIn
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.viewinterop.AndroidView
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.upstream.DefaultLoadErrorHandlingPolicy
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import okhttp3.OkHttpClient

/**
 * One live ExoPlayer with recovery built in. It uses [http] through OkHttpDataSource, so the UA and TLS
 * setting apply. It recovers from behind-live-window and retries network errors with backoff.
 * [multi] sets smaller buffers, for multi-view tiles.
 */
@OptIn(UnstableApi::class)
class LivePlayer(context: Context, http: OkHttpClient, multi: Boolean = false) {
    val exo: ExoPlayer = ExoPlayer.Builder(context)
        .setMediaSourceFactory(
            DefaultMediaSourceFactory(OkHttpDataSource.Factory(http))
                // 6 load retries (0-5 s apart) inside Media3 before an error reaches our own backoff below.
                // ponytail: 4xx (e.g. over the connection limit) retries too; fail fast on it once we see how the panel reports that.
                .setLoadErrorHandlingPolicy(DefaultLoadErrorHandlingPolicy(6))
        )
        .apply {
            if (multi) setLoadControl(DefaultLoadControl.Builder().setBufferDurationsMs(5_000, 15_000, 1_000, 2_000).build())
        }
        .build()

    private var errorState by mutableStateOf<String?>(null)

    /** A user-facing error once retries are exhausted, or null while OK. Compose-observable. */
    val error: String? get() = errorState

    /** Volume 0 when true. */
    var muted: Boolean
        get() = exo.volume == 0f
        set(value) {
            exo.volume = if (value) 0f else 1f
        }

    /** Caps video at 720p and 3 Mbps. Used for multi-view tiles that aren't focused. */
    var capped: Boolean = false
        set(value) {
            field = value
            val b = exo.trackSelectionParameters.buildUpon()
            if (value) b.setMaxVideoSize(1280, 720).setMaxVideoBitrate(3_000_000)
            else b.clearVideoSizeConstraints().setMaxVideoBitrate(Int.MAX_VALUE)
            exo.trackSelectionParameters = b.build() // no-op in ExoPlayer when unchanged
        }

    private val handler = Handler(Looper.getMainLooper())
    private val retry = Runnable { restart() }
    private var retries = 0
    private var xtream: Xtream? = null
    private var channel: Channel? = null
    private var format = "auto"
    private var ext = "m3u8"

    init {
        exo.addListener(object : Player.Listener {
            override fun onPlaybackStateChanged(state: Int) {
                if (state == Player.STATE_READY) retries = 0
            }

            override fun onPlayerError(e: PlaybackException) = recover(e)
        })
    }

    /** [format] is "auto" | "m3u8" | "ts". Auto tries m3u8 and falls back to ts once on a source error. */
    fun play(xtream: Xtream, channel: Channel, format: String) {
        handler.removeCallbacks(retry)
        errorState = null
        retries = 0
        this.xtream = xtream
        this.channel = channel
        this.format = format
        load(if (format == "ts") "ts" else "m3u8")
    }

    fun stop() {
        handler.removeCallbacks(retry)
        errorState = null
        exo.stop()
    }

    fun release() {
        handler.removeCallbacks(retry)
        exo.release()
    }

    private fun load(ext: String) {
        this.ext = ext
        val item = MediaItem.Builder()
            .setUri(xtream!!.streamUrl(channel!!, ext))
            // .ts has no MIME on purpose: DefaultMediaSourceFactory then plays it as progressive MPEG-TS.
            .setMimeType(if (ext == "m3u8") MimeTypes.APPLICATION_M3U8 else null)
            .setLiveConfiguration(MediaItem.LiveConfiguration.Builder().setMinPlaybackSpeed(1f).setMaxPlaybackSpeed(1f).build())
            .build()
        exo.setMediaItem(item)
        exo.prepare()
        exo.playWhenReady = true
    }

    /** Re-joins at the live edge. */
    private fun restart() {
        exo.seekToDefaultPosition()
        exo.prepare()
    }

    private fun recover(e: PlaybackException) {
        when {
            e.errorCode == PlaybackException.ERROR_CODE_BEHIND_LIVE_WINDOW -> restart()
            // 2xxx = IO, 3xxx = parsing. Switching ext makes this a one-shot.
            format == "auto" && ext == "m3u8" && e.errorCode in 2000..3999 -> load("ts")
            retries < 5 -> handler.postDelayed(retry, (2_000L shl retries++).coerceAtMost(16_000))
            // Never the exception message: it can carry the URL, which has the credentials in it.
            else -> errorState = "Stream unavailable (${e.errorCodeName})"
        }
    }
}

/** A PlayerView with a SurfaceView, no controller, fit resize mode, and screen kept on. [overlay] calls setZOrderMediaOverlay, for the PiP inset. */
@OptIn(UnstableApi::class)
@Composable
fun VideoSurface(player: LivePlayer, modifier: Modifier = Modifier, overlay: Boolean = false) {
    AndroidView(
        factory = { ctx ->
            PlayerView(ctx).apply {
                useController = false
                resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT
                keepScreenOn = true
                setShowBuffering(PlayerView.SHOW_BUFFERING_ALWAYS)
                // Must happen before the view is attached, or the inset draws under the main SurfaceView.
                if (overlay) (videoSurfaceView as? SurfaceView)?.setZOrderMediaOverlay(true)
            }
        },
        modifier = modifier,
        onRelease = { it.player = null },
        update = { it.player = player.exo },
    )
}
