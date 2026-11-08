import Foundation
import Testing
@testable import BonairTV

// Review Focus 5: failures and long stalls go through the same policy.
@Test func retryPolicySequence() {
    var p = RetryPolicy()
    #expect(p.onError() == .reloadNow) // replaces Fire TV's one-shot TS fallback
    #expect(p.onError() == .retry(after: 2))
    #expect(p.onError() == .retry(after: 4))
    #expect(p.onError() == .retry(after: 8))
    #expect(p.onError() == .retry(after: 16))
    #expect(p.onError() == .retry(after: 16))
    #expect(p.onError() == .giveUp)
}

@Test func readyResetsBackoffNotReload() {
    var p = RetryPolicy()
    #expect(p.onError() == .reloadNow)
    #expect(p.onError() == .retry(after: 2))
    p.onReady()
    #expect(p.onError() == .retry(after: 2)) // no second immediate reload until the next play()
    p.reset()
    #expect(p.onError() == .reloadNow)
}

// Review Focus 4: a backgrounded or stopped player holds no stream, so it doesn't count against the connection limit.
@Test func backgroundReleasesItem() {
    let x = Xtream(account: Account(server: "http://localhost:9", username: "u", password: "p"), session: .shared)
    let ch = Channel(id: 1, name: "One", num: 1, icon: nil, epgId: nil, categoryId: nil)
    let lp = LivePlayer()
    lp.play(x, ch)
    #expect(lp.player.currentItem != nil)
    lp.background()
    #expect(lp.player.currentItem == nil)
    lp.resume()
    #expect(lp.player.currentItem != nil)
    lp.stop()
    #expect(lp.player.currentItem == nil)
    #expect(lp.error == nil)

    let idle = LivePlayer() // never played: background/resume must not start anything
    idle.background()
    idle.resume()
    #expect(idle.player.currentItem == nil)
}
