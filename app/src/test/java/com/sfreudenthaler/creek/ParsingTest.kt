package com.sfreudenthaler.creek

import okhttp3.OkHttpClient
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.kxml2.io.KXmlParser
import java.io.StringReader
import java.time.Instant

class ParsingTest {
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
