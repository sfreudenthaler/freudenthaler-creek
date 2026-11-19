import Foundation
import Testing
@testable import BonairTV

// Apple-only tests. Provider and guide parsing cases are shared fixtures (FixtureTests.swift, fixtures/README.md).

private let now: Int64 = 1_730_980_800_000 // 2024-11-07T12:00:00Z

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

// Review fix: API URLs carry the password, so nothing may be cached on disk.
@Test func sessionsHaveNoDiskCache() {
    #expect(Http.session(insecureTLS: false).configuration.urlCache == nil)
    #expect(Http.session(insecureTLS: true).configuration.urlCache == nil)
}
