package com.sfreudenthaler.creek

import okhttp3.OkHttpClient
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import org.kxml2.io.KXmlParser
import java.io.StringReader
import java.time.Instant

class ParsingTest {
    private val now = Instant.parse("2024-11-07T12:00:00Z").toEpochMilli()

    private fun loginFails(body: String): String =
        assertThrows(XtreamException::class.java) { parseAccountInfo(body, now) }.message!!

    // --- account ---

    @Test fun accountValid() {
        val info = parseAccountInfo(
            """{"user_info":{"auth":1,"status":"Active","exp_date":"1767225600","max_connections":4,"active_cons":1,
               "allowed_output_formats":["m3u8","ts"]},"server_info":{"url":"x"}}""",
            now,
        )
        assertEquals("Active", info.status)
        assertEquals(1767225600_000L, info.expiresAt)
        assertEquals(4, info.maxConnections)
        assertEquals(1, info.activeConnections)
        assertEquals(listOf("m3u8", "ts"), info.formats)
    }

    @Test fun accountStringTypedNumbersAndNoExpiry() {
        val info = parseAccountInfo("""{"user_info":{"auth":"1","status":"active","exp_date":null,"max_connections":"2","active_cons":"0"}}""", now)
        assertNull(info.expiresAt)
        assertEquals(2, info.maxConnections)
        assertEquals(0, info.activeConnections)
        assertEquals(emptyList<String>(), info.formats)
        for (exp in listOf("\"\"", "\"null\"")) {
            assertNull(parseAccountInfo("""{"user_info":{"auth":1,"status":"Active","exp_date":$exp}}""", now).expiresAt)
        }
    }

    @Test fun accountDefaults() {
        val info = parseAccountInfo("""{"user_info":{"auth":1,"status":"Active","max_connections":""}}""", now)
        assertEquals(1, info.maxConnections)
        assertEquals(0, info.activeConnections)
    }

    @Test fun accountRejected() {
        val invalid = "Invalid username or password"
        assertEquals(invalid, loginFails("""{"user_info":{"auth":0}}"""))
        assertEquals(invalid, loginFails("[]"))
        assertEquals(invalid, loginFails(""))
        assertEquals(invalid, loginFails("<html><body>Forbidden</body></html>"))
        assertEquals(invalid, loginFails("""{"server_info":{}}"""))
        assertEquals("Account expired", loginFails("""{"user_info":{"auth":1,"status":"Active","exp_date":1700000000}}"""))
        assertEquals("Account Banned", loginFails("""{"user_info":{"auth":1,"status":"Banned"}}"""))
    }

    // --- channels / categories ---

    @Test fun channelsLenient() {
        val chans = parseChannels(
            """[
              {"num":1,"name":"BBC One","stream_id":12345,"stream_icon":"http://x/a.png","epg_channel_id":"bbc1.uk","category_id":"12"},
              {"num":"2","name":"Two","stream_id":"67","stream_icon":"","epg_channel_id":"","category_id":7},
              {"name":"No id","epg_channel_id":"x"},
              {"name":"Null cat","stream_id":8,"epg_channel_id":null,"category_id":null}
            ]""",
        )
        assertEquals(listOf(12345, 67, 8), chans.map { it.id })
        assertEquals(Channel(12345, "BBC One", 1, "http://x/a.png", "bbc1.uk", "12"), chans[0])
        assertEquals(Channel(67, "Two", 2, null, null, "7"), chans[1])
        assertEquals(Channel(8, "Null cat", 0, null, null, null), chans[2])
        assertEquals(emptyList<Channel>(), parseChannels("false"))
    }

    @Test fun categories() {
        assertEquals(
            listOf(Category("12", "UK | Sports"), Category("3", "News")),
            parseCategories("""[{"category_id":"12","category_name":"UK | Sports","parent_id":0},{"category_id":3,"category_name":"News"}]"""),
        )
        assertEquals(emptyList<Category>(), parseCategories("{}"))
    }

    // --- urls ---

    @Test fun normalize() {
        assertEquals("https://host.tv", normalizeServer("  host.tv/ "))
        assertEquals("http://host.tv:8080", normalizeServer("http://host.tv:8080/player_api.php?username=a"))
        assertEquals("https://host.tv/sub", normalizeServer("https://host.tv/sub/"))
        assertEquals("https://host.tv", normalizeServer("https://host.tv"))
    }

    @Test fun urlsEncodeCredentials() {
        val x = Xtream(Account("https://host.tv", "u ser", "p@ss/w+rd"), OkHttpClient())
        val ch = Channel(42, "", 0, null, null, null)
        assertEquals("https://host.tv/live/u%20ser/p@ss%2Fw+rd/42.m3u8", x.streamUrl(ch, "m3u8"))
        assertEquals("https://host.tv/xmltv.php?username=u%20ser&password=p%40ss%2Fw%2Brd", x.xmltvUrl())
    }

    // --- xmltv ---

    private fun t(iso: String) = Instant.parse(iso).toEpochMilli()

    @Test fun xmltvTime() {
        assertEquals(t("2024-11-07T18:30:00Z"), parseXmltvTime("20241107183000 +0000"))
        assertEquals(t("2024-11-07T18:30:00Z"), parseXmltvTime("20241107133000 -0500"))
        assertEquals(t("2024-11-07T17:30:00Z"), parseXmltvTime("20241107183000+0100"))
        assertEquals(t("2024-11-07T18:30:00Z"), parseXmltvTime("20241107183000"))
    }

    @Test fun xmltvFiltering() {
        val xml = """<?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE tv SYSTEM "xmltv.dtd">
            <tv generator-info-name="x">
              <channel id="bbc1.uk"><display-name>BBC One</display-name><icon src="x"/></channel>
              <programme start="20241107170000 +0000" stop="20241107180000 +0000" channel="bbc1.uk"><title>Ends at from</title></programme>
              <programme start="20241107173000 +0000" stop="20241107183000 +0000" channel="bbc1.uk"><title>Overlaps from</title></programme>
              <programme start="20241107183000 +0000" stop="20241107190000 +0000" channel="bbc1.uk">
                <title lang="en"> News </title><title lang="de">Nachrichten</title>
                <category>News</category><credits><presenter>A</presenter></credits>
                <desc lang="en">Tonight's &amp; headlines</desc><icon src="y"/>
              </programme>
              <programme start="20241107183000 +0000" stop="20241107190000 +0000" channel="other.uk"><title>Wrong channel</title></programme>
              <programme start="garbage" stop="20241107190000 +0000" channel="bbc1.uk"><title>Bad time</title></programme>
              <programme start="20241107190000 +0000" stop="20241107200000 +0000" channel="bbc1.uk"/>
              <programme start="20241107200000 +0000" stop="20241107210000 +0000" channel="bbc1.uk"><title>Starts at to</title></programme>
            </tv>"""
        val parser = KXmlParser().apply { setInput(StringReader(xml)) }
        val out = ArrayList<Programme>()
        parseXmltv(parser, setOf("bbc1.uk"), t("2024-11-07T18:00:00Z"), t("2024-11-07T20:00:00Z")) { out += it }

        assertEquals(listOf("Overlaps from", "News", ""), out.map { it.title })
        assertTrue(out.all { it.epgId == "bbc1.uk" })
        val news = out[1]
        assertEquals("Tonight's & headlines", news.description)
        assertEquals(t("2024-11-07T18:30:00Z"), news.start)
        assertEquals(t("2024-11-07T19:00:00Z"), news.end)
    }

    // --- guide search ---

    @Test fun escapeLikeMakesWildcardsLiteral() {
        assertEquals("bruins", escapeLike("bruins"))
        assertEquals("50\\%\\_off", escapeLike("50%_off"))
        assertEquals("a\\\\b", escapeLike("a\\b"))
    }
}
