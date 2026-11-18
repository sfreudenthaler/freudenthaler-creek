import Foundation
import Testing
@testable import BonairTV

// Port of app/src/test/.../ParsingTest.kt, case for case.

private let now: Int64 = 1_730_980_800_000 // 2024-11-07T12:00:00Z

private func d(_ s: String) -> Data { Data(s.utf8) }

// MARK: urls

@Test func normalize() {
    #expect(normalizeServer("  host.tv/ ") == "https://host.tv")
    #expect(normalizeServer("http://host.tv:8080/player_api.php?username=a") == "http://host.tv:8080")
    #expect(normalizeServer("https://host.tv/sub/") == "https://host.tv/sub")
    #expect(normalizeServer("https://host.tv") == "https://host.tv")
}

@Test func urlsEncodeCredentials() {
    let x = Xtream(account: Account(server: "https://host.tv", username: "u ser", password: "p@ss/w+rd"), session: .shared)
    let ch = Channel(id: 42, name: "", num: 0, icon: nil, epgId: nil, categoryId: nil)
    #expect(x.streamURL(ch).absoluteString == "https://host.tv/live/u%20ser/p@ss%2Fw+rd/42.m3u8")
    #expect(x.xmltvURL().absoluteString == "https://host.tv/xmltv.php?username=u%20ser&password=p%40ss%2Fw%2Brd")
}

// MARK: xmltv

private func t(_ iso: String) -> Int64 {
    Int64(ISO8601DateFormatter().date(from: iso)!.timeIntervalSince1970 * 1000)
}

@Test func xmltvTime() {
    #expect(parseXmltvTime("20241107183000 +0000") == t("2024-11-07T18:30:00Z"))
    #expect(parseXmltvTime("20241107133000 -0500") == t("2024-11-07T18:30:00Z"))
    #expect(parseXmltvTime("20241107183000+0100") == t("2024-11-07T17:30:00Z"))
    #expect(parseXmltvTime("20241107183000") == t("2024-11-07T18:30:00Z"))
    #expect(parseXmltvTime("garbage") == nil)
}

@Test func xmltvFiltering() throws {
    let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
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
        </tv>
        """
    var out: [Programme] = []
    try parseXmltv(d(xml), epgIds: ["bbc1.uk"], from: t("2024-11-07T18:00:00Z"), to: t("2024-11-07T20:00:00Z")) { out.append($0) }
    #expect(out.map(\.title) == ["Overlaps from", "News", ""])
    #expect(out.allSatisfy { $0.epgId == "bbc1.uk" })
    #expect(out[1].description == "Tonight's & headlines")
    #expect(out[1].start == t("2024-11-07T18:30:00Z"))
    #expect(out[1].end == t("2024-11-07T19:00:00Z"))
}

// Review Focus 2: Apple's XMLParser fails on undeclared entities when there's no DOCTYPE.
@Test func xmltvEntitiesWithoutDoctype() throws {
    let xml = #"<?xml version="1.0"?><tv><programme start="20241107183000 +0000" stop="20241107190000 +0000" channel="a"><title>A&nbsp;B&eacute;</title></programme></tv>"#
    var out: [Programme] = []
    try parseXmltv(prepareXmltv(d(xml)), epgIds: ["a"], from: t("2024-11-07T18:00:00Z"), to: t("2024-11-07T20:00:00Z")) { out.append($0) }
    #expect(out.map(\.title) == ["A\u{a0}B"])
}

@Test func gunzip() throws {
    // `gzip -c hello.txt`: has the FNAME header flag set.
    let gz = Data([0x1f, 0x8b, 0x08, 0x08, 0xe1, 0xdc, 0xef, 0x6a, 0x00, 0x03, 0x68, 0x65, 0x6c, 0x6c, 0x6f, 0x2e, 0x74, 0x78,
                   0x74, 0x00, 0xcb, 0x48, 0xcd, 0xc9, 0xc9, 0x07, 0x00, 0x86, 0xa6, 0x10, 0x36, 0x05, 0x00, 0x00, 0x00])
    #expect(try gunzipIfNeeded(gz) == d("hello"))
    #expect(try gunzipIfNeeded(d("<tv/>")) == d("<tv/>"))
}

// MARK: guide store and search

@Test func escapeLikeMakesWildcardsLiteral() {
    #expect(escapeLike("bruins") == "bruins")
    #expect(escapeLike("50%_off") == "50\\%\\_off")
    #expect(escapeLike("a\\b") == "a\\\\b")
}

private func tempDb() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".sqlite")
}

// Review Focus 1: last-refresh lives in the database, so a purged cache means "never refreshed".
@Test func storeRoundTrip() throws {
    let h: Int64 = 3_600_000
    let epg = Epg(path: tempDb())
    #expect(epg.lastRefresh() == 0)
    try epg.replaceAll([
        Programme(epgId: "a", start: now + h, end: now + 2 * h, title: "Later", description: ""),
        Programme(epgId: "a", start: now, end: now + h, title: "News at noon", description: "x"),
        Programme(epgId: "a", start: now + 2 * h, end: now + 3 * h, title: "Film", description: "the news story"),
        Programme(epgId: "b", start: now, end: now + h, title: "Other", description: ""),
    ])
    #expect(epg.lastRefresh() > 0)

    let got = epg.programmes(["a"], from: now, to: now + 2 * h)
    #expect(got["a"]?.map(\.title) == ["News at noon", "Later"])
    #expect(got["b"] == nil)

    epg.offsetMs = h // applied on read
    #expect(epg.programmes(["a"], from: now, to: now + h + 1)["a"]?.first?.start == now + h)
    epg.offsetMs = 0

    #expect(epg.search("news", now: now).map(\.title) == ["News at noon", "Film"]) // title matches first
    #expect(epg.search("n", now: now).isEmpty) // needs 2+ characters

    epg.clear()
    #expect(epg.lastRefresh() == 0)
    #expect(epg.programmes(["a"], from: now, to: now + 3 * h).isEmpty)
    #expect(Epg(path: tempDb()).lastRefresh() == 0)
}

// Review fix: an out-of-range number from the panel must not crash the app.
@Test func hugeNumbersFallBack() throws {
    #expect(parseChannels(d(#"[{"num":1e20,"name":"Big","stream_id":5}]"#)).map(\.num) == [0])
    let info = try parseAccountInfo(d(#"{"user_info":{"auth":1,"status":"Active","max_connections":"99999999999999999999"}}"#), nowMs: now)
    #expect(info.maxConnections == 1)
}

// Review fix: API URLs carry the password, so nothing may be cached on disk.
@Test func sessionsHaveNoDiskCache() {
    #expect(Http.session(insecureTLS: false).configuration.urlCache == nil)
    #expect(Http.session(insecureTLS: true).configuration.urlCache == nil)
}
