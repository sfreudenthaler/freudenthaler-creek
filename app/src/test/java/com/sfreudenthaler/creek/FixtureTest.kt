package com.sfreudenthaler.creek

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.File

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
}
