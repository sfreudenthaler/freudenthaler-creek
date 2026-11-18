import SwiftUI

/// Port of PlayerScreen.kt. Full-screen player. Up/Down zaps through [zapList] and wraps around. The banner shows on
/// start, on zap and on Select/Left/Right. Hold Select or press Play/Pause for Favorite, Picture-in-picture
/// ([onPip] with the current channel) and Add to multi-view ([onMulti]). Back calls [onBack].
/// Every played channel goes into recents.
struct PlayerScreen: View {
    let app: AppModel
    let zapList: [Channel]
    let onBack: () -> Void
    let onPip: (Channel) -> Void
    let onMulti: (Channel) -> Void

    @State private var player = LivePlayer()
    @State private var index: Int
    @State private var bannerTick = 0
    @State private var bannerVisible = true
    @State private var menu = false

    init(app: AppModel, zapList: [Channel], startIndex: Int,
         onBack: @escaping () -> Void, onPip: @escaping (Channel) -> Void, onMulti: @escaping (Channel) -> Void) {
        self.app = app
        self.zapList = zapList
        self.onBack = onBack
        self.onPip = onPip
        self.onMulti = onMulti
        _index = State(initialValue: startIndex)
    }

    private var ch: Channel { zapList[index] }

    var body: some View {
        ZStack {
            VideoSurface(player: player)
            if let error = player.error {
                VStack(spacing: 12) {
                    Text(error).font(Theme.title3)
                    Text("Press Select to retry").font(Theme.callout)
                }
                .padding(48)
                .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 24))
            }
            if bannerVisible {
                Banner(app: app, ch: ch).id(ch.id).frame(maxHeight: .infinity, alignment: .bottom)
            }
            // Above the video: the focus engine won't focus a view another UIKit view covers.
            RemoteInput(enabled: !menu, onClick: { _, right in key(right ? .menu : .select) }, onKey: key)
            if menu {
                ActionMenu(
                    title: ch.name,
                    actions: [
                        MenuAction(label: app.store.favorites.contains(ch.id) ? "Remove favorite" : "Add favorite") {
                            app.store.toggleFavorite(ch.id)
                        },
                        MenuAction(label: "Picture-in-picture") { player.stop(); onPip(ch) },
                        MenuAction(label: "Add to multi-view") { player.stop(); onMulti(ch) },
                    ],
                    onDismiss: { menu = false }
                )
            }
        }
        .background(.black)
        .ignoresSafeArea()
        .onExitCommand(perform: menu ? nil : { player.stop(); onBack() })
        .task(id: index) {
            play()
            app.store.addRecent(ch.id)
            bannerTick += 1
        }
        .task(id: bannerTick) {
            bannerVisible = true
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { bannerVisible = false }
        }
        .onDisappear { player.stop() }
    }

    private func play() {
        if let x = app.xtream { player.play(x, ch) }
    }

    private func key(_ k: RemoteKey) {
        let n = zapList.count
        switch k {
        // Down = next in the list, matching the guide's top-to-bottom order.
        case .down: index = (index + 1) % n
        case .up: index = (index - 1 + n) % n
        case .select: if player.error != nil { play() } else { bannerTick += 1 }
        case .left, .right: bannerTick += 1
        case .menu: menu = true
        }
    }
}

private struct Banner: View {
    let app: AppModel
    let ch: Channel
    /// nil while loading; queried each time the banner shows, so "now" stays fresh.
    @State private var progs: [Programme]?

    var body: some View {
        let now = nowMs()
        let current = progs?.first { $0.start <= now && now < $0.end }
        let next = progs?.first { $0.start >= (current?.end ?? now) }
        HStack(spacing: 40) {
            Text("\(ch.num)").font(Theme.title)
            Logo(url: ch.icon, session: app.session).frame(width: 192, height: 128)
            VStack(alignment: .leading, spacing: 10) {
                Text(ch.name).font(Theme.title2).lineLimit(1).accessibilityIdentifier("bannerName")
                if progs != nil {
                    if current == nil && next == nil {
                        Text("No guide information").font(Theme.callout)
                    }
                    if let p = current {
                        Text("\(hhmm(p.start))–\(hhmm(p.end))  \(p.title)").font(Theme.title3).lineLimit(1)
                        let f = Double(now - p.start) / Double(max(p.end - p.start, 1))
                        ZStack(alignment: .leading) {
                            Capsule().fill(.white.opacity(0.3))
                            Capsule().fill(.white).frame(width: 720 * min(max(f, 0), 1))
                        }
                        .frame(width: 720, height: 8)
                    }
                    if let p = next {
                        Text("Next  \(hhmm(p.start))–\(hhmm(p.end))  \(p.title)")
                            .font(Theme.callout).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 96)
        .padding(.top, 128)
        .padding(.bottom, 64)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.9)], startPoint: .top, endPoint: .bottom))
        .task(id: "\(ch.id)|\(app.epgVersion)") {
            guard let id = ch.epgId else { progs = []; return }
            let epg = app.epg
            let now = nowMs()
            progs = await Task.detached { epg.programmes([id], from: now, to: now + 12 * AppModel.hour)[id] ?? [] }.value
        }
    }
}
