import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// What a tap can know before the page it opens is built (the fix round after run 185, findings 1 and 2: "the tap waits half
// a second before anything moves", "the name alone on pure black for 0.30-0.40 s").

// The ground a route's page opens on, as that page itself will choose it (ArtistPage, AlbumPage, TrackPage hand the same to
// PageLayout): the artist's photo, else the cover the row he pressed showed. Known at the tap, so it lies under the leaving
// page before the new one exists (PushTurn.forward's `ground`).
extension Route {
    @MainActor private var groundKey: String {
        switch self {
        case .artist(let a): GroundKept.artist(a)
        case .album(let a, let l): GroundKept.album(a, l)
        case .track(let s): GroundKept.track(s.artist, s.title)
        }
    }
    // The cover in front on the page a route opens, as the page itself will have it in its first frame.
    @MainActor var front: ArtRef? {
        switch self {
        case .artist(let a): return ArtistPage.kept[a]?.cover ?? Seed.art[a]
        case .album(let a, let l): return ArtRef(artist: a, album: l, url: Seed.art[a + "|" + l]?.url)
        case .track(let s): return s.art
        }
    }
    // Last.fm's page for it, asked for before the page is there (an answer on its way or a day old is not asked for twice: LastFM.call).
    @MainActor func ask() {
        switch self {
        case .artist: break
        case .album(let a, let l): if AlbumPage.keptInfo[a.lowercased() + "|" + l.lowercased()] == nil { Task(priority: .userInitiated) { _ = await AlbumInfo.load(artist: a, album: l) } }
        case .track(let s): if TrackPage.kept[TrackPage.key(s)]?.info == nil { Task(priority: .userInitiated) { _ = await TrackInfo.load(s) } }
        }
    }
    var isSong: Bool { if case .track = self { true } else { false } }
    @MainActor var ground: ArtRef? {
        if let k = GroundKept.shared[groundKey] { return k }
        switch self {
        case .artist(let a):
            return ArtistPhotos.shared.photo(a) ?? ArtistPage.kept[a]?.cover ?? Seed.art[a]
        case .album(let a, let l):
            if let p = ArtistPhotos.shared.photo(a) { return p }
            guard let url = Seed.art[a + "|" + l]?.url else { return nil }
            return ArtRef(artist: a, album: l, url: url)
        case .track(let s):
            return ArtistPhotos.shared.photo(s.artist) ?? s.art
        }
    }
}

// The ground a page first showed, kept for as long as the app runs: an artist's page opened again came in another colour,
// because the first visit had only the pressed row's cover and by the second the page had learned a better one (or the
// photo had arrived). A page he knows looks the way he left it; the biography stands on its artist's ground.
@MainActor final class GroundKept {
    static let shared = GroundKept()
    private var refs: [String: ArtRef] = [:]
    subscript(_ key: String) -> ArtRef? { key.isEmpty ? nil : refs[key] }
    func note(_ key: String, _ ref: ArtRef?) {
        guard !key.isEmpty, refs[key] == nil, let ref else { return }
        refs[key] = ref
    }
    static func artist(_ a: String) -> String { "artist|" + a.lowercased() }
    static func album(_ a: String, _ l: String) -> String { "album|" + a.lowercased() + "|" + l.lowercased() }
    static func track(_ a: String, _ t: String) -> String { "track|" + a.lowercased() + "|" + t.lowercased() }
}

// Begun as the finger comes DOWN on a row, not as it lifts: a press lasts 80-300 ms, and that is time the phone's history
// can be read in (off the main thread), so his figures are in the page's first build instead of arriving after it and
// having the whole page laid out a second time inside the turn (run 185: "ready 350-754 ms" after the tap, each time after
// the first build). A touch that turns out to be a scroll has only read a story nobody opens: kept for the next few taps,
// then let go.
@MainActor enum Ahead {
    final class Spot { let route: Route; init(_ r: Route) { route = r } }
    #if canImport(UIKit)
    private static let spots = NSMapTable<FrameBox, Spot>(keyOptions: .weakMemory, valueOptions: .strongMemory)
    #endif
    private static var stories: [String: Story] = [:]
    private static var order: [String] = []

    // A row that opens a page, by the place it is drawn at (Opens).
    static func add(_ box: FrameBox, _ route: Route) {
        #if canImport(UIKit)
        if spots.object(forKey: box)?.route != route { spots.setObject(Spot(route), forKey: box) }
        #endif
    }
    // His story with an artist, if it was read ahead of the tap: the page takes it in its first frame.
    static func story(artist: String) -> Story? { stories[artist] }

    // A finger came down at `p` (window points): what the row under it opens is asked for now.
    static func touch(_ p: CGPoint) {
        #if canImport(UIKit)
        guard !PushTurn.shared.busy else { return }
        var best: (route: Route, area: CGFloat)?
        let boxes = spots.keyEnumerator()
        while let b = boxes.nextObject() as? FrameBox {
            guard let v = b.view, v.window != nil, let s = spots.object(forKey: b) else { continue }
            let f = b.frame
            guard f.width > 0, f.height > 0, f.contains(p) else { continue }
            let area = f.width * f.height
            if best == nil || area < best!.area { best = (s.route, area) }
        }
        guard let best else { return }
        // Typing, and his finger on what he found: the keyboard goes down from here, and is gone as the page comes. Asked at the lift it
        // stood over the opened page for a third of a second (run 277, type-search). After the row has answered the finger.
        if let k = KeyboardPlace.shared.frame, !k.contains(p) {
            let at = CACurrentMediaTime()
            CATransaction.flush()
            DispatchQueue.main.async {
                guard let w = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return }
                w.endEditing(true)
                CATransaction.flush()
                HitchLog.shared.note(String(format: "keyboard let go by %.0f ms after the finger came down", (CACurrentMediaTime() - at) * 1000))
            }
        }
        best.route.ask()
        guard case .artist(let a) = best.route, stories[a] == nil, ArtistPage.kept[a]?.story == nil else { return }
        ArtistPage.prefetch(a)
        guard let read = ArtistPage.early[a] else { return }
        Task { @MainActor in
            let s = await read.value
            if stories[a] == nil { order.append(a) }
            stories[a] = s
            if order.count > 6 { stories[order.removeFirst()] = nil }
        }
        #endif
    }
}
