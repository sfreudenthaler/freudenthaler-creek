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

// An overloaded panel turns away most stream requests with a 503, not all: try again quickly, then back off as usual.
@Test func busyServerRetriesQuicklyThenBacksOff() {
    var p = RetryPolicy()
    for _ in 0..<20 { #expect(p.onError(busy: true) == .retry(after: 0.5)) }
    #expect(p.onError(busy: true) == .reloadNow)
    #expect(p.onError(busy: true) == .retry(after: 2))
    p.onReady()
    #expect(p.onError(busy: true) == .retry(after: 0.5)) // recovered: quick tries again
}

// The codes AVFoundation really gives for a 503 and a 500 (probed 2026-12-22): only the underlying error tells them apart.
@Test func only503IsServerBusy() {
    func error(_ code: Int) -> NSError {
        NSError(domain: NSURLErrorDomain, code: -1008, userInfo: [
            NSUnderlyingErrorKey: NSError(domain: "CoreMediaErrorDomain", code: code),
        ])
    }
    #expect(isServerBusy(error(-16849)))
    #expect(!isServerBusy(error(-16847)))
    #expect(!isServerBusy(nil))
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

// Review fix: a replaced item's late failure, or one item failing twice (status + notification), counts once.
@Test func staleOrRepeatedFailureCountsOnce() {
    let x = Xtream(account: Account(server: "http://localhost:9", username: "u", password: "p"), session: .shared)
    let lp = LivePlayer()
    lp.play(x, Channel(id: 1, name: "One", num: 1, icon: nil, epgId: nil, categoryId: nil))
    let first = lp.player.currentItem
    lp.failed(first, code: 1) // counts: immediate reload onto a new item
    let second = lp.player.currentItem
    #expect(second !== first)
    lp.failed(first, code: 1) // late notification for the replaced item: ignored
    lp.failed(second, code: 1) // counts: backoff retry, the item stays
    lp.failed(second, code: 1) // the same item reporting again: ignored
    var expected = RetryPolicy()
    _ = expected.onError()
    _ = expected.onError()
    #expect(lp.policy == expected)
    lp.stop()
}

// Review Focus 5: the stall watchdog fires after more than 15 straight seconds of waiting, and progress resets it.
@Test func stallWatchFiresAfter15WaitingSeconds() {
    var w = StallWatch()
    var fired = (0..<15).map { _ in w.tick(waiting: true) }
    #expect(fired.allSatisfy { !$0 })
    var f = w.tick(waiting: true)
    #expect(f) // the 16th second
    f = w.tick(waiting: true)
    #expect(!f) // starts over after firing
    for _ in 0..<10 { _ = w.tick(waiting: true) }
    f = w.tick(waiting: false)
    #expect(!f) // progress resets the count
    fired = (0..<15).map { _ in w.tick(waiting: true) }
    #expect(fired.allSatisfy { !$0 })
}
