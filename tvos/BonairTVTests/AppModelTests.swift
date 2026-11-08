import Foundation
import Testing
@testable import BonairTV

private func model() -> AppModel {
    let suite = UUID().uuidString
    return AppModel(
        store: Store(defaults: UserDefaults(suiteName: suite)!, keychainService: "test.\(suite)"),
        epg: Epg(path: FileManager.default.temporaryDirectory.appendingPathComponent("\(suite).sqlite"))
    )
}

private func ch(_ id: Int) -> Channel { Channel(id: id, name: "C\(id)", num: id, icon: nil, epgId: nil, categoryId: nil) }

private func info(max: Int, formats: [String] = []) -> AccountInfo {
    AccountInfo(status: "Active", expiresAt: nil, maxConnections: max, activeConnections: 0, formats: formats)
}

@Test func addToMultiFillsFirstEmptyPlayableElseLast() {
    let app = model()
    app.info = info(max: 2)
    app.layout = .pip
    app.addToMulti(ch(1))
    app.addToMulti(ch(2))
    app.addToMulti(ch(3))
    #expect(app.tiles == [ch(1), ch(3), nil, nil])
    #expect(app.multiFocus == 1)
    #expect(app.layout == .quad)
}

@Test func maxTilesClamped() {
    let app = model()
    #expect(app.maxTiles() == 1)
    app.info = info(max: 9)
    #expect(app.maxTiles() == 4)
    app.info = info(max: 0)
    #expect(app.maxTiles() == 1)
}

@Test func hlsAllowed() {
    let app = model()
    #expect(app.hlsAllowed) // panel didn't say
    app.info = info(max: 1, formats: ["m3u8", "ts"])
    #expect(app.hlsAllowed)
    app.info = info(max: 1, formats: ["ts"])
    #expect(!app.hlsAllowed)
}

@Test func startPip() {
    let app = model()
    app.multiFocus = 3
    app.startPip(ch(5))
    #expect(app.tiles[0] == ch(5))
    #expect(app.layout == .pip)
    #expect(app.multiFocus == 0)
}

@Test func signOutClearsEverything() {
    let app = model()
    app.store.account = Account(server: "https://host.tv", username: "u", password: "p")
    app.channels = [ch(1)]
    app.tiles[0] = ch(1)
    let version = app.epgVersion
    app.signOut()
    #expect(app.tiles == [nil, nil, nil, nil])
    #expect(app.channels.isEmpty)
    #expect(app.store.account == nil)
    #expect(!app.signedIn)
    #expect(app.epgVersion == version + 1)
}
