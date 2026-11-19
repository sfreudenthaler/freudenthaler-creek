import Foundation
import Testing
@testable import BonairTV

// The shared fixtures in /fixtures (see its README): provider responses and guide files that the Android app's
// FixtureTest.kt parses too, so both apps must agree. Each case is an input file next to <name>.expected.json, and
// adding one needs no code here. They're read from the source tree, so they never ship in the app.

private let fixturesRoot = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../fixtures").standardized
private let now: Int64 = 1_730_980_800_000 // 2024-11-07T12:00:00Z: the "now" account cases are parsed at

/// The files in a fixtures folder, sorted.
private func files(_ dir: String) -> [URL] {
    // Regular, visible files only, like the Android side (Gradle skips .DS_Store and friends): Finder leaves .DS_Store.
    let files = (try? FileManager.default.contentsOfDirectory(at: fixturesRoot.appending(path: dir), includingPropertiesForKeys: [.isRegularFileKey],
                                                               options: .skipsHiddenFiles)) ?? []
    return files
        .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
}

/// A case's name: its file name up to the first dot.
private func caseName(_ file: URL) -> String { String(file.lastPathComponent.prefix { $0 != "." }) }

/// (input, expected) for each case in a fixtures folder. An empty folder, or an input or expected file without the other, fails.
private func cases(_ dir: String) -> [(input: URL, expected: URL)] {
    let all = files(dir)
    let isExpected = { (file: URL) in file.lastPathComponent.hasSuffix(".expected.json") }
    let inputs = all.filter { !isExpected($0) }
    let byCase = Dictionary(uniqueKeysWithValues: all.filter(isExpected).map { (caseName($0), $0) })
    if inputs.isEmpty { Issue.record("no cases in \(dir)") }
    for name in Set(byCase.keys).subtracting(inputs.map(caseName)).sorted() {
        Issue.record("\(dir)/\(name).expected.json has no input")
    }
    return inputs.compactMap { input in
        guard let expected = byCase[caseName(input)] else {
            Issue.record("\(input.lastPathComponent) has no \(caseName(input)).expected.json")
            return nil
        }
        return (input, expected)
    }
}

/// Runs `check` on each case in a fixtures folder. Whatever a case throws, a parser error included, is recorded
/// under its file name, and the next case runs.
private func eachCase(_ dir: String, _ check: (_ input: URL, _ expected: URL) throws -> Void) {
    for c in cases(dir) {
        do { try check(c.input, c.expected) } catch { Issue.record(error, "\(c.input.lastPathComponent)") }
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

@Test func accountFixtures() {
    eachCase("xtream/account") { input, expected in
        let want = try decode(ExpectedAccount.self, expected)
        let name = input.lastPathComponent
        let body = try Data(contentsOf: input)
        // An editor's newline would turn this into a "blank body" case, which passes too.
        if name == "rejected-empty.txt" { #expect(body.isEmpty, "\(name) must stay 0 bytes") }
        do {
            let info = try parseAccountInfo(body, nowMs: now)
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

@Test func categoryFixtures() {
    eachCase("xtream/categories") { input, expected in
        let want = try decode([ExpectedCategory].self, expected).map { Category(id: $0.id, name: $0.name) }
        #expect(parseCategories(try Data(contentsOf: input)) == want, "\(input.lastPathComponent)")
    }
}

@Test func channelFixtures() {
    eachCase("xtream/channels") { input, expected in
        let want = try decode([ExpectedChannel].self, expected).map {
            Channel(id: $0.id, name: $0.name, num: $0.num, icon: $0.icon, epgId: $0.epgId, categoryId: $0.categoryId)
        }
        #expect(parseChannels(try Data(contentsOf: input)) == want, "\(input.lastPathComponent)")
    }
}

// MARK: text tables and guides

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

@Test func textTableFixtures() {
    var read: Set<String> = []
    /// The rows of a table in fixtures/text: strings in, strings (or times) out. An empty or unreadable table fails.
    func table<Row: Decodable>(_ name: String, _ type: Row.Type) -> [Row] {
        read.insert(name)
        do {
            let rows = try decode([Row].self, fixturesRoot.appending(path: "text/\(name)"))
            if rows.isEmpty { Issue.record("no rows in \(name)") }
            return rows
        } catch {
            Issue.record(error, "\(name)")
            return []
        }
    }

    for r in table("normalize-server.json", TextRow.self) {
        #expect(normalizeServer(r.input) == r.out, "normalizeServer(\(r.input))")
    }
    for r in table("credential-urls.json", CredentialRow.self) {
        let x = Xtream(account: Account(server: r.server, username: r.username, password: r.password), session: .shared)
        let ch = Channel(id: r.channelId, name: "", num: 0, icon: nil, epgId: nil, categoryId: nil)
        #expect(x.streamURL(ch).absoluteString == r.stream, "stream URL")
        #expect(x.xmltvURL().absoluteString == r.xmltv, "guide URL")
    }
    for r in table("xmltv-time.json", TimeRow.self) {
        #expect(parseXmltvTime(r.input) == r.out, "parseXmltvTime(\(r.input))")
    }
    for r in table("escape-like.json", TextRow.self) {
        #expect(escapeLike(r.input) == r.out, "escapeLike(\(r.input))")
    }
    let unread = Set(files("text").map(\.lastPathComponent)).subtracting(read)
    #expect(unread.isEmpty, "tables in fixtures/text that no test reads: \(unread.sorted())")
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

@Test func xmltvFixtures() {
    eachCase("xmltv") { input, expected in
        let want = try decode(ExpectedGuide.self, expected)
        var out: [Programme] = []
        // As the app reads a guide: gunzip if needed, declare the HTML entities, then parse.
        try parseXmltv(prepareXmltv(try gunzipIfNeeded(Data(contentsOf: input))), epgIds: Set(want.epgIds), from: want.from, to: want.to) {
            out.append($0)
        }
        let programmes = want.programmes.map {
            Programme(epgId: $0.epgId, start: $0.start, end: $0.end, title: $0.title, description: $0.description)
        }
        #expect(out == programmes, "\(input.lastPathComponent)")
    }
}

