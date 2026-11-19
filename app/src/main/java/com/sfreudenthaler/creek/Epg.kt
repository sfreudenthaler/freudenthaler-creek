package com.sfreudenthaler.creek

import android.content.Context
import android.database.SQLException
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import android.util.Xml
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import org.xmlpull.v1.XmlPullParser
import org.xmlpull.v1.XmlPullParserException
import java.io.BufferedInputStream
import java.io.InputStream
import java.time.LocalDateTime
import java.time.ZoneOffset
import java.util.concurrent.TimeUnit
import java.util.zip.GZIPInputStream

// CONTRACT (owner: data agent). Keep public signatures; add private helpers freely.

/** [start] and [end] are epoch ms, with [Epg.offsetMs] already applied. */
data class Programme(val epgId: String, val start: Long, val end: Long, val title: String, val description: String)

/** XMLTV guide cached in SQLite. */
class Epg(context: Context) {
    /** Added to start and end on read. Comes from the settings EPG offset. */
    var offsetMs: Long = 0

    private val prefs = context.getSharedPreferences("creek", Context.MODE_PRIVATE)
    private val helper = object : SQLiteOpenHelper(context, "epg.db", null, 1) {
        override fun onCreate(db: SQLiteDatabase) {
            db.execSQL("CREATE TABLE programme(epg_id TEXT, start INTEGER, stop INTEGER, title TEXT, descr TEXT)")
            db.execSQL("CREATE INDEX programme_epg_start ON programme(epg_id, start)")
        }

        // ponytail: it's a cache, so no migrations yet. Bump the version and drop/recreate when the schema changes.
        override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {}
    }.apply { setWriteAheadLoggingEnabled(true) } // the grid keeps reading while a refresh writes

    /**
     * Streams XMLTV from [url] and keeps programmes for [epgIds] that overlap [now-2h, now+36h].
     * Replaces the stored data in one transaction. Runs on Dispatchers.IO and throws on failure.
     */
    suspend fun refresh(url: String, http: OkHttpClient, epgIds: Set<String>): Unit = withContext(Dispatchers.IO) {
        // Nothing to match (or channels not loaded yet): don't wipe a good guide for nothing.
        if (epgIds.isEmpty()) return@withContext
        val now = System.currentTimeMillis()
        val from = now - 2 * App.HOUR
        val to = now + 36 * App.HOUR
        val httpUrl = url.toHttpUrlOrNull() ?: throw XtreamException("Invalid guide URL")
        // Panels generate xmltv.php slowly, so allow a longer read timeout for this call only.
        val slow = http.newBuilder().readTimeout(120, TimeUnit.SECONDS).build()
        try {
            fetch(slow, httpUrl) { body ->
                val parser = Xml.newPullParser().apply { setXmltvInput(body.byteStream()) }
                val db = helper.writableDatabase
                db.beginTransaction()
                try {
                    db.delete("programme", null, null)
                    db.compileStatement("INSERT INTO programme VALUES (?,?,?,?,?)").use { st ->
                        parseXmltv(parser, epgIds, from, to) { p ->
                            ensureActive() // cancelled refresh rolls back instead of finishing a long parse
                            st.bindString(1, p.epgId)
                            st.bindLong(2, p.start)
                            st.bindLong(3, p.end)
                            st.bindString(4, p.title)
                            st.bindString(5, p.description)
                            st.executeInsert()
                        }
                    }
                    db.setTransactionSuccessful()
                } finally {
                    db.endTransaction()
                }
            }
        } catch (e: XmlPullParserException) {
            throw XtreamException("Guide data is not valid XMLTV", e)
        } catch (e: SQLException) {
            throw XtreamException("Couldn't save the guide (${e.javaClass.simpleName})", e)
        }
        prefs.edit().putLong(LAST_REFRESH, now).apply()
    }

    /** Epoch ms of the last successful refresh, or 0 if there has never been one. */
    fun lastRefresh(): Long = prefs.getLong(LAST_REFRESH, 0)

    /** Programmes overlapping [from, to) for [epgIds], with each list sorted by start. A blocking SQLite read. */
    fun programmes(epgIds: Collection<String>, from: Long, to: Long): Map<String, List<Programme>> {
        val out = HashMap<String, MutableList<Programme>>()
        if (epgIds.isEmpty()) return out
        // Stored times are raw; shift the window into stored time, then shift results back.
        val f = from - offsetMs
        val t = to - offsetMs
        val db = helper.readableDatabase
        for (chunk in epgIds.distinct().chunked(500)) { // stay under SQLite's 999 bound-args limit
            val sql = "SELECT epg_id, start, stop, title, descr FROM programme " +
                "WHERE epg_id IN (${chunk.joinToString(",") { "?" }}) AND start < $t AND stop > $f ORDER BY start"
            db.rawQuery(sql, chunk.toTypedArray()).use { c ->
                while (c.moveToNext()) {
                    val id = c.getString(0)
                    out.getOrPut(id) { ArrayList() } += Programme(
                        id, c.getLong(1) + offsetMs, c.getLong(2) + offsetMs, c.getString(3).orEmpty(), c.getString(4).orEmpty()
                    )
                }
            }
        }
        return out
    }

    /**
     * Programmes still to finish whose title or description contains [query], case-insensitive (ASCII).
     * Title matches come first, then soonest. Needs 2+ characters. A blocking SQLite read.
     */
    fun search(query: String, now: Long, limit: Int = 100): List<Programme> {
        val q = query.trim()
        if (q.length < 2) return emptyList()
        val like = "%${escapeLike(q)}%"
        // ponytail: LIKE '%q%' scans the whole table (fine for ~100k rows behind a debounce). Switch to an FTS5 table if it lags.
        val sql = "SELECT epg_id, start, stop, title, descr FROM programme " +
            "WHERE stop > ? AND (title LIKE ? ESCAPE '\\' OR descr LIKE ? ESCAPE '\\') " +
            "ORDER BY CASE WHEN title LIKE ? ESCAPE '\\' THEN 0 ELSE 1 END, start LIMIT $limit"
        val out = ArrayList<Programme>()
        helper.readableDatabase.rawQuery(sql, arrayOf((now - offsetMs).toString(), like, like, like)).use { c ->
            while (c.moveToNext()) {
                out += Programme(c.getString(0), c.getLong(1) + offsetMs, c.getLong(2) + offsetMs, c.getString(3).orEmpty(), c.getString(4).orEmpty())
            }
        }
        return out
    }

    fun clear() {
        helper.writableDatabase.delete("programme", null, null)
        prefs.edit().remove(LAST_REFRESH).apply()
    }

    private companion object {
        const val LAST_REFRESH = "epg_last_refresh"
    }
}

/** Some panels serve raw .gz without Content-Encoding (OkHttp only unzips when the header is set). */
/**
 * Feeds a guide to the parser the way the app reads one, so the shared fixtures' tests read it the same way:
 * gunzipped if it starts like gzip (panels don't always say), with the HTML entities real feeds use (&eacute;, &nbsp;)
 * declared, and relaxed, so one unknown entity is dropped instead of failing the whole guide.
 */
internal fun XmlPullParser.setXmltvInput(raw: InputStream) {
    runCatching { setFeature("http://xmlpull.org/v1/doc/features.html#relaxed", true) }
    // Xml.newPullParser() turns DOCTYPE processing on, and then Android's kxml refuses defineEntityReplacementText.
    // The JVM tests' kxml2 doesn't have the feature (it throws, hence runCatching) or the check.
    runCatching { setFeature(XmlPullParser.FEATURE_PROCESS_DOCDECL, false) }
    setInput(gunzipIfNeeded(raw), null)
    for ((name, c) in htmlEntities) defineEntityReplacementText(name, c.toChar().toString())
}

/**
 * HTML entities that XML doesn't define: all of Latin-1 (U+00A0 to U+00FF, in order) and HTML 4's punctuation.
 * &nbsp; reads as a plain space, so search finds what the viewer types. Same table as Apple's Epg.swift.
 */
// ponytail: no HTML 4 Greek, arrows or maths (&alpha;, &rarr;). Add them here and in Epg.swift when a feed uses them.
internal val htmlEntities: Map<String, Int> =
    ("nbsp iexcl cent pound curren yen brvbar sect uml copy ordf laquo not shy reg macr deg plusmn sup2 sup3 acute " +
        "micro para middot cedil sup1 ordm raquo frac14 frac12 frac34 iquest Agrave Aacute Acirc Atilde Auml Aring AElig " +
        "Ccedil Egrave Eacute Ecirc Euml Igrave Iacute Icirc Iuml ETH Ntilde Ograve Oacute Ocirc Otilde Ouml times Oslash " +
        "Ugrave Uacute Ucirc Uuml Yacute THORN szlig agrave aacute acirc atilde auml aring aelig ccedil egrave eacute ecirc " +
        "euml igrave iacute icirc iuml eth ntilde ograve oacute ocirc otilde ouml divide oslash ugrave uacute ucirc uuml " +
        "yacute thorn yuml").split(' ').withIndex().associate { (i, n) -> n to 0xA0 + i } + mapOf(
        "nbsp" to 0x20, "OElig" to 0x152, "oelig" to 0x153, "Scaron" to 0x160, "scaron" to 0x161, "Yuml" to 0x178,
        "fnof" to 0x192, "circ" to 0x2C6, "tilde" to 0x2DC, "ensp" to 0x2002, "emsp" to 0x2003, "thinsp" to 0x2009,
        "zwnj" to 0x200C, "zwj" to 0x200D, "lrm" to 0x200E, "rlm" to 0x200F, "ndash" to 0x2013, "mdash" to 0x2014,
        "lsquo" to 0x2018, "rsquo" to 0x2019, "sbquo" to 0x201A, "ldquo" to 0x201C, "rdquo" to 0x201D, "bdquo" to 0x201E,
        "dagger" to 0x2020, "Dagger" to 0x2021, "bull" to 0x2022, "hellip" to 0x2026, "permil" to 0x2030,
        "prime" to 0x2032, "Prime" to 0x2033, "lsaquo" to 0x2039, "rsaquo" to 0x203A, "oline" to 0x203E,
        "frasl" to 0x2044, "euro" to 0x20AC, "trade" to 0x2122,
    )

private fun gunzipIfNeeded(raw: InputStream): InputStream {
    val s = BufferedInputStream(raw, 64 * 1024)
    s.mark(2)
    val gz = s.read() == 0x1f && s.read() == 0x8b
    s.reset()
    return if (gz) GZIPInputStream(s, 64 * 1024) else s
}

/** Escapes LIKE wildcards so a typed "%" or "_" matches literally (used with ESCAPE '\'). */
internal fun escapeLike(s: String): String = s.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_")

/** Parses "yyyyMMddHHmmss +HHMM" into epoch ms. A missing offset means UTC. */
internal fun parseXmltvTime(s: String): Long {
    val t = s.trim()
    fun n(a: Int, b: Int) = t.substring(a, b).toInt()
    val local = LocalDateTime.of(n(0, 4), n(4, 6), n(6, 8), n(8, 10), n(10, 12), n(12, 14))
    val rest = t.substring(14).trim()
    return local.toInstant(if (rest.isEmpty()) ZoneOffset.UTC else ZoneOffset.of(rest)).toEpochMilli()
}

/** Pull-parses XMLTV from a [parser] that already has its input set, and emits matching programmes with no offset applied. */
internal fun parseXmltv(parser: XmlPullParser, epgIds: Set<String>, from: Long, to: Long, emit: (Programme) -> Unit) {
    while (true) {
        val ev = parser.next()
        if (ev == XmlPullParser.END_DOCUMENT) return
        if (ev != XmlPullParser.START_TAG || parser.name != "programme") continue
        val channel = parser.getAttributeValue(null, "channel")
        if (channel == null || channel !in epgIds) {
            skipElement(parser)
            continue
        }
        val start = xmltvTimeOrNull(parser.getAttributeValue(null, "start"))
        val stop = xmltvTimeOrNull(parser.getAttributeValue(null, "stop"))
        if (start == null || stop == null || start >= to || stop <= from) {
            skipElement(parser)
            continue
        }
        var title: String? = null
        var desc: String? = null
        val depth = parser.depth
        while (true) {
            val e = parser.next()
            if (e == XmlPullParser.END_DOCUMENT) return // truncated feed: drop the partial programme
            if (e == XmlPullParser.END_TAG && parser.depth == depth) break
            if (e == XmlPullParser.START_TAG && parser.depth == depth + 1) when (parser.name) {
                "title" -> if (title == null) title = readText(parser)
                "desc" -> if (desc == null) desc = readText(parser)
            }
        }
        emit(Programme(channel, start, stop, title.orEmpty(), desc.orEmpty()))
    }
}

private fun xmltvTimeOrNull(s: String?): Long? = try {
    s?.let(::parseXmltvTime)
} catch (e: RuntimeException) {
    null
}

/** From a START_TAG, consumes through its matching END_TAG. */
private fun skipElement(p: XmlPullParser) {
    val depth = p.depth
    while (true) {
        val e = p.next()
        if (e == XmlPullParser.END_DOCUMENT || (e == XmlPullParser.END_TAG && p.depth == depth)) return
    }
}

/** Text content of the current element, trimmed. Unlike nextText() it tolerates nested tags. */
private fun readText(p: XmlPullParser): String {
    val depth = p.depth
    val sb = StringBuilder()
    while (true) {
        when (p.next()) {
            XmlPullParser.TEXT -> sb.append(p.text)
            XmlPullParser.END_DOCUMENT -> break
            XmlPullParser.END_TAG -> if (p.depth == depth) break
        }
    }
    return sb.toString().trim()
}
