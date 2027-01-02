package com.sfreudenthaler.creek

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import okhttp3.OkHttpClient

enum class MultiLayout { QUAD, PIP }

/**
 * App-wide state plus the glue between data and UI. There is one instance, owned by MainActivity.
 * All mutable fields are Compose state, so screens recompose when they change.
 * ponytail: no DI framework or ViewModels; this class is the single source of truth.
 */
class App(context: Context) {
    val store = Store(context)
    val epg = Epg(context)
    val vod = Vod(context)

    var http: OkHttpClient = Http.client(store.insecureTls)
        private set
    var xtream: Xtream? by mutableStateOf(store.account?.let { Xtream(it, http) })
        private set

    var info by mutableStateOf<AccountInfo?>(null)
    var categories by mutableStateOf<List<Category>>(emptyList())
    var channels by mutableStateOf<List<Channel>>(emptyList())

    var epgRefreshing by mutableStateOf(false)
    var epgError by mutableStateOf<String?>(null)
    /** Bumped after each EPG refresh or offset change, so screens know to re-query. */
    var epgVersion by mutableIntStateOf(0)

    var layout by mutableStateOf(MultiLayout.QUAD)
    /** Multi-view slots. In PIP, [0] is main and [1] is the inset. */
    val tiles = mutableStateListOf<Channel?>(null, null, null, null)
    /** Focused multi-view tile. Kept here so it survives a trip to the picker or full screen. */
    var multiFocus by mutableIntStateOf(0)

    init {
        epg.offsetMs = store.epgOffsetHours * HOUR
    }

    val signedIn: Boolean get() = xtream != null

    /** How many tiles may play at once. The rest of the quad shows "Connection limit". */
    fun maxTiles(): Int = (info?.maxConnections ?: 1).coerceIn(1, 4)

    /** "auto" | "m3u8" | "ts". Auto becomes ts when the panel doesn't allow m3u8. */
    fun streamFormat(): String {
        val f = store.streamFormat
        val allowed = info?.formats.orEmpty()
        return if (f == "auto" && allowed.isNotEmpty() && "m3u8" !in allowed) "ts" else f
    }

    fun setInsecureTls(on: Boolean) {
        store.insecureTls = on
        http = Http.client(on)
        xtream = store.account?.let { Xtream(it, http) }
    }

    fun setEpgOffset(hours: Int) {
        store.epgOffsetHours = hours
        epg.offsetMs = hours * HOUR
        epgVersion++
    }

    /** Validates with the server, then saves. Throws XtreamException with a message safe to show the user. */
    suspend fun signIn(account: Account) {
        val x = Xtream(account, http)
        info = x.login()
        store.account = account
        xtream = x
    }

    /** Loads account info, categories and channels. Throws XtreamException on failure. */
    suspend fun load() {
        val x = xtream ?: return
        info = x.login()
        val cats = x.categories()
        val chans = x.channels()
        categories = cats
        channels = chans
    }

    /** Refreshes the EPG when it's older than 12h, or when [force] is set. Failures land in [epgError]. */
    suspend fun refreshEpg(force: Boolean = false) {
        val x = xtream ?: return
        if (epgRefreshing) return
        if (!force && System.currentTimeMillis() - epg.lastRefresh() < 12 * HOUR) return
        epgRefreshing = true
        try {
            epg.refresh(x.xmltvUrl(), http, channels.mapNotNullTo(HashSet()) { it.epgId })
            epgError = null
            epgVersion++
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            epgError = e.message ?: e.toString()
        } finally {
            epgRefreshing = false
        }
    }

    /** Refreshes the On Demand search index when it's older than a day. Failures land in [Vod.indexError]. */
    suspend fun refreshTitles() {
        val x = xtream ?: return
        vod.refreshIndex(x) { xtream?.account == x.account }
    }

    fun signOut() {
        store.account = null
        xtream = null
        info = null
        categories = emptyList()
        channels = emptyList()
        for (i in tiles.indices) tiles[i] = null
        epg.clear()
        vod.clear()
        epgVersion++
    }

    /** Puts [channel] in the first empty playable tile (or the last playable one), and switches to quad. */
    fun addToMulti(channel: Channel) {
        layout = MultiLayout.QUAD
        val n = maxTiles()
        val i = (0 until n).firstOrNull { tiles[it] == null } ?: (n - 1)
        tiles[i] = channel
        multiFocus = i
    }

    /** Starts PiP with [main] full screen. The caller then picks the inset into tiles[1]. */
    fun startPip(main: Channel) {
        layout = MultiLayout.PIP
        tiles[0] = main
        multiFocus = 0
    }

    companion object {
        const val HOUR = 3_600_000L
    }
}
