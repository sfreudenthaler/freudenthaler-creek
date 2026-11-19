package com.sfreudenthaler.creek

import okhttp3.OkHttpClient
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.ErrorCollector
import org.kxml2.io.KXmlParser
import java.io.File

/**
 * The shared fixtures in /fixtures (see its README): provider responses and guide files that the Apple app's
 * FixtureTests.swift parses too, so both apps must agree. Each case is an input file next to <name>.expected.json,
 * and adding one needs no code here.
 */
class FixtureTest {
    private val now = 1730980800000L // 2024-11-07T12:00:00Z: the "now" account cases are parsed at

    /** Every failing case of a test, reported together when it ends. Record through [case] or [problem], never throw. */
    @get:Rule val errors = ErrorCollector()

    private fun problem(message: String) = errors.addError(AssertionError(message))

    /** Runs one case. Whatever it throws, a parser error included, is recorded under [name], and the next case runs. */
    private fun case(name: String, check: () -> Unit) {
        try {
            check()
        } catch (e: Throwable) {
            errors.addError(AssertionError("$name: $e", e))
        }
    }

    private fun fixture(path: String) =
        File((javaClass.classLoader!!.getResource(path) ?: throw AssertionError("no fixture $path on the test classpath")).toURI())

    /** (input, expected) for each case in a fixtures folder. An empty folder, or an input or expected file without the other, fails. */
    private fun cases(dir: String): List<Pair<File, File>> {
        val (expected, inputs) = fixture(dir).listFiles()!!.filter { it.isFile }.sortedBy { it.name }
            .partition { it.name.endsWith(".expected.json") }
        val byCase = expected.associateBy { it.name.substringBefore('.') }
        if (inputs.isEmpty()) problem("no cases in $dir")
        (byCase.keys - inputs.map { it.name.substringBefore('.') }.toSet()).forEach { problem("$dir/$it.expected.json has no input") }
        return inputs.mapNotNull { input ->
            val name = input.name.substringBefore('.')
            if (name !in byCase) problem("${input.name} has no $name.expected.json")
            byCase[name]?.let { input to it }
        }
    }

    private fun JSONObject.strOrNull(k: String): String? = if (isNull(k)) null else getString(k)

    private fun JSONArray.objects(): List<JSONObject> = List(length()) { getJSONObject(it) }

    @Test fun accountFixtures() {
        for ((input, expected) in cases("xtream/account")) case(input.name) {
            // An editor's newline would turn this into a "blank body" case, which passes too.
            if (input.name == "rejected-empty.txt") assertEquals("must stay 0 bytes", 0L, input.length())
            val want = JSONObject(expected.readText())
            if (want.has("error")) {
                val e = assertThrows(XtreamException::class.java) { parseAccountInfo(input.readText(), now) }
                assertEquals(want.getString("error"), e.message)
            } else {
                val formats = want.getJSONArray("formats")
                val info = AccountInfo(
                    status = want.getString("status"),
                    expiresAt = if (want.isNull("expiresAt")) null else want.getLong("expiresAt"),
                    maxConnections = want.getInt("maxConnections"),
                    activeConnections = want.getInt("activeConnections"),
                    formats = List(formats.length()) { formats.getString(it) },
                )
                assertEquals(info, parseAccountInfo(input.readText(), now))
            }
        }
    }

    @Test fun categoryFixtures() {
        for ((input, expected) in cases("xtream/categories")) case(input.name) {
            val want = JSONArray(expected.readText()).objects().map { Category(it.getString("id"), it.getString("name")) }
            assertEquals(want, parseCategories(input.readText()))
        }
    }

    @Test fun channelFixtures() {
        for ((input, expected) in cases("xtream/channels")) case(input.name) {
            val want = JSONArray(expected.readText()).objects().map {
                Channel(it.getInt("id"), it.getString("name"), it.getInt("num"), it.strOrNull("icon"), it.strOrNull("epgId"), it.strOrNull("categoryId"))
            }
            assertEquals(want, parseChannels(input.readText()))
        }
    }

    private val tablesRead = mutableSetOf<String>()

    /** Runs [check] on each row of a table in fixtures/text: strings in, strings (or times) out. An empty table fails. */
    private fun table(name: String, check: (JSONObject) -> Unit) = case(name) {
        tablesRead += name
        val rows = JSONArray(fixture("text/$name").readText()).objects()
        assertTrue("no rows", rows.isNotEmpty())
        rows.forEachIndexed { i, r -> case("$name row ${i + 1}") { check(r) } }
    }

    @Test fun textTableFixtures() {
        table("normalize-server.json") { r ->
            assertEquals("normalizeServer(${r.getString("in")})", r.getString("out"), normalizeServer(r.getString("in")))
        }
        table("credential-urls.json") { r ->
            val x = Xtream(Account(r.getString("server"), r.getString("username"), r.getString("password")), OkHttpClient())
            val ch = Channel(r.getInt("channelId"), "", 0, null, null, null)
            assertEquals("stream URL", r.getString("stream"), x.streamUrl(ch, "m3u8"))
            assertEquals("guide URL", r.getString("xmltv"), x.xmltvUrl())
        }
        table("xmltv-time.json") { r ->
            // A time it can't read is "no time" (Android's parser throws; Apple's returns nil).
            val want: Long? = if (r.isNull("out")) null else r.getLong("out")
            assertEquals("parseXmltvTime(${r.getString("in")})", want, runCatching { parseXmltvTime(r.getString("in")) }.getOrNull())
        }
        table("escape-like.json") { r ->
            assertEquals("escapeLike(${r.getString("in")})", r.getString("out"), escapeLike(r.getString("in")))
        }
        case("fixtures/text") { assertEquals("tables no test reads", emptySet<String>(), fixture("text").list()!!.toSet() - tablesRead) }
    }

    @Test fun xmltvFixtures() {
        for ((input, expected) in cases("xmltv")) case(input.name) {
            val want = JSONObject(expected.readText())
            val ids = want.getJSONArray("epgIds").let { a -> List(a.length()) { a.getString(it) }.toSet() }
            val out = ArrayList<Programme>()
            input.inputStream().use {
                // As the app reads a guide (Epg.refresh): the same setup, on kxml instead of Android's parser.
                val parser = KXmlParser().apply { setXmltvInput(it) }
                parseXmltv(parser, ids, want.getLong("from"), want.getLong("to")) { p -> out += p }
            }
            val programmes = want.getJSONArray("programmes").objects().map {
                Programme(it.getString("epgId"), it.getLong("start"), it.getLong("end"), it.getString("title"), it.getString("description"))
            }
            assertEquals(programmes, out)
        }
    }
}
