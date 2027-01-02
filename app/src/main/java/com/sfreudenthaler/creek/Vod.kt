package com.sfreudenthaler.creek

import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.text.Normalizer
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap

/** Movies and series are parallel worlds in the Xtream API: separate categories, ids and stream paths. */
enum class VodKind(val label: String, val categories: String, val titles: String, val path: String) {
    MOVIE("Movies", "get_vod_categories", "get_vod_streams", "movie"),
    SERIES("Shows", "get_series_categories", "get_series", "series"),
}

/** A movie or a series. Its [id] is unique only within its [kind]. */
data class Title(
    val kind: VodKind,
    val id: Int,
    val name: String,
    val poster: String?,
    /** "7.3"; null when unrated. */
    val rating: String?,
    /** A movie's file extension, for its stream URL. Unused for a series: each episode has its own. */
    val ext: String,
)

data class Episode(val id: Int, val season: Int, val number: Int, val name: String, val ext: String, val plot: String?, val durationSecs: Int)

data class Details(
    val plot: String?,
    val genre: String?,
    val year: String?,
    val durationSecs: Int,
    val backdrop: String?,
    /** In playing order. Empty for a movie. */
    val episodes: List<Episode> = emptyList(),
)

/** One thing the player can play: a movie ([episodeId] 0) or an episode of [title]. */
data class Playable(val title: Title, val episodeId: Int, val label: String?, val ext: String)

data class Watched(val title: Title, val episodeId: Int, val label: String?, val posMs: Long, val durMs: Long, val done: Boolean) {
    val fraction: Float get() = if (done) 1f else if (durMs <= 0) 0f else (posMs.toFloat() / durMs).coerceIn(0f, 1f)
}

/**
 * On Demand data: browse caches (memory), the search index (titles.db) and watch progress (watch.db).
 * The two databases are separate files because SQLite has one writer per file: saving progress must never wait for the index.
 */
class Vod(context: Context) {
    private val prefs = context.getSharedPreferences("creek", Context.MODE_PRIVATE)

    // ponytail: a cache, so no migrations. Bump the version and drop/recreate when the schema changes.
    private val index = helper(
        context, "titles.db",
        "CREATE TABLE title(kind TEXT, id INTEGER, name TEXT, norm TEXT, poster TEXT, rating TEXT, ext TEXT, gen INTEGER, PRIMARY KEY(kind, id))",
    )

    // Not a cache: a schema change here needs a real migration.
    private val watch = helper(
        context, "watch.db",
        "CREATE TABLE watch(kind TEXT, id INTEGER, episode INTEGER, label TEXT, name TEXT, poster TEXT, rating TEXT, ext TEXT, " +
            "pos INTEGER, dur INTEGER, done INTEGER, updated INTEGER, PRIMARY KEY(kind, id, episode))",
    )

    private fun helper(context: Context, file: String, create: String) = object : SQLiteOpenHelper(context, file, null, 1) {
        override fun onCreate(db: SQLiteDatabase) = db.execSQL(create)
        override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {}
    }.apply { setWriteAheadLoggingEnabled(true) }

    // Browse caches. They last until sign-out or the app closes.
    private val categories = ConcurrentHashMap<VodKind, List<Category>>()
    private val previews = ConcurrentHashMap<Pair<VodKind, String>, List<Title>>()

    fun cachedCategories(kind: VodKind): List<Category>? = categories[kind]
    suspend fun categories(x: Xtream, kind: VodKind): List<Category> =
        categories[kind] ?: x.vodCategories(kind).also { categories[kind] = it }

    /** The first [PREVIEW] titles of a category, for its row of posters. */
    fun cachedPreview(kind: VodKind, categoryId: String): List<Title>? = previews[kind to categoryId]
    suspend fun preview(x: Xtream, kind: VodKind, categoryId: String): List<Title> =
        previews[kind to categoryId] ?: buildList { x.titles(kind, categoryId, PREVIEW) { add(it) } }.also { previews[kind to categoryId] = it }

    /** The last category opened in full, so coming back from a title doesn't fetch it again. Just one: they can be huge. */
    var folder: Pair<Pair<VodKind, String>, List<Title>>? = null

    // Search index.
    var indexing by mutableStateOf(false)
        private set
    var indexError by mutableStateOf<String?>(null)
        private set
    /** Titles read by the running refresh. */
    var indexed by mutableIntStateOf(0)
        private set

    /**
     * Xtream has no search call, so this copies every title's name into SQLite, at most daily. It commits in batches:
     * the first run is searchable while it fills. Titles the panel dropped go at the end, only after a full read.
     * [current] turns false on sign-out; it's checked inside each transaction, so nothing lands after [clear].
     */
    suspend fun refreshIndex(x: Xtream, current: () -> Boolean) {
        val now = System.currentTimeMillis()
        if (indexing || now - prefs.getLong(LAST_INDEX, 0) < 24 * App.HOUR) return
        indexing = true
        indexError = null
        indexed = 0
        try {
            withContext(Dispatchers.IO) {
                for (kind in VodKind.entries) {
                    val batch = ArrayList<Title>(BATCH)
                    x.titles(kind, null) {
                        batch += it
                        if (batch.size == BATCH) { write(batch, now, current); batch.clear() }
                    }
                    write(batch, now, current)
                    transaction(current) { it.delete("title", "kind = ? AND gen <> ?", arrayOf(kind.name, now.toString())) }
                }
            }
            prefs.edit().putLong(LAST_INDEX, now).apply()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            indexError = (e as? XtreamException)?.message ?: "Couldn't save the list (${e.javaClass.simpleName})"
        } finally {
            indexing = false
        }
    }

    private fun transaction(current: () -> Boolean, block: (SQLiteDatabase) -> Unit) {
        val db = index.writableDatabase
        db.beginTransaction()
        try {
            if (!current()) throw CancellationException("signed out")
            block(db)
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
    }

    private fun write(batch: List<Title>, gen: Long, current: () -> Boolean) {
        transaction(current) { db ->
            db.compileStatement("INSERT OR REPLACE INTO title VALUES (?,?,?,?,?,?,?,?)").use { st ->
                for (t in batch) {
                    st.clearBindings()
                    st.bindString(1, t.kind.name)
                    st.bindLong(2, t.id.toLong())
                    st.bindString(3, t.name)
                    st.bindString(4, " " + searchable(t.name)) // the leading space makes "% word" match a word's start
                    t.poster?.let { st.bindString(5, it) }
                    t.rating?.let { st.bindString(6, it) }
                    st.bindString(7, t.ext)
                    st.bindLong(8, gen)
                    st.executeInsert()
                }
            }
        }
        indexed += batch.size
    }

    /**
     * Titles containing every word of [query], in any order, ignoring case, accents and punctuation. Names with the query
     * as typed at a word start come first, then shorter names. Needs 2+ characters. A blocking SQLite read.
     */
    fun search(kind: VodKind, query: String, limit: Int = 60): List<Title> {
        val q = searchable(query)
        if (q.length < 2) return emptyList()
        // searchable() leaves only letters, digits and spaces, so there are no LIKE wildcards to escape.
        // ponytail: LIKE '%w%' scans the table, like Epg.search. Switch to FTS if 120k titles lag on the stick.
        val words = q.split(' ').take(8)
        val sql = "SELECT id, name, poster, rating, ext FROM title WHERE kind = ?" + " AND norm LIKE ?".repeat(words.size) +
            " ORDER BY CASE WHEN norm LIKE ? THEN 0 ELSE 1 END, length(norm), norm LIMIT $limit"
        val args = arrayOf(kind.name) + words.map { "%$it%" } + "% $q%"
        return index.readableDatabase.rawQuery(sql, args).use { c ->
            buildList {
                while (c.moveToNext()) add(Title(kind, c.getInt(0), c.getString(1), c.getString(2), c.getString(3), c.getString(4)))
            }
        }
    }

    // Watch progress. One small row per read or write, so callers use it from the main thread.

    /** Bumped on every change. Read it to recompose when progress moves. */
    var watchVersion by mutableIntStateOf(0)
        private set

    fun saveProgress(p: Playable, posMs: Long, durMs: Long, done: Boolean) {
        watch.writableDatabase.execSQL(
            "INSERT OR REPLACE INTO watch VALUES (?,?,?,?,?,?,?,?,?,?,?,?)",
            arrayOf<Any?>(
                p.title.kind.name, p.title.id, p.episodeId, p.label, p.title.name, p.title.poster, p.title.rating, p.title.ext,
                posMs, durMs, if (done || isFinished(posMs, durMs)) 1 else 0, System.currentTimeMillis(),
            ),
        )
        watchVersion++
    }

    /** Everything watched of one title, most recent first: at most one row for a movie, one per episode for a series. */
    fun watched(title: Title): List<Watched> =
        readWatch("WHERE kind = ? AND id = ? ORDER BY updated DESC, rowid DESC", title.kind.name, title.id.toString())

    /**
     * Titles to carry on with, most recent first. The player records the next episode as soon as one ends, so a series
     * whose latest row is done has no episodes left.
     */
    fun continueWatching(kind: VodKind): List<Watched> =
        readWatch("WHERE kind = ? ORDER BY updated DESC, rowid DESC", kind.name).distinctBy { it.title.id }.filter { !it.done }.take(PREVIEW)

    fun forget(title: Title) {
        watch.writableDatabase.delete("watch", "kind = ? AND id = ?", arrayOf(title.kind.name, title.id.toString()))
        watchVersion++
    }

    private fun readWatch(where: String, vararg args: String): List<Watched> =
        watch.readableDatabase.rawQuery("SELECT kind, id, name, poster, rating, ext, episode, label, pos, dur, done FROM watch $where", args).use { c ->
            buildList {
                while (c.moveToNext()) add(
                    Watched(
                        Title(VodKind.valueOf(c.getString(0)), c.getInt(1), c.getString(2), c.getString(3), c.getString(4), c.getString(5)),
                        c.getInt(6), c.getString(7), c.getLong(8), c.getLong(9), c.getInt(10) == 1,
                    ),
                )
            }
        }

    /** Sign-out: ids mean nothing on another provider, so progress goes too. */
    fun clear() {
        categories.clear()
        previews.clear()
        folder = null
        index.writableDatabase.delete("title", null, null)
        watch.writableDatabase.delete("watch", null, null)
        prefs.edit().remove(LAST_INDEX).apply()
        watchVersion++
    }

    companion object {
        const val PREVIEW = 20
        private const val BATCH = 1000
        private const val LAST_INDEX = "vod_last_index"
    }
}

/** Close enough to the end to be the credits. */
internal fun isFinished(posMs: Long, durMs: Long): Boolean = durMs > 0 && posMs >= durMs * 95 / 100

/** The episode to offer first, as an index into [episodes]: the last one watched, or the first if that was the finale. [watched] is most recent first. */
internal fun nextEpisode(episodes: List<Episode>, watched: List<Watched>): Int {
    val last = watched.firstOrNull() ?: return 0
    val i = episodes.indexOfFirst { it.id == last.episodeId }
    return when {
        i < 0 -> 0
        last.done -> if (i + 1 < episodes.size) i + 1 else 0
        else -> i
    }
}

private val ACCENTS = Regex("\\p{Mn}+")
private val APOSTROPHES = Regex("['’`]")
private val NOT_WORD = Regex("[^\\p{L}\\p{N}]+")

/** "Spider-Man: L'Été" -> "spider man lete". Applied to both names and queries. */
internal fun searchable(s: String): String = Normalizer.normalize(s, Normalizer.Form.NFD)
    .replace(ACCENTS, "").replace(APOSTROPHES, "").replace(NOT_WORD, " ").trim().lowercase(Locale.ROOT)

// Pure parsers, unit-tested. As lenient as the live ones: panels mix strings, numbers, nulls and [] for "nothing".

internal fun parseTitle(kind: VodKind, o: JSONObject): Title? {
    val id = o.str(if (kind == VodKind.MOVIE) "stream_id" else "series_id")?.toIntOrNull() ?: return null
    return Title(
        kind, id,
        name = o.str("name") ?: "Untitled",
        poster = o.str(if (kind == VodKind.MOVIE) "stream_icon" else "cover"),
        rating = o.str("rating")?.toDoubleOrNull()?.takeIf { it > 0 && it <= 10 }?.let { String.format(Locale.ROOT, "%.1f", it) },
        ext = o.str("container_extension") ?: "mp4",
    )
}

private fun jsonObject(body: String): JSONObject = try {
    JSONObject(body)
} catch (e: JSONException) {
    JSONObject()
}

private fun details(info: JSONObject?, episodes: List<Episode> = emptyList()): Details {
    val i = info ?: JSONObject()
    val date = i.str("releasedate") ?: i.str("releaseDate") ?: i.str("release_date")
    return Details(
        plot = i.str("plot") ?: i.str("description"),
        genre = i.str("genre"),
        year = date?.let { Regex("\\d{4}").find(it)?.value },
        durationSecs = i.int("duration_secs", 0),
        backdrop = i.optJSONArray("backdrop_path")?.let { if (it.length() > 0) it.optString(0) else null }?.ifBlank { null }
            ?: i.str("backdrop_path")?.takeIf { it.startsWith("http") },
        episodes = episodes,
    )
}

internal fun parseMovieDetails(body: String): Details = details(jsonObject(body).optJSONObject("info"))

internal fun parseSeriesDetails(body: String): Details {
    val root = jsonObject(body)
    // {"1": [...], "2": [...]} usually; PHP turns seasons numbered from 0 into [[...], [...]].
    val seasons: List<Pair<Int, JSONArray?>> = root.optJSONObject("episodes")?.let { o ->
        o.keys().asSequence().map { (it.toIntOrNull() ?: 0) to o.optJSONArray(it) }.toList()
    } ?: root.optJSONArray("episodes")?.let { a -> List(a.length()) { it to a.optJSONArray(it) } }.orEmpty()
    val episodes = seasons.flatMap { (key, list) ->
        (0 until (list?.length() ?: 0)).mapNotNull { n ->
            val e = list!!.optJSONObject(n) ?: return@mapNotNull null
            val info = e.optJSONObject("info")
            val number = e.int("episode_num", n + 1)
            Episode(
                id = e.str("id")?.toIntOrNull() ?: return@mapNotNull null,
                season = e.int("season", key),
                number = number,
                name = e.str("title") ?: "Episode $number",
                ext = e.str("container_extension") ?: "mp4",
                plot = info?.str("plot"),
                durationSecs = info?.int("duration_secs", 0) ?: 0,
            )
        }
    }
    // Season 0 is specials, which belong after the real seasons.
    return details(root.optJSONObject("info"), episodes.sortedWith(compareBy({ if (it.season == 0) Int.MAX_VALUE else it.season }, { it.number })))
}
