import SwiftUI

// Start, his own (Richard, 11-28: "start should be fully featured and i should be able to add more tiles"; 11-30: "rotation
// seems barren and lole u said ud add the ability to move and resize tiles"). One layout for home's start in every posture
// (the WP7 panorama's start section folded and upright, the W8 hub's start group open flat and sideways), kept on disk:
// - tiles in WP7/W8's sizes on a grid four small units wide: small 1x1, medium 2x2, wide 4x2, large 4x4;
// - press and hold a tile: the edit state (W8.1's customise): the others dim and settle back, the one chosen carries a
//   check; drag it to move it (the others reflow, WinJS reposition); the bar at the foot resizes it, unpins it, or ends;
// - "pin to start" on an artist's, album's or song's page adds its tile;
// - more live tiles (11-30, "barren"): his top artist this week with their photo, the week's and the month's reports,
//   his count with its trend, loved tracks, and what his friends last played.
// Motion is WinJS's (W8 in LFMTransit.swift): reposition 367 ms on cubic-bezier(0.1, 0.9, 0.2, 1), 33 ms apart (at most
// 250 ms); the bar shows as showEdgeUI (70 px, 367 ms); a press is pointerDown (0.975, 167 ms).

enum TileSize: String, Codable, CaseIterable, Sendable {
    case small, medium, wide, large
    var units: (w: Int, h: Int) {
        switch self { case .small: return (1, 1); case .medium: return (2, 2); case .wide: return (4, 2); case .large: return (4, 4) }
    }
}

enum TileKind: String, Codable, Sendable {
    case now, profile, today, charts, library, discover, rediscover, history, scrobbling
    case topArtist, week, month, trend, loved, friends
    case pin
    var hub: (Hub, Int?)? {
        switch self {
        case .now: return (.nowPlaying, nil)
        case .profile: return (.profile, 0)
        case .today: return (.history, 0)
        case .charts, .topArtist: return (.charts, nil)
        case .library, .loved: return (.library, nil)
        case .discover: return (.discover, 0)
        case .rediscover: return (.discover, 2)
        case .history: return (.history, 1)
        case .scrobbling: return (.scrobbling, nil)
        case .week, .month, .trend, .friends: return (.profile, 1)
        case .pin: return nil
        }
    }
    var name: String {
        switch self {
        case .now: return "now playing"
        case .topArtist: return "top artist"
        case .week: return "this week"
        case .month: return "this month"
        case .trend: return "scrobbles"
        case .loved: return "loved"
        case .friends: return "friends"
        default: return rawValue
        }
    }
}

// A pinned page: what opens it and what draws it.
struct PinRef: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable { case artist, album, track }
    let kind: Kind
    let artist: String
    var album: String = ""
    var title: String = ""
    var image: String? = nil
    var route: Route {
        switch kind {
        case .artist: return .artist(artist)
        case .album: return .album(artist, album)
        case .track: return .track(Scrobble.song(artist: artist, title: title, album: album, image: image))
        }
    }
    var id: String { "\(kind.rawValue)|\(artist.lowercased())|\(album.lowercased())|\(title.lowercased())" }
    var ref: ArtRef { ArtRef(artist: artist, album: kind == .artist ? (album.isEmpty ? "" : album) : album, url: image) }
    var label: String { kind == .artist ? artist : kind == .album ? album : title }
}

struct StartTile: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var kind: TileKind
    var size: TileSize
    var pin: PinRef? = nil
}

@MainActor @Observable final class StartLayout {
    static let shared = StartLayout()
    private(set) var tiles: [StartTile]
    // The edit state, and the tile chosen in it.
    var editing = false
    // Bumped by each resize: Start's scroll brings the chosen tile whole into view (run 125: resized to wide, it ran off the
    // screen's foot and its resize badge with it).
    var resized = 0
    var selected: String?
    // The chosen tile under the finger: how far it has been dragged.
    var drag: CGSize = .zero
    // A tile's press that began the edit state also lifts on it: that lift opens nothing.
    @ObservationIgnored var swallowNextTap = false

    private static let key = "startLayout.v1"
    static let defaults: [StartTile] = [
        .init(id: "now", kind: .now, size: .wide),
        .init(id: "profile", kind: .profile, size: .medium), .init(id: "today", kind: .today, size: .medium),
        .init(id: "topArtist", kind: .topArtist, size: .wide),
        .init(id: "week", kind: .week, size: .medium), .init(id: "month", kind: .month, size: .medium),
        .init(id: "charts", kind: .charts, size: .medium), .init(id: "library", kind: .library, size: .medium),
        .init(id: "discover", kind: .discover, size: .wide),
        .init(id: "loved", kind: .loved, size: .medium), .init(id: "friends", kind: .friends, size: .medium),
        .init(id: "trend", kind: .trend, size: .small), .init(id: "history", kind: .history, size: .small),
        .init(id: "rediscover", kind: .rediscover, size: .medium),
        .init(id: "scrobbling", kind: .scrobbling, size: .wide),
    ]
    private init() {
        if let d = UserDefaults.standard.data(forKey: Self.key), let t = try? JSONDecoder().decode([StartTile].self, from: d), !t.isEmpty { tiles = t }
        else { tiles = Self.defaults }
    }
    private func save() { if let d = try? JSONEncoder().encode(tiles) { UserDefaults.standard.set(d, forKey: Self.key) } }

    // A tile held: the edit state is due once the finger lifts (the tile's tap begins it), or after 2 s whatever happens.
    @ObservationIgnored var pending: String?
    func hold(_ id: String) {
        pending = id
        #if canImport(UIKit)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        #endif
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            // Never under a finger: wait for the glass to be clear.
            while TouchClock.shared.fingers > 0, pending == id { try? await Task.sleep(nanoseconds: 100_000_000) }
            if pending == id { pending = nil; begin(id) }
        }
    }
    // When the edit state began: the lift that began it can land again as a tap on the tile's edit form, and chose it off
    // (run 124: open flat the held tile had no check corner).
    @ObservationIgnored var begunAt = Date.distantPast
    func begin(_ id: String) {
        pending = nil
        begunAt = Date()
        HitchLog.shared.note("edit begin \(id)")
        withAnimation(W8.decelerate(W8.press)) { editing = true; selected = id }
    }
    func end() { withAnimation(W8.decelerate(W8.press)) { editing = false; selected = nil; drag = .zero }; swallowNextTap = false }
    func choose(_ id: String) {
        guard Date().timeIntervalSince(begunAt) > 0.4 else { return }
        withAnimation(W8.decelerate(W8.press)) { selected = selected == id ? nil : id }
    }
    func resize(_ s: TileSize) {
        guard let id = selected, let i = tiles.firstIndex(where: { $0.id == id }) else { return }
        withAnimation(W8.decelerate(StartGrid.reposition)) { tiles[i].size = s }
        save()
        resized += 1
    }
    func unpin() {
        guard let id = selected else { return }
        withAnimation(W8.decelerate(StartGrid.reposition)) { tiles.removeAll { $0.id == id }; selected = nil }
        save()
    }
    func move(_ id: String, to index: Int) {
        guard let from = tiles.firstIndex(where: { $0.id == id }) else { return }
        let to = max(0, min(tiles.count - 1, index))
        guard from != to else { return }
        withAnimation(W8.decelerate(StartGrid.reposition)) { let t = tiles.remove(at: from); tiles.insert(t, at: to) }
        save()
    }
    func replace(_ t: [StartTile]) { withAnimation(W8.decelerate(StartGrid.reposition)) { tiles = t }; save() }
    func isPinned(_ p: PinRef) -> Bool { tiles.contains { $0.pin?.id == p.id } }
    func pin(_ p: PinRef) {
        guard !isPinned(p) else { return }
        tiles.append(StartTile(id: "pin|" + p.id, kind: .pin, size: .medium, pin: p))
        save()
    }
    func unpin(_ p: PinRef) { tiles.removeAll { $0.pin?.id == p.id }; save() }
    var selectedSize: TileSize? { selected.flatMap { id in tiles.first { $0.id == id }?.size } }
    // The next size a resize steps to: small, medium, wide, large, round again.
    func nextSize() -> TileSize {
        let all = TileSize.allCases
        guard let s = selectedSize, let i = all.firstIndex(of: s) else { return .medium }
        return all[(i + 1) % all.count]
    }
}

// Where each tile sits: rows of four small units, filled top to bottom and left to right (a medium on an even column, a wide
// or large at the left), in blocks of `maxRows` (the W8 hub's height) set side by side, or one block (the panorama).
struct StartPlacement {
    struct Spot { let x: CGFloat; let y: CGFloat; let w: CGFloat; let h: CGFloat }
    var spots: [String: Spot] = [:]
    var size: CGSize = .zero
    init(_ tiles: [StartTile], unit u: CGFloat, gap g: CGFloat, maxRows: Int, blockGap: CGFloat) {
        var blocks: [[[Bool]]] = []
        func free(_ b: Int, _ r: Int, _ c: Int, _ w: Int, _ h: Int) -> Bool {
            if r + h > maxRows { return false }
            for rr in r..<(r + h) { for cc in c..<(c + w) { if rr < blocks[b].count, blocks[b][rr][cc] { return false } } }
            return true
        }
        var maxX: CGFloat = 0, maxY: CGFloat = 0
        for t in tiles {
            let (w, h) = t.size.units
            var placed = false
            var b = 0
            while !placed {
                if b == blocks.count { blocks.append([]) }
                var r = 0
                while r + h <= maxRows, !placed {
                    var c = 0
                    while c + w <= 4, !placed {
                        if c % w == 0 || w == 1, free(b, r, c, w, h) {
                            while blocks[b].count < r + h { blocks[b].append([false, false, false, false]) }
                            for rr in r..<(r + h) { for cc in c..<(c + w) { blocks[b][rr][cc] = true } }
                            let x = CGFloat(b) * (4 * u + 3 * g + blockGap) + CGFloat(c) * (u + g)
                            let y = CGFloat(r) * (u + g)
                            let s = Spot(x: x, y: y, w: CGFloat(w) * u + CGFloat(w - 1) * g, h: CGFloat(h) * u + CGFloat(h - 1) * g)
                            spots[t.id] = s
                            maxX = max(maxX, s.x + s.w); maxY = max(maxY, s.y + s.h)
                            placed = true
                        }
                        c += 1
                    }
                    r += 1
                }
                b += 1
                if b > 40 { break }
            }
        }
        size = CGSize(width: maxX, height: maxY)
    }
}

// The start grid itself, for either home. `medium` is the medium tile's side (WP7's 173 px tile, W8's 150 px).
struct StartGrid: View {
    let medium: CGFloat
    let gap: CGFloat
    var maxRows = 1000
    var blockGap: CGFloat = 40
    // WP7's tilt folded and upright, W8's press on the W8 hub.
    var w8 = false
    let go: (String, Hub, Int?) -> Void
    @Environment(\.openRoute) private var open
    private var layout: StartLayout { StartLayout.shared }
    nonisolated static let reposition = 0.367
    var body: some View {
        let u = floor((medium - gap) / 2)
        let place = StartPlacement(layout.tiles, unit: u, gap: gap, maxRows: maxRows, blockGap: blockGap)
        ZStack(alignment: .topLeading) {
            ForEach(Array(layout.tiles.enumerated()), id: \.element.id) { i, t in
                if let s = place.spots[t.id] {
                    cell(t, s, place, i)
                }
            }
            // W8.1's check on the chosen tile, its own layer over the grid at that tile's corner: hung on the tile's cell or its
            // face it never drew open flat (runs 124-126; the tile was chosen, the others dimmed).
            if w8, layout.editing, let id = layout.selected, let s = place.spots[id] {
                CheckCorner()
                    .position(x: s.x + s.w - 17, y: s.y + 17)
                    .offset(layout.drag)
                    .zIndex(2)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: place.size.width, height: place.size.height, alignment: .topLeading)
        .environment(\.w8Mode, w8)
    }

    @ViewBuilder private func cell(_ t: StartTile, _ s: StartPlacement.Spot, _ place: StartPlacement, _ i: Int) -> some View {
        let editing = layout.editing
        let chosen = layout.selected == t.id
        let dragging = chosen && layout.drag != .zero
        Group {
            if editing {
                // In the edit state a tile is no button (run 107 gate: the Button took the drag as a tap and the tile was
                // let go instead of moved): a tap chooses it, and any tile is dragged straight away, as W8.1's customise
                // did; dragging one chooses it.
                StartTileFace(tile: t).equatable().frame(width: s.w, height: s.h)
                    .contentShape(Rectangle())
                    .onTapGesture { layout.choose(t.id) }
                    .highPriorityGesture(dragGesture(t, s, place))
            } else {
                Button { tap(t) } label: { StartTileFace(tile: t).equatable().frame(width: s.w, height: s.h) }
                    .modifier(TilePress(w8: w8))
                    .contentShape(Rectangle())
                    // The hold only marks the tile (a tick of the haptic); the edit state begins as the finger lifts, through
                    // the button's own release. Begun under the finger, this button was swapped for its edit form while its
                    // tilt's touch recogniser still reported the touch, and SwiftUI aborted (run 112, start-edit crash).
                    .simultaneousGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in layout.hold(t.id) })
            }
        }
        // Open flat W8.1's check in the corner (its bar does the rest); folded and upright WP8's own badges on the chosen tile:
        // unpin on its top right corner, resize on its bottom right (Richard's answer, 12-02).
        .overlay { if chosen && !w8 && layout.drag == .zero { EditBadges(size: CGSize(width: s.w, height: s.h)) } }
        // Dimmed as one picture: dimmed face by face, the stacked faces showed through each other (run 125, ghost titles).
        .compositingGroup()
        // The edit state: the others dim; the chosen one stays whole. Not scaled: each shrunk about its own middle, so the
        // grid's edges broke (a medium tile 13 pt in from the wide one over it; Richard's edit shot, 12-04).
        .opacity(editing && !chosen ? 0.6 : 1)
        .scaleEffect(dragging ? 1.04 : 1)
        .accessibilityLabel(t.kind == .pin ? (t.pin?.label ?? "pinned") : t.kind.name)
        .accessibilityAction(named: "Edit start") { layout.begin(t.id) }
        .modifier(TurnstileOut(index: Home.order(t.id), count: Home.count))
        // Windows 8.1's Start comes in column by column from the right (WinJS enterPage, 83 ms apart): the W8 hub only.
        .modifier(EnterPage(index: w8 ? 1 + Int(s.x / max(1, medium + gap)) : -1, u: 1))
        .offset(chosen ? layout.drag : .zero)
        .zIndex(chosen ? 1 : 0)
        .position(x: s.x + s.w / 2, y: s.y + s.h / 2)
        .animation(W8.decelerate(Self.reposition).delay(min(0.25, Double(i) * 0.033)), value: s.x)
        .animation(W8.decelerate(Self.reposition).delay(min(0.25, Double(i) * 0.033)), value: s.y)
    }

    private func dragGesture(_ t: StartTile, _ s: StartPlacement.Spot, _ place: StartPlacement) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .onChanged { v in
                if layout.selected != t.id { layout.selected = t.id }
                layout.drag = v.translation
            }
            .onEnded { v in
                // Dropped: the tile whose middle is nearest the dragged one's middle gives the place it moves to.
                let cx = s.x + s.w / 2 + v.translation.width, cy = s.y + s.h / 2 + v.translation.height
                let order = layout.tiles.map(\.id)
                var best = order.firstIndex(of: t.id) ?? 0, bestD = CGFloat.infinity
                for (k, id) in order.enumerated() {
                    guard let o = place.spots[id] else { continue }
                    let d = hypot(o.x + o.w / 2 - cx, o.y + o.h / 2 - cy)
                    if d < bestD { bestD = d; best = k }
                }
                withAnimation(W8.decelerate(Self.reposition)) { layout.drag = .zero }
                layout.move(t.id, to: best)
            }
    }

    private func tap(_ t: StartTile) {
        // The release of a hold: the edit state begins now, with the finger off the glass.
        if let p = layout.pending { layout.begin(p); return }
        if layout.swallowNextTap { layout.swallowNextTap = false; return }
        if layout.editing { layout.choose(t.id); return }
        if t.kind == .pin, let p = t.pin { open.go(Go(route: p.route, zoom: nil)); return }
        if let (h, panel) = t.kind.hub { go(t.id, h, panel) }
    }
}

// The press: WP7's tilt toward the finger folded and upright; open flat WinJS's pointerDown (0.975 over 167 ms). The tilt on
// the W8 Start (run 118) cost its pans (35-55 fps against run 116's 60) and its touch recogniser aborted SwiftUI when a pan
// took a tile's view away (run 121).
private struct TilePress: ViewModifier {
    let w8: Bool
    func body(content: Content) -> some View {
        if w8 { content.buttonStyle(W8Press()) } else { content.buttonStyle(Tilt()) }
    }
}

// W8's selection mark: a corner of the accent with a check in it.
private struct CheckCorner: View {
    @Environment(\.w8Mode) private var w8
    var body: some View {
        ZStack(alignment: .topTrailing) {
            Path { p in p.move(to: CGPoint(x: 0, y: 0)); p.addLine(to: CGPoint(x: 34, y: 0)); p.addLine(to: CGPoint(x: 34, y: 34)); p.closeSubpath() }
                .fill(w8 ? W8Theme.shared.pair.accent : S.accent)
            Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white).padding(4)
        }
        .frame(width: 34, height: 34)
        .allowsHitTesting(false)
        .transition(.opacity)
    }
}

// A tile's face by its kind (the live tiles in LFMHome.swift and below).
// Equatable: a resize or a move recomputes the grid, and every tile's face was worked out again with it (run 110 gate:
// 1.29 s frozen on the size key); now only a changed tile is.
struct StartTileFace: View, Equatable {
    let tile: StartTile
    var body: some View {
        switch tile.kind {
        case .now: NowLiveTile()
        case .profile: ProfileLiveTile()
        case .today: TodayLiveTile()
        case .charts: ChartsLiveTile()
        case .library: LibraryLiveTile()
        case .discover: DiscoverLiveTile()
        case .rediscover: RediscoverLiveTile()
        case .history: HistoryLiveTile()
        case .scrobbling: ScrobbleLiveTile()
        case .topArtist: TopArtistLiveTile()
        case .week: ReportLiveTile(days: 7)
        case .month: ReportLiveTile(days: 30)
        case .trend: TrendLiveTile()
        case .loved: LovedLiveTile()
        case .friends: FriendsLiveTile()
        case .pin: if let p = tile.pin { PinnedTile(pin: p) } else { TileIcon(name: "pin") }
        }
    }
}

// MARK: - The edit bar (W8's app bar at the foot: sizes, unpin, done), shown as WinJS showEdgeUI

struct StartEditBar: View {
    private var layout: StartLayout { StartLayout.shared }
    @State private var open = false
    @State private var adding = false
    var body: some View {
        if layout.editing {
            // Three buttons, so all fit the folded screen (six put "done" off its edge, run 98): resize steps through
            // small, medium, wide, large as W8.1's resize did; unpin; done.
            AppBar(open: $open) {
                Button { layout.resize(next(layout.selectedSize)) } label: {
                    // One glyph, WP8's resize arrow (Richard's edit shot, 12-04: the next size's shape, a filled square, read
                    // as a stop button).
                    AppBarIcon(icon: "arrow.up.left.and.arrow.down.right", label: "resize", dim: layout.selected == nil)
                }
                .buttonStyle(W8Press()).disabled(layout.selected == nil)
                Button { layout.unpin() } label: { AppBarIcon(icon: "pin.slash", label: "unpin", dim: layout.selected == nil) }
                    .buttonStyle(W8Press()).disabled(layout.selected == nil)
                Button { adding = true } label: { AppBarIcon(icon: "plus", label: "add") }
                    .buttonStyle(W8Press())
                Button { layout.end() } label: { AppBarIcon(icon: "checkmark", label: "done") }
                    .buttonStyle(W8Press())
            }
            .cover(isPresented: $adding) { PaneReader { AddTilesView { adding = false } } }
            .transition(.offset(y: 70).combined(with: .opacity))
        }
    }
    private func next(_ s: TileSize?) -> TileSize {
        let all = TileSize.allCases
        guard let s, let i = all.firstIndex(of: s) else { return .medium }
        return all[(i + 1) % all.count]
    }
}

// MARK: - Pin to Start, on an artist's, album's or song's page

struct PinToStart: View {
    let pin: PinRef
    private var layout: StartLayout { StartLayout.shared }
    var body: some View {
        let pinned = layout.isPinned(pin)
        Button {
            withAnimation(W8.decelerate(W8.press)) { if pinned { layout.unpin(pin) } else { layout.pin(pin) } }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: pinned ? "pin.slash" : "pin")
                Text(pinned ? "unpin from start" : "pin to start").font(.zune(.body))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14).padding(.vertical, 10)
            .wpButton()
        }
        .buttonStyle(Tilt())
        .accessibilityLabel(pinned ? "Unpin from Start" : "Pin to Start")
    }
}

// MARK: - The new live tiles

private extension Store {
    // Plays over the `days` days to today, and over the same span before it.
    func span(_ days: Int) -> (now: Int, before: Int) {
        let d = insights.days, today = LocalDay.today
        let now = (0..<days).reduce(0) { $0 + (d[today - $1] ?? 0) }
        let before = (days..<(2 * days)).reduce(0) { $0 + (d[today - $1] ?? 0) }
        return (now, before)
    }
}
private func change(_ now: Int, _ before: Int) -> String {
    guard before > 0 else { return "" }
    let p = Int((Double(now - before) / Double(before) * 100).rounded())
    return p == 0 ? "level with before" : "\(p > 0 ? "↑" : "↓") \(abs(p)) %"
}

// His top artist this week, their photo (or their cover) full-bleed; on the back, the next two.
struct TopArtistLiveTile: View {
    private var store: Store { Store.shared }
    var body: some View {
        let w = store.insights.week
        if let a = w.first {
            let cover = ArtRef(artist: a.name, album: a.album, url: a.image)
            LiveTile(id: "topArtist", name: "top artist", motion: .peek, fill: tileColor(cover),
                     w8Face: W8Face(icon: "star", header: a.name, body: "\(number(a.plays)) plays this week" + (w.count > 1 ? "\nthen \(w[1].name)" : ""), picture: true)) {
                TileCover(ref: ArtistPhotos.shared.plain(a.name) ?? cover, px: 600)
            } back: {
                VStack(alignment: .leading, spacing: 2) {
                    Spacer(minLength: 0)
                    Text(a.name).font(.zune(size: 22, .semibold)).foregroundStyle(.white).lineLimit(1)
                    Text("\(number(a.plays)) plays this week" + (w.count > 1 ? " · then \(w[1].name)" : ""))
                        .font(.zune(size: 15)).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
                        .padding(.bottom, 28)
                }
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            }
        } else {
            LiveTile(id: "topArtist", name: "top artist", w8Face: W8Face(icon: "star")) { TileIcon(name: "star") } back: { TileIcon(name: "star") }
        }
    }
}

// The week's or the month's report: his plays, and against the span before; on the back, who led it.
struct ReportLiveTile: View {
    let days: Int
    private var store: Store { Store.shared }
    var body: some View {
        let s = store.span(days)
        let name = days == 7 ? "this week" : "this month"
        LiveTile(id: "report\(days)", name: name, fill: days == 7 ? Z.magenta : Color(red: 0.36, green: 0.16, blue: 0.62),
                 w8Face: W8Face(icon: days == 7 ? "chart.bar.xaxis" : "calendar",
                                header: s.before > 0 ? change(s.now, s.before) : nil,
                                body: "on the " + (days == 7 ? "week" : "month") + " before" + (days == 7 ? store.insights.week.first.map { "\nled by \($0.name)" } ?? "" : ""),
                                block: (number(s.now), "plays " + name))) {
            TileWords(big: number(s.now), line: s.before > 0 ? change(s.now, s.before) + " on the " + (days == 7 ? "week" : "month") + " before" : "plays", small: days == 7 ? "week" : "month")
        } back: {
            if days == 7, let a = store.insights.week.first {
                TileWords(big: a.name, line: "led the week, \(number(a.plays)) plays", small: "week")
            } else {
                TileWords(big: compact(s.now / max(days, 1)), line: "plays a day", small: "month")
            }
        }
    }
}

// His count, and which way it is going (this week against last).
struct TrendLiveTile: View {
    private var store: Store { Store.shared }
    var body: some View {
        let s = store.span(7)
        LiveTile(id: "trend", name: "scrobbles", fill: Color(red: 0.0, green: 0.45, blue: 0.47),
                 w8Face: W8Face(icon: "chart.line.uptrend.xyaxis", header: number(s.now), body: "this week" + (s.before > 0 ? "\n" + change(s.now, s.before) : ""),
                                block: (store.profile.map { compact($0.playcount) } ?? "–", "scrobbles"))) {
            TileWords(big: store.profile.map { compact($0.playcount) } ?? "–", line: s.before > 0 ? change(s.now, s.before) : "scrobbles")
        } back: {
            TileWords(big: number(s.now), line: "this week")
        }
    }
}

// Loved tracks: four of their covers; on the back, how many.
struct LovedLiveTile: View {
    @State private var loved: [Loved] = Loved.kept()
    var body: some View {
        let covers = loved.compactMap { l in l.image.map { ArtRef(artist: l.artist, album: l.title, url: $0) } }.prefix(4)
        LiveTile(id: "loved", name: "loved", fill: tileColor(covers.first),
                 w8Face: W8Face(icon: "heart", header: loved.isEmpty ? nil : number(loved.count), body: loved.first.map { "latest: \($0.title)" } ?? "loved tracks", picture: covers.count == 4)) {
            if covers.count == 4 {
                Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                    GridRow { TileCover(ref: covers[covers.startIndex], px: 160); TileCover(ref: covers[covers.startIndex + 1], px: 160) }
                    GridRow { TileCover(ref: covers[covers.startIndex + 2], px: 160); TileCover(ref: covers[covers.startIndex + 3], px: 160) }
                }
            } else { TileIcon(name: "heart") }
        } back: {
            TileWords(big: loved.isEmpty ? "–" : number(loved.count), line: loved.first.map { "latest: \($0.title)" } ?? "loved tracks")
        }
        .task {
            guard loved.isEmpty else { return }
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if let l = await Loved.load() { loved = l }
        }
    }
}

// What his friends last played (Last.fm no longer sends it with the friends list: each friend's latest scrobble is asked
// for, six at most, every fifteen minutes).
@MainActor @Observable final class Friends {
    static let shared = Friends()
    struct Heard: Identifiable, Sendable { var id: String { name }; let name: String; let track: String; let artist: String; let image: String?; let now: Bool }
    private(set) var heard: [Heard] = []
    @ObservationIgnored private var asked: Date = .distantPast
    func load() async {
        guard Date().timeIntervalSince(asked) > 900 else { return }
        asked = Date()
        guard let j = try? await LastFM.shared.call("user.getfriends", ["user": LastFM.shared.user, "limit": "50"], fresh: 3600, lane: .background) else { return }
        let names = j["friends"]["user"].array.compactMap { $0["name"].string }.prefix(6)
        var out: [Heard] = []
        for n in names {
            guard let r = try? await LastFM.shared.call("user.getrecenttracks", ["user": n, "limit": "1"], fresh: 600, lane: .background),
                  let t = r["recenttracks"]["track"].array.first else { continue }
            let img = t["image"].array.last?["#text"].string
            out.append(Heard(name: n, track: t["name"].string ?? "", artist: t["artist"]["#text"].string ?? t["artist"]["name"].string ?? "",
                             image: (img?.isEmpty ?? true) ? nil : img, now: t["@attr"]["nowplaying"].string == "true"))
        }
        // Who's listening now first, then the rest as Last.fm listed them.
        heard = out.sorted { $0.now && !$1.now }
    }
}
struct FriendsLiveTile: View {
    private var friends: Friends { Friends.shared }
    var body: some View {
        let f = friends.heard.first
        LiveTile(id: "friends", name: "friends", motion: f?.image != nil ? .peek : .flip, fill: tileColor(f.map { ArtRef(artist: $0.artist, album: $0.track, url: $0.image) }),
                 w8Face: W8Face(icon: "person.2", header: f?.name, body: f.map { ($0.now ? "now: " : "") + $0.track + "\n" + $0.artist }, picture: f?.image != nil)) {
            if let f, f.image != nil { TileCover(ref: ArtRef(artist: f.artist, album: f.track, url: f.image), px: 300) }
            else { TileIcon(name: "person.2") }
        } back: {
            if let f {
                TileWords(big: f.name, line: (f.now ? "now: " : "") + f.track + " · " + f.artist)
            } else {
                TileWords(big: "–", line: "friends")
            }
        }
        .task { try? await Task.sleep(nanoseconds: 4_000_000_000); await friends.load() }
    }
}

// A pinned artist, album or song: its picture, its name.
struct PinnedTile: View {
    let pin: PinRef
    var body: some View {
        let photo = pin.kind == .artist ? ArtistPhotos.shared.plain(pin.artist) : nil
        LiveTile(id: "pin|" + pin.id, name: pin.label.lowercased(), motion: .peek, fill: tileColor(pin.ref),
                 w8Face: W8Face(icon: pin.kind == .artist ? "music.mic" : pin.kind == .album ? "square.stack" : "music.note", header: pin.label,
                                body: pin.kind == .artist ? "artist" : pin.kind == .album ? "album\n\(pin.artist)" : "song\n\(pin.artist)", picture: photo != nil || pin.image != nil)) {
            if let r = photo ?? (pin.image != nil ? pin.ref : nil) { TileCover(ref: r, px: 400) } else { TileIcon(name: pin.kind == .artist ? "music.mic" : pin.kind == .album ? "square.stack" : "music.note") }
        } back: {
            TileWords(big: pin.label, line: pin.kind == .artist ? "artist" : pin.kind == .album ? "album · \(pin.artist)" : "song · \(pin.artist)")
        }
        .task { if pin.kind == .artist { await ArtistPhotos.shared.prepare(pin.artist) } }
    }
}

// MARK: - Adding tiles (Richard, 12-02: "ability to add tiles is paramount")

// Windows 8.1's way to put things on Start from Start itself: the All apps view, reached by the arrow at the end of Start
// (and "add" in the edit state's bar), listing everything that can be pinned, grouped: the live tiles not on Start yet,
// then his top artists this week, his recent albums and songs. A tap pins it (it lands at the end of Start, to be moved
// and resized there) or unpins it. WinJS enterContent (40 px, 550 ms move, 170 ms fade) as the list comes in.
extension StartLayout {
    static let builtIns: [TileKind] = [.now, .profile, .today, .topArtist, .week, .month, .charts, .library, .discover, .rediscover,
                                       .history, .scrobbling, .trend, .loved, .friends]
    func has(_ k: TileKind) -> Bool { tiles.contains { $0.kind == k } }
    func add(_ k: TileKind) {
        guard !has(k) else { return }
        var t = tiles
        t.append(StartTile(id: k.rawValue + "|" + String(Int(Date().timeIntervalSince1970)), kind: k, size: k == .now || k == .discover || k == .scrobbling || k == .topArtist ? .wide : .medium))
        replace(t)
    }
    func remove(_ k: TileKind) { replace(tiles.filter { $0.kind != k }) }
}

// The arrow at the end of Start that opens All apps (W8.1's ⌄ in a circle, at Start's foot).
struct AllTilesArrow: View {
    @State private var open = false
    var body: some View {
        Button { open = true } label: {
            HStack(spacing: 10) {
                Image(systemName: "chevron.down").font(.system(size: 15, weight: .semibold))
                    .frame(width: 34, height: 34).overlay { Circle().strokeBorder(.white, lineWidth: 2) }
                Text("add tiles").font(.zuneLower(size: 20)).foregroundStyle(.white)
            }
            .foregroundStyle(.white)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(W8Press())
        .accessibilityLabel("Add tiles to Start")
        .cover(isPresented: $open) { PaneReader { AddTilesView { open = false } } }
        .task {
            // The build's film of adding a tile (-pose addtiles): opened as Start comes up.
            if Pose.name == "addtiles", !AllTilesArrow.posed { AllTilesArrow.posed = true; try? await Task.sleep(nanoseconds: 1_500_000_000); open = true }
        }
    }
    @MainActor static var posed = false
}

struct AddTilesView: View {
    let done: () -> Void
    private var layout: StartLayout { StartLayout.shared }
    private var store: Store { Store.shared }
    @State private var shown = false
    var body: some View {
        let artists = Array(store.insights.week.prefix(12))
        let albums = Array(Quickplay.albums(store.recent).prefix(12))
        var seen = Set<String>()
        let songs = Array(store.recent.filter { seen.insert(($0.artist + "|" + $0.title).lowercased()).inserted }.prefix(12))
        ZStack(alignment: .topLeading) {
            if W8.on { W8Background() } else { Color(white: 0.075).ignoresSafeArea() }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if W8.on {
                        group("start colour")
                        W8PairPicker().padding(.bottom, 6)
                    }
                    if !artists.isEmpty { group("artists") }
                    ForEach(Array(artists.enumerated()), id: \.element.id) { i, a in
                        let p = PinRef(kind: .artist, artist: a.name, album: a.album, image: a.image)
                        row(i, cover: p.ref, title: a.name, sub: "\(number(a.plays)) plays this week", on: layout.isPinned(p)) { toggle(p) }
                    }
                    if !albums.isEmpty { group("albums") }
                    ForEach(Array(albums.enumerated()), id: \.element.id) { i, e in
                        let p = PinRef(kind: .album, artist: e.artist, album: e.album, image: e.image)
                        row(i, cover: p.ref, title: e.album, sub: e.artist, on: layout.isPinned(p)) { toggle(p) }
                    }
                    if !songs.isEmpty { group("songs") }
                    ForEach(Array(songs.enumerated()), id: \.element.id) { i, s in
                        let p = PinRef(kind: .track, artist: s.artist, album: s.album, title: s.title, image: s.image)
                        row(i, cover: s.art, title: s.title, sub: s.artist, on: layout.isPinned(p)) { toggle(p) }
                    }
                    group("tiles")
                    ForEach(Array(StartLayout.builtIns.enumerated()), id: \.element) { i, k in
                        row(i, icon: icon(k), title: k.name, sub: "live tile", on: layout.has(k)) {
                            if layout.has(k) { layout.remove(k) } else { layout.add(k) }
                        }
                    }
                }
                .padding(.horizontal, S.margin)
                .padding(.top, 96)
                .padding(.bottom, 40)
                // WinJS enterContent: from 40 px right, the move 550 ms and the fade 170 ms on the decelerate curve.
                .offset(x: shown ? 0 : W8.enterContentOffset)
                .animation(W8.decelerate(W8.enterContentMove), value: shown)
                .opacity(shown ? 1 : 0)
                .animation(W8.decelerate(W8.enterContentFade), value: shown)
            }
            .scrollIndicators(.hidden)
            HStack(alignment: .firstTextBaseline) {
                Text("add tiles").font(.zuneLower(size: 42)).foregroundStyle(.white).lineLimit(1)
                Spacer()
                Button(action: done) {
                    Image(systemName: "checkmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 42, height: 42).overlay { Circle().strokeBorder(.white, lineWidth: 2) }
                        .contentShape(Rectangle())
                }
                .buttonStyle(W8Press())
                .accessibilityLabel("Done")
            }
            .padding(.horizontal, S.margin)
            .padding(.top, 24)
            .background { if W8.on { W8Theme.shared.pair.background.opacity(0.92) } else { Color(white: 0.075) } }
        }
        .onAppear { shown = true }
    }
    private func toggle(_ p: PinRef) { if layout.isPinned(p) { layout.unpin(p) } else { layout.pin(p) } }
    private func group(_ name: String) -> some View {
        Text(name).font(.zuneLower(size: 22)).foregroundStyle(.white.opacity(0.7)).padding(.top, 18).padding(.bottom, 6)
    }
    private func icon(_ k: TileKind) -> String {
        switch k {
        case .now: return "music.note"; case .profile: return "person"; case .today: return "sun.max"; case .topArtist: return "star"
        case .week: return "calendar"; case .month: return "calendar.badge.clock"; case .charts: return "chart.bar"; case .library: return "square.stack"
        case .discover: return "sparkles"; case .rediscover: return "arrow.counterclockwise"; case .history: return "clock"
        case .scrobbling: return "dot.radiowaves.left.and.right"; case .trend: return "chart.line.uptrend.xyaxis"; case .loved: return "heart"
        case .friends: return "person.2"; case .pin: return "pin"
        }
    }
    @ViewBuilder private func row(_ i: Int, icon: String? = nil, cover: ArtRef? = nil, title: String, sub: String, on: Bool, tap: @escaping () -> Void) -> some View {
        Button(action: { withAnimation(W8.decelerate(W8.press)) { tap() } }) {
            HStack(spacing: 14) {
                Group {
                    if let cover { ArtView(cover, px: 120, corner: 0) }
                    else if let icon { Image(systemName: icon).font(.system(size: 20)).foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity).background(W8.on ? W8Theme.tile(title) : Z.magenta) }
                }
                .frame(width: 46, height: 46).clipped()
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.zune(.body)).foregroundStyle(.white).lineLimit(1)
                    Text(sub).font(.zune(.caption)).foregroundStyle(S.soft).lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: on ? "checkmark.circle.fill" : "plus.circle").font(.system(size: 22)).foregroundStyle(on ? (W8.on ? W8Theme.shared.pair.accent : S.accent) : .white.opacity(0.8))
                    .accessibilityLabel(on ? "Pinned" : "Pin to Start")
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(W8Press())
    }
}


// WP8's edit badges on the chosen tile (Windows Phone 8 Start's customise): white discs, a little over each corner, the
// pin crossed out on the top right (unpin) and the arrow on the bottom right (resize, pointing to the size it goes to).
private struct EditBadges: View {
    let size: CGSize
    private var layout: StartLayout { StartLayout.shared }
    private let d: CGFloat = 36
    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            badge("pin.slash", "Unpin") { withAnimation(W8.decelerate(StartGrid.reposition)) { layout.unpin() } }
                .position(x: size.width - d / 2 + 6, y: d / 2 - 6)
            badge(layout.nextSize().units.w > (layout.selectedSize?.units.w ?? 2) || layout.nextSize() == .large ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left", "Resize") {
                layout.resize(layout.nextSize())
            }
            .position(x: size.width - d / 2 + 6, y: size.height - d / 2 + 6)
        }
        .frame(width: size.width, height: size.height)
        .transition(.scale(scale: 0.6).combined(with: .opacity))
    }
    private func badge(_ icon: String, _ label: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(.black)
                .frame(width: d, height: d)
                .background(Circle().fill(.white))
                .contentShape(Circle().inset(by: -6))
        }
        .buttonStyle(Tilt())
        .accessibilityLabel(label)
    }
}
