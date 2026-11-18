import SwiftUI

/// Port of SettingsScreen.kt: account info, EPG offset, invalid certificates, refresh guide, sign out.
/// There's no Stream format row: Apple's player only plays HLS.
struct SettingsScreen: View {
    let app: AppModel
    let onBack: () -> Void
    let onSignedOut: () -> Void

    @State private var confirm = false
    @State private var insecure = false

    var body: some View {
        let info = app.info
        let host = app.xtream.flatMap { URL(string: $0.account.server)?.host } ?? "—"
        let lastRefresh = app.epgVersion >= 0 ? app.epg.lastRefresh() : 0 // re-read whenever the guide changes

        ZStack {
            VStack(alignment: .leading, spacing: 32) {
                Text("Settings").font(Theme.title2)
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        row("Account", info.map {
                            "\($0.status) · expires \($0.expiresAt.map(date) ?? "Never") · " +
                                "\($0.activeConnections)/\($0.maxConnections) connections · \(host)"
                        } ?? "Not loaded") {}

                        row("EPG time offset", "Left/Right to adjust, if guide times are off.",
                            value: "‹  \(app.store.epgOffsetHours > 0 ? "+" : "")\(app.store.epgOffsetHours) h  ›") {}
                            .onMoveCommand { d in
                                let step = d == .left ? -1 : d == .right ? 1 : 0
                                let v = min(max(app.store.epgOffsetHours + step, -12), 12)
                                if step != 0 && v != app.store.epgOffsetHours { app.setEpgOffset(v) }
                            }

                        row("Allow invalid certificates",
                            "Only for servers you trust. Applies to sign-in, guide and logos; video always checks certificates.",
                            value: insecure ? "On" : "Off") {
                            insecure.toggle()
                            app.setInsecureTLS(insecure)
                        }

                        row("Refresh guide now", app.epgRefreshing ? "Refreshing…"
                            : app.epgError.map { "Failed: \($0)" }
                            ?? (lastRefresh > 0 ? "Last refreshed \(dateTime(lastRefresh))" : "Never refreshed")) {
                            // Not tied to this view: the refresh keeps going after leaving Settings.
                            Task { await app.refreshEpg(force: true) }
                        }

                        row("Sign out", "Removes the account and guide from this Apple TV") { confirm = true }
                    }
                    .padding(32)
                }
                .frame(width: 1400)
            }
            .padding(.horizontal, 80)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .disabled(confirm)

            if confirm {
                ActionMenu(
                    title: "Sign out?",
                    actions: [
                        MenuAction(label: "Cancel") {},
                        MenuAction(label: "Sign out") { app.signOut(); onSignedOut() },
                    ],
                    onDismiss: { confirm = false }
                )
            }
        }
        .onAppear { insecure = app.store.insecureTLS }
        .onExitCommand(perform: confirm ? nil : onBack)
    }

    private func row(_ title: String, _ detail: String, value: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 32) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title)
                    Text(detail).font(Theme.callout).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.leading)
                }
                Spacer()
                if let value { Text(value) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private func date(_ ms: Int64) -> String { format(ms, "d MMM yyyy") }
private func dateTime(_ ms: Int64) -> String { format(ms, "d MMM HH:mm") }

private func format(_ ms: Int64, _ pattern: String) -> String {
    let f = DateFormatter()
    f.dateFormat = pattern
    return f.string(from: Date(timeIntervalSince1970: Double(ms) / 1000))
}
