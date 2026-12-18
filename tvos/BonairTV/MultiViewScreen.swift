import SwiftUI

/// The PiP inset's size and its margin from the bottom-right corner of the 1920×1080 screen.
private nonisolated let INSET = CGSize(width: 1920 * 0.3, height: 1920 * 0.3 * 9 / 16)
private nonisolated let INSET_PAD: CGFloat = 32

/// The tile under a click at a point normalized to the screen: quad is 2×2; in PiP the inset is tile 1 and everything
/// else is the main tile.
nonisolated func multiTile(at p: CGPoint, pip: Bool) -> Int {
    guard pip else { return (p.y < 0.5 ? 0 : 2) + (p.x < 0.5 ? 0 : 1) }
    let inset = CGRect(x: 1920 - INSET_PAD - INSET.width, y: 1080 - INSET_PAD - INSET.height, width: INSET.width, height: INSET.height)
    return inset.contains(CGPoint(x: p.x * 1920, y: p.y * 1080)) ? 1 : 0
}

/// Port of MultiViewScreen.kt: multi-view from app.tiles and app.layout (quad or PiP); see docs/spec.md.
/// Select on an empty tile calls [onPick] with that tile's index; on a filled tile, [onFullscreen].
/// Hold Select or press Play/Pause for Change channel, Remove, Switch layout and Swap (PiP only). Back calls [onBack].
struct MultiViewScreen: View {
    let app: AppModel
    let onPick: (Int) -> Void
    let onFullscreen: (Channel) -> Void
    let onBack: () -> Void

    /// Cheap to create: each LivePlayer builds its AVPlayer only when a tile first plays.
    @State private var players = (0..<4).map { _ in LivePlayer(multi: true) }
    @State private var menu = false

    private var pip: Bool { app.layout == .pip }
    /// PIP plays tiles 0-1 only; either way never more than the account allows.
    private var playable: Int { pip ? min(2, app.maxTiles()) : app.maxTiles() }

    var body: some View {
        ZStack {
            if pip {
                tile(0, inset: false)
                tile(1, inset: true)
                    .frame(width: INSET.width, height: INSET.height)
                    .padding(INSET_PAD)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            } else {
                Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                    ForEach(0..<2, id: \.self) { r in
                        GridRow { ForEach(0..<2, id: \.self) { c in tile(r * 2 + c, inset: false) } }
                    }
                }
                .padding(8)
            }
            // Above the video: the focus engine won't focus a view another UIKit view covers.
            RemoteInput(enabled: !menu, onClick: click, onKey: key)
            if menu { tileMenu }
        }
        .background(.black)
        .ignoresSafeArea()
        .onExitCommand(perform: menu ? nil : { stopAll(); onBack() })
        // One task per tile, outside the layout, so switching quad <-> PiP doesn't restart streams.
        .background {
            ForEach(0..<4, id: \.self) { i in
                Color.clear.task(id: "\(app.tiles[i]?.id ?? -1)|\(i < playable)") { await run(i) }
            }
        }
        .onChange(of: app.multiFocus) { tuneAll() }
        .onChange(of: pip) { tuneAll() }
        // Free every connection before the next screen starts its own (4 streams per account, total).
        .onDisappear { stopAll() }
    }

    private func tile(_ i: Int, inset: Bool) -> some View {
        Tile(ch: app.tiles[i], playable: i < playable, focused: i == app.multiFocus, inset: inset, player: players[i])
    }

    private func run(_ i: Int) async {
        guard let ch = app.tiles[i], i < playable else {
            players[i].stop()
            return
        }
        try? await Task.sleep(for: .milliseconds(300 * i)) // staggered start, easier on the decoder and the panel
        if Task.isCancelled { return }
        tune(i)
        if let x = app.xtream { players[i].play(x, ch) }
    }

    /// The focused tile gets the audio. Quad caps everything unfocused; PiP always caps the inset and never the main.
    private func tune(_ i: Int) {
        players[i].muted = i != app.multiFocus
        players[i].capped = pip ? i == 1 : i != app.multiFocus
    }

    private func tuneAll() { (0..<4).forEach(tune) }

    private func stopAll() { players.forEach { $0.stop() } }

    private func activate(_ i: Int) {
        guard i < playable else { return }
        stopAll()
        if let ch = app.tiles[i] { onFullscreen(ch) } else { onPick(i) }
    }

    private func key(_ k: RemoteKey) {
        let f = app.multiFocus
        switch k {
        case .select: activate(f)
        case .menu: menu = true
        case _ where pip: app.multiFocus = f == 0 ? 1 : 0 // any direction toggles main/inset
        // 2x2: index = row * 2 + col. Edges just stay put.
        case .left: if f % 2 == 1 { app.multiFocus = f - 1 }
        case .right: if f % 2 == 0 { app.multiFocus = f + 1 }
        case .up: if f >= 2 { app.multiFocus = f - 2 }
        case .down: if f < 2 { app.multiFocus = f + 2 }
        }
    }

    /// Mac: a click focuses a tile, or selects the one already focused; a right-click opens that tile's menu.
    private func click(_ p: CGPoint, right: Bool) {
        let i = multiTile(at: p, pip: pip)
        if right {
            app.multiFocus = i
            key(.menu)
        } else if i == app.multiFocus {
            key(.select)
        } else {
            app.multiFocus = i
        }
    }

    private var tileMenu: some View {
        let i = app.multiFocus
        let ch = app.tiles[i]
        var actions: [MenuAction] = []
        if i < playable { actions.append(MenuAction(label: "Change channel") { stopAll(); onPick(i) }) }
        if ch != nil { actions.append(MenuAction(label: "Remove") { app.tiles[i] = nil }) }
        if pip {
            actions.append(MenuAction(label: "Switch to quad") { app.layout = .quad })
            actions.append(MenuAction(label: "Swap") { app.tiles.swapAt(0, 1) })
        } else {
            actions.append(MenuAction(label: "Switch to picture-in-picture") {
                app.layout = .pip
                if app.multiFocus > 1 { app.multiFocus = 0 }
            })
        }
        return ActionMenu(title: ch?.name ?? "Tile \(i + 1)", actions: actions, onDismiss: { menu = false })
    }
}

private struct Tile: View {
    let ch: Channel?
    let playable: Bool
    let focused: Bool
    let inset: Bool
    let player: LivePlayer
    /// The channel name shows for 4 s, like the player's banner: on open (the picker re-creates this screen) and when focus lands here.
    @State private var label = true

    var body: some View {
        ZStack {
            if !playable {
                Color(hex: 0x1A1A1A)
                Text("Connection limit").font(Theme.caption).foregroundStyle(.gray)
            } else if let ch {
                VideoSurface(player: player)
                if let error = player.error {
                    Text(error).font(Theme.caption).multilineTextAlignment(.center).padding(16)
                }
                Text(ch.name)
                    .font(Theme.caption)
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
                    .padding(12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    // Faded, not removed, so VoiceOver and the UI tests still find it.
                    .opacity(label ? 1 : 0)
                    .animation(.easeOut(duration: 0.3), value: label)
                    .accessibilityIdentifier("tileName")
                    .accessibilityValue(focused ? "focused" : "")
            } else {
                Color(hex: 0x1A1A1A)
                Text(inset ? "Select to pick" : "Press Select to pick a channel")
                    .font(Theme.caption).multilineTextAlignment(.center).padding(16)
            }
        }
        .foregroundStyle(.white)
        // The border sits in padding outside the video, so it never draws over it.
        .padding(6)
        .overlay(Rectangle().stroke(focused ? .white : .clear, lineWidth: 6))
        .task(id: "\(ch?.name ?? "")|\(focused)") {
            guard focused || label else { return }
            label = true
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { label = false }
        }
    }
}
