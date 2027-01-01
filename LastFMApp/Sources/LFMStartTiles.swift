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
    // (By the name the artist's plays are kept under, Names: a pin made from the list of what he just played and the same
    // artist's row in the Library are one pin, whichever name each came with.)
    var id: String { "\(kind.rawValue)|\(Names.now(artist).lowercased())|\(album.lowercased())|\(title.lowercased())" }
    var ref: ArtRef { ArtRef(artist: artist, album: kind == .artist ? (album.isEmpty ? "" : album) : album, url: image) }
    var label: String { kind == .artist ? artist : kind == .album ? album : title }
    // What it is, whatever record it was shown with: an artist's pin carries the album of the cover it had in that row and a
    // song's the album named there, so the same artist held in another list was "pin to start" again, and got a second tile.
    var thing: String { var p = self; if kind != .album { p.album = "" }; return p.id }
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
    // The chosen tile under the finger: how far it has been dragged from where it was picked up (`lifted`, its middle then).
    // It stays under the finger while the others make room and its own place changes.
    var drag: CGSize = .zero
    @ObservationIgnored var lifted: CGPoint?
    @ObservationIgnored var movedAt = Date.distantPast
    // A tile's press that began the edit state also lifts on it: that lift opens nothing.
    @ObservationIgnored var swallowNextTap = false

    private static let key = "startLayout.v1"
    // Every tile a picture that says something, none a bare glyph or count: "scrobbles" and the small "history" (two icons on
    // flat pink and green, #63) are no longer put there; "today" opens his history, and both can still be pinned.
    static let defaults: [StartTile] = [
        .init(id: "now", kind: .now, size: .wide),
        .init(id: "profile", kind: .profile, size: .medium), .init(id: "today", kind: .today, size: .medium),
        .init(id: "friends", kind: .friends, size: .medium), .init(id: "week", kind: .week, size: .medium),
        .init(id: "topArtist", kind: .topArtist, size: .wide),
        .init(id: "charts", kind: .charts, size: .medium), .init(id: "library", kind: .library, size: .medium),
        .init(id: "discover", kind: .discover, size: .wide),
        .init(id: "month", kind: .month, size: .medium), .init(id: "loved", kind: .loved, size: .medium),
        .init(id: "rediscover", kind: .rediscover, size: .medium), .init(id: "scrobbling", kind: .scrobbling, size: .medium),
    ]
    // Open flat the hero beside Start is the now playing screen itself, so a Start he hasn't arranged begins with another wide tile
    // there and has now playing further along: once in view, not twice (12-25). What he has arranged is as he left it everywhere.
    static let flatDefaults: [StartTile] = ["topArtist", "profile", "today", "friends", "week", "charts", "library", "discover", "month", "loved", "now", "rediscover", "scrobbling"]
        .compactMap { id in defaults.first { $0.id == id } }
    // Whether these begin with the tiles as first given, pins only after them; and then the same with the other order.
    private static func swapped(_ t: [StartTile], from a: [StartTile], to b: [StartTile]) -> [StartTile]? {
        t.count >= a.count && Array(t.prefix(a.count)) == a && t.dropFirst(a.count).allSatisfy({ $0.kind == .pin }) ? b + t.dropFirst(a.count) : nil
    }
    @ObservationIgnored private var asIs = false
    func shown(flat: Bool) -> [StartTile] {
        guard flat, !asIs, !editing else { return tiles }
        return Self.swapped(tiles, from: Self.defaults, to: Self.flatDefaults) ?? tiles
    }
    // What the launch's picture of Home is a picture of (LaunchPicture).
    func arrangement(flat: Bool) -> String { HomePictureRule.arrangement(shown(flat: flat).map { "\($0.id) \($0.size.rawValue)" }) }
    // Read tile by tile: one this build doesn't know (a later build's kind) is left out, never the whole Start with his pins.
    private struct Lossy: Decodable { let tile: StartTile?; init(from d: Decoder) throws { tile = try? StartTile(from: d) } }
    private static func kept() -> [StartTile]? {
        // The build's films begin from the Start he would first see (-startReset YES).
        if UserDefaults.standard.bool(forKey: "startReset") { UserDefaults.standard.removeObject(forKey: key); return nil }
        guard let d = UserDefaults.standard.data(forKey: key), let t = try? JSONDecoder().decode([Lossy].self, from: d) else { return nil }
        let out = t.compactMap(\.tile)
        return out.isEmpty ? nil : swapped(out, from: flatDefaults, to: defaults) ?? out
    }
    private init() {
        tiles = Self.kept() ?? Self.defaults
        // The build's pictures of now playing's other sizes (-nowSize medium).
        if let s = UserDefaults.standard.string(forKey: "nowSize").flatMap(TileSize.init), let i = tiles.firstIndex(where: { $0.kind == .now }) { tiles[i].size = s; asIs = true }
        said("start")
    }
    // What Start holds, in the build's films' launch log (one file through a relaunch, where the hitch log is each launch's
    // own: run 185 had no "tile pinned" line anywhere because the relaunch that proves a pin wrote over the line).
    private func said(_ what: String) {
        guard LaunchLog.on else { return }
        let pins = tiles.compactMap { $0.pin?.id }
        LaunchLog.mark("\(what): \(tiles.count) tiles, " + (pins.isEmpty ? "nothing pinned" : "pinned " + pins.joined(separator: ", ")))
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
    @ObservationIgnored var flat = false
    // When arranging last ended: the tiles are still coming to their places for a moment after (no picture is kept of that).
    @ObservationIgnored private(set) var endedAt = Date.distantPast
    func begin(_ id: String) {
        pending = nil
        // Edited as it stands: open flat, the order seen there becomes the one he changes.
        if !editing, flat { tiles = shown(flat: true) }
        begunAt = Date()
        tileNote("edit begin \(id)")
        withAnimation(W8.decelerate(StartGrid.reposition)) { editing = true; selected = id }
    }
    func end() {
        tileNote("edit ends")
        // Nothing changed after all: each posture has its own first order again.
        if let t = Self.swapped(tiles, from: Self.flatDefaults, to: Self.defaults) { tiles = t; if UserDefaults.standard.data(forKey: Self.key) != nil { save() } }
        withAnimation(W8.decelerate(StartGrid.reposition)) { editing = false; selected = nil; drag = .zero }; lifted = nil; swallowNextTap = false
        endedAt = Date()
        #if canImport(UIKit)
        // The next opening's picture, of Start as it now is.
        LaunchPicture.shared.settle()
        #endif
    }
    func choose(_ id: String) {
        guard Date().timeIntervalSince(begunAt) > 0.4 else { return }
        tileNote("edit chooses \(selected == id ? "none" : id)")
        withAnimation(W8.decelerate(StartGrid.select)) { selected = selected == id ? nil : id }
    }
    func resize(_ s: TileSize) {
        guard let id = selected, let i = tiles.firstIndex(where: { $0.id == id }) else { return }
        withAnimation(W8.decelerate(StartGrid.reposition)) { tiles[i].size = s }
        save()
        resized += 1
        tileNote("tile resized \(id) \(s.rawValue)")
        // Grown past the foot of the screen, it and its badges come into view.
        StartReveal.shared.show(id, after: StartGrid.reposition + 0.05)
    }
    func unpin() {
        guard let id = selected else { return }
        withAnimation(W8.decelerate(StartGrid.reposition)) { tiles.removeAll { $0.id == id }; selected = nil }
        save()
        said("tile unpinned \(id)")
    }
    func move(_ id: String, to index: Int) {
        guard let from = tiles.firstIndex(where: { $0.id == id }) else { return }
        let to = max(0, min(tiles.count - 1, index))
        guard from != to else { return }
        withAnimation(W8.decelerate(StartGrid.reposition)) { let t = tiles.remove(at: from); tiles.insert(t, at: to) }
        save()
        tileNote("tile moved \(id) \(from) to \(to)")
    }
    func replace(_ t: [StartTile]) { withAnimation(W8.decelerate(StartGrid.reposition)) { tiles = t }; save() }
    func isPinned(_ p: PinRef) -> Bool { tiles.contains { $0.pin?.thing == p.thing } }
    func pin(_ p: PinRef) {
        guard !isPinned(p) else { return }
        // (A pin's id follows the names in hand; after names are put back it can come to one an older tile was stored
        // under. Two tiles never share an id: Names.free.)
        let id = Names.free("pin|" + p.id, taken: Set(tiles.map(\.id)))
        tiles.append(StartTile(id: id, kind: .pin, size: .medium, pin: p))
        save()
        said("tile pinned \(id)")
        StartReveal.shared.pinned(id, name: p.label)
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
    func unpin(_ p: PinRef) { tiles.removeAll { $0.pin?.thing == p.thing }; save(); said("tile unpinned pin|\(p.id)") }
    var selectedSize: TileSize? { selected.flatMap { id in tiles.first { $0.id == id }?.size } }
    // The next size a resize steps to: small, medium, wide, large, round again.
    func nextSize() -> TileSize {
        let all = TileSize.allCases
        guard let s = selectedSize, let i = all.firstIndex(of: s) else { return .medium }
        return all[(i + 1) % all.count]
    }
}

// Where each tile sits: rows of four small units (six upright, `cols`), filled top to bottom and left to right (everything over
// a small on an even column), in blocks of `maxRows` (the W8 hub's height) set side by side, or one block (the panorama).
struct StartPlacement {
    struct Spot { let x: CGFloat; let y: CGFloat; let w: CGFloat; let h: CGFloat }
    var spots: [String: Spot] = [:]
    var size: CGSize = .zero
    init(_ tiles: [StartTile], unit u: CGFloat, gap g: CGFloat, maxRows: Int, blockGap: CGFloat, groupGap: CGFloat = 0, cols: Int = 4) {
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
                    while c + w <= cols, !placed {
                        if c % min(w, 2) == 0, free(b, r, c, w, h) {
                            while blocks[b].count < r + h { blocks[b].append(Array(repeating: false, count: cols)) }
                            for rr in r..<(r + h) { for cc in c..<(c + w) { blocks[b][rr][cc] = true } }
                            // W8.1 Start's groups: three columns to a group, 80 u between groups (fable-audit-1209 fix 14).
                            let x = CGFloat(b) * (CGFloat(cols) * u + CGFloat(cols - 1) * g + blockGap) + CGFloat(b / 3) * max(0, groupGap - blockGap) + CGFloat(c) * (u + g)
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
    // Small units across: four, two medium tiles; six upright, three (Windows Phone's own Start on its wide phones).
    var cols = 4
    // WP7's tilt folded and upright, W8's press on the W8 hub.
    var w8 = false
    let go: (String, Hub, Int?) -> Void
    @Environment(\.openRoute) private var open
    private var layout: StartLayout { StartLayout.shared }
    nonisolated static let reposition = 0.367
    // A tile chosen or let go while arranging (Windows 8.1: 300 ms; it was 167, and Start's coming into and out of
    // arranging 167 beside Home's 367 on the same change: one length each now).
    nonisolated static let select = 0.3
    var body: some View {
        let u = floor((medium - gap) / 2)
        let tiles = layout.shown(flat: w8)
        let place = StartPlacement(tiles, unit: u, gap: gap, maxRows: maxRows, blockGap: blockGap, groupGap: groupGap, cols: cols)
        ZStack(alignment: .topLeading) {
            ForEach(Array(tiles.enumerated()), id: \.element.id) { i, t in
                if let s = place.spots[t.id] {
                    cell(t, s, place, i)
                }
            }
            // W8.1's check on the chosen tile, its own layer over the grid at that tile's corner: hung on the tile's cell or its
            // face it never drew open flat (runs 124-126; the tile was chosen, the others dimmed).
            if w8, layout.editing, let id = layout.selected, let s = place.spots[id] {
                let c = Self.middle(s, layout, true)
                CheckCorner()
                    .position(x: c.x + s.w / 2 - 17, y: c.y - s.h / 2 + 17)
                    .zIndex(2)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: place.size.width, height: place.size.height, alignment: .topLeading)
        .environment(\.w8Mode, w8)
        // Where Start is on screen, and where each of its tiles is in it: what a new pin and a resize scroll to.
        .background(FrameProbe(box: box).allowsHitTesting(false).accessibilityHidden(true))
        .onAppear { StartReveal.shared.register(box, place, w8: w8) }
        .onChange(of: tiles) { _, _ in StartReveal.shared.register(box, place, w8: w8) }
        .onChange(of: medium) { _, _ in StartReveal.shared.register(box, place, w8: w8) }
    }
    @State private var box = FrameBox()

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
                            layout.flat = w8
                            layout.hold(t.id)
                        }
                    })
            }
        }
        // Open flat W8.1's check in the corner (its bar does the rest); folded and upright WP8's own badges on the chosen tile:
        // unpin on its top right corner, resize on its bottom right (Richard's answer, 12-02).
        .overlay { if chosen && !w8 && layout.drag == .zero { EditBadges(size: CGSize(width: s.w, height: s.h), top: s.y < 1) } }
        // Dimmed as one picture: dimmed face by face, the stacked faces showed through each other (run 125, ghost titles).
        .compositingGroup()
        // The edit state: the others dim; the chosen one stays whole. Not scaled: each shrunk about its own middle, so the
        // grid's edges broke (a medium tile 13 pt in from the wide one over it; Richard's edit shot, 12-04).
        // Picked up open flat: WinJS dragSourceStart, 1.05 the size and 0.65 opaque in 240 ms (animation-sources B11b; its shrink
        // of the others is left out for the same broken edges). Folded and upright no figure is published: the size alone.
        .opacity(dragging && w8 ? 0.65 : editing && !chosen ? 0.6 : 1)
        .scaleEffect(dragging ? 1.05 : 1)
        .animation(W8.decelerate(0.24), value: dragging)
        .accessibilityLabel(t.kind == .pin ? (t.pin?.label ?? "pinned") : t.kind.name)
        .accessibilityAction(named: "Edit start") { layout.flat = w8; layout.begin(t.id) }
        .modifier(TurnstileOut(index: Home.order(t.id), count: Home.count))
        // Windows 8.1's Start comes in column by column from the right (WinJS enterPage, 83 ms apart): the W8 hub only.
        .modifier(EnterPage(index: w8 ? 1 + Int(s.x / max(1, medium + gap)) : -1, u: 1))
        .modifier(FilmAim(name: "tile-" + (t.kind == .pin ? "pin" : t.kind.rawValue)))
        .position(Self.middle(s, layout, chosen))
        // Moved by the edit state only (a tile moved, resized or unpinned). A new size (a fold, a turn) places them at once:
        // run 176 review, #40 (posture-home 22.0-22.3), after a fold Start stood with its tiles where a passing size put them
        // and they glided to the real places under a busy main thread, read as a cut.
        // The one under the finger stays under it: no glide of its own.
        .animation(dragging ? nil : editing ? W8.decelerate(Self.reposition).delay(min(0.25, Double(i) * 0.033)) : nil, value: s.x)
        .animation(dragging ? nil : editing ? W8.decelerate(Self.reposition).delay(min(0.25, Double(i) * 0.033)) : nil, value: s.y)
        .zIndex(chosen ? 1 : 0)
    }
    // A tile's middle: its place, or where the finger has it.
    private static func middle(_ s: StartPlacement.Spot, _ l: StartLayout, _ chosen: Bool) -> CGPoint {
        if chosen, l.drag != .zero, let p = l.lifted { return CGPoint(x: p.x + l.drag.width, y: p.y + l.drag.height) }
        return CGPoint(x: s.x + s.w / 2, y: s.y + s.h / 2)
    }

    private func dragGesture(_ t: StartTile, _ s: StartPlacement.Spot, _ place: StartPlacement) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .onChanged { v in
                if layout.selected != t.id { layout.selected = t.id }
                if layout.lifted == nil { layout.lifted = CGPoint(x: s.x + s.w / 2, y: s.y + s.h / 2); layout.movedAt = Date() }
                layout.drag = v.translation
                // The others make room while it is still in the hand, as both platforms' Starts did (WinJS reposition, 367 ms):
                // the tile its middle has come over gives it its place. Not again before they have settled, so two tiles of
                // different sizes never trade places back and forth under a resting finger.
                guard Date().timeIntervalSince(layout.movedAt) > Self.reposition, let p = layout.lifted else { return }
                let c = CGPoint(x: p.x + v.translation.width, y: p.y + v.translation.height)
                if let over = Self.under(c, t.id, placed(layout.tiles)) { layout.movedAt = Date(); layout.move(t.id, to: over) }
            }
            .onEnded { v in
                // Let go before the others had time to make room (a quick throw), or between two tiles: the nearest one's place.
                let from = layout.lifted ?? CGPoint(x: s.x + s.w / 2, y: s.y + s.h / 2)
                let c = CGPoint(x: from.x + v.translation.width, y: from.y + v.translation.height)
                let now = placed(layout.tiles)
                let over = Self.under(c, t.id, now) ?? Self.nearest(c, t.id, layout.tiles, now)
                withAnimation(W8.decelerate(Self.reposition)) { layout.drag = .zero; layout.lifted = nil }
                if let over { layout.move(t.id, to: over) }
            }
    }
    private func placed(_ tiles: [StartTile]) -> StartPlacement {
        StartPlacement(tiles, unit: floor((medium - gap) / 2), gap: gap, maxRows: maxRows, blockGap: blockGap, groupGap: groupGap, cols: cols)
    }
    // The tile (its place in the order) a point is over, if it isn't the dragged one's own.
    private static func under(_ c: CGPoint, _ me: String, _ p: StartPlacement) -> Int? {
        StartLayout.shared.tiles.firstIndex { t in
            guard t.id != me, let o = p.spots[t.id] else { return false }
            return CGRect(x: o.x, y: o.y, width: o.w, height: o.h).contains(c)
        }
    }
    private static func nearest(_ c: CGPoint, _ me: String, _ tiles: [StartTile], _ p: StartPlacement) -> Int? {
        var best: Int?, bestD = CGFloat.infinity
        for (k, t) in tiles.enumerated() {
            guard let o = p.spots[t.id] else { continue }
            let d = hypot(o.x + o.w / 2 - c.x, o.y + o.h / 2 - c.y)
            if d < bestD { bestD = d; best = t.id == me ? nil : k }
        }
        return best
    }

    private func tap(_ t: StartTile) {
        // The release of a hold: the edit state begins now, with the finger off the glass. Only if this press itself was
        // the hold (its own touch times): a quick tap never begins it (run 134 gate, blocker 2: a 0.05 s tap open flat did).
        if let p = layout.pending {
            layout.pending = nil
            if TouchClock.shared.held() { layout.begin(p); return }
        }
        if layout.swallowNextTap { layout.swallowNextTap = false; return }
        // A hold let go after its mark was due but before it came (the main thread behind): the edit state follows from the
        // hold's own timer; the lift opens nothing. Let go sooner, the lift is the tap and the hold is dropped (run 185,
        // press-tile-open 62.0 s: no page and no edit state; TouchClock.liftIsHolds). A pan's lift opens nothing either
        // (run 140 blocker 2).
        if !layout.editing, TouchClock.shared.swiped || TouchClock.shared.liftIsHolds() { return }
        if layout.editing { layout.choose(t.id); return }
        if t.kind == .pin, let p = t.pin { open.go(Go(route: p.route, zoom: nil)); return }
        // The week's and month's tiles open their report (fable-audit-1209 §2 item 5).
        if t.kind == .week || t.kind == .month { open.report(t.kind == .week ? 7 : 30); return }
        // The top artist's tile is the artist's picture and name: it opens them (it opened Charts, where they were the
        // first row to press again). Until the week is known it shows no artist, and opens Charts as before.
        if t.kind == .topArtist, let a = Store.shared.insights.week.first { open.go(Go(route: .artist(a.name), zoom: nil)); return }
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
        case .now: NowLiveTile(size: tile.size)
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
        case .pin: if let p = tile.pin { PinnedTile(pin: p, id: tile.id) } else { TileIcon(name: "pin") }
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
                    command("paintpalette", "colour") { sizes = false; StartColourPanel.shared.show() }
                    command("checkmark", "done") { sizes = false; layout.end() }
                }
                .padding(.horizontal, 24)
                .padding(.top, 10)
                .frame(width: g.size.width, height: Self.band + max(0, g.safeAreaInsets.bottom), alignment: .top)
                .background(W8Theme.shared.pair.bar.ignoresSafeArea(edges: [.bottom, .horizontal]))
                .frame(maxHeight: .infinity, alignment: .bottom)
            }
            .frame(height: Self.band)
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
        .modifier(FilmAim(name: "bar-" + (name.split(separator: " ").first.map(String.init) ?? name)))
        .accessibilityLabel(name)
    }
    // The four sizes, as W8.1's resize menu listed them, the largest first; the present one on a band of the accent.
    private var sizeFlyout: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(TileSize.allCases.reversed(), id: \.self) { z in
                Button { layout.resize(z); withAnimation(W8.decelerate(0.367)) { sizes = false } } label: {
                    Text(z.rawValue).font(.w8UI(15))
                    .foregroundStyle(layout.selectedSize == z ? .white : .black)
                    .padding(.horizontal, 14)
                    .frame(width: 150, height: 40, alignment: .leading)
                    .background(layout.selectedSize == z ? W8Theme.shared.pair.bar : .clear)
                    .modifier(FilmAim(name: "size-" + z.rawValue))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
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
            withAnimation(W8.decelerate(StartGrid.reposition)) { if pinned { layout.unpin(pin) } else { layout.pin(pin) } }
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
    // Plays over the `days` days to today, and over the same days one stretch earlier up to the same time of day (the one
    // rule, LFMCalendar.swift), as the report the tile opens and Charts count it; 0 (the tile then says no change) until
    // the insights have counted it. It was the whole days before, set against a day still going.
    func span(_ days: Int) -> (now: Int, before: Int) {
        let d = insights.days, today = LocalDay.today
        let now = (0..<days).reduce(0) { $0 + (d[today - $1] ?? 0) }
        let before = (days == 7 ? insights.weekBefore : days == 30 ? insights.monthBefore : nil) ?? 0
        return (now, before)
    }
}
// The change on the stretch before, in Charts' and the report's own form and words (one wording for one thing):
// "↑ 15%", set against it as "↑ 15% vs the week before"; a change that rounds to nothing is "level with the week before".
private func change(_ now: Int, _ before: Int) -> String {
    guard before > 0 else { return "" }
    let p = Int((Double(now - before) / Double(before) * 100).rounded())
    return p == 0 ? "level" : "\(p > 0 ? "↑" : "↓") \(abs(p))%"
}
// With the stretch named: "↑ 15% vs the week before", "level with the week before".
private func changeVs(_ now: Int, _ before: Int, _ span: String) -> String {
    let c = change(now, before)
    return c.isEmpty ? "" : c == "level" ? "level with the \(span) before" : c + " vs the \(span) before"
}
// Beside words that already say which stretch ("this week · ↑ 15%"): the figure alone, or the level line whole.
private func changeBeside(_ now: Int, _ before: Int, _ span: String) -> String {
    let c = change(now, before)
    return c == "level" ? "level with the \(span) before" : c
}

// His top artist this week, their photo (or their cover) full-bleed; on the back, the next two.
struct TopArtistLiveTile: View {
    private var store: Store { Store.shared }
    var body: some View {
        let w = store.insights.week
        if let a = w.first {
            let cover = ArtRef(artist: a.name, album: a.album, url: a.image)
            // Without a photo, another record of theirs than the one on the now tile beside it.
            let pic = ArtistPhotos.shared.tile(a.name)
                ?? store.recent.first { Names.now($0.artist) == a.name && !$0.album.isEmpty && $0.art.key != store.shown?.art.key && $0.art.key != cover.key }?.art ?? cover
            LiveTile(id: "topArtist", name: "top artist", motion: .peek, fill: tileColor(cover),
                     w8Face: W8Face(icon: "star", header: a.name, body: "\(number(a.plays)) plays this week" + (w.count > 1 ? "\nthen \(w[1].name)" : ""), picture: true, backdrop: pic)) {
                // Another record's picture on its way: their cover meanwhile, if it is in hand.
                TileCover(ref: pic, px: 600, then: cover)
            } back: {
                DropWords(title: a.name, line: "\(number(a.plays)) plays this week" + (w.count > 1 ? " · then \(w[1].name)" : ""),
                          short: ["\(number(a.plays)) plays this week"])
            }
        } else if let r = store.recent.first?.art {
            // The week not worked out yet (the first opening, his history still being read): the record he last played, as
            // a picture and nothing claimed about it. Never a glyph on flat colour while there is a cover to show (#63).
            LiveTile(id: "topArtist", name: "top artist", fill: tileColor(r), w8Face: W8Face(icon: "star", picture: true, backdrop: r)) {
                TileCover(ref: r, px: 600)
            } back: {
                TileCover(ref: r, px: 600)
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
        // A figure only once every day of the span is read (run 185: "0" on flat magenta at the open; on a phone still reading
        // his history it would be a small wrong number). Until then the tile is its picture: the record he last played.
        let known = store.insights.knows(days: days)
        let last = store.recent.dropFirst(days == 7 ? 0 : 1).first?.art ?? store.recent.first?.art
        let backdrop = lead.map { ArtistPhotos.shared.tile($0.name) ?? ArtRef(artist: $0.name, album: $0.album, url: $0.image) } ?? (known ? nil : last)
        LiveTile(id: "report\(days)", name: name, fill: backdrop.map { tileColor($0) } ?? (days == 7 ? Z.magenta : Color(red: 0.36, green: 0.16, blue: 0.62)),
                 w8Face: W8Face(icon: days == 7 ? "chart.bar.xaxis" : "calendar",
                                header: known ? number(s.now) + " plays" : nil,
                                body: !known ? name : (s.before > 0 ? changeVs(s.now, s.before, days == 7 ? "week" : "month") : "")
                                    + (days == 7 ? store.insights.week.first.map { "\nled by \($0.name)" } ?? "" : ""),
                                picture: known || backdrop != nil, backdrop: backdrop)) {
            // The bars over the week's artist, darkened, never a big number on flat colour (Richard 12-04 "knockoff
            // territory"; fidelity-audit-1214 F28, run 144 home-open: "769" on flat magenta).
            ZStack {
                if let backdrop { BackCover(ref: backdrop).overlay(Color.black.opacity(0.56)) }
                if known { TileBars(values: bars, figure: number(s.now), label: s.now == 1 ? "play" : "plays") }
                // Not known yet: its sign over the picture, or alone (a new account), as the other tiles have, with its name.
                else { TileIcon(name: days == 7 ? "chart.bar.xaxis" : "calendar") }
            }
        } back: {
            if !known {
                if let backdrop { BackCover(ref: backdrop).overlay(Color.black.opacity(0.25)) } else { TileIcon(name: days == 7 ? "chart.bar.xaxis" : "calendar") }
            } else if days == 7, let a = store.insights.week.first {
                TileWords(big: a.name, line: "led the week, \(number(a.plays)) plays", small: "week")
            } else {
                TileWords(big: s.before > 0 ? change(s.now, s.before) : compact(s.now / max(days, 1)),
                          line: s.before > 0 ? (change(s.now, s.before) == "level" ? "with the month before" : "vs the month before") : "plays a day", small: "month")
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
        let known = store.insights.knows(days: 7)
        LiveTile(id: "trend", name: "scrobbles", fill: Color(red: 0.0, green: 0.45, blue: 0.47),
                 w8Face: W8Face(icon: "chart.line.uptrend.xyaxis", header: known ? number(s.now) : store.profile.map { compact($0.playcount) },
                                body: known ? "this week" + (s.before > 0 ? "\n" + changeBeside(s.now, s.before, "week") : "") : "scrobbles", picture: true,
                                backdrop: store.recent.first?.art ?? store.insights.week.first.map { ArtRef(artist: $0.name, album: $0.album, url: $0.image) })) {
            TileBars(values: weeks, figure: store.profile.map { compact($0.playcount) } ?? "–")
        } back: {
            // The week's count only once the week is read; before, his total again (never a number it doesn't know).
            if known {
                TileWords(big: number(s.now), line: "this week" + (s.before > 0 ? " · " + changeBeside(s.now, s.before, "week") : ""))
            } else {
                TileWords(big: store.profile.map { compact($0.playcount) } ?? "–", line: "scrobbles")
            }
        }
    }
}

// Loved tracks: four of their covers; on the back, how many.
struct LovedLiveTile: View {
    @State private var loved: [Loved] = Loved.kept()
    var body: some View {
        let covers = Self.covers(loved)
        LiveTile(id: "loved", name: "loved", fill: tileColor(covers.first),
                 w8Face: W8Face(icon: "heart", header: loved.isEmpty ? nil : number(loved.count), body: loved.first.map { "latest: \($0.title)" } ?? "loved songs", picture: !covers.isEmpty, backdrop: covers.first)) {
            if !covers.isEmpty {
                FlipMosaic(tile: "loved", refs: covers, shape: .four, px: 160)
            } else { TileIcon(name: "heart") }
        } back: {
            TileWords(big: loved.isEmpty ? "–" : number(loved.count), line: loved.first.map { "latest: \($0.title)" } ?? "loved songs")
        }
        .task(id: LovedEdits.shared.list.count) {
            // What he has loved or unloved since is in the kept list: read again at each heart, and each time Start comes up.
            loved = Loved.kept()
            guard loved.isEmpty else { return }
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if let l = await Loved.load() { loved = l }
        }
    }
}

extension LovedLiveTile {
    // Each record once, newest love first.
    static func covers(_ loved: [Loved]) -> [ArtRef] {
        var seen = Set<String>()
        return loved.prefix(60).compactMap { l in l.image.map { ArtRef(artist: l.artist, album: l.title, url: $0) } }.filter { seen.insert($0.url ?? $0.key).inserted }.prefix(16).map { $0 }
    }
}

// What his friends last played (Last.fm no longer sends it with the friends list: each friend's latest scrobble is asked
// for, every one of them, in the background lane, every fifteen minutes). All his friends, every page (function-audit-1214
// F2: 6 of his 55, in Last.fm's order): who's listening now first, then the most recent.
@MainActor @Observable final class Friends {
    static let shared = Friends()
    struct Heard: Identifiable, Sendable, Codable {
        var id: String { name }; let name: String; let track: String; let artist: String; let image: String?; let now: Bool; var when: Int = 0
        // Their own picture on Last.fm (user.getFriends), when they have one.
        var avatar: String? = nil
        // The cover of what they played last.
        var cover: ArtRef { ArtRef(artist: artist, album: track, url: image) }
    }
    private(set) var heard: [Heard] = []
    @ObservationIgnored private var asked: Date = .distantPast
    // Kept between launches, so the tile has his friends on it from the first frame instead of a glyph until 55 calls have
    // come back; nobody is "listening now" from an answer more than a quarter of an hour old.
    private var file: URL { FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent(LastFM.shared.mock ? "friends-mock.json" : "friends.json") }
    private struct Kept: Codable { let at: Double; let heard: [Heard] }
    private init() {
        guard !UserDefaults.standard.bool(forKey: "fresh"), let d = try? Data(contentsOf: file), let k = try? JSONDecoder().decode(Kept.self, from: d) else { return }
        let old = Clock.now.timeIntervalSince1970 - k.at > 900
        heard = k.heard.map { h in
            guard old, h.now else { return h }
            return Heard(name: h.name, track: h.track, artist: h.artist, image: h.image, now: false, when: Int(k.at), avatar: h.avatar)
        }
    }
    private func keep() {
        let k = Kept(at: Clock.now.timeIntervalSince1970, heard: heard), f = file
        Task.detached(priority: .utility) { if let d = try? JSONEncoder().encode(k) { try? d.write(to: f, options: .atomic) } }
    }
    // Back in the app: "listening now" is only said of the last quarter of an hour (the tile's own task runs once, so an app
    // left in the morning and opened at night still had the morning's friends listening now); then they are asked again.
    func returned() {
        guard asked != .distantPast, Date().timeIntervalSince(asked) > 900 else { return }
        let then = Int(asked.timeIntervalSince1970)
        if heard.contains(where: \.now) {
            heard = heard.map { h in h.now ? Heard(name: h.name, track: h.track, artist: h.artist, image: h.image, now: false, when: then, avatar: h.avatar) : h }
        }
        Task { try? await Task.sleep(nanoseconds: 4_000_000_000); await load() }
    }
    // What Discover has just heard of the same friends: Start's tile and the profile's list say the same, not what they were on
    // up to a quarter of an hour before.
    func heard(_ songs: [FriendSong]) {
        let by = Dictionary(songs.map { ($0.friend, $0) }) { a, _ in a }
        guard !heard.isEmpty, !by.isEmpty else { return }
        heard = heard.map { h in by[h.name].map { Heard(name: h.name, track: $0.title, artist: $0.artist, image: $0.image, now: $0.now, when: $0.now ? Int.max : $0.at, avatar: h.avatar) } ?? h }
            .sorted { $0.when > $1.when }
        keep()
    }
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
            // (Last.fm's star for a song with no cover is no picture: it stood on the tile as one, a white star on pale grey.)
            let img = TileStandRule.picture(t["image"].array.last?["#text"].string)
            let now = t["@attr"]["nowplaying"].string == "true"
            out.append(Heard(name: n, track: t["name"].string ?? "", artist: t["artist"]["#text"].string ?? t["artist"]["name"].string ?? "",
                             image: (img?.isEmpty ?? true) ? nil : img, now: now, when: now ? Int.max : (t["date"]["uts"].int ?? 0), avatar: faces[n]))
            // Shown as they come, a few at a time, not after 55 calls.
            if out.count > heard.count, i % 8 == 7 || i == names.count - 1 { heard = out.sorted { $0.when > $1.when } }
        }
        // Last.fm gone for the whole round: what was known stays up.
        guard !out.isEmpty else { asked = Date().addingTimeInterval(-840); return }
        heard = out.sorted { $0.when > $1.when }
        keep()
    }
}
struct FriendsLiveTile: View {
    private var friends: Friends { Friends.shared }
    // What each friend has on (or had on last), its cover the whole tile, their name and the song on it, their own picture in
    // the corner; the tile turns to the next friend. Who is listening now first, then the latest (Richard, 12-22: "things our
    // friends are listening to").
    static func cards(_ heard: [Friends.Heard]) -> [TileCard] {
        // Last.fm hands everyone without a picture the same one: shown only when they differ.
        let own = heard.compactMap(\.avatar)
        let faces = Set(own).count >= max(2, own.count / 2)
        // (The star may still be in what was kept from before.)
        return heard.filter { !$0.track.isEmpty && TileStandRule.picture($0.image) != nil }.prefix(12).map { f in
            TileCard(ref: f.cover, title: f.name.lowercased(), line: f.track, more: f.artist,
                     note: f.now ? "listening now" : ago(f.when),
                     face: faces ? f.avatar.map { ArtRef(artist: "friend " + f.name, album: "", url: $0) } : nil)
        }
    }
    static func ago(_ uts: Int) -> String {
        guard uts > 0, uts < Int.max else { return "" }
        let s = Int(Clock.now.timeIntervalSince1970) - uts
        if s < 3600 { return "\(max(1, s / 60)) min ago" }
        if s < 86400 { return "\(s / 3600) h ago" }
        let d = s / 86400
        return d == 1 ? "yesterday" : d < 14 ? "\(d) days ago" : "a while ago"
    }
    var body: some View {
        CycleTile(id: "friends", name: "friends", icon: "person.2", cards: Self.cards(friends.heard), bare: S.chrome)
            .task { while !Task.isCancelled { try? await Task.sleep(nanoseconds: 4_000_000_000); await friends.load(); try? await Task.sleep(nanoseconds: 300_000_000_000) } }
    }
}

// A pinned artist, album or song: its picture, its name.
struct PinnedTile: View {
    let pin: PinRef
    // The tile's own id, as Start keeps it ("pin|" and the pin's id on the day it was pinned). It was built again here from
    // the pin, which gives another id once the pin's artist is kept under Last.fm's name for them (Names).
    let id: String
    var body: some View {
        let photo = pin.kind == .artist ? ArtistPhotos.shared.tile(pin.artist) : nil
        LiveTile(id: id, name: pin.label.lowercased(), motion: .peek, fill: tileColor(pin.ref),
                 w8Face: W8Face(icon: pin.kind == .artist ? "music.mic" : pin.kind == .album ? "square.stack" : "music.note", header: pin.label,
                                body: pin.kind == .artist ? "artist" : pin.kind == .album ? "album\n\(pin.artist)" : "song\n\(pin.artist)", picture: photo != nil || pin.image != nil, backdrop: photo ?? (pin.image != nil ? pin.ref : nil))) {
            if let r = photo ?? (pin.image != nil ? pin.ref : nil) { TileCover(ref: r, px: 400) } else { TileIcon(name: pin.kind == .artist ? "music.mic" : pin.kind == .album ? "square.stack" : "music.note") }
        } back: {
            DropWords(title: pin.label, line: pin.kind == .artist ? "artist" : pin.kind == .album ? "album · \(pin.artist)" : "song · \(pin.artist)")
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
        let id = k.rawValue + "|" + String(Int(Date().timeIntervalSince1970))
        t.append(StartTile(id: id, kind: k, size: k == .now || k == .discover || k == .topArtist ? .wide : .medium))
        replace(t)
        StartReveal.shared.pinned(id, name: k.name)
    }
    func remove(_ k: TileKind) { replace(tiles.filter { $0.kind != k }) }
}

// Windows 8.1's Personalize for Start's colour (open flat only): a pane that comes from the right edge over Start, as
// Windows 8.1's settings panes did (animation-sources B15; WinJS showPanel / hidePanel: from 364 px to the right of its
// place, 550 ms on cubic-bezier(0.1, 0.9, 0.2, 1), and out the same way; SidePanel in LFMMotionRule.swift, tested), 346 px
// wide, Start showing beside it and changing colour as he picks. A touch anywhere else closes it (Windows' light dismiss).
// Until 12-23 it was iOS's full-screen cover, rising from the foot (warden's gaps 2c and 10).
@MainActor @Observable final class StartColourPanel {
    static let shared = StartColourPanel()
    // In the views at all; and at its place (else 364 px to the right of it).
    private(set) var up = false
    private(set) var placed = false
    @ObservationIgnored private var serial = 0
    func show() {
        guard !up else { return }
        serial += 1
        up = true
        #if canImport(UIKit)
        HitchLog.shared.note("colour panel shown")
        #endif
        // Laid out off the edge first, then told to come: the move is from where it is seen to stand.
        DispatchQueue.main.async { withAnimation(self.curve) { self.placed = true } }
    }
    func close() {
        guard up, placed else { return }
        serial += 1
        let id = serial
        withAnimation(curve) { placed = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + (UIAccessibilityReduceMotion.on ? W8.crossFade : SidePanel.time)) { MainActor.assumeIsolated { if self.serial == id { self.up = false } } }
    }
    // A fold or a turn: gone at once, with the Start it stood over.
    func drop() { if up { serial += 1; placed = false; up = false } }
    // Reduce Motion: nothing slides; it fades (WinJS crossFade, 167 ms, linear).
    private var curve: Animation { UIAccessibilityReduceMotion.on ? .linear(duration: W8.crossFade) : W8.decelerate(SidePanel.time) }
}
struct StartColourLayer: View {
    private var panel: StartColourPanel { .shared }
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .trailing) {
                if panel.up {
                    Color.black.opacity(0.001).contentShape(Rectangle()).ignoresSafeArea().onTapGesture { panel.close() }
                    StartColourView { panel.close() }
                        .frame(width: min(CGFloat(SidePanel.width), g.size.width))
                        .frame(maxHeight: .infinity)
                        .offset(x: panel.placed || still ? 0 : W8.panelOffset)
                        .opacity(panel.placed || !still ? 1 : 0)
                        .accessibilityAddTraits(.isModal)
                }
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .trailing)
            // Cut at the pane's own edge, so it comes out from beside the side strip and never across it.
            .mask { Rectangle().padding(.vertical, -400) }
            // Start gone from under it (folded, turned): the pane goes with it.
            .onChange(of: g.size) { _, _ in panel.drop() }
        }
        .allowsHitTesting(panel.up)
    }
}
struct StartColourView: View {
    let done: () -> Void
    @State private var shown = false
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline) {
                Text("start colour").font(.zuneLower(size: WP.pt(36))).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 8)
                Button(action: done) {
                    Image(systemName: "checkmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 42, height: 42).overlay { Circle().strokeBorder(.white, lineWidth: 2) }
                        .contentShape(Rectangle())
                }
                .buttonStyle(W8Press())
                .modifier(FilmAim(name: "colour-done"))
                .accessibilityLabel("Done")
            }
            W8PairPicker()
                // WinJS enterContent: from 40 px right, the move 550 ms and the fade 170 ms on the decelerate curve.
                .offset(x: shown ? 0 : W8.enterContentOffset)
                .animation(W8.decelerate(W8.enterContentMove), value: shown)
                .opacity(shown ? 1 : 0)
                .animation(W8.decelerate(W8.enterContentFade), value: shown)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24).padding(.top, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // The edit bar's own ground (Start's colour, darkened), so the pane stands off Start and belongs to the bar that opened it.
        .background { W8Theme.shared.pair.background.mix(with: .black, by: 0.35).ignoresSafeArea(edges: .vertical) }
        .contentShape(Rectangle())
        .onAppear { shown = true }
    }
}

// The live tiles that aren't a hub of their own, listed after home's menu words as the phone's app list listed its apps:
// the tile small, its name beside it. A tap opens where it leads; press and hold, "pin to start" (LFMPin.swift).
struct TileList: View {
    var w8 = false
    var rows = 0
    let go: (String, Hub, Int?) -> Void
    @Environment(\.openRoute) private var open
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
            Text(k.name).font(w8 ? .w8UI(20) : .zuneLower(size: WP.pt(28))).foregroundStyle(.white).lineLimit(1).fixedSize()
        }
        .contentShape(Rectangle())
        return Button {
            if PinMenu.shared.swallowsTap() { return }
            // (As the tile itself: the top artist opens the artist.)
            if k == .topArtist, let a = Store.shared.insights.week.first { open.go(Go(route: .artist(a.name), zoom: nil)); return }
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
    // On Start's first row the badge stays inside the tile: over its edge the scroll cut the disc's top (run 180, start-edit).
    var top = false
    private var layout: StartLayout { StartLayout.shared }
    private let d: CGFloat = 36
    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            badge("pin.slash", "Unpin") { withAnimation(W8.decelerate(StartGrid.reposition)) { layout.unpin() } }
                .modifier(FilmAim(name: "badge-unpin"))
                .position(x: size.width - d / 2 + 6, y: d / 2 - (top ? 0 : 6))
            badge(layout.nextSize().units.w > (layout.selectedSize?.units.w ?? 2) || layout.nextSize() == .large ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left", "Resize") {
                layout.resize(layout.nextSize())
            }
            .modifier(FilmAim(name: "badge-size"))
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
