import AVFoundation
import SwiftUI

// Port of Players.kt: one live AVPlayer with recovery, and the surface it draws on.

/// What to do after a playback failure. The first failure after play() reloads at once (Fire TV's one-shot
/// HLS→TS fallback); then up to 5 retries with 2–16 s backoff; then give up and show an error.
/// A busy server (503) first gets up to 20 quick retries: an overloaded panel turns away most requests, not all, so
/// waiting longer doesn't help (seen 2026-12-22: about 1 in 6 got through).
nonisolated struct RetryPolicy: Equatable {
    enum Action: Equatable {
        case reloadNow
        case retry(after: TimeInterval)
        case giveUp
    }

    private var retries = 0
    private var busyRetries = 0
    private var reloaded = false

    mutating func onError(busy: Bool = false) -> Action {
        if busy, busyRetries < 20 {
            busyRetries += 1
            return .retry(after: 0.5)
        }
        if !reloaded {
            reloaded = true
            return .reloadNow
        }
        guard retries < 5 else { return .giveUp }
        defer { retries += 1 }
        return .retry(after: min(2 * pow(2, Double(retries)), 16))
    }

    /// Playback recovered: the backoff starts over.
    mutating func onReady() {
        retries = 0
        busyRetries = 0
    }

    mutating func reset() {
        onReady()
        reloaded = false
    }
}

/// Whether a playback error is an HTTP 503. AVFoundation reports every 5xx as -1008; only the underlying CoreMedia error
/// (undocumented, probed 2026-12-22) says which one it was.
nonisolated func isServerBusy(_ error: Error?) -> Bool {
    var e = error as NSError?
    while let x = e {
        if x.domain == "CoreMediaErrorDomain", x.code == -16849 { return true }
        e = x.userInfo[NSUnderlyingErrorKey] as? NSError
    }
    return false
}

/// Counts consecutive seconds spent waiting for data; fires once after more than 15 (a live stream can stall without
/// ever failing), then starts over. Progress resets it.
nonisolated struct StallWatch {
    private var waited = 0

    mutating func tick(waiting: Bool) -> Bool {
        waited = waiting ? waited + 1 : 0
        guard waited > 15 else { return false }
        waited = 0
        return true
    }
}

/// One live HLS stream. Sends BonairTV's user agent, recovers from failures and stalls, and drops its stream
/// completely on stop()/background() so it never holds one of the account's connections off screen.
@Observable
final class LivePlayer {
    /// Created on first use: SwiftUI may build and discard LivePlayers when it re-creates a view's @State.
    @ObservationIgnored private(set) lazy var player: AVPlayer = {
        let p = AVPlayer()
        p.preventsDisplaySleepDuringVideoPlayback = true
        return p
    }()

    /// A user-facing error once retries are exhausted, or nil while OK.
    private(set) var error: String?

    var muted: Bool {
        get { player.isMuted }
        set { player.isMuted = newValue }
    }

    /// Caps video at 720p and 3 Mbps. Used for multi-view tiles that aren't focused.
    var capped = false {
        didSet { applyCap() }
    }

    @ObservationIgnored private(set) var policy = RetryPolicy()
    /// The item whose failure was last counted: AVFoundation can report one failure twice (status + notification).
    @ObservationIgnored private weak var lastFailed: AVPlayerItem?
    @ObservationIgnored private var url: URL?
    /// play() was called and stop()/background() hasn't been, i.e. this player is meant to be streaming.
    @ObservationIgnored private var playing = false
    @ObservationIgnored private var backgrounded = false
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var watchdog: Task<Void, Never>?
    @ObservationIgnored private var statusObservation: NSKeyValueObservation?
    @ObservationIgnored private var failObserver: NSObjectProtocol?

    func play(_ xtream: Xtream, _ channel: Channel) {
        retryTask?.cancel()
        error = nil
        policy.reset()
        playing = true
        backgrounded = false
        url = xtream.streamURL(channel)
        load()
    }

    func stop() {
        retryTask?.cancel()
        error = nil
        playing = false
        backgrounded = false
        unload()
    }

    /// The app left the screen (TV button, another app): drop the stream and its connection. resume() brings it back.
    func background() {
        guard playing else { return }
        retryTask?.cancel()
        unload()
        playing = false
        backgrounded = true
    }

    /// Back on screen after background(): rejoin the same stream at the live edge.
    func resume() {
        guard backgrounded else { return }
        backgrounded = false
        playing = true
        policy.onReady()
        load()
    }

    private func load() {
        guard let url else { return }
        // No preferredForwardBufferDuration, not even for multi-view tiles: with 5 s, streams whose video starts ~2 s after
        // their audio filled the buffer and never started (seen 2026-12-22).
        let item = AVPlayerItem(asset: AVURLAsset(url: url, options: [AVURLAssetHTTPUserAgentKey: Http.userAgent]))
        watch(item)
        player.replaceCurrentItem(with: item)
        applyCap()
        player.play()
    }

    private func unload() {
        statusObservation = nil
        if let failObserver { NotificationCenter.default.removeObserver(failObserver) }
        failObserver = nil
        watchdog?.cancel()
        player.replaceCurrentItem(with: nil)
    }

    private func applyCap() {
        guard let item = player.currentItem else { return }
        item.preferredMaximumResolution = capped ? CGSize(width: 1280, height: 720) : .zero
        item.preferredPeakBitRate = capped ? 3_000_000 : 0
    }

    private func watch(_ item: AVPlayerItem) {
        statusObservation = item.observe(\.status) { [weak self] item, _ in
            Task { @MainActor in self?.statusChanged(item) }
        }
        if let failObserver { NotificationCenter.default.removeObserver(failObserver) }
        failObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak self] note in
            let failedItem = note.object as? AVPlayerItem
            let e = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? NSError
            let code = e?.code ?? 0
            let busy = isServerBusy(e)
            MainActor.assumeIsolated { self?.failed(failedItem, code: code, busy: busy) }
        }
        // Review Focus 5: a live stream can stall without ever failing. Waiting over 15 s counts as an error.
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            var watch = StallWatch()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                if watch.tick(waiting: self.player.timeControlStatus == .waitingToPlayAtSpecifiedRate) {
                    self.failed(self.player.currentItem, code: -1)
                }
            }
        }
    }

    private func statusChanged(_ item: AVPlayerItem) {
        guard item === player.currentItem else { return }
        switch item.status {
        case .readyToPlay: policy.onReady()
        case .failed: failed(item, code: (item.error as NSError?)?.code ?? 0, busy: isServerBusy(item.error))
        default: break
        }
    }

    /// Counts a failure of [item] once, and only while it's the current item.
    func failed(_ item: AVPlayerItem?, code: Int, busy: Bool = false) {
        guard playing, let item, item === player.currentItem, item !== lastFailed else { return }
        lastFailed = item
        watchdog?.cancel() // a failed item that still reports "waiting" mustn't count again
        switch policy.onError(busy: busy) {
        case .reloadNow:
            load()
        case .retry(let seconds):
            retryTask?.cancel()
            retryTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(seconds))
                guard let self, !Task.isCancelled, self.playing else { return }
                self.load()
            }
        case .giveUp:
            unload()
            // Never the error's description: it can carry the URL, which has the credentials in it.
            error = "Stream unavailable (\(code))"
        }
    }
}

nonisolated enum PauseReason: Hashable { case sleep, locked, screensaver }

nonisolated enum PauseChange { case stop, resume }

/// Why the Mac's streams are paused: sleep, the lock screen or the screensaver. Streams stop when the first reason
/// starts and resume only when the last one ends, so waking at the lock screen stays silent until unlock.
nonisolated struct PauseReasons {
    private var active = Set<PauseReason>()

    mutating func set(_ r: PauseReason, _ on: Bool) -> PauseChange? {
        let wasPaused = !active.isEmpty
        if on { active.insert(r) } else { active.remove(r) }
        if !wasPaused && !active.isEmpty { return .stop }
        if wasPaused && active.isEmpty { return .resume }
        return nil
    }
}

/// Full-bleed video for a LivePlayer, aspect-fit, no system controls. Like Fire TV's VideoSurface it is the one
/// place every playing stream passes through, so it handles the app going to the background.
struct VideoSurface: View {
    let player: LivePlayer
    @Environment(\.scenePhase) private var phase

    var body: some View {
        #if os(macOS)
        // On a Mac, minimized, hidden or behind another app keeps playing; sleep, the lock screen and the screensaver
        // stop it (scenePhase means something else here).
        PlayerLayer(player: player.player)
            .onChange(of: MacLifecycle.shared.paused) { _, paused in
                if paused { player.background() } else { player.resume() }
            }
        #else
        PlayerLayer(player: player.player)
            .onChange(of: phase) { _, p in
                if p == .background { player.background() } else if p == .active { player.resume() }
            }
        #endif
    }
}

#if os(tvOS)
private struct PlayerLayer: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerView {
        let v = PlayerView()
        v.backgroundColor = .black
        v.playerLayer.videoGravity = .resizeAspect
        v.playerLayer.player = player
        return v
    }

    func updateUIView(_ v: PlayerView, context: Context) {
        if v.playerLayer.player !== player { v.playerLayer.player = player }
    }
}

final class PlayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}
#else
private struct PlayerLayer: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> PlayerView {
        let v = PlayerView()
        v.playerLayer.videoGravity = .resizeAspect
        v.playerLayer.backgroundColor = NSColor.black.cgColor
        v.playerLayer.player = player
        return v
    }

    func updateNSView(_ v: PlayerView, context: Context) {
        if v.playerLayer.player !== player { v.playerLayer.player = player }
    }
}

final class PlayerView: NSView {
    let playerLayer = AVPlayerLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("unused") }

    override func makeBackingLayer() -> CALayer { playerLayer }
}
#endif
