import SwiftUI

// Port of MainActivity.kt: navigation stack, startup load and EPG refresh.

@main
struct BonairTVApp: App {
    @State private var app: AppModel
    #if os(macOS)
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @AppStorage("keepOnTop") private var keepOnTop = false // #10, shared with RootView's title-bar pin
    @AppStorage("hideTitleBar") private var hideTitleBar = true // on until the user turns it off: it looks better
    #endif

    init() {
        // ponytail: test hook. UI tests start from a signed-out app with no guide.
        let reset = ProcessInfo.processInfo.arguments.contains("-resetForUITests")
        if reset, let id = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: id) }
        let app = AppModel()
        if reset { app.signOut() }
        _app = State(initialValue: app)
    }

    var body: some Scene {
        #if os(macOS)
        // One window: a second would play its own streams against the account's limit.
        Window("BonairTV", id: "main") {
            TVCanvas { RootView(app: app) }
                .background(MacWindow(keepOnTop: keepOnTop, hideTitleBar: hideTitleBar))
                .ignoresSafeArea() // under a hidden title bar, the picture fills the window
                .frame(minWidth: 480, minHeight: 270) // a quarter of 1080p: small enough for a corner of a 14" MacBook
                .windowToolbarFullScreenVisibility(.onHover)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 1280, height: 720)
        .windowResizability(.contentMinSize)
        .commands {
            // In place of Hide Toolbar and Customize Toolbar: hiding the toolbar alone leaves the title bar.
            CommandGroup(replacing: .toolbar) {
                Toggle("Keep on Top", isOn: $keepOnTop).keyboardShortcut("t", modifiers: [.command, .shift])
                Toggle("Hide Title Bar", isOn: $hideTitleBar).keyboardShortcut("t", modifiers: [.command, .option])
            }
        }
        #else
        WindowGroup {
            RootView(app: app).preferredColorScheme(.dark)
        }
        #endif
    }
}

enum Screen: Equatable {
    case login
    case guide
    case player(zapList: [Channel], index: Int)
    case multi
    case pick(tile: Int)
    case settings
}

/// Guide position (category, row, time) that survives a trip to the player and back.
@Observable
final class GuideState {
    var catKey = "all"
    var row = 0
    var focusTime: Int64 = nowMs()
    var windowStart: Int64 = 0
    var query = ""
}

struct RootView: View {
    let app: AppModel
    @State private var stack: [Screen]
    @State private var loading: Bool // true from the first frame, so the guide never flashes empty
    @State private var loadError: String?
    @State private var loadRetryable = false
    @State private var guide = GuideState()
    @State private var pick = GuideState()
    @Environment(\.scenePhase) private var phase
    #if os(macOS)
    @AppStorage("keepOnTop") private var keepOnTop = false
    #endif

    init(app: AppModel) {
        self.app = app
        _stack = State(initialValue: [app.signedIn ? .guide : .login])
        _loading = State(initialValue: app.signedIn)
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            screen
        }
        .task { if app.signedIn { load() } }
        #if os(macOS)
        .toolbar {
            // ‹ Back in the title bar, outside the TV layout, for the trackpad. It does what Esc does: cancelOperation
            // goes up the responder chain to the screen's onExitCommand. Always there, so the title bar never jumps.
            ToolbarItem(placement: .navigation) {
                Button {
                    NSApp.sendAction(#selector(NSResponder.cancelOperation(_:)), to: nil, from: nil)
                } label: {
                    Label("Back", systemImage: "chevron.left")
                }
                .buttonStyle(.automatic)
                .font(.body)
                .opacity(stack.count > 1 ? 1 : 0)
                .disabled(stack.count <= 1)
            }
            // Keep on Top (#10), also in the View menu as ⇧⌘T: a pin for the trackpad.
            ToolbarItem(placement: .primaryAction) {
                Toggle(isOn: $keepOnTop) {
                    Label("Keep on Top", systemImage: keepOnTop ? "pin.fill" : "pin")
                }
                .toggleStyle(.button)
                .buttonStyle(.automatic)
                .font(.body)
                .help("Keep on Top (⇧⌘T)")
            }
        }
        #endif
        .onChange(of: phase) { _, p in
            // tvOS resumes the app rather than relaunching it, so check the guide's age on every return.
            // refreshEpg's 12-hour rule decides whether to download.
            if p == .active, app.signedIn, !loading { Task { await app.refreshEpg() } }
        }
    }

    @ViewBuilder private var screen: some View {
        switch stack.last ?? .login {
        case .login:
            LoginScreen(app: app, onSignedIn: { reset(.guide); load() })

        case .guide:
            if loading {
                Loading()
            } else if let loadError {
                LoadError(store: app.store, message: loadError, retryable: loadRetryable, onRetry: load,
                          onSettings: { push(.settings) })
            } else {
                GuideScreen(
                    app: app, state: guide,
                    onPlay: { list, i in push(.player(zapList: list, index: i)) },
                    onMulti: { push(.multi) },
                    onSettings: { push(.settings) }
                )
            }

        case .pick(let tile):
            GuideScreen(
                app: app, state: pick,
                onPlay: { _, _ in }, onMulti: {}, onSettings: {},
                pickMode: true,
                onPick: { app.tiles[tile] = $0; pop() },
                onBack: pop
            )
            .id("pick") // its own view identity, so focus and scroll state don't leak from the guide

        case .player(let list, let i):
            PlayerScreen(
                app: app, zapList: list, startIndex: i,
                onBack: pop,
                onPip: { ch in app.startPip(ch); playerToMulti(); push(.pick(tile: 1)) },
                onMulti: { ch in app.addToMulti(ch); playerToMulti() }
            )
            .id(stack.count) // fresh player state per push

        case .multi:
            MultiViewScreen(
                app: app,
                onPick: { push(.pick(tile: $0)) },
                onFullscreen: { ch in
                    if let i = app.channels.firstIndex(of: ch) {
                        push(.player(zapList: app.channels, index: i))
                    } else {
                        push(.player(zapList: [ch], index: 0))
                    }
                },
                onBack: pop
            )

        case .settings:
            SettingsScreen(app: app, onBack: pop, onSignedOut: {
                guide = GuideState()
                pick = GuideState()
                loadError = nil
                reset(.login)
            })
        }
    }

    private func load() {
        loading = true
        loadError = nil
        Task {
            do {
                try await app.load()
            } catch is CancellationError {
                return
            } catch {
                loadError = error.localizedDescription
                loadRetryable = (error as? XtreamError)?.retryable ?? false
                loading = false
                return
            }
            loading = false
            await app.refreshEpg()
        }
    }

    private func push(_ s: Screen) { stack.append(s) }
    private func pop() { if stack.count > 1 { stack.removeLast() } }
    private func reset(_ s: Screen) { stack = [s] }

    /// Player -> Multi. If the player was opened from multi-view, go back to it instead of stacking a second one.
    private func playerToMulti() {
        stack.removeLast()
        if stack.last != .multi { stack.append(.multi) }
    }
}

private struct Loading: View {
    var body: some View {
        VStack(spacing: 32) {
            ProgressView()
            Text("Loading channels…").font(Theme.title3)
        }
    }
}

/// Gentle on a panel that's already struggling; the user can still press Retry any time.
private let autoRetrySeconds = 30

private struct LoadError: View {
    let store: Store
    let message: String
    let retryable: Bool
    let onRetry: () -> Void
    let onSettings: () -> Void
    @FocusState private var retryFocused: Bool
    @State private var left = autoRetrySeconds

    private var counting: Bool { retryable && store.autoRetry }

    var body: some View {
        VStack(spacing: 28) {
            Text("Couldn't load channels").font(Theme.title2)
            Text(message).font(Theme.title3).foregroundStyle(Theme.error).multilineTextAlignment(.center).frame(maxWidth: 1280)
            Text(counting ? "Retrying in \(left) s" : "Press OK to retry").font(Theme.callout).foregroundStyle(Theme.onSurfaceVariant)
            // Settings is the way out for TLS or account problems (certificate toggle, sign out).
            HStack(spacing: 32) {
                Button("Retry", action: onRetry)
                    .macFocusable()
                    .focused($retryFocused)
                #if os(macOS)
                    .keyboardShortcut(.defaultAction) // "Press OK to retry": Return
                #endif
                // Only 5xx: the server is struggling and may recover. Retrying a wrong password just repeats the error.
                if retryable {
                    Button(store.autoRetry ? "Auto-retry: On" : "Auto-retry: Off") { store.autoRetry.toggle() }
                        .macFocusable()
                }
                Button("Settings", action: onSettings).macFocusable()
            }
        }
        .padding(96)
        .defaultFocus($retryFocused, true)
        // Retry shows the spinner, so a failed retry builds this screen afresh and the countdown starts over.
        .task(id: counting) {
            left = autoRetrySeconds
            guard counting else { return }
            while left > 0 {
                do { try await Task.sleep(for: .seconds(1)) } catch { return } // toggled off or screen left
                left -= 1
            }
            onRetry()
        }
    }
}
