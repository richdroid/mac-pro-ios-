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
        case .week, .month, .trend: return (.profile, 1)
        case .friends: return (.profile, 3)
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
        #if canImport(UIKit)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        #endif
        // Confirmed after the finger already lifted (a hold just over half a second): its release has passed, so now.
        if TouchClock.shared.fingers == 0 { if TouchClock.shared.held() { begin(id) }; return }
        pending = id
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            // Never under a finger: wait for the glass to be clear.
            while TouchClock.shared.fingers > 0, pending == id { try? await Task.sleep(nanoseconds: 100_000_000) }
            // Only a press that really stayed still on the glass (a pan or a scroll that took the touch over is no hold).
            guard pending == id else { return }
            pending = nil
            if TouchClock.shared.held() { begin(id) }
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
        // Pinned from a place that had no picture for it at hand (a row, a word): its cover found, so the tile is a picture
        // from the start, never an icon (Richard, 12-08: "the text only tiles look stupid").
        guard p.image == nil else { return }
        Task { @MainActor in
            var url: String?
            switch p.kind {
            case .artist: url = await ArtistArt.ref(p.artist).url
            case .album, .track: url = await HistoryDB.reader.artURL(p.artist, p.album)
            }
            guard let url, let i = tiles.firstIndex(where: { $0.pin?.id == p.id }) else { return }
            tiles[i].pin?.image = url
            save()
        }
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
    init(_ tiles: [StartTile], unit u: CGFloat, gap g: CGFloat, maxRows: Int, blockGap: CGFloat, groupGap: CGFloat = 0) {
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
                            // W8.1 Start's groups: three columns to a group, 80 u between groups (fable-audit-1209 fix 14).
                            let x = CGFloat(b) * (4 * u + 3 * g + blockGap) + CGFloat(b / 3) * max(0, groupGap - blockGap) + CGFloat(c) * (u + g)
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
    var groupGap: CGFloat = 0
    // WP7's tilt folded and upright, W8's press on the W8 hub.
    var w8 = false
    let go: (String, Hub, Int?) -> Void
    @Environment(\.openRoute) private var open
    private var layout: StartLayout { StartLayout.shared }
    nonisolated static let reposition = 0.367
    var body: some View {
        let u = floor((medium - gap) / 2)
        let place = StartPlacement(layout.tiles, unit: u, gap: gap, maxRows: maxRows, blockGap: blockGap, groupGap: groupGap)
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
                    // Not while the hub pans under the finger (run 134 gate, blocker 2: open flat a pan began the edit state).
                    .simultaneousGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in
                        guard !HomeSwipe.moving, !Store.shared.scrolling, !PagerSwipe.moving else { return }
                        TouchClock.shared.confirmHold {
                            guard !HomeSwipe.moving, !Store.shared.scrolling, !PagerSwipe.moving else { return }
                            layout.hold(t.id)
                        }
                    })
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
        // Moved by the edit state only (a tile moved, resized or unpinned). A new size (a fold, a turn) places them at once:
        // run 176 review, #40 (posture-home 22.0-22.3), after a fold Start stood with its tiles where a passing size put them
        // and they glided to the real places under a busy main thread, read as a cut.
        .animation(editing ? W8.decelerate(Self.reposition).delay(min(0.25, Double(i) * 0.033)) : nil, value: s.x)
        .animation(editing ? W8.decelerate(Self.reposition).delay(min(0.25, Double(i) * 0.033)) : nil, value: s.y)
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
        // The release of a hold: the edit state begins now, with the finger off the glass. Only if this press itself was
        // the hold (its own touch times): a quick tap never begins it (run 134 gate, blocker 2: a 0.05 s tap open flat did).
        if let p = layout.pending {
            layout.pending = nil
            if TouchClock.shared.held() { layout.begin(p); return }
        }
        if layout.swallowNextTap { layout.swallowNextTap = false; return }
        // A hold let go before its confirmation (0.12 s after the long press) set it pending: the edit state follows from
        // the hold's own timer; the lift opens nothing. A pan's lift opens nothing either (run 140 blocker 2).
        if !layout.editing, TouchClock.shared.held() || TouchClock.shared.swiped { return }
        if layout.editing { layout.choose(t.id); return }
        if t.kind == .pin, let p = t.pin { open.go(Go(route: p.route, zoom: nil)); return }
        // The week's and month's tiles open their report (fable-audit-1209 §2 item 5).
        if t.kind == .week || t.kind == .month { open.report(t.kind == .week ? 7 : 30); return }
        // The loved tile opens Library on its loved shelf (run 136 gate: it opened on whatever shelf was last left, artists).
        if t.kind == .loved { LibraryModel.shared.shelf = .loved }
        if let (h, panel) = t.kind.hub { go(t.id, h, panel) }
    }
}

// The press: WP7's tilt toward the finger folded and upright; open flat Windows 8 Start's tilt (W8TiltPress: no recogniser
// per tile, unlike runs 118/121's, which cost the pans and crashed).
private struct TilePress: ViewModifier {
    let w8: Bool
    func body(content: Content) -> some View {
        if w8 { content.buttonStyle(W8TiltPress()) } else { content.buttonStyle(Tilt()) }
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

// Windows 8.1's app bar for Start's customise (open flat and sideways; folded and upright the chosen tile carries WP8's
// badges): an 88 px band in Start's own colour darkened along the foot; the selection's commands at the left (unpin from
// Start, resize, which opens a flyout of the four sizes), the global ones at the right (colour, done); each a 40 px ring with
// its name always under it, no ellipsis; in and out as WinJS showEdgeUI, 367 ms on cubic-bezier(0.1, 0.9, 0.2, 1)
// (fable-audit-1209 fix 6; the WP7 application bar stood here).
struct StartEditBar: View {
    private var layout: StartLayout { StartLayout.shared }
    @State private var sizes = false
    @State private var colour = false
    static var band: CGFloat { 88 }
    var body: some View {
        if layout.editing {
            GeometryReader { g in
                let none = layout.selected == nil
                HStack(alignment: .top, spacing: 0) {
                    command("pin.slash", "unpin from Start", dim: none) { layout.unpin() }
                    command("arrow.up.left.and.arrow.down.right", "resize", dim: none) { withAnimation(W8.decelerate(0.367)) { sizes.toggle() } }
                        .overlay(alignment: .bottom) { if sizes && !none { sizeFlyout.offset(y: -Self.band + 4).transition(.opacity) } }
                    Spacer(minLength: 20)
                    command("paintpalette", "colour") { colour = true }
                    command("checkmark", "done") { sizes = false; layout.end() }
                }
                .padding(.horizontal, 24)
                .padding(.top, 10)
                .frame(width: g.size.width, height: Self.band + max(0, g.safeAreaInsets.bottom), alignment: .top)
                .background(W8Theme.shared.pair.background.mix(with: .black, by: 0.35).ignoresSafeArea(edges: [.bottom, .horizontal]))
                .frame(maxHeight: .infinity, alignment: .bottom)
            }
            .frame(height: Self.band)
            .cover(isPresented: $colour) { PaneReader { StartColourView { colour = false } } }
            .transition(.offset(y: Self.band).animation(W8.decelerate(0.367)))
            .onChange(of: layout.selected) { _, _ in sizes = false }
        }
    }
    private func command(_ icon: String, _ name: String, dim: Bool = false, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 15, weight: .regular))
                    .frame(width: 40, height: 40).overlay { Circle().strokeBorder(.white, lineWidth: 2) }
                Text(name).font(.w8UI(12)).lineLimit(1).fixedSize()
            }
            .foregroundStyle(.white.opacity(dim ? 0.4 : 1))
            .frame(minWidth: 72)
            .contentShape(Rectangle())
        }
        .buttonStyle(W8Press())
        .disabled(dim)
        .accessibilityLabel(name)
    }
    // The four sizes, as W8.1's resize menu listed them; the current one checked.
    private var sizeFlyout: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(TileSize.allCases, id: \.self) { z in
                Button { layout.resize(z); withAnimation(W8.decelerate(0.367)) { sizes = false } } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark").font(.system(size: 12, weight: .semibold)).opacity(layout.selectedSize == z ? 1 : 0)
                        Text(z.rawValue).font(.w8UI(15))
                    }
                    .foregroundStyle(.black)
                    .padding(.horizontal, 14)
                    .frame(width: 150, height: 40, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(W8Press())
            }
        }
        .padding(.vertical, 6)
        .background(Color.white)
        .overlay(Rectangle().strokeBorder(Color(white: 0.55), lineWidth: 2))
        .fixedSize()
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

// The week's or the month's report: its days as bars with his plays over them (a picture of the span, never a bare figure
// on a colour; 12-08); on the back, against the span before, and who led it.
struct ReportLiveTile: View {
    let days: Int
    private var store: Store { Store.shared }
    var body: some View {
        let s = store.span(days)
        let name = days == 7 ? "this week" : "this month"
        let today = LocalDay.today
        let bars = (0..<days).reversed().map { store.insights.days[today - $0] ?? 0 }
        // Behind the live words, the week's leader (the month: the week's second, so the two tiles side by side differ).
        let w = store.insights.week
        let lead = days == 7 ? w.first : (w.count > 1 ? w[1] : w.first)
        let backdrop = lead.map { ArtistPhotos.shared.plain($0.name) ?? ArtRef(artist: $0.name, album: $0.album, url: $0.image) }
        LiveTile(id: "report\(days)", name: name, fill: days == 7 ? Z.magenta : Color(red: 0.36, green: 0.16, blue: 0.62),
                 w8Face: W8Face(icon: days == 7 ? "chart.bar.xaxis" : "calendar",
                                header: number(s.now) + " plays",
                                body: (s.before > 0 ? change(s.now, s.before) + " on the " + (days == 7 ? "week" : "month") + " before" : "")
                                    + (days == 7 ? store.insights.week.first.map { "\nled by \($0.name)" } ?? "" : ""),
                                picture: true, backdrop: backdrop)) {
            // The bars over the week's artist, darkened, never a big number on flat colour (Richard 12-04 "knockoff
            // territory"; fidelity-audit-1214 F28, run 144 home-open: "769" on flat magenta).
            ZStack {
                if let backdrop { TileCover(ref: backdrop, px: 300).overlay(Color.black.opacity(0.5)) }
                TileBars(values: bars, figure: number(s.now))
            }
        } back: {
            if days == 7, let a = store.insights.week.first {
                TileWords(big: a.name, line: "led the week, \(number(a.plays)) plays", small: "week")
            } else {
                TileWords(big: s.before > 0 ? change(s.now, s.before) : compact(s.now / max(days, 1)), line: s.before > 0 ? "on the month before" : "plays a day", small: "month")
            }
        }
    }
}

// His count, and which way it is going: the last twelve weeks as bars; on the back, this week.
struct TrendLiveTile: View {
    private var store: Store { Store.shared }
    var body: some View {
        let s = store.span(7)
        let today = LocalDay.today
        let weeks = (0..<12).reversed().map { w in (0..<7).reduce(0) { $0 + (store.insights.days[today - w * 7 - $1] ?? 0) } }
        LiveTile(id: "trend", name: "scrobbles", fill: Color(red: 0.0, green: 0.45, blue: 0.47),
                 w8Face: W8Face(icon: "chart.line.uptrend.xyaxis", header: number(s.now), body: "this week" + (s.before > 0 ? "\n" + change(s.now, s.before) : ""), picture: true,
                                backdrop: store.recent.first?.art ?? store.insights.week.first.map { ArtRef(artist: $0.name, album: $0.album, url: $0.image) })) {
            TileBars(values: weeks, figure: store.profile.map { compact($0.playcount) } ?? "–")
        } back: {
            TileWords(big: number(s.now), line: "this week" + (s.before > 0 ? " · " + change(s.now, s.before) : ""))
        }
    }
}

// Loved tracks: four of their covers; on the back, how many.
struct LovedLiveTile: View {
    @State private var loved: [Loved] = Loved.kept()
    var body: some View {
        let covers = loved.compactMap { l in l.image.map { ArtRef(artist: l.artist, album: l.title, url: $0) } }.prefix(4)
        LiveTile(id: "loved", name: "loved", fill: tileColor(covers.first),
                 w8Face: W8Face(icon: "heart", header: loved.isEmpty ? nil : number(loved.count), body: loved.first.map { "latest: \($0.title)" } ?? "loved songs", picture: covers.count == 4)) {
            if covers.count == 4 {
                Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                    GridRow { TileCover(ref: covers[covers.startIndex], px: 160); TileCover(ref: covers[covers.startIndex + 1], px: 160) }
                    GridRow { TileCover(ref: covers[covers.startIndex + 2], px: 160); TileCover(ref: covers[covers.startIndex + 3], px: 160) }
                }
            } else { TileIcon(name: "heart") }
        } back: {
            TileWords(big: loved.isEmpty ? "–" : number(loved.count), line: loved.first.map { "latest: \($0.title)" } ?? "loved songs")
        }
        .task {
            guard loved.isEmpty else { return }
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if let l = await Loved.load() { loved = l }
        }
    }
}

// What his friends last played (Last.fm no longer sends it with the friends list: each friend's latest scrobble is asked
// for, every one of them, in the background lane, every fifteen minutes). All his friends, every page (function-audit-1214
// F2: 6 of his 55, in Last.fm's order): who's listening now first, then the most recent.
@MainActor @Observable final class Friends {
    static let shared = Friends()
    struct Heard: Identifiable, Sendable {
        var id: String { name }; let name: String; let track: String; let artist: String; let image: String?; let now: Bool; var when: Int = 0
        // Their own picture on Last.fm (user.getFriends), when they have one.
        var avatar: String? = nil
        // The cover of what they played last.
        var cover: ArtRef { ArtRef(artist: artist, album: track, url: image) }
    }
    private(set) var heard: [Heard] = []
    @ObservationIgnored private var asked: Date = .distantPast
    func load() async {
        guard Date().timeIntervalSince(asked) > 900 else { return }
        asked = Date()
        var names: [String] = []
        var faces: [String: String] = [:]
        var page = 1
        while page <= 10 {
            guard let j = try? await LastFM.shared.call("user.getfriends", ["user": LastFM.shared.user, "limit": "200", "page": "\(page)"], fresh: 3600, lane: .background) else { break }
            for u in j["friends"]["user"].array {
                guard let n = u["name"].string else { continue }
                names.append(n)
                // Last.fm's stand-in face (its grey star) is no face.
                if let a = u["image"].array.last?["#text"].string, !a.isEmpty, !a.contains("2a96cbd8b46e442fc41c2b86b821562f") { faces[n] = a }
            }
            if page >= (j["friends"]["@attr"]["totalPages"].int ?? 1) { break }
            page += 1
        }
        var out: [Heard] = []
        for (i, n) in names.enumerated() {
            guard let r = try? await LastFM.shared.call("user.getrecenttracks", ["user": n, "limit": "1"], fresh: 600, lane: .background),
                  let t = r["recenttracks"]["track"].array.first else { continue }
            let img = t["image"].array.last?["#text"].string
            let now = t["@attr"]["nowplaying"].string == "true"
            out.append(Heard(name: n, track: t["name"].string ?? "", artist: t["artist"]["#text"].string ?? t["artist"]["name"].string ?? "",
                             image: (img?.isEmpty ?? true) ? nil : img, now: now, when: now ? Int.max : (t["date"]["uts"].int ?? 0), avatar: faces[n]))
            // Shown as they come, a few at a time, not after 55 calls.
            if i % 8 == 7 || i == names.count - 1 { heard = out.sorted { $0.when > $1.when } }
        }
        heard = out.sorted { $0.when > $1.when }
    }
}
struct FriendsLiveTile: View {
    private var friends: Friends { Friends.shared }
    // WP8's People tile: his friends' faces in a grid, one cell turning to another face every few seconds (FlipMosaic);
    // a friend with no face of their own shows the cover of what they played last. Faces only when they differ (Last.fm
    // hands everyone without one the same picture).
    static func faces(_ heard: [Friends.Heard]) -> [ArtRef] {
        let own = heard.compactMap(\.avatar)
        if Set(own).count >= max(2, heard.count / 2) {
            return heard.map { f in f.avatar.map { ArtRef(artist: "friend " + f.name, album: "", url: $0) } ?? f.cover }
        }
        return heard.filter { $0.image != nil }.map(\.cover)
    }
    var body: some View {
        let f = friends.heard.first
        let faces = Self.faces(friends.heard)
        LiveTile(id: "friends", name: "friends", motion: .flip, fill: tileColor(f?.cover),
                 w8Face: W8Face(icon: "person.2", header: f?.name, body: f.map { ($0.now ? "now: " : "") + $0.track + "\n" + $0.artist }, picture: !faces.isEmpty)) {
            if faces.count >= 2 { FlipMosaic(refs: faces, px: 120) }
            else if let f, f.image != nil { TileCover(ref: f.cover, px: 300) }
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

// MARK: - Adding tiles (Richard, 12-02: "ability to add tiles is paramount"; 12-08: "it should be like … how it would act on
// like the native operating system … there shouldn't be like a button")

// Nothing is added from a page of its own any more: everything that can be a tile is pinned from its own menu (press and
// hold, "pin to start", LFMPin.swift): an artist, album or song wherever it shows, a word of home's menu, a tile of the
// menu's list (TileList). Pinned, it lands at the end of Start, to be moved and resized there.
extension StartLayout {
    static let builtIns: [TileKind] = [.now, .profile, .today, .topArtist, .week, .month, .charts, .library, .discover, .rediscover,
                                       .history, .scrobbling, .loved, .friends]
    // The tiles home's menu lists under its words (the app list's own entries; each hub pins from its word). Not "scrobbles"
    // (a bare count; 12-08: "some of the things you'd add are dumb").
    static let listed: [TileKind] = [.topArtist, .week, .month, .today, .loved, .friends, .rediscover]
    func has(_ k: TileKind) -> Bool { tiles.contains { $0.kind == k } }
    func add(_ k: TileKind) {
        guard !has(k) else { return }
        var t = tiles
        t.append(StartTile(id: k.rawValue + "|" + String(Int(Date().timeIntervalSince1970)), kind: k, size: k == .now || k == .discover || k == .scrobbling || k == .topArtist ? .wide : .medium))
        replace(t)
    }
    func remove(_ k: TileKind) { replace(tiles.filter { $0.kind != k }) }
}

// Windows 8.1's Personalize for Start's colour (open flat only): the colour pairs, on Start's own background.
struct StartColourView: View {
    let done: () -> Void
    @State private var shown = false
    var body: some View {
        ZStack(alignment: .topLeading) {
            W8Background()
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .firstTextBaseline) {
                    Text("start colour").font(.zuneLower(size: 42)).foregroundStyle(.white).lineLimit(1)
                    Spacer()
                    Button(action: done) {
                        Image(systemName: "checkmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                            .frame(width: 42, height: 42).overlay { Circle().strokeBorder(.white, lineWidth: 2) }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(W8Press())
                    .accessibilityLabel("Done")
                }
                W8PairPicker()
                    // WinJS enterContent: from 40 px right, the move 550 ms and the fade 170 ms on the decelerate curve.
                    .offset(x: shown ? 0 : W8.enterContentOffset)
                    .animation(W8.decelerate(W8.enterContentMove), value: shown)
                    .opacity(shown ? 1 : 0)
                    .animation(W8.decelerate(W8.enterContentFade), value: shown)
            }
            .padding(.horizontal, S.margin).padding(.top, 24)
        }
        .onAppear { shown = true }
    }
}

// The live tiles that aren't a hub of their own, listed after home's menu words as the phone's app list listed its apps:
// the tile small, its name beside it. A tap opens where it leads; press and hold, "pin to start" (LFMPin.swift).
struct TileList: View {
    var w8 = false
    var rows = 0
    let go: (String, Hub, Int?) -> Void
    var body: some View {
        if rows > 0 {
            LazyHGrid(rows: Array(repeating: GridItem(.fixed(52), spacing: 10, alignment: .leading), count: rows), alignment: .top, spacing: 28) {
                ForEach(StartLayout.listed, id: \.self) { k in row(k) }
            }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(StartLayout.listed, id: \.self) { k in row(k) }
            }
        }
    }
    private func row(_ k: TileKind) -> some View {
        let face = HStack(spacing: 14) {
            StartTileFace(tile: StartTile(id: "list|" + k.rawValue, kind: k, size: .small)).frame(width: 52, height: 52)
                .environment(\.w8Mode, w8)
            Text(k.name).font(w8 ? .w8UI(20) : .zuneLower(size: 28)).foregroundStyle(.white).lineLimit(1).fixedSize()
        }
        .contentShape(Rectangle())
        return Button {
            if PinMenu.shared.swallowsTap() { return }
            if let (h, p) = k.hub { go("l-" + k.rawValue, h, p) }
        } label: { face }
        .modifier(ListPress(w8: w8))
        .pinsToStart(.tile(k)) { face }
        .accessibilityLabel(k.name)
    }
}
private struct ListPress: ViewModifier {
    let w8: Bool
    func body(content: Content) -> some View { if w8 { content.buttonStyle(W8Press()) } else { content.buttonStyle(Tilt()) } }
}

extension Hub {
    // A hub's own tile (its word on home pins it).
    var tile: TileKind {
        switch self {
        case .nowPlaying: return .now
        case .profile: return .profile
        case .charts: return .charts
        case .library: return .library
        case .discover: return .discover
        case .history: return .history
        case .scrobbling: return .scrobbling
        }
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


// WP8's live mosaic tiles (the People tile's faces, the Photos and Music + Videos tiles' pictures): square cells on the tile,
// one cell at a time turning about its horizontal axis to a new picture, a random cell every few seconds (2.5-4.5 s), never
// two at once and never the same cell twice running. A turn is WP7's HubTile flip, 0 -> 180 degrees over 0.85 s on its
// CubicEase out, the new picture (drawn pre-turned, so it reads upright at 180) taking over at mid-turn, 0.175 s in, where
// that curve passes 90 degrees. Still with Reduce Motion and in the build's stills; it stops off screen (its task ends with
// the view) and waits while he scrolls, while Start is being edited and while a page turns, so it never costs a frame of his.
struct FlipMosaic: View {
    let refs: [ArtRef]
    var px = 140
    struct Cell: Equatable { var front: Int; var back: Int; var angle: Double = 0; var turned = false }
    @State private var cells: [Cell] = []
    @State private var last = -1
    @Environment(\.offscreen) private var offscreen
    var body: some View {
        GeometryReader { g in
            // Three rows on a medium or wide tile (WP8's People tile), two on a small one; fewer when there aren't more
            // pictures than cells, so a turn always has a new one to bring.
            let rows = Self.rows(g.size, refs.count)
            let side = max(1, g.size.height / CGFloat(rows))
            let cols = max(1, Int((g.size.width / side).rounded()))
            let cw = g.size.width / CGFloat(cols)
            let n = rows * cols
            VStack(spacing: 0) {
                ForEach(0..<rows, id: \.self) { r in
                    HStack(spacing: 0) {
                        ForEach(0..<cols, id: \.self) { c in
                            cell(r * cols + c).frame(width: cw, height: side).clipped()
                        }
                    }
                }
            }
            .onAppear { setUp(n) }
            .onChange(of: n) { _, v in setUp(v) }
            .task(id: "\(n)|\(refs.count)") { await run(n) }
        }
        .accessibilityHidden(true)
    }
    static func rows(_ size: CGSize, _ count: Int) -> Int {
        var r = size.height < 100 ? 2 : 3
        while r > 1 {
            let cols = max(1, Int((size.width / max(1, size.height / CGFloat(r))).rounded()))
            if r * cols < count { break }
            r -= 1
        }
        return r
    }
    @ViewBuilder private func cell(_ i: Int) -> some View {
        if refs.isEmpty { Color.clear } else {
            let c = i < cells.count ? cells[i] : Cell(front: i, back: i)
            ZStack {
                TileCover(ref: refs[c.front % refs.count], px: px).opacity(c.turned ? 0 : 1)
                if c.angle != 0 {
                    TileCover(ref: refs[c.back % refs.count], px: px)
                        .rotation3DEffect(.degrees(180), axis: (x: 1, y: 0, z: 0))
                        .opacity(c.turned ? 1 : 0)
                }
            }
            .rotation3DEffect(.degrees(c.angle), axis: (x: 1, y: 0, z: 0), perspective: 0.6)
        }
    }
    private func setUp(_ n: Int) {
        guard cells.count != n else { return }
        cells = (0..<n).map { Cell(front: $0, back: $0) }
    }
    private func run(_ n: Int) async {
        guard !offscreen, !UIAccessibilityReduceMotion.on, !UserDefaults.standard.bool(forKey: "tilesStill"), refs.count > n else { return }
        try? await Task.sleep(nanoseconds: UInt64.random(in: 2_000_000_000...4_000_000_000))
        while !Task.isCancelled {
            if !Store.shared.scrolling, !PanBar.shared.shown, !StartLayout.shared.editing, !NavTransit.shared.inFlight, cells.count == n, n > 0 {
                await flip(n)
            }
            try? await Task.sleep(nanoseconds: UInt64.random(in: 2_500_000_000...4_500_000_000))
        }
    }
    private func flip(_ n: Int) async {
        var i = Int.random(in: 0..<n)
        if i == last, n > 1 { i = (i + Int.random(in: 1..<n)) % n }
        last = i
        let shown = Set(cells.map { $0.front % refs.count })
        guard let next = refs.indices.filter({ !shown.contains($0) }).randomElement() else { return }
        cells[i].back = next
        withAnimation(.timingCurve(0.215, 0.61, 0.355, 1, duration: 0.85)) { cells[i].angle = 180 }
        try? await Task.sleep(nanoseconds: 175_000_000)
        guard i < cells.count else { return }
        cells[i].turned = true
        try? await Task.sleep(nanoseconds: 700_000_000)
        guard i < cells.count else { return }
        // At rest the turned cell is the new picture at 0 degrees: the same pixels, swapped without motion.
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { cells[i] = Cell(front: next, back: next) }
    }
}
