import Foundation
import Observation

// Port of App.kt (named AppModel because SwiftUI already has `App`).

enum MultiLayout { case quad, pip }

/// App-wide state plus the glue between data and UI. One instance, owned by BonairTVApp.
/// ponytail: no DI framework or view models; this class is the single source of truth.
@Observable
final class AppModel {
    nonisolated static let hour: Int64 = 3_600_000

    let store: Store
    @ObservationIgnored let epg: Epg

    private(set) var session: URLSession
    private(set) var xtream: Xtream?

    var info: AccountInfo?
    var categories: [Category] = []
    var channels: [Channel] = []

    var epgRefreshing = false
    var epgError: String?
    /// Bumped after each EPG refresh or offset change, so screens know to re-query.
    var epgVersion = 0

    var layout: MultiLayout = .quad
    /// Multi-view slots. In PIP, [0] is main and [1] is the inset.
    var tiles: [Channel?] = [nil, nil, nil, nil]
    /// Focused multi-view tile. Kept here so it survives a trip to the picker or full screen.
    var multiFocus = 0

    init(store: Store = Store(), epg: Epg = Epg(path: AppModel.epgPath)) {
        self.store = store
        self.epg = epg
        let session = Http.session(insecureTLS: store.insecureTLS)
        self.session = session
        xtream = store.account.map { Xtream(account: $0, session: session) }
        epg.offsetMs = Int64(store.epgOffsetHours) * Self.hour
    }

    /// Caches, because tvOS apps get no other sizeable local storage. tvOS may purge it; the guide just downloads again.
    static var epgPath: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("epg.sqlite")
    }

    var signedIn: Bool { xtream != nil }

    /// How many tiles may play at once. The rest of the quad shows "Connection limit".
    func maxTiles() -> Int { min(max(info?.maxConnections ?? 1, 1), 4) }

    /// Apple's player only plays HLS. A panel that lists formats without m3u8 can't work here.
    var hlsAllowed: Bool {
        let formats = info?.formats ?? []
        return formats.isEmpty || formats.contains("m3u8")
    }

    func setInsecureTLS(_ on: Bool) {
        store.insecureTLS = on
        session.finishTasksAndInvalidate()
        let session = Http.session(insecureTLS: on)
        self.session = session
        xtream = store.account.map { Xtream(account: $0, session: session) }
    }

    func setEpgOffset(_ hours: Int) {
        store.epgOffsetHours = hours
        epg.offsetMs = Int64(store.epgOffsetHours) * Self.hour
        epgVersion += 1
    }

    /// Validates with the server, then saves. Throws XtreamError with a message safe to show the user.
    func signIn(_ account: Account) async throws {
        let x = Xtream(account: account, session: session)
        info = try await x.login()
        store.account = account
        xtream = x
    }

    /// Loads account info, categories and channels. Throws XtreamError on failure.
    func load() async throws {
        guard let x = xtream else { return }
        info = try await x.login()
        if !hlsAllowed { throw XtreamError("This account doesn't allow HLS streams, which Apple TV needs") }
        let cats = try await x.categories()
        let chans = try await x.channels()
        categories = cats
        channels = chans
    }

    /// Refreshes the EPG when it's older than 12h, or when [force] is set. Failures land in [epgError].
    func refreshEpg(force: Bool = false) async {
        guard let x = xtream, !epgRefreshing else { return }
        if !force && nowMs() - epg.lastRefresh() < 12 * Self.hour { return }
        epgRefreshing = true
        defer { epgRefreshing = false }
        do {
            try await epg.refresh(url: x.xmltvURL(), session: session, epgIds: Set(channels.compactMap(\.epgId)))
            epgError = nil
            epgVersion += 1
        } catch is CancellationError {
        } catch {
            epgError = error.localizedDescription
        }
    }

    func signOut() {
        store.account = nil
        xtream = nil
        info = nil
        categories = []
        channels = []
        tiles = [nil, nil, nil, nil]
        epg.clear()
        epgVersion += 1
    }

    /// Puts [channel] in the first empty playable tile (or the last playable one), and switches to quad.
    func addToMulti(_ channel: Channel) {
        layout = .quad
        let n = maxTiles()
        let i = (0..<n).first { tiles[$0] == nil } ?? (n - 1)
        tiles[i] = channel
        multiFocus = i
    }

    /// Starts PiP with [main] full screen. The caller then picks the inset into tiles[1].
    func startPip(_ main: Channel) {
        layout = .pip
        tiles[0] = main
        multiFocus = 0
    }
}
