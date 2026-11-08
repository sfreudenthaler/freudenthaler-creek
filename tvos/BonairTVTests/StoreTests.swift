import Foundation
import Testing
@testable import BonairTV

private func freshStore() -> (Store, UserDefaults, String) {
    let suite = UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    let service = "test.\(suite)"
    return (Store(defaults: defaults, keychainService: service), defaults, service)
}

@Test func accountRoundTripKeepsPasswordOutOfDefaults() {
    let (s, defaults, service) = freshStore()
    #expect(s.account == nil)
    let a = Account(server: "https://host.tv", username: "u", password: "s3cret-pass")
    s.account = a
    #expect(Store(defaults: defaults, keychainService: service).account == a)
    #expect(!defaults.dictionaryRepresentation().values.contains { "\($0)".contains("s3cret-pass") })
    s.account = nil
    #expect(Store(defaults: defaults, keychainService: service).account == nil)
}

@Test func recentsMostRecentFirstMax20() {
    let (s, defaults, service) = freshStore()
    for i in 1...25 { s.addRecent(i) }
    s.addRecent(10)
    #expect(s.recents.first == 10)
    #expect(s.recents.count == 20)
    #expect(Set(s.recents).count == 20)
    #expect(Store(defaults: defaults, keychainService: service).recents == s.recents)
}

@Test func favoritesToggleAndPersist() {
    let (s, defaults, service) = freshStore()
    s.toggleFavorite(5)
    s.toggleFavorite(7)
    s.toggleFavorite(5)
    #expect(s.favorites == [7])
    #expect(Store(defaults: defaults, keychainService: service).favorites == [7])
}

@Test func offsetClamped() {
    let (s, defaults, service) = freshStore()
    s.epgOffsetHours = 20
    #expect(s.epgOffsetHours == 12)
    s.epgOffsetHours = -20
    #expect(s.epgOffsetHours == -12)
    #expect(Store(defaults: defaults, keychainService: service).epgOffsetHours == -12)
}
