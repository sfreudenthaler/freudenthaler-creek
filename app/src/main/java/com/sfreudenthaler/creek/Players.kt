package com.sfreudenthaler.creek

import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.media3.exoplayer.ExoPlayer
import okhttp3.OkHttpClient

// CONTRACT (owner: playback agent). Keep public signatures; add private helpers freely.

/**
 * One live ExoPlayer with recovery built in. It uses [http] through OkHttpDataSource, so the UA and TLS
 * setting apply. It recovers from behind-live-window and retries network errors with backoff.
 * [multi] sets smaller buffers, for multi-view tiles.
 */
class LivePlayer(context: Context, http: OkHttpClient, multi: Boolean = false) {
    val exo: ExoPlayer = TODO()

    /** A user-facing error once retries are exhausted, or null while OK. Compose-observable. */
    val error: String? get() = TODO()

    /** Volume 0 when true. */
    var muted: Boolean
        get() = TODO()
        set(value) = TODO()

    /** Caps video at 720p and 3 Mbps. Used for multi-view tiles that aren't focused. */
    var capped: Boolean
        get() = TODO()
        set(value) = TODO()

    /** [format] is "auto" | "m3u8" | "ts". Auto tries m3u8 and falls back to ts once on a source error. */
    fun play(xtream: Xtream, channel: Channel, format: String): Unit = TODO()

    fun stop(): Unit = TODO()
    fun release(): Unit = TODO()
}

/** A PlayerView with a SurfaceView, no controller, fit resize mode, and screen kept on. [overlay] calls setZOrderMediaOverlay, for the PiP inset. */
@Composable
fun VideoSurface(player: LivePlayer, modifier: Modifier = Modifier, overlay: Boolean = false): Unit = TODO()
