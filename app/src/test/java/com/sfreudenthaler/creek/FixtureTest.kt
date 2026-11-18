package com.sfreudenthaler.creek

import okhttp3.OkHttpClient
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.kxml2.io.KXmlParser
import java.io.File
import java.util.zip.GZIPInputStream

/**
 * The shared fixtures in /fixtures (see its README): provider responses and guide files that the Apple app's
 * FixtureTests.swift parses too, so both apps must agree. Each case is an input file next to <name>.expected.json,
 * and adding one needs no code here.
 */
class FixtureTest {
    private val now = 1730980800000L // 2024-11-07T12:00:00Z: the "now" account cases are parsed at

    /** (input, expected) for each case in a fixtures folder. An empty folder or a case without its expected file fails. */
    private fun cases(dir: String): List<Pair<File, File>> {
        val url = javaClass.classLoader!!.getResource(dir) ?: fail("no fixtures folder $dir on the test classpath") as Nothing
        val inputs = File(url.toURI()).listFiles()!!.filter { it.isFile && !it.name.endsWith(".expected.json") }.sortedBy { it.name }
        assertTrue("no cases in $dir", inputs.isNotEmpty())
        return inputs.map { input ->
            val expected = File(input.parentFile, input.name.substringBefore('.') + ".expected.json")
            assertTrue("${input.name} has no ${expected.name}", expected.exists())
            input to expected
        }
    }

    private fun JSONObject.strOrNull(k: String): String? = if (isNull(k)) null else getString(k)

    private fun JSONArray.objects(): List<JSONObject> = List(length()) { getJSONObject(it) }

    @Test fun accountFixtures() {
        for ((input, expected) in cases("xtream/account")) {
            val want = JSONObject(expected.readText())
            if (want.has("error")) {
                val e = assertThrows(input.name, XtreamException::class.java) { parseAccountInfo(input.readText(), now) }
                assertEquals(input.name, want.getString("error"), e.message)
            } else {
                val formats = want.getJSONArray("formats")
                val info = AccountInfo(
                    status = want.getString("status"),
                    expiresAt = if (want.isNull("expiresAt")) null else want.getLong("expiresAt"),
                    maxConnections = want.getInt("maxConnections"),
                    activeConnections = want.getInt("activeConnections"),
                    formats = List(formats.length()) { formats.getString(it) },
                )
                assertEquals(input.name, info, parseAccountInfo(input.readText(), now))
            }
        }
    }

    @Test fun categoryFixtures() {
        for ((input, expected) in cases("xtream/categories")) {
            val want = JSONArray(expected.readText()).objects().map { Category(it.getString("id"), it.getString("name")) }
            assertEquals(input.name, want, parseCategories(input.readText()))
        }
    }

    @Test fun channelFixtures() {
        for ((input, expected) in cases("xtream/channels")) {
            val want = JSONArray(expected.readText()).objects().map {
                Channel(it.getInt("id"), it.getString("name"), it.getInt("num"), it.strOrNull("icon"), it.strOrNull("epgId"), it.strOrNull("categoryId"))
            }
            assertEquals(input.name, want, parseChannels(input.readText()))
        }
    }

    /** The rows of a table in fixtures/text: strings in, strings (or times) out. An empty table fails. */
    private fun table(name: String): List<JSONObject> {
        val url = javaClass.classLoader!!.getResource("text/$name") ?: fail("no fixture table text/$name") as Nothing
        val rows = JSONArray(File(url.toURI()).readText()).objects()
        assertTrue("no rows in $name", rows.isNotEmpty())
        return rows
    }

    @Test fun textTableFixtures() {
        for (r in table("normalize-server.json")) {
            assertEquals("normalizeServer(${r.getString("in")})", r.getString("out"), normalizeServer(r.getString("in")))
        }
        for (r in table("credential-urls.json")) {
            val x = Xtream(Account(r.getString("server"), r.getString("username"), r.getString("password")), OkHttpClient())
            val ch = Channel(r.getInt("channelId"), "", 0, null, null, null)
            assertEquals("stream URL", r.getString("stream"), x.streamUrl(ch, "m3u8"))
            assertEquals("guide URL", r.getString("xmltv"), x.xmltvUrl())
        }
        for (r in table("xmltv-time.json")) {
            // A time it can't read is "no time" (Android's parser throws; Apple's returns nil).
            val want: Long? = if (r.isNull("out")) null else r.getLong("out")
            assertEquals("parseXmltvTime(${r.getString("in")})", want, runCatching { parseXmltvTime(r.getString("in")) }.getOrNull())
        }
        for (r in table("escape-like.json")) {
            assertEquals("escapeLike(${r.getString("in")})", r.getString("out"), escapeLike(r.getString("in")))
        }
    }

    @Test fun xmltvFixtures() {
        for ((input, expected) in cases("xmltv")) {
            val want = JSONObject(expected.readText())
            val ids = want.getJSONArray("epgIds").let { a -> List(a.length()) { a.getString(it) }.toSet() }
            val out = ArrayList<Programme>()
            val stream = if (input.name.endsWith(".gz")) GZIPInputStream(input.inputStream()) else input.inputStream()
            stream.use {
                val parser = KXmlParser().apply { setInput(it, null) }
                parseXmltv(parser, ids, want.getLong("from"), want.getLong("to")) { p -> out += p }
            }
            val programmes = want.getJSONArray("programmes").objects().map {
                Programme(it.getString("epgId"), it.getLong("start"), it.getLong("end"), it.getString("title"), it.getString("description"))
            }
            assertEquals(input.name, programmes, out)
        }
    }
}
