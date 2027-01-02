package com.sfreudenthaler.creek

import android.content.Context
import android.media.MediaCodecList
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
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.upstream.DefaultLoadErrorHandlingPolicy
import androidx.media3.exoplayer.upstream.LoadErrorHandlingPolicy
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import okhttp3.OkHttpClient

private const val BUSY_RETRIES = 20

/**
 * How long Media3 waits before retrying a load that failed [errorCount] times in a row, or C.TIME_UNSET to give up.
 * A busy panel's 503 gets 20 quick retries: it turns away most requests, not all, so waiting longer doesn't help.
 * Anything else gets 6, at Media3's [normal] delay (0-5 s).
 */
internal fun loadRetryDelayMs(httpCode: Int?, errorCount: Int, normal: Long): Long = when {
    httpCode == 503 && errorCount <= BUSY_RETRIES -> 500
    errorCount > 6 -> C.TIME_UNSET
    else -> normal
}

/** The minimum retry count can't depend on the error, so it's the larger one; [loadRetryDelayMs] ends the others sooner. */
@OptIn(UnstableApi::class)
internal open class LoadRetryPolicy : DefaultLoadErrorHandlingPolicy(BUSY_RETRIES) {
    protected fun httpCode(info: LoadErrorHandlingPolicy.LoadErrorInfo): Int? =
        (info.exception as? HttpDataSource.InvalidResponseCodeException)?.responseCode

    override fun getRetryDelayMsFor(info: LoadErrorHandlingPolicy.LoadErrorInfo) =
        loadRetryDelayMs(httpCode(info), info.errorCount, super.getRetryDelayMsFor(info))
}

/** For a movie or episode, a 4xx (a file the panel lists but doesn't have) is final: say so now, not after 20 s of black. */
@OptIn(UnstableApi::class)
internal class VodRetryPolicy : LoadRetryPolicy() {
    override fun getRetryDelayMsFor(info: LoadErrorHandlingPolicy.LoadErrorInfo) =
        if (httpCode(info) in 400..499) C.TIME_UNSET else super.getRetryDelayMsFor(info)
}

/**
 * One live ExoPlayer with recovery built in. It uses [http] through OkHttpDataSource, so the UA and TLS
 * setting apply. It recovers from behind-live-window and retries network errors with backoff.
 * [multi] sets smaller buffers, for multi-view tiles.
 */
@OptIn(UnstableApi::class)
class LivePlayer(context: Context, http: OkHttpClient, multi: Boolean = false, pipDecoder: Boolean = false) {
    // Decoder fallback: the Bell Fibe box's main AVC decoder allows 1 instance, so a second player must move on
    // to its PiP decoder (OMX.bcm.vdec.redux.avc), then software (c2.android.avc.decoder). Without it, init fails with NO_MEMORY.
    // [pipDecoder] tries the PiP decoder first, so tile 1 never races tile 0 for the main one. No-op where there's no redux decoder.
    val exo: ExoPlayer = ExoPlayer.Builder(
        context,
        DefaultRenderersFactory(context).setEnableDecoderFallback(true).apply {
            if (pipDecoder) setMediaCodecSelector { mime, secure, tunneling ->
                MediaCodecSelector.DEFAULT.getDecoderInfos(mime, secure, tunneling).sortedByDescending { ".redux." in it.name }
            }
        },
    )
        .setMediaSourceFactory(
            DefaultMediaSourceFactory(OkHttpDataSource.Factory(http))
                // Load retries inside Media3 before an error reaches our own backoff below.
                // ponytail: 4xx (e.g. over the connection limit) retries too; fail fast on it once we see how the panel reports that.
                .setLoadErrorHandlingPolicy(LoadRetryPolicy())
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
    /** play() was called and stop()/release() hasn't been, i.e. this player is meant to be streaming. */
    private var playing = false
    private var backgrounded = false
    private var firstFrame = false
    private var leaderWaits = 0

    /**
     * Broadcom hands out its hardware video windows in decoder-start order, and the second window only shows above the first.
     * So the PiP tile waits for its leader's first frame (up to 5 s) before starting. Null everywhere else.
     */
    var leader: () -> LivePlayer? = { null }

    init {
        exo.addListener(object : Player.Listener {
            override fun onPlaybackStateChanged(state: Int) {
                if (state == Player.STATE_READY) retries = 0
            }

            override fun onPlayerError(e: PlaybackException) = recover(e)

            override fun onRenderedFirstFrame() {
                firstFrame = true
            }
        })
    }

    /** [format] is "auto" | "m3u8" | "ts". Auto tries m3u8 and falls back to ts once on a source error. */
    fun play(xtream: Xtream, channel: Channel, format: String) {
        handler.removeCallbacksAndMessages(null)
        errorState = null
        retries = 0
        playing = true
        backgrounded = false
        this.xtream = xtream
        this.channel = channel
        this.format = format
        load(if (format == "ts") "ts" else "m3u8")
    }

    fun stop() {
        handler.removeCallbacksAndMessages(null)
        errorState = null
        playing = false
        exo.stop()
    }

    fun release() {
        handler.removeCallbacksAndMessages(null)
        playing = false
        exo.release()
    }

    /** The app left the screen (Home, another app): drop the stream and its connection. [resume] brings it back. */
    fun background() {
        if (!playing) return
        stop()
        backgrounded = true
    }

    /** Back on screen after [background]: rejoin the same stream at the live edge. */
    fun resume() {
        if (!backgrounded) return
        backgrounded = false
        playing = true
        retries = 0
        load(ext)
    }

    private fun load(ext: String) {
        this.ext = ext
        firstFrame = false
        val l = leader()
        if (l != null && (l.playing || l.backgrounded) && !l.firstFrame && leaderWaits++ < 25) {
            handler.postDelayed({ if (playing) load(ext) }, 200)
            return
        }
        leaderWaits = 0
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

/**
 * Broadcom boxes (Bell Fibe) have one main and one PiP ("redux") hardware decoder, and two hardware video windows.
 * The second window only shows on top of the first, so multi-view there is PiP only. A third stream would be software
 * decoded, which can't keep up with 1080p.
 * ponytail: detects Broadcom by name only; sum MediaCodecInfo max instances if another 2-decoder box turns up.
 */
val broadcomPip: Boolean by lazy { MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.any { ".redux." in it.name } }

/** A PlayerView with a SurfaceView, no controller, fit resize mode, and screen kept on. [overlay] calls setZOrderMediaOverlay, for the PiP inset. */
@OptIn(UnstableApi::class)
@Composable
fun VideoSurface(player: LivePlayer, modifier: Modifier = Modifier, overlay: Boolean = false) {
    // Every playing stream has a surface on screen, so this one place covers the player and every multi-view tile.
    // Without it, Home mid-stream kept audio playing and held one of the account's connections.
    LifecycleEventEffect(Lifecycle.Event.ON_STOP) { player.background() }
    LifecycleEventEffect(Lifecycle.Event.ON_START) { player.resume() }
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
