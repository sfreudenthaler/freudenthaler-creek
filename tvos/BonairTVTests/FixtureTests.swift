import Foundation
import Testing
@testable import BonairTV

// The shared fixtures in /fixtures (see its README): provider responses and guide files that the Android app's
// FixtureTest.kt parses too, so both apps must agree. Each case is an input file next to <name>.expected.json, and
// adding one needs no code here. They're read from the source tree, so they never ship in the app.

private let fixturesRoot = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../fixtures").standardized
private let now: Int64 = 1_730_980_800_000 // 2024-11-07T12:00:00Z: the "now" account cases are parsed at

/// (input, expected) for each case in a fixtures folder. An empty folder or a case without its expected file fails.
private func cases(_ dir: String) -> [(input: URL, expected: URL)] {
    let folder = fixturesRoot.appending(path: dir)
    // Regular, visible files only, like the Android side (Gradle skips .DS_Store and friends): Finder leaves .DS_Store.
    let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey],
                                                               options: .skipsHiddenFiles)) ?? []
    let inputs = files
        .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
        .filter { !$0.lastPathComponent.hasSuffix(".expected.json") }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
    if inputs.isEmpty { Issue.record("no cases in \(folder.path)") }
    return inputs.compactMap { input in
        let expected = folder.appending(path: "\(input.lastPathComponent.prefix { $0 != "." }).expected.json")
        guard FileManager.default.fileExists(atPath: expected.path) else {
            Issue.record("\(input.lastPathComponent) has no \(expected.lastPathComponent)")
            return nil
        }
        return (input, expected)
    }
}

private func decode<T: Decodable>(_ type: T.Type, _ url: URL) throws -> T {
    try JSONDecoder().decode(T.self, from: Data(contentsOf: url))
}

private struct ExpectedAccount: Decodable {
    let status: String?
    let expiresAt: Int64?
    let maxConnections: Int?
    let activeConnections: Int?
    let formats: [String]?
    let error: String?
}

private struct ExpectedCategory: Decodable {
    let id: String
    let name: String
}

private struct ExpectedChannel: Decodable {
    let id: Int
    let name: String
    let num: Int
    let icon: String?
    let epgId: String?
    let categoryId: String?
}

@Test func accountFixtures() throws {
    for c in cases("xtream/account") {
        let want = try decode(ExpectedAccount.self, c.expected)
        let name = c.input.lastPathComponent
        do {
            let info = try parseAccountInfo(Data(contentsOf: c.input), nowMs: now)
            #expect(want.error == nil, "\(name) parsed, but should fail with \(want.error ?? "")")
            #expect(info.status == want.status, "\(name)")
            #expect(info.expiresAt == want.expiresAt, "\(name)")
            #expect(info.maxConnections == want.maxConnections, "\(name)")
            #expect(info.activeConnections == want.activeConnections, "\(name)")
            #expect(info.formats == want.formats, "\(name)")
        } catch let e as XtreamError {
            #expect(e.message == want.error, "\(name)")
        }
    }
}

@Test func categoryFixtures() throws {
    for c in cases("xtream/categories") {
        let want = try decode([ExpectedCategory].self, c.expected).map { Category(id: $0.id, name: $0.name) }
        #expect(parseCategories(try Data(contentsOf: c.input)) == want, "\(c.input.lastPathComponent)")
    }
}

@Test func channelFixtures() throws {
    for c in cases("xtream/channels") {
        let want = try decode([ExpectedChannel].self, c.expected).map {
            Channel(id: $0.id, name: $0.name, num: $0.num, icon: $0.icon, epgId: $0.epgId, categoryId: $0.categoryId)
        }
        #expect(parseChannels(try Data(contentsOf: c.input)) == want, "\(c.input.lastPathComponent)")
    }
}

// MARK: text tables and guides

/// The rows of a table in fixtures/text: strings in, strings (or times) out. An empty table fails.
private func table<Row: Decodable>(_ name: String, _ type: Row.Type) throws -> [Row] {
    let rows = try decode([Row].self, fixturesRoot.appending(path: "text/\(name)"))
    if rows.isEmpty { Issue.record("no rows in \(name)") }
    return rows
}

private struct TextRow: Decodable {
    let input: String
    let out: String
    enum CodingKeys: String, CodingKey { case input = "in", out }
}

private struct TimeRow: Decodable {
    let input: String
    let out: Int64?
    enum CodingKeys: String, CodingKey { case input = "in", out }
}

private struct CredentialRow: Decodable {
    let server: String
    let username: String
    let password: String
    let channelId: Int
    let stream: String
    let xmltv: String
}

@Test func textTableFixtures() throws {
    for r in try table("normalize-server.json", TextRow.self) {
        #expect(normalizeServer(r.input) == r.out, "normalizeServer(\(r.input))")
    }
    for r in try table("credential-urls.json", CredentialRow.self) {
        let x = Xtream(account: Account(server: r.server, username: r.username, password: r.password), session: .shared)
        let ch = Channel(id: r.channelId, name: "", num: 0, icon: nil, epgId: nil, categoryId: nil)
        #expect(x.streamURL(ch).absoluteString == r.stream, "stream URL")
        #expect(x.xmltvURL().absoluteString == r.xmltv, "guide URL")
    }
    for r in try table("xmltv-time.json", TimeRow.self) {
        #expect(parseXmltvTime(r.input) == r.out, "parseXmltvTime(\(r.input))")
    }
    for r in try table("escape-like.json", TextRow.self) {
        #expect(escapeLike(r.input) == r.out, "escapeLike(\(r.input))")
    }
}

private struct ExpectedGuide: Decodable {
    let epgIds: [String]
    let from: Int64
    let to: Int64
    let programmes: [ExpectedProgramme]
}

private struct ExpectedProgramme: Decodable {
    let epgId: String
    let start: Int64
    let end: Int64
    let title: String
    let description: String
}

@Test func xmltvFixtures() throws {
    for c in cases("xmltv") {
        let want = try decode(ExpectedGuide.self, c.expected)
        var out: [Programme] = []
        // As the app reads a guide: gunzip if needed, declare the HTML entities, then parse.
        try parseXmltv(prepareXmltv(try gunzipIfNeeded(Data(contentsOf: c.input))), epgIds: Set(want.epgIds), from: want.from, to: want.to) {
            out.append($0)
        }
        let programmes = want.programmes.map {
            Programme(epgId: $0.epgId, start: $0.start, end: $0.end, title: $0.title, description: $0.description)
        }
        #expect(out == programmes, "\(c.input.lastPathComponent)")
    }
}

