package com.sfreudenthaler.creek

import android.content.Context
import okhttp3.OkHttpClient
import org.xmlpull.v1.XmlPullParser

// CONTRACT (owner: data agent). Keep public signatures; add private helpers freely.

/** [start] and [end] are epoch ms, with [Epg.offsetMs] already applied. */
data class Programme(val epgId: String, val start: Long, val end: Long, val title: String, val description: String)

/** XMLTV guide cached in SQLite. */
class Epg(context: Context) {
    /** Added to start and end on read. Comes from the settings EPG offset. */
    var offsetMs: Long = 0

    /**
     * Streams XMLTV from [url] and keeps programmes for [epgIds] that overlap [now-2h, now+36h].
     * Replaces the stored data in one transaction. Runs on Dispatchers.IO and throws on failure.
     */
    suspend fun refresh(url: String, http: OkHttpClient, epgIds: Set<String>): Unit = TODO()

    /** Epoch ms of the last successful refresh, or 0 if there has never been one. */
    fun lastRefresh(): Long = TODO()

    /** Programmes overlapping [from, to) for [epgIds], with each list sorted by start. A blocking SQLite read. */
    fun programmes(epgIds: Collection<String>, from: Long, to: Long): Map<String, List<Programme>> = TODO()

    fun clear(): Unit = TODO()
}

/** Parses "yyyyMMddHHmmss +HHMM" into epoch ms. A missing offset means UTC. */
internal fun parseXmltvTime(s: String): Long = TODO()

/** Pull-parses XMLTV from a [parser] that already has its input set, and emits matching programmes with no offset applied. */
internal fun parseXmltv(parser: XmlPullParser, epgIds: Set<String>, from: Long, to: Long, emit: (Programme) -> Unit): Unit = TODO()
