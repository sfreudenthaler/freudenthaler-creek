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
    let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
    let inputs = files.filter { !$0.lastPathComponent.hasSuffix(".expected.json") }.sorted { $0.lastPathComponent < $1.lastPathComponent }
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
