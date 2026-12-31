import SwiftUI

// Library: every artist, album and track he's played, and the songs he loves. One search box reaches all of them as he
// types (artists, albums and tracks together); the lists sort by plays, name, first listened or last listened. Every
// row opens its page.
enum LibSort: String, CaseIterable, Sendable {
    case plays = "Plays", name = "Name", first = "First listened", last = "Last listened"
}
enum LibShelf: Int, CaseIterable, Sendable {
    case artists, albums, tracks, loved
    var name: String { ["Artists", "Albums", "Songs", "Loved"][rawValue] }
}

@MainActor @Observable final class LibraryModel {
    static let shared = LibraryModel()
    // (-shelf N: the build's pose for a shelf other than the first.)
    var shelf: LibShelf = LibShelf(rawValue: UserDefaults.standard.integer(forKey: "shelf")) ?? .artists
    var sort: LibSort = .plays
    var query = ""
    private(set) var lists: [Kind: [Entry]] = [:]
    private(set) var loved: [Loved] = Loved.kept()
    private(set) var lovedPlays: [String: Int] = [:]
    @ObservationIgnored private var stamp: [Kind: Int] = [:]
    @ObservationIgnored private var edition: [Kind: Int] = [:]
    // Each shelf's count and its first rows as last worked out, kept on disk: the library's first frame shows them, never
    // a spinner, while the shelves are worked out again behind (gate 3).
    private(set) var preview: [Kind: [Entry]] = [:]
    private(set) var previewCount: [Kind: Int] = [:]
    private struct KeptRow: Codable { let artist: String; let album: String; let track: String; let plays: Int; let image: String?; let rank: Int }
    private struct Kept: Codable { var counts: [Int: Int] = [:]; var rows: [Int: [KeptRow]] = [:] }
    private var keptFile: URL { FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent(LastFM.shared.mock ? "library-preview-mock.json" : "library-preview.json") }
    init() {
        guard !UserDefaults.standard.bool(forKey: "fresh"), let d = try? Data(contentsOf: keptFile), let k = try? JSONDecoder().decode(Kept.self, from: d) else { return }
        for kind in Kind.allCases {
            // A kept "0" is never shown (it may be a launch's refused question, written down before 12-23): not known.
            previewCount[kind] = k.counts[kind.rawValue].flatMap { $0 == 0 ? nil : $0 }
            preview[kind] = (k.rows[kind.rawValue] ?? []).map { Entry(kind: kind, artist: $0.artist, album: $0.album, track: $0.track, plays: $0.plays, image: $0.image, rank: $0.rank) }
        }
    }
    private func keep() {
        var k = Kept()
        for kind in Kind.allCases {
            guard let l = lists[kind] else { continue }
            k.counts[kind.rawValue] = l.count
            k.rows[kind.rawValue] = l.prefix(40).map { KeptRow(artist: $0.artist, album: $0.album, track: $0.track, plays: $0.plays, image: $0.image, rank: $0.rank) }
        }
        if let d = try? JSONEncoder().encode(k) { try? d.write(to: keptFile, options: .atomic) }
    }
    // How many are on a shelf: the worked-out list's count, else the kept one; nil only on the very first open.
    func count(_ k: Kind) -> Int? { lists[k]?.count ?? previewCount[k] }
    // The shelf has been worked out from the history in this launch (an empty one then really is empty).
    func known(_ k: Kind) -> Bool { lists[k] != nil }
    @ObservationIgnored private var loading: Set<Kind> = []
    @ObservationIgnored private var worked: [Kind: Date] = [:]
    @ObservationIgnored private var lovedAsked = false
    @ObservationIgnored private var lovedTaken = 0
    // Hearts pressed since the list was read: in it, or out of it, now (it was read once a launch, so a song loved on its page
    // was missing from the loved shelf until the app was next closed and opened).
    // `seen`: the shelf is up, so the row is seen to leave or join (W8.1's DeleteFromList and AddToList, D9 and D8: the row
    // itself by its transition, the rest closing up or making way on Ease's curves; folded and upright borrowed).
    func takeLoved(seen: Bool = false) {
        let e = LovedEdits.shared.list
        guard lovedTaken < e.count else { return }
        var now = loved
        for x in e[lovedTaken...] { now = Loved.edited(now, x) }
        if seen { withAnimation(now.count < loved.count ? Ease.rowsClose : Ease.rowsPart) { loved = now } } else { loved = now }
        lovedTaken = e.count
        Task { lovedPlays = await HistoryDB.reader.lovedPlays(loved.map { ($0.artist, $0.title) }) }
    }

    func appear() {
        for k in Kind.allCases { load(k) }
        takeLoved()
        if !lovedAsked {
            lovedAsked = true
            Task {
                // Asked again on the next visit when Last.fm didn't answer (it was asked once a launch, however it went).
                if let l = await Loved.load() { withAnimation(loved.isEmpty ? .linear(duration: W8.fadeIn) : nil) { loved = l }; lovedTaken = 0; takeLoved() } else { lovedAsked = false }
                lovedPlays = await HistoryDB.reader.lovedPlays(loved.map { ($0.artist, $0.title) })
            }
        }
    }
    // His shelves worked out ahead of the first visit (PagesWarm), once his history is all read.
    func warm() { if HistorySync.shared.complete { for k in Kind.allCases { load(k) } } }
    // Worked out when first shown, and again when the history has grown since.
    func load(_ k: Kind) {
        let read = HistorySync.shared.read
        // Fifty plays on, or five minutes with any new play: an artist first heard this morning was "nothing you've played
        // matches" in the search until the fiftieth play after. (Or artists have been renamed to Last.fm's names for them
        // since: HistorySync.edition.)
        let names = HistorySync.shared.edition
        guard !loading.contains(k), lists[k] == nil || edition[k] != names || abs((stamp[k] ?? 0) - read) > 50
            || (stamp[k] != read && Date().timeIntervalSince(worked[k] ?? .distantPast) > 300) else { return }
        worked[k] = Date()
        loading.insert(k)
        Task {
            let db = HistoryDB.reader
            // Not known is not none (run 185, second review 1: "0 artists, 0 albums, 0 songs. Nothing here yet." for a whole launch,
            // and the zeros written over the kept shelves): a question the history's file didn't answer is asked again;
            // until one comes the shelves stay as they were kept, and nothing is written.
            var got: [Entry]?
            var tries = 0
            while got == nil {
                got = await db.known { d -> [Entry] in
                    var list = d.library(k)
                    if k == .artists {
                        let covers = d.artistCovers()
                        for i in list.indices { if let c = covers[list[i].artist] { list[i] = list[i].with(album: c.0, image: c.1) } }
                    }
                    return list
                }
                if got != nil { break }
                tries += 1
                try? await Task.sleep(nanoseconds: tries < 10 ? 300_000_000 : 2_000_000_000)
            }
            lists[k] = got
            stamp[k] = read
            edition[k] = names
            // (The sorted copies were of the list this one replaces: same length and moment, other names.)
            sortedCache = [:]
            loading.remove(k)
            keep()
        }
    }
    // Sorted once per list and order, not on every redraw (a long shelf by name is a noticeable sort).
    @ObservationIgnored private var sortedCache: [String: [Entry]] = [:]
    func sorted(_ k: Kind) -> [Entry] {
        guard let l = lists[k] else { return sort == .plays ? preview[k] ?? [] : [] }
        if sort == .plays { held[k] = l; return l }
        let key = "\(k.rawValue)|\(sort.rawValue)|\(l.count)|\(stamp[k] ?? 0)"
        if let hit = sortedCache[key] { held[k] = hit; return hit }
        let out: [Entry]
        switch sort {
        case .name:
            // A long shelf by name is put in order off the main thread (tens of thousands of songs: a second or more of
            // comparing names, which froze the press that asked for it); the shelf stays as it stood until it is.
            if l.count > Self.long {
                if !sorting.contains(key) {
                    sorting.insert(key)
                    Task {
                        let done = await Task.detached(priority: .userInitiated) { l.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending } }.value
                        sorting.remove(key)
                        // (The list has been read again meanwhile: these are not its names any more.)
                        guard key == "\(k.rawValue)|\(LibSort.name.rawValue)|\(lists[k]?.count ?? -1)|\(stamp[k] ?? 0)" else { return }
                        sortedCache[key] = done
                        ordered += 1
                    }
                }
                _ = ordered
                return held[k] ?? l
            }
            out = l.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .first: out = l.sorted { ($0.first ?? 0) > ($1.first ?? 0) }
        default: out = l.sorted { ($0.last ?? 0) > ($1.last ?? 0) }
        }
        sortedCache[key] = out
        held[k] = out
        return out
    }
    static let long = 3000
    @ObservationIgnored private var sorting: Set<String> = []
    // What each shelf last showed, in the order it showed it: what stands while a long one is put in order.
    @ObservationIgnored private var held: [Kind: [Entry]] = [:]
    // Counts the long shelves put in order behind: the shelf that waited is drawn again.
    private var ordered = 0
    // Everything whose name (or artist) holds the words typed, most played first.
    // Looked through once per word and shelf, not at every redraw; a long shelf off the main thread (each letter typed
    // waited on every song he has ever played), what the letters before found standing until it has been.
    func search(_ k: Kind) -> [Entry] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, let l = lists[k] else { return [] }
        let key = "\(q)|\(l.count)|\(stamp[k] ?? 0)"
        if let hit = found[k], hit.key == key { return hit.rows }
        if l.count <= Self.long {
            let rows = Self.matching(l, q, k)
            found[k] = (key, rows)
            return rows
        }
        if looking[k] != key {
            looking[k] = key
            Task {
                let rows = await Task.detached(priority: .userInitiated) { Self.matching(l, q, k) }.value
                // (Another letter since: its own look is on the way.)
                guard looking[k] == key else { return }
                looking[k] = nil
                found[k] = (key, rows)
                looked += 1
            }
        }
        _ = looked
        // What the letters before found, less what the new one rules out (few rows: quick), so nothing wrong stands meanwhile.
        return Self.matching(found[k]?.rows ?? [], q, k)
    }
    nonisolated private static func matching(_ l: [Entry], _ q: String, _ k: Kind) -> [Entry] {
        l.filter { $0.title.localizedStandardContains(q) || (k != .artists && $0.artist.localizedStandardContains(q)) }
    }
    @ObservationIgnored private var found: [Kind: (key: String, rows: [Entry])] = [:]
    @ObservationIgnored private var looking: [Kind: String] = [:]
    private var looked = 0
}

extension HistoryDB {
    func lovedPlays(_ list: [(String, String)]) -> [String: Int] {
        var out: [String: Int] = [:]
        for (a, t) in list { rows("SELECT COUNT(*) FROM plays WHERE artist = ? AND track = ?", [now(a), t]) { out["\(a)|\(t)"] = int($0, 0) } }
        return out
    }
}

// Library. Folded and open upright, a pivot of his shelves (artists, albums, tracks, loved), a swipe from one to the next,
// the search at the top of each reaching all of them; while he types the shelves hold still under the results. Open
// flat, the search and the shelves on the left and the list on the right.
struct LibraryTab: View {
    let top: Int
    @FocusState private var typing: LibShelf?
    @State private var shown: [LibShelf: Int] = [:]
    private var m: LibraryModel { LibraryModel.shared }
    @Environment(\.paneLayout) private var pane
    @Environment(\.openRoute) private var open
    @Environment(\.offscreen) private var offscreen
    var body: some View {
        Group {
            if pane {
                // Open flat, a Windows 8.1 hub (fable-audit-1209 fix 3): the search, shelves and overview, then the shelf.
                W8Hub(title: "library", sections: [
                    Panel(0, "your library") {
                        VStack(alignment: .leading, spacing: S.section) {
                            VStack(alignment: .leading, spacing: S.head) {
                                search(m.shelf)
                                if m.query.isEmpty {
                                    Segments(items: LibShelf.allCases, selection: Binding(get: { m.shelf }, set: { m.shelf = $0 }), fill: true) { $0.name }
                                }
                            }
                            .padding(.horizontal, S.margin)
                            overview
                        }
                    },
                    // One header a section (F13): the shelf's own line heads it ("1,085 artists", with the order beside it), and what
                    // search found is headed group by group ("artists" stood over "1,085 artists", "results" over "artists").
                    Panel(1, "") {
                        LazyVStack(alignment: .leading, spacing: 0) { if m.query.isEmpty { shelf(m.shelf) } else { results } }
                    },
                ], width: { $0 == 0 ? 440 : 520 })
            } else if pane {
                // Open flat: the search and the shelves on the left, the list on the right; nothing crosses the fold.
                FoldSplit {
                    Page(top: top) { VStack(alignment: .leading, spacing: S.section) { head; overview }.padding(.top, S.head) }
                } right: {
                    Page(top: top) { LazyVStack(alignment: .leading, spacing: 0) { if m.query.isEmpty { shelf(m.shelf) } else { results } }.padding(.top, S.section) }
                }
            } else {
                Pager(.pivot, page: Binding(get: { m.shelf.rawValue }, set: { m.shelf = LibShelf(rawValue: $0) ?? .artists }), top: top,
                      panels: LibShelf.allCases.map { sh in
                          Panel(sh.rawValue, sh.name.lowercased()) {
                              LazyVStack(alignment: .leading, spacing: 0) {
                                  // WP never put a text box in a pivot (fidelity-audit-1214 F11): a "search" row, as the
                                  // music hub's "smart dj" row, that opens the search page with its box at the top.
                                  SearchRow().padding(.horizontal, S.margin).clearOfStrip().padding(.bottom, S.section)
                                  shelf(sh)
                              }
                          }
                      })
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .sensoryFeedback(.tick, trigger: m.sort)
        .onAppear { m.appear() }
        // A heart pressed from a row's own menu while the shelf is up.
        .onChange(of: LovedEdits.shared.list.count) { _, _ in m.takeLoved(seen: true) }
        // Leaving for a page puts the keyboard away; it never outlives the search it served.
        .onDisappear { typing = nil }
        .task {
            guard !offscreen, Pose.name == "search" else { return }
            // Folded and upright the search is its own page (F11): the shot opens it.
            if !pane { for _ in 0..<20 { try? await Task.sleep(nanoseconds: 300_000_000); if !PushTurn.shared.busy { break } }; open.search(); return }
            // Once the lists are in, so the shot shows results, not the shelf loading.
            for _ in 0..<40 where m.lists[.tracks] == nil { try? await Task.sleep(nanoseconds: 250_000_000) }
            m.query = LastFM.shared.mock ? "glass" : ""
        }
    }

    private var head: some View {
        VStack(alignment: .leading, spacing: S.head) {
            VStack(alignment: .leading, spacing: 0) { AppTitle(text: "library"); HubTitle(text: m.shelf.name.lowercased(), size: WP.pt(58)) }
            search(m.shelf).padding(.horizontal, S.margin).clearOfStrip()
            if m.query.isEmpty {
                Segments(items: LibShelf.allCases, selection: Binding(get: { m.shelf }, set: { m.shelf = $0 }), fill: true) { $0.name }
                    .padding(.horizontal, S.margin).clearOfStrip()
            }
        }
    }

    // Open flat, the left pane's room: how big his library is, and the shelf's nine most played, each opening its page.
    @ViewBuilder private var overview: some View {
        let kind = Kind(rawValue: m.shelf.rawValue) ?? .artists
        let top = m.shelf == .loved ? lovedTop : Array((m.lists[kind] ?? []).prefix(9))
        VStack(alignment: .leading, spacing: S.section) {
            // Each count once it's known, never a zero while it's being worked out (gate 1, item 3).
            // Four places from the first frame, a dash in one still being counted (run 185 open flat, second review O5: "1,122 albums"
            // and "59 loved" stood alone, then artists and songs came in ahead of them and moved them).
            FigureGrid(items: [
                (m.count(.artists).map { number($0) } ?? "–", "artists"),
                (m.count(.albums).map { number($0) } ?? "–", "albums"),
                (m.count(.tracks).map { number($0) } ?? "–", "songs"),
                (number(m.loved.count), "loved"),
            ])
            if top.count == 9 {
                VStack(alignment: .leading, spacing: S.head) {
                    SectionHead(text: "most played")
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 1), count: 3), spacing: 1) {
                        ForEach(top) { e in
                            Opens(route: e.route, zoom: "libtop|\(e.id)") { ArtView(e.art, px: 300, corner: 0).zoomSource("libtop|\(e.id)") }
                                .accessibilityLabel("\(e.rank). \(e.title)")
                        }
                    }
                    .clipShape(Rectangle())
                }
            }
        }
        .padding(.horizontal, S.margin)
    }

    // His most played loved songs, one for each cover, so "loved" has its picture as the other shelves have (its half of the
    // page stopped at four figures).
    private var lovedTop: [Entry] {
        var seen = Set<String>(), out: [Entry] = []
        let plays = { (l: Loved) in m.lovedPlays["\(l.artist)|\(l.title)"] ?? 0 }
        for l in m.loved.sorted(by: { plays($0) > plays($1) }) where out.count < 9 {
            guard let url = l.image, seen.insert(url).inserted else { continue }
            out.append(Entry(kind: .tracks, artist: l.artist, album: "", track: l.title, plays: plays(l), image: url, rank: out.count + 1))
        }
        return out
    }

    // The search page's own box (PhoneTextBox: light, black words, the accent round it while he types), as the tag's box and the
    // drop-downs open flat are light too. It was a black box with an iOS glyph and iOS's own typeface in it, the one place in the
    // app that wasn't in the app's.
    private func search(_ sh: LibShelf) -> some View {
        let on = typing == sh
        return HStack(spacing: 10) {
            TextField("", text: Binding(get: { m.query }, set: { m.query = $0 }), prompt: Text("artists, albums and songs").foregroundStyle(.black.opacity(0.45)))
                .font(.zune(size: WP.pt(20)))
                .foregroundStyle(.black)
                .tint(S.accent)
                .focused($typing, equals: sh)
                .submitLabel(.search)
                .onSubmit { typing = nil }
                .autocorrectionDisabled()
            if !m.query.isEmpty {
                Button { m.query = "" } label: { Text("clear").font(.zune(size: WP.pt(18))).foregroundStyle(.black.opacity(0.6)).frame(minWidth: 44, minHeight: 44) }
                    .buttonStyle(Tilt())
                    .accessibilityLabel("Clear")
            }
        }
        // "clear" 12 pt from the box's edge (it touched it open flat; stills of 9747637, search).
        .padding(.leading, 10).padding(.trailing, m.query.isEmpty ? 10 : 12).frame(height: 48)
        .background(Rectangle().fill(.white.opacity(on ? 1 : 0.75)))
        .overlay { Rectangle().strokeBorder(on ? S.accent : .white.opacity(0.75), lineWidth: 2.5) }
        .contentShape(Rectangle())
        // The films tap the box by name, open flat.
        .modifier(FilmAim(name: "lib-field"))
    }

    // One shelf, sorted as chosen, with how many there are and the sort beside it.
    @ViewBuilder private func shelf(_ sh: LibShelf) -> some View {
        let isLoved = sh == .loved
        let kind = Kind(rawValue: sh.rawValue) ?? .artists
        let limit = self.shown[sh, default: 200]
        let list = isLoved ? [] : m.sorted(kind)
        let order = Binding(get: { m.sort }, set: { m.sort = $0; self.shown = [:] })
        HStack(alignment: .top, spacing: S.gap) {
            // The count once it's known: never "0 artists" while the shelf is still being worked out (gate 2a, item 3).
            // Open flat it is the section's header, in the header's size (and says at least what the shelf is).
            Text(isLoved ? "\(number(m.loved.count)) loved" : m.count(kind).map { "\(number($0)) \(kind.noun)" } ?? (pane ? kind.noun : " "))
                .font(pane ? .zuneLower(size: 27 * W8.unit) : .zune(.title2, .light)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
                .frame(height: pane ? 34 : isLoved ? nil : 44)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            // The order by each system's own picker, as the collage's size has (WP7's ListPicker, growing in place over the list
            // it orders; Windows 8's drop-down): a tap here opened iOS's glass menu over the page.
            if !isLoved {
                if pane { W8DropDown(header: "", items: LibSort.allCases, selection: order, label: { $0.rawValue.lowercased() }, aim: "sort", width: 132) }
                else { WPListPicker(header: "", items: LibSort.allCases, selection: order, label: { $0.rawValue.lowercased() }).frame(width: 176).accessibilityElement(children: .contain).accessibilityLabel("Sort by") }
            }
        }
        // (Open flat the list starts where the other section's content does: 44 u under the header's line.)
        .padding(.horizontal, S.margin).padding(.bottom, pane ? max(0, 44 * W8.unit - 34) : S.head).clearOfStrip()
        .zIndex(2)
        if isLoved {
            ForEach(m.loved) { l in lovedRow(l).padding(.horizontal, S.margin).modifier(FilmAim(name: l.id == m.loved.first?.id ? "loved1" : "")).transition(.joinsList()) }
            if m.loved.isEmpty { Text("Songs you love on Last.fm show here.").font(.zune(size: WP.pt(19))).foregroundStyle(Z.subtle).padding(.horizontal, S.margin).padding(.top, S.head) }
        } else {
            // His plays as a bar on every row against the shelf's most played, so a wide row isn't a name, a gulf and a
            // number (review 2026-11-14, item 17).
            let peak = m.sort == .plays ? list.first?.plays : list.lazy.map(\.plays).max()
            ForEach(list.prefix(limit)) { e in
                EntryRow(e: e, showRank: m.sort == .plays, context: "lib", trailing: trailing(e), peak: peak)
                    .padding(.horizontal, S.margin)
                    .onAppear { if e.id == list.prefix(limit).last?.id, limit < list.count { self.shown[sh] = limit + 300 } }
            }
            if m.count(kind) == nil || (list.isEmpty && !m.known(kind)) { WPDots().padding(.top, S.head) }
            // Nothing yet (the first read hasn't reached any plays): said, not a blank shelf; and only once the shelf has
            // been worked out, never of one still being asked for.
            else if list.isEmpty { Text(HistorySync.shared.complete ? "Nothing here yet." : "Your \(kind.noun) show here as your history is read.").font(.zune(size: WP.pt(19))).foregroundStyle(Z.subtle).padding(.horizontal, S.margin).padding(.top, S.head) }
        }
    }
    private func trailing(_ e: Entry) -> String? {
        switch m.sort {
        case .first: return e.first.map(dateShort)
        case .last: return e.last.map(ago)
        default: return nil
        }
    }
    private func lovedRow(_ l: Loved) -> some View {
        let n = m.lovedPlays["\(l.artist)|\(l.title)"]
        let s = Scrobble.song(artist: l.artist, title: l.title, album: "", image: l.image)
        return Opens(route: .track(s), zoom: "loved|\(s.id)") {
            // Every played list's row (PlayedRow, #116): his plays with the artist, when he loved it at the end.
            PlayedRow(title: l.title, line: l.artist + (n.map { " · " + plays($0) } ?? ""), mark: l.when.map { ago(Int($0.timeIntervalSince1970)).lowercased() }, foldsMark: false) {
                ArtView(s.art, px: 156, corner: 6).zoomSource("loved|\(s.id)")
            }
        }
        .accessibilityElement(children: .combine)
    }
    private var results: some View { LibraryResults() }
}

// As he types: artists, albums and tracks together, the most played first in each, more growing in place (the library
// open flat, and the search page folded and upright).
struct LibraryResults: View {
    @State private var grown: Set<Kind> = []
    private var m: LibraryModel { LibraryModel.shared }
    // How many of a kind stand before "show all".
    private static func first(_ k: Kind) -> Int { k == .tracks ? 8 : 4 }
    @ViewBuilder var body: some View {
        let groups = Kind.allCases.map { ($0, m.search($0)) }.filter { !$0.1.isEmpty }
        // What a letter typed can change on the glass: the rows each kind shows before "show all". As it changes, the rows
        // that stay move to their new places and the others come and go as Windows 8.1's search results do (D10,
        // AnyTransition.found); "show all" changes none of these, and keeps its own motion.
        let seen = groups.flatMap { g in [g.0.noun] + g.1.prefix(Self.first(g.0)).map(\.id) }
        Group {
            if groups.isEmpty, !Kind.allCases.allSatisfy({ m.known($0) }) {
                // His shelves are still being worked out: nothing is said of what they hold until they are.
                WPDots().padding(.horizontal, S.margin).padding(.top, S.head)
            } else if groups.isEmpty {
                // Words only, as WP said it (F18: no SF glyph on the page).
                Text("nothing you’ve played matches").font(.zune(.title3, .light)).foregroundStyle(Z.subtle)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, S.margin).padding(.top, S.head)
                    .transition(.found())
            }
            ForEach(groups, id: \.0) { k, list in
                let open = grown.contains(k)
                VStack(alignment: .leading, spacing: S.head) {
                    SectionHead(text: k.noun, trailing: number(list.count))
                    VStack(spacing: 0) {
                        ForEach(Array(list.prefix(open ? 200 : Self.first(k)).enumerated()), id: \.element.id) { i, e in
                            EntryRow(e: e, showRank: false, context: "find")
                                // The films open the first thing found by name.
                                .modifier(FilmAim(name: k == groups.first?.0 && i == 0 ? "find1" : ""))
                                // A row past the first few came by "show all" and goes with it; the first few by what he types.
                                .transition(i < Self.first(k) ? AnyTransition.found() : AnyTransition.opensInPlace)
                        }
                    }
                    if list.count > Self.first(k) {
                        // Room on Ease.room, the rows fading in when it is made (B18); the button's words change in one frame.
                        Button { withAnimation(Ease.room) { if open { grown.remove(k) } else { grown.insert(k) } } } label: {
                            Text(open ? "Show fewer" : "Show all \(number(min(list.count, 200)))").contentTransition(.identity).textCase(.lowercase).font(.zune(size: WP.pt(18))).foregroundStyle(.white)
                                .frame(maxWidth: .infinity).frame(height: 44)
                                .wpButton()
                        }
                        .buttonStyle(Press())
                        .modifier(FilmAim(name: k == groups.first?.0 ? "find-all" : ""))
                    }
                }
                .padding(.horizontal, S.margin)
                .padding(.bottom, S.section)
                .transition(.found())
            }
            // Then Last.fm itself (fable-audit-1209 §2 item 4: the field searched only his own history).
            OnLastFM(query: m.query).padding(.horizontal, S.margin).padding(.bottom, S.section)
        }
        .animation(Ease.found, value: seen)
    }
}

// The library's "search" row folded and upright (fidelity-audit-1214 F11): WP7.5's music hub "smart dj" row's shape, a
// ringed glyph and the word, opening the search page.
struct SearchRow: View {
    @Environment(\.openRoute) private var open
    var body: some View {
        Button { open.search() } label: {
            HStack(spacing: 14) {
                Image(systemName: "magnifyingglass").font(.system(size: 19, weight: .regular)).foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .overlay { Circle().strokeBorder(.white, lineWidth: 2.25) }
                Text("search").font(.zune(size: S.large, .light)).foregroundStyle(.white)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 56).contentShape(Rectangle())
        }
        .buttonStyle(Tilt())
        .accessibilityLabel("Search your library")
        .modifier(FilmAim(name: "lib-search"))
    }
}

// WP's search page: the box at the top (PhoneTextBox: a light box, black text, no glyph in it, white while focused), the
// keyboard up on arrival, results under it as he types: his own plays first, then Last.fm.
struct LibrarySearchPage: View {
    @FocusState private var typing: Bool
    @State private var arrived = false
    private var m: LibraryModel { LibraryModel.shared }
    var body: some View {
        // On the same title line as every detail page (capsRow; run 150 review B5: 140 px lower upright).
        Page(capsRow: true) {
            VStack(alignment: .leading, spacing: S.head) {
                VStack(alignment: .leading, spacing: 0) { AppTitle(text: "library", besideBack: true); HubTitle(text: "search", size: WP.pt(72)) }
                TextField("", text: Binding(get: { m.query }, set: { m.query = $0 }), prompt: Text("artists, albums and songs").foregroundStyle(.black.opacity(0.45)))
                    .font(.zune(size: WP.pt(20)))
                    .foregroundStyle(.black)
                    .tint(S.accent)
                    .focused($typing)
                    .submitLabel(.search)
                    .onSubmit { typing = false }
                    .autocorrectionDisabled()
                    .padding(.horizontal, 10).frame(height: 48)
                    .background(Rectangle().fill(.white.opacity(typing ? 1 : 0.75)))
                    .overlay { Rectangle().strokeBorder(typing ? S.accent : .white.opacity(0.75), lineWidth: 2.5) }
                    .padding(.horizontal, S.margin).clearOfStrip()
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !m.query.trimmingCharacters(in: .whitespaces).isEmpty { LibraryResults() }
                }
                .padding(.top, S.head)
            }
        }
        .keyboardGround()
        .background { Backdrop(ref: Ground.hubs.pick?.ref) }
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.immediately)
        .onAppear {
            // Once per visit: a return from a result's page finds the search as he left it.
            guard !arrived else { return }
            arrived = true
            m.appear()
            m.query = Pose.name == "search" && LastFM.shared.mock ? "glass" : ""
            // Up as the page arrives (after its turn-in, so the keyboard doesn't push the turn).
            // Once the turn has landed, not on a clock (run 153 search-push: the keyboard's first load, 1.6 s on CI, fell inside
            // the turn-in and froze it).
            Task { @MainActor in
                await TurnState.settled()
                try? await Task.sleep(nanoseconds: 150_000_000)
                if Pose.name != "search" { typing = true }
            }
        }
        .onDisappear { typing = false }
    }
}

// Artists, albums and songs on Last.fm for what he typed, after his own; asked half a second after he stops typing.
struct OnLastFM: View {
    let query: String
    @State private var found: [Entry] = []
    @State private var away = false
    var body: some View {
        VStack(alignment: .leading, spacing: S.head) {
            // Nothing stands under these, so the first of them wait for no row to make way; one that joins others does (D10).
            if !found.isEmpty {
                SectionHead(text: "on last.fm").transition(.found(othersMove: false))
                VStack(spacing: 0) { ForEach(found) { e in EntryRow(e: e, showRank: false, context: "lastfm", trailing: e.plays > 0 ? nil : " ").transition(.found()) } }
                    .transition(.found(othersMove: false))
            } else if away {
                // Said, so an artist he has never played isn't taken for one that doesn't exist.
                Text(Net.shared.online ? "Last.fm isn’t answering, so only what you’ve played is searched." : "You’re offline, so only what you’ve played is searched.")
                    .font(.zune(size: WP.pt(19))).foregroundStyle(Z.subtle).fixedSize(horizontal: false, vertical: true)
                    .transition(.found(othersMove: false))
            }
        }
        .task(id: query) {
            let q = query.trimmingCharacters(in: .whitespaces)
            guard q.count >= 2 else { withAnimation(Ease.found) { found = []; away = false }; return }
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            async let a = try? LastFM.shared.call("artist.search", ["artist": q, "limit": "4"], fresh: 3600)
            async let b = try? LastFM.shared.call("album.search", ["album": q, "limit": "4"], fresh: 3600)
            async let c = try? LastFM.shared.call("track.search", ["track": q, "limit": "6"], fresh: 3600)
            let (ja, jb, jc) = await (a, b, c)
            var out: [Entry] = []
            for x in ja?["results"]["artistmatches"]["artist"].array ?? [] where !x["name"].text.isEmpty {
                out.append(Entry(kind: .artists, artist: x["name"].text, album: "", track: "", plays: 0, image: Scrobble.bestImage(x["image"])))
            }
            for x in jb?["results"]["albummatches"]["album"].array ?? [] where !x["name"].text.isEmpty {
                out.append(Entry(kind: .albums, artist: x["artist"].text, album: x["name"].text, track: "", plays: 0, image: Scrobble.bestImage(x["image"])))
            }
            for x in jc?["results"]["trackmatches"]["track"].array ?? [] where !x["name"].text.isEmpty {
                out.append(Entry(kind: .tracks, artist: x["artist"].text, album: "", track: x["name"].text, plays: 0, image: Scrobble.bestImage(x["image"])))
            }
            // His own plays of each, and nothing for one he has never played (every row ended in "0").
            out = await HistoryDB.reader.withHis(out)
            guard !Task.isCancelled else { return }
            withAnimation(Ease.found) { found = out; away = ja == nil && jb == nil && jc == nil }
        }
    }
}
