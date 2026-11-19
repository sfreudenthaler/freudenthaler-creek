import SwiftUI

// Port of GuideScreen.kt: rail, detail header, EPG grid, search and pick mode.

private nonisolated let SLOT: Int64 = 30 * 60_000
private nonisolated let SPAN: Int64 = 5 * SLOT // 2.5 h visible
private nonisolated let AHEAD: Int64 = 36 * AppModel.hour // the window may end at most this far after its earliest start
private let BUCKET = 20 // EPG is queried per bucket of rows...
private let BUFFER = 30 // ...plus this many rows either side
private let RAIL_W: CGFloat = 340
private let CHANNEL_W: CGFloat = 380
private nonisolated let ROW_H: CGFloat = 92
private nonisolated let TIME_H: CGFloat = 52 // the grid's time header
private let HEADER_H: CGFloat = 230

// Rail keys. Categories are "cat:<id>".
/// The guide row under a click at y points from the top of the grid (its time header included), with the rows
/// scrolled by scrollY. Nil over the time header or past the last row.
nonisolated func guideRow(y: CGFloat, scrollY: CGFloat, count: Int) -> Int? {
    guard y >= TIME_H else { return nil }
    let row = Int((y - TIME_H + scrollY) / ROW_H)
    return row < count ? row : nil
}

private extension View {
    /// The grid's RemoteInput: behind the rows on tvOS, where it only needs focus; over them on the Mac, where it also
    /// takes the clicks (rows don't).
    @ViewBuilder func remoteInputLayer(_ input: RemoteInput) -> some View {
        #if os(macOS)
        overlay(input)
        #else
        background(input)
        #endif
    }
}

private let SETTINGS = "settings"
private let SEARCH = "search"
private let MULTI = "multi"
private let FAV = "fav"
private let RECENT = "recent"
private let ALL = "all"

/// One block in a row: a programme, or a gap with no data (p nil). Gaps are open-ended at the edges of the data.
nonisolated struct Cell: Equatable {
    let start: Int64
    let end: Int64
    let p: Programme?
}

/// The programme covering [t] in a start-sorted list, or the gap around it.
nonisolated func cellAt(_ progs: [Programme], _ t: Int64) -> Cell {
    var prevEnd = Int64.min
    for p in progs {
        if p.end <= t {
            prevEnd = max(prevEnd, p.end)
            continue
        }
        return p.start <= t ? Cell(start: p.start, end: p.end, p: p) : Cell(start: prevEnd, end: p.start, p: nil)
    }
    return Cell(start: prevEnd, end: .max, p: nil)
}

/// Blocks covering [ws, we): programmes clipped to the window (and to each other if the data overlaps), with gaps between.
nonisolated func rowCells(_ progs: [Programme], _ ws: Int64, _ we: Int64) -> [Cell] {
    var out: [Cell] = []
    var t = ws
    for p in progs {
        if p.end <= t { continue }
        if p.start >= we { break }
        if p.start > t { out.append(Cell(start: t, end: p.start, p: nil)) }
        out.append(Cell(start: max(p.start, t), end: p.end, p: p))
        t = p.end
        if t >= we { break }
    }
    if t < we { out.append(Cell(start: t, end: .max, p: nil)) }
    return out
}

/// Right in the grid: the next block, scrolling the window 30 min when needed. nil at the far end.
nonisolated func gridRight(progs: [Programme], focusTime: Int64, windowStart: Int64, base: Int64, maxStart: Int64)
    -> (focusTime: Int64, windowStart: Int64)? {
    let ws = min(max(windowStart, base), maxStart)
    let we = ws + SPAN
    let c = cellAt(progs, min(max(focusTime, ws), we - 1))
    if c.end < we { return (c.end, ws) } // next block is on screen
    guard ws < maxStart else { return nil }
    let n = ws + SLOT
    return (c.end == we ? c.end : max(c.start, n), n) // step onto the next block, or reveal more of this one
}

/// Left in the grid: the previous block, scrolling back 30 min when needed. nil at the earliest block: go to the rail.
nonisolated func gridLeft(progs: [Programme], focusTime: Int64, windowStart: Int64, base: Int64, maxStart: Int64)
    -> (focusTime: Int64, windowStart: Int64)? {
    let ws = min(max(windowStart, base), maxStart)
    let c = cellAt(progs, min(max(focusTime, ws), ws + SPAN - 1))
    if c.start > ws { return (max(cellAt(progs, c.start - 1).start, ws), ws) }
    guard ws > base else { return nil }
    let n = ws - SLOT
    return (max(c.start == ws ? cellAt(progs, c.start - 1).start : c.start, n), n)
}

/// "On now · 19:00–20:00", "Today 21:00–22:00", "Tomorrow 13:00–15:30", or "Mon 9 Nov 13:00–15:30".
nonisolated func showTime(_ p: Programme, now: Int64) -> String {
    let range = "\(hhmm(p.start))–\(hhmm(p.end))"
    if p.start <= now { return "On now · \(range)" }
    let cal = Calendar.current
    let day = { (ms: Int64) in cal.startOfDay(for: Date(timeIntervalSince1970: Double(ms) / 1000)) }
    switch cal.dateComponents([.day], from: day(now), to: day(p.start)).day {
    case 0: return "Today \(range)"
    case 1: return "Tomorrow \(range)"
    default: return "\(dayLabel(p.start)) \(range)"
    }
}

/// Lookups built once per channel load.
private struct ChannelIndex {
    var byId: [Int: Channel] = [:]
    var byCat: [String: [Channel]] = [:]
    /// Lowest-numbered channel per EPG id, for search results.
    /// ponytail: SD/HD twins that share an EPG id list once; show every channel if that turns out to matter.
    var byEpg: [String: Channel] = [:]

    init(_ channels: [Channel] = []) {
        for c in channels {
            byId[c.id] = c
            byCat[c.categoryId ?? "", default: []].append(c)
        }
        for c in channels.sorted(by: { $0.num < $1.num }) {
            if let e = c.epgId, byEpg[e] == nil { byEpg[e] = c }
        }
    }
}

/// Home screen: a rail (Settings, Search, Multi-view, Favorites, Recents, All, categories), a detail header and the EPG grid.
/// Normal mode: select plays the focused channel, with the current category as the zap list. Hold select (or Play/Pause)
/// for Favorite and Add to multi-view. Pick mode: select calls [onPick]; the menu and the Settings/Multi-view rail items
/// are hidden, and Back calls [onBack].
struct GuideScreen: View {
    let app: AppModel
    let state: GuideState
    let onPlay: ([Channel], Int) -> Void
    let onMulti: () -> Void
    let onSettings: () -> Void
    var pickMode = false
    var onPick: (Channel) -> Void = { _ in }
    var onBack: () -> Void = {}

    @State private var now = nowMs()
    @State private var index = ChannelIndex()
    @State private var loaded: [String: [Programme]] = [:]
    @State private var loadedTo: Int64 = 0
    @State private var shows: [(Programme, Channel)] = []
    @State private var gridFocused = false
    /// The rail stays disabled until the grid has focus, so the grid is the only place focus can land:
    /// on appear, after a menu closes, after picking a category. SwiftUI ignores UIKit focus requests.
    @State private var railEnabled = false
    @State private var menuFor: Channel?
    /// Set when Left leaves the grid, so focus lands on the selected category (Fire TV's focusRestorer).
    @State private var restoreRail = false
    @FocusState private var railFocus: String?
    @FocusState private var searchFocused: Bool
    // Mac only: the grid's scroll position (to find the row under a click), and requests for keyboard focus.
    @State private var scrollY: CGFloat = 0
    @State private var gridFocusToken = 0
    @State private var firstResultToken = 0

    private var search: Bool { state.catKey == SEARCH }

    private var list: [Channel] {
        switch state.catKey {
        case ALL: app.channels
        case FAV: app.store.favorites.compactMap { index.byId[$0] }.sorted { $0.num < $1.num }
        case RECENT: app.store.recents.compactMap { index.byId[$0] }
        case SEARCH: []
        default: index.byCat[String(state.catKey.dropFirst(4))] ?? []
        }
    }

    private var rail: [(String, String)] {
        var r: [(String, String)] = []
        if !pickMode { r.append((SETTINGS, "Settings")) }
        r.append((SEARCH, "Search"))
        if !pickMode { r.append((MULTI, "Multi-view")) }
        r += [(FAV, "Favorites"), (RECENT, "Recents"), (ALL, "All channels")]
        r += app.categories.map { ("cat:\($0.id)", $0.name) }
        return r
    }

    var body: some View {
        // Time window: starts at now rounded down to 30 min, may scroll right until it ends at +36 h.
        // ponytail: rounds in UTC, which is only exact for zones on a :00/:30 offset. Round in the local zone if that matters.
        let base = now - now % SLOT
        let maxStart = base + AHEAD - SPAN
        let ws = min(max(state.windowStart, base), maxStart)
        let list = list
        let r = min(max(state.row, 0), max(list.count - 1, 0))
        let t = min(max(state.focusTime, ws), ws + SPAN - 1)
        let showGrid = !search && !list.isEmpty
        let focusedCh = showGrid ? list[r] : nil

        ZStack {
            HStack(spacing: 24) {
                railView
                VStack(spacing: 0) {
                    header(focusedCh.map { ch in (ch, cellAt(progs(ch), t).p) })
                        .frame(height: HEADER_H)
                    if search {
                        SearchResults(app: app, query: state.query, channels: searchChannels, shows: shows, now: now,
                                      onChannel: { i in pickMode ? onPick(searchChannels[i]) : onPlay(searchChannels, i) },
                                      onShow: playShow,
                                      focusFirst: firstResultToken,
                                      onExit: { d in
                                          if d == .up { searchFocused = true } else if d == .left { railFocus = SEARCH }
                                      })
                    } else if list.isEmpty {
                        Message(text: emptyText)
                    } else {
                        grid(list: list, row: r, ws: ws, t: t, base: base, maxStart: maxStart)
                    }
                }
            }
            .disabled(menuFor != nil)

            if let ch = menuFor {
                ActionMenu(
                    title: ch.name,
                    actions: [
                        MenuAction(label: app.store.favorites.contains(ch.id) ? "Remove from favorites" : "Add to favorites") {
                            app.store.toggleFavorite(ch.id)
                        },
                        MenuAction(label: "Add to multi-view") { app.addToMulti(ch); onMulti() },
                    ],
                    onDismiss: { menuFor = nil; railEnabled = false }
                )
            }
        }
        .padding(.vertical, 8)
        .accessibilityIdentifier("guide")
        .onExitCommand(perform: pickMode && menuFor == nil ? onBack : nil)
        .onChange(of: app.channels, initial: true) { _, c in index = ChannelIndex(c) }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                now = nowMs()
            }
        }
        // EPG for the rows around the focused one only; a category can hold 10k channels.
        .task(id: "\(state.catKey)|\(list.count)|\(r / BUCKET)|\(ws)|\(app.epgVersion)") {
            await loadEpg(list: list, bucket: r / BUCKET, ws: ws)
        }
        .task(id: "\(state.query)|\(search)|\(app.epgVersion)") {
            guard search else { return }
            try? await Task.sleep(for: .milliseconds(300)) // debounce typing: each search scans the guide table
            if Task.isCancelled { return }
            let q = state.query
            let epg = app.epg
            let found = await Task.detached { epg.search(q, now: nowMs()) }.value
            shows = found.compactMap { p in index.byEpg[p.epgId].map { (p, $0) } }
        }
    }

    // MARK: rail

    private var railView: some View {
        ScrollView {
            ListStack(spacing: 4) {
                ForEach(rail, id: \.0) { key, label in
                    Button {
                        railAction(key)
                    } label: {
                        Text(label).lineLimit(1)
                    }
                    .buttonStyle(RailStyle(selected: key == state.catKey))
                    .macFocusable()
                    .focused($railFocus, equals: key)
                    #if os(macOS)
                    .id(key)
                    #endif
                }
            }
            .padding(.vertical, 8)
        }
        .scrollsToFocus(railFocus)
        .frame(width: RAIL_W)
        #if os(tvOS)
        .disabled(!railEnabled && showsGrid) // the Mac has no focus engine to steer, and the rail must stay clickable
        #endif
        .focusSection()
        .keyList(rail.map(\.0), focus: $railFocus, onExit: { d in
            if d == .right && showsGrid { focusGrid() }
        }, activate: railAction)
        #if os(macOS)
        .onAppear { if !showsGrid { railFocus = state.catKey } } // no grid to start in
        #endif
        .onChange(of: railFocus) { _, key in
            guard let key else { return }
            if restoreRail {
                // Focus just came Left from the grid and landed on whichever item is beside it. Move it to the
                // selected category instead of switching to that item (which would also reset the row).
                restoreRail = false
                if key != state.catKey { railFocus = state.catKey }
                return
            }
            // Moving through the rail switches category, like on Fire TV. Settings and Multi-view are actions.
            if key != SETTINGS, key != MULTI { select(key) }
        }
    }

    private var showsGrid: Bool { !search && !list.isEmpty }

    private func railAction(_ key: String) {
        switch key {
        case SETTINGS: onSettings()
        case MULTI: onMulti()
        case SEARCH: select(key); searchFocused = true
        default:
            select(key)
            railEnabled = false
            #if os(macOS)
            if showsGrid { focusGrid() } // tvOS gets there by disabling the rail
            #endif
        }
    }

    /// Mac: keyboard focus from the rail to the grid's RemoteInput.
    private func focusGrid() {
        railFocus = nil
        gridFocusToken += 1
    }

    private func select(_ key: String) {
        if key == state.catKey { return }
        state.catKey = key
        state.row = 0
    }

    private var emptyText: String {
        switch state.catKey {
        case FAV: pickMode ? "No favorites yet" : "No favorites yet — hold Select on a channel"
        case RECENT: "Nothing watched yet"
        default: "No channels"
        }
    }

    // MARK: header

    @ViewBuilder
    private func header(_ focused: (Channel, Programme?)?) -> some View {
        HStack(alignment: .top) {
            if search {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Search").font(Theme.title3)
                    TextField("Channel or show", text: Bindable(state).query)
                        .autocorrectionDisabled()
                        #if os(tvOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .focused($searchFocused)
                        #if os(macOS)
                        // Return goes on to the results. Down stays the field's own (caret to the end), as in any Mac
                        // text field: its editor takes the arrow keys before SwiftUI sees them.
                        .onSubmit { firstResultToken += 1 }
                        #endif
                }
                .padding(.trailing, 32)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    if pickMode { Text("Pick a channel").font(Theme.title3).foregroundStyle(Theme.primary) }
                    if let (ch, p) = focused {
                        Text("\(ch.num)  \(ch.name)").font(Theme.callout).foregroundStyle(Theme.primary).lineLimit(1)
                        Text(p?.title ?? "No information").font(Theme.title2).lineLimit(1)
                        if let p {
                            Text("\(hhmm(p.start))–\(hhmm(p.end))").font(Theme.callout).foregroundStyle(Theme.onSurfaceVariant)
                            Text(p.description).font(Theme.callout).foregroundStyle(Theme.onSurfaceVariant).lineLimit(pickMode ? 1 : 2)
                        }
                    }
                }
                .padding(.trailing, 32)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing) {
                Text(hhmm(now)).font(Theme.title2)
                if app.epgRefreshing { Text("Updating guide…").font(Theme.callout).foregroundStyle(Theme.onSurfaceVariant) }
            }
        }
    }

    // MARK: grid

    private func progs(_ ch: Channel) -> [Programme] { ch.epgId.flatMap { loaded[$0] } ?? [] }

    private func grid(list: [Channel], row r: Int, ws: Int64, t: Int64, base: Int64, maxStart: Int64) -> some View {
        GeometryReader { geo in
            let ptPerMs = (geo.size.width - CHANNEL_W) / CGFloat(SPAN)
            VStack(spacing: 0) {
                TimeHeader(ws: ws, ptPerMs: ptPerMs)
                ScrollViewReader { scroller in
                    ScrollView {
                        // ponytail: a LazyVStack of rows that each lay out their own cells; fine for ~8 visible rows.
                        LazyVStack(spacing: 0) {
                            ForEach(list.indices, id: \.self) { i in
                                let ch = list[i]
                                ChannelRow(
                                    app: app, ch: ch,
                                    progs: ch.epgId == nil ? [] : loaded[ch.epgId!],
                                    ws: ws, ptPerMs: ptPerMs, loadedTo: loadedTo, now: now,
                                    focusT: i == r ? t : -1,
                                    level: i != r ? 0 : gridFocused ? 2 : 1
                                )
                                .id(i)
                            }
                        }
                    }
                    .scrollDisabled(true)
                    #if os(macOS)
                    .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.y }) { _, y in scrollY = y }
                    #endif
                    .onChange(of: r) { _, row in scroller.scrollTo(row) }
                    .onAppear { scroller.scrollTo(r) }
                    .overlay(alignment: .topLeading) {
                        if now >= ws && now < ws + SPAN {
                            Rectangle().fill(Theme.primary).frame(width: 3)
                                .offset(x: CHANNEL_W + CGFloat(now - ws) * ptPerMs)
                        }
                    }
                }
            }
            .remoteInputLayer(
                RemoteInput(
                    enabled: menuFor == nil,
                    canLeave: { k in
                        let leave = k == .left && gridLeft(progs: progs(list[current(list)]), focusTime: state.focusTime,
                                                           windowStart: state.windowStart, base: base, maxStart: maxStart) == nil
                        if leave { restoreRail = true }
                        return leave
                    },
                    onFocus: { focused in
                        gridFocused = focused
                        if focused {
                            railEnabled = true
                            #if os(macOS)
                            railFocus = nil // a click moved the keyboard here; SwiftUI may not clear the rail's focus (#21)
                            #endif
                        }
                    },
                    onLeave: { _ in railFocus = state.catKey },
                    onClick: { p, right in
                        guard let row = guideRow(y: p.y * geo.size.height, scrollY: scrollY, count: list.count) else { return }
                        state.row = row
                        gridKey(right ? .menu : .select, list: list, base: base, maxStart: maxStart)
                    },
                    takeFocus: gridFocusToken,
                    onKey: { gridKey($0, list: list, base: base, maxStart: maxStart) }
                )
            )
        }
    }

    /// The focused row, read fresh from state (not the body's copy), so quick key repeats never act on stale values.
    private func current(_ list: [Channel]) -> Int { min(max(state.row, 0), max(list.count - 1, 0)) }

    private func gridKey(_ k: RemoteKey, list: [Channel], base: Int64, maxStart: Int64) {
        guard !list.isEmpty else { return }
        let i = current(list)
        let ch = list[i]
        switch k {
        case .up: state.row = max(i - 1, 0)
        case .down: state.row = min(i + 1, list.count - 1)
        case .right:
            if let (f, w) = gridRight(progs: progs(ch), focusTime: state.focusTime, windowStart: state.windowStart, base: base, maxStart: maxStart) {
                state.focusTime = f
                state.windowStart = w
            }
        case .left:
            if let (f, w) = gridLeft(progs: progs(ch), focusTime: state.focusTime, windowStart: state.windowStart, base: base, maxStart: maxStart) {
                state.focusTime = f
                state.windowStart = w
            }
        case .select: pickMode ? onPick(ch) : onPlay(list, i)
        case .menu: if !pickMode { menuFor = ch }
        }
    }

    private func loadEpg(list: [Channel], bucket: Int, ws: Int64) async {
        if search || list.isEmpty { return }
        try? await Task.sleep(for: .milliseconds(60)) // debounce: a burst of keys restarts this before it hits SQLite
        if Task.isCancelled { return }
        let from = max(bucket * BUCKET - BUFFER, 0)
        let to = min(bucket * BUCKET + BUCKET + BUFFER, list.count)
        let ids = Set(list[from..<to].compactMap(\.epgId))
        let end = ws + SPAN
        let epg = app.epg
        let result = ids.isEmpty ? [:] : await Task.detached { epg.programmes(ids, from: ws - AppModel.hour, to: end) }.value
        if Task.isCancelled { return }
        loaded = Dictionary(uniqueKeysWithValues: ids.map { ($0, result[$0] ?? []) })
        loadedTo = end
    }

    // MARK: search

    private var searchChannels: [Channel] {
        let q = state.query.trimmingCharacters(in: .whitespaces)
        if q.isEmpty { return [] }
        return Array(app.channels.lazy.filter { $0.name.localizedCaseInsensitiveContains(q) }.prefix(200))
    }

    private func playShow(_ ch: Channel) {
        if pickMode { return onPick(ch) }
        if let i = app.channels.firstIndex(of: ch) { onPlay(app.channels, i) } else { onPlay([ch], 0) } // zap through the full list
    }
}

private struct RailStyle: ButtonStyle {
    let selected: Bool

    func makeBody(configuration: Configuration) -> some View {
        Plate(label: configuration.label, selected: selected)
    }

    private struct Plate<L: View>: View {
        let label: L
        let selected: Bool
        @Environment(\.isFocused) private var focused

        var body: some View {
            label
                .font(Theme.callout)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(focused ? Theme.onPrimary : selected ? Theme.onSurface : Theme.onSurfaceVariant)
                .background(focused ? Theme.primary : selected ? Theme.surfaceVariant : .clear, in: RoundedRectangle(cornerRadius: 12))
                .scaleEffect(focused ? 1.03 : 1)
                .animation(.easeOut(duration: 0.12), value: focused)
        }
    }
}

private struct TimeHeader: View {
    let ws: Int64
    let ptPerMs: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            Text(dayLabel(ws)).font(Theme.callout).foregroundStyle(Theme.onSurfaceVariant)
                .frame(width: CHANNEL_W, alignment: .leading).padding(.leading, 12)
            ZStack(alignment: .leading) {
                ForEach(0..<Int(SPAN / SLOT), id: \.self) { i in
                    let x = CGFloat(Int64(i) * SLOT) * ptPerMs
                    Rectangle().fill(Theme.border).frame(width: 1).offset(x: x)
                    Text(hhmm(ws + Int64(i) * SLOT)).font(Theme.callout).foregroundStyle(Theme.onSurfaceVariant).offset(x: x + 12)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipped()
        }
        .frame(height: TIME_H)
    }
}

private struct ChannelRow: View {
    let app: AppModel
    let ch: Channel
    let progs: [Programme]?
    let ws: Int64
    let ptPerMs: CGFloat
    let loadedTo: Int64
    let now: Int64
    let focusT: Int64
    let level: Int

    var body: some View {
        let we = ws + SPAN
        HStack(spacing: 0) {
            HStack(spacing: 14) {
                Text("\(ch.num)").font(Theme.callout).foregroundStyle(Theme.onSurfaceVariant).frame(width: 72, alignment: .leading)
                Logo(url: ch.icon, session: app.session).frame(width: 72, height: 54)
                Text(ch.name).font(.system(size: 26)).lineLimit(2)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(width: CHANNEL_W - 8, height: ROW_H - 6)
            .background(level > 0 ? Theme.surfaceVariant : Theme.surface, in: RoundedRectangle(cornerRadius: 8))
            .padding(.trailing, 8)

            ZStack(alignment: .leading) {
                if let progs { // nil: not loaded yet
                    ForEach(Array(rowCells(progs, ws, we).enumerated()), id: \.offset) { _, c in
                        cell(c, we: we)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .clipped()
        }
        .frame(height: ROW_H)
    }

    private func cell(_ c: Cell, we: Int64) -> some View {
        let focused = level > 0 && focusT >= c.start && focusT < c.end
        let airing = c.p.map { $0.start <= now && now < $0.end } ?? false
        let bg: Color = focused && level == 2 ? Theme.primary
            : focused ? Theme.primaryContainer
            : c.p == nil ? Theme.background
            : airing ? Theme.secondaryContainer : Theme.surface
        let fg: Color = focused && level == 2 ? Theme.onPrimary : c.p == nil ? Theme.onSurfaceVariant : Theme.onSurface
        let label = c.p?.title ?? (c.start >= loadedTo ? "" : "No information") // past the loaded range: data is on its way
        let w = CGFloat(min(c.end, we) - c.start) * ptPerMs
        return Text(w > 48 ? label : "")
            .font(.system(size: 26))
            .lineLimit(1)
            .foregroundStyle(fg)
            .padding(.horizontal, 16)
            .frame(width: max(w - 4, 0), height: ROW_H - 6, alignment: .leading)
            .background(bg, in: RoundedRectangle(cornerRadius: 8))
            .offset(x: CGFloat(c.start - ws) * ptPerMs)
    }
}

private struct SearchResults: View {
    let app: AppModel
    let query: String
    let channels: [Channel]
    let shows: [(Programme, Channel)]
    let now: Int64
    let onChannel: (Int) -> Void
    let onShow: (Channel) -> Void
    /// Mac: each change focuses the first result.
    var focusFirst = 0
    /// Mac: Up from the first result, or Left from any.
    var onExit: (MoveDirection) -> Void = { _ in }
    @FocusState private var focus: Int?

    var body: some View {
        if query.trimmingCharacters(in: .whitespaces).isEmpty {
            Message(text: "Type to search channels and shows")
        } else if channels.isEmpty && shows.isEmpty {
            Message(text: "No matches")
        } else {
            ScrollView {
                ListStack(spacing: 8) {
                    if !channels.isEmpty { section("Channels") }
                    ForEach(channels.indices, id: \.self) { i in
                        row(channels[i], title: channels[i].name, detail: nil, at: i) { onChannel(i) }
                    }
                    if !shows.isEmpty { section("Shows") }
                    ForEach(shows.indices, id: \.self) { i in
                        let (p, ch) = shows[i]
                        row(ch, title: p.title, detail: "\(showTime(p, now: now)) · \(ch.name)", at: channels.count + i) { onShow(ch) }
                    }
                }
                .padding(.vertical, 8)
            }
            .scrollsToFocus(focus)
            .focusSection()
            .keyList(Array(0..<(channels.count + shows.count)), focus: $focus, onExit: { d in
                if d == .up || d == .left { onExit(d) }
            }, activate: activate)
            .onChange(of: focusFirst) { focus = 0 }
        }
    }

    private func section(_ title: String) -> some View {
        Text(title).font(Theme.headline).foregroundStyle(Theme.primary).padding(.top, 16).padding(.leading, 12)
    }

    /// Results are numbered channels first, then shows.
    private func activate(_ i: Int) {
        if i < channels.count { onChannel(i) } else { onShow(shows[i - channels.count].1) }
    }

    private func row(_ ch: Channel, title: String, detail: String?, at i: Int, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 20) {
                Logo(url: ch.icon, session: app.session).frame(width: 72, height: 54)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).lineLimit(1)
                    if let detail { Text(detail).font(Theme.callout).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer()
                Text("\(ch.num)").font(Theme.callout)
            }
            .frame(maxWidth: .infinity)
        }
        .macFocusable()
        #if os(macOS)
        .focused($focus, equals: i)
        .id(i)
        #endif
    }
}

private struct Message: View {
    let text: String

    var body: some View {
        Text(text).font(Theme.title3).foregroundStyle(Theme.onSurfaceVariant)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
