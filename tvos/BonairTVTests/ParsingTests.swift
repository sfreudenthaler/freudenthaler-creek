import Foundation
import Testing
@testable import BonairTV

// Apple-only parsing tests: the cases both apps share are fixtures (FixtureTests.swift, fixtures/README.md).

private let now: Int64 = 1_730_980_800_000 // 2024-11-07T12:00:00Z

private func d(_ s: String) -> Data { Data(s.utf8) }

// MARK: xmltv

private func t(_ iso: String) -> Int64 {
    Int64(ISO8601DateFormatter().date(from: iso)!.timeIntervalSince1970 * 1000)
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
