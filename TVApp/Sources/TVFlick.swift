import SwiftUI
#if canImport(UIKit)
import UIKit
#endif




// One way to send anything to the TV: the thing's own page, its choices on it (an episode, then a stream), and the choice
// he makes is the flick. Picking a stream, by a tap or by holding it and flicking it up, is the send: the request leaves
// at once, and its picture goes straight into the Remote's own picture of the TV in one short move, the Remote coming up
// under it. No stage, no throw to watch, no catch to wait through (Richard, 2026-11-10: "flicking is still off and slow …
// i dont like what u have now at all and again too slow"; "streams should always be shown when choosing stremio titles").
struct FlickTarget: Identifiable {
    let id = UUID()
    let item: MediaItem
    let source: MediaSource
    // A song on this phone: its own cover, its own way to the TV, and what to do once it's there.
    var image: Image?
    var send: (String, [String: Any])?
    var sent: (() -> Void)?
    // The app a plain send puts in front (YouTube for a video from Continue watching); Mint when nil.
    var lands: String?
    // Kept by `again` (the target "Choose another" starts from), so a start stays this flick's own through its retries:
    // a fresh id there meant no flick ever owned its start, and the Mac's "playing" line never reached the Remote.
    var lineage = UUID()
    // Kept for the callers that set them (the next episode, a re-flick): neither skips the stream list any more. Every
    // Stremio title shows its streams and waits for his pick (Richard, 2026-11-10); the ones he'd most likely pick are
    // first, and already fetched.
    var ready = false
    // An episode he chose by itself: a row of the Remote's episodes or a show's details, the next or previous key, a search
    // that named one. Its page opens on that one and stays on it, whatever the TV has on (round 34: Episode 3 tapped, S1 E2
    // opened). A show's own card names none he chose, and its page follows the TV.
    var chosen = false
    var autoplay = false
    // The tile it was picked from, on the screen.
    var origin: CGRect? = nil
    // "Choose another" after a start that failed: straight to the streams, with the ones that didn't start set apart.
    var streamsFirst = false
    var avoid: Set<String> = []
    // Thrown from a card where it lives (a shelf, a search result, Continue watching), with the throw's speed: the flick
    // screen sends it at once rather than waiting for a pick, under the lift's own receipt id.
    var thrown: CGSize? = nil
    var receiptID: String? = nil
    // A link pasted or typed: a plain card naming the site and, once fetched, the page (the 2026-11-10 ruling: a link
    // flicks like anything else, never straight to the TV).
    static func link(_ text: String) -> FlickTarget {
        let yt = LinkPeek.isYouTube(text)
        return FlickTarget(item: MediaItem(title: LinkPeek.site(text), subtitle: "", art: "", id: text, kind: yt ? "youtube" : "link"),
                           source: .stremio, send: ("send", ["text": text]), lands: yt ? "com.google.android.youtube.tv" : nil)
    }
}
struct StremioEpisode: Decodable, Identifiable, Hashable {
    let id: String, season: Int, episode: Int, name: String, thumb: String
    // From the Mac when Stremio's meta has them; Cinemeta's (SeriesInfo) win where both exist.
    var runtime: Int?
    var overview: String?
    // "3. The One…", but never "2. Episode 2: …", which says the number twice (r26).
    var title: String {
        let n = name.trimmingCharacters(in: .whitespaces)
        if n.isEmpty { return "Episode \(episode)" }
        if n.lowercased().hasPrefix("episode \(episode)") { return n }
        return "\(episode). \(n)"
    }
}
struct StremioStream: Decodable, Identifiable, Hashable {
    let token: String, addon: String, name: String, description: String
    var quality: String?
    var hdr: String?
    var gb: Double?
    var instant: Bool?
    var lang: String?
    // From the Mac: a file named as a dub of a title made in English, and one that was sent lately and never played.
    var dubbed: Bool?
    var stalled: Bool?
    // From the Mac: a file so big it may stutter on this TV, and the row's place among those the TV may be given without his
    // choosing (0 is the first). A Mac from before 12-23 sends neither.
    var huge: Bool?
    var place: Int?
    var id: String { token }
    // Not a stream yet: the Mac picks it from the title (play-stream `pick`), for a throw whose list wasn't in hand.
    static let pick: StremioStream = try! JSONDecoder().decode(StremioStream.self, from: Data(#"{"token":"","addon":"","name":"","description":""}"#.utf8))
    var isPick: Bool { token.isEmpty }
    var source: SourceRule.Source { .init(addon: addon, quality: quality ?? name, hdr: hdr ?? "", file: description) }
    // Where it stands among those the TV may be given without his choosing (ShelfSend.best), when the Mac hasn't said: the size
    // by the Mac's word for its quality, else by its name; a dub after every original.
    var tvStep: Int {
        let q = ((quality ?? "").isEmpty ? name : quality!).lowercased()
        let size = ["2160", "4k", "uhd", "1440"].contains { q.contains($0) } ? 2 : q.contains("1080") ? (huge == true ? 3 : 0) : q.contains("720") ? 1 : 4
        return size + (dubbed == true ? 5 : 0)
    }
    // Marked huge by the Mac's own limit where it hasn't said so itself: over 25 GB a film, 7.5 GB an episode.
    func sized(for type: String) -> StremioStream {
        guard huge == nil, let gb, gb > (type == "series" ? 7.5 : 25) else { return self }
        var s = self; s.huge = true; return s
    }
    // "2.1 GB · Ready now". Where it came from is added only to tell apart two rows that would otherwise read the same.
    var size: String? { gb.flatMap { $0 > 0 ? ($0 < 1 ? "\(Int($0 * 1024)) MB" : String(format: "%.1f GB", $0)) : nil } }
    func details(withSource: Bool = false, size withSize: Bool = true) -> String {
        var parts: [String] = []
        if withSize, let size { parts.append(size) }
        if instant == true { parts.append("Ready now") }
        if let lang, !lang.isEmpty { parts.append(lang) }
        if withSource, !addon.isEmpty { parts.append(addon) }
        return parts.joined(separator: " · ")
    }
    // What the row reads as, without its source.
    var look: String { (name.isEmpty ? addon : name) + "\u{1}" + details() }
}
struct StremioMeta: Decodable {
    let about: String
    let episodes: [StremioEpisode]
}
extension MediaItem {
    // Cards hold either a plain title id or a whole link, and a link can already point at an episode.
    var stremioRef: (type: String, imdb: String, video: String?)? {
        if id.hasPrefix("stremio:///detail/") {
            let parts = id.dropFirst(18).split(separator: "/").map(String.init)
            guard parts.count >= 2 else { return nil }
            return (parts[0], parts[1], parts.count > 2 ? parts[2].removingPercentEncoding : nil)
        }
        return id.hasPrefix("tt") ? (kind == "series" ? "series" : "movie", id, nil) : nil
    }
}

// A pasted link's site and page name, fetched where that's cheap: YouTube's oEmbed answers with the title and a still;
// any other page is read for its og:title or <title>, up to 3 s. The card shows the site at once and the name as it comes.
enum LinkPeek {
    static func isYouTube(_ text: String) -> Bool {
        let h = host(text).lowercased()
        return h.hasSuffix("youtube.com") || h == "youtu.be"
    }
    static func url(_ text: String) -> URL? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return URL(string: t.contains("://") ? t : "https://" + t)
    }
    static func host(_ text: String) -> String { url(text)?.host ?? "" }
    // "youtube.com", "nytimes.com": the site, without the www.
    static func site(_ text: String) -> String {
        let h = host(text)
        return h.isEmpty ? "Link" : h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }
    static func peek(_ text: String) async -> (title: String?, art: String?) {
        guard let u = url(text) else { return (nil, nil) }
        // The build's link-with-art pose: what YouTube's oEmbed answers, from the stand-in Mac (CI has no network).
        if UserDefaults.standard.string(forKey: "pose") == "flick-link-art" { return ("A sample video that goes on a bit", TVBridge.url("/api/tv/shot")?.absoluteString) }
        if isYouTube(text) {
            let q = u.absoluteString.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
            guard let o = URL(string: "https://www.youtube.com/oembed?url=\(q)&format=json"),
                  let d = try? await URLSession.shared.data(for: URLRequest(url: o, timeoutInterval: 3)).0,
                  let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return (nil, nil) }
            return (j["title"] as? String, j["thumbnail_url"] as? String)
        }
        guard let d = try? await URLSession.shared.data(for: URLRequest(url: u, timeoutInterval: 3)).0 else { return (nil, nil) }
        let html = String(decoding: d.prefix(96_000), as: UTF8.self)
        func match(_ pattern: String) -> String? {
            guard let r = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]),
                  let m = r.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)), let g = Range(m.range(at: 1), in: html) else { return nil }
            let s = html[g].replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&#39;", with: "’")
                .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&nbsp;", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return s.isEmpty ? nil : s
        }
        let title = match(#"<meta[^>]+property=["']og:title["'][^>]+content=["']([^"']+)["']"#) ?? match(#"<title[^>]*>([^<]+)</title>"#)
        let art = match(#"<meta[^>]+property=["']og:image["'][^>]+content=["']([^"']+)["']"#)
        return (title, art)
    }
}

// The flick's receipt on the TV (Richard, 2026-11-10: "a receipt of flick interface on tv", and "when i start to flick the
// tv starts the expected work in background and theres a receipt interface that makes sense with the flick"). The TV is
// told each step of the gesture, by the flick's own id: the lift (it begins what's likely coming where it can't be seen,
// and shows nothing), the throw (the card comes up from that edge there, leaning the way it was
// thrown and as fast, and says how the start goes), or the put-back (gone). The phone's picture leaves by its top edge
// and arrives at the TV's bottom edge: one motion. The Mac and the launcher do the rest (tv.js receiptSay, FlickReceipt.kt).
enum FlickReceipt {
    // What the TV's card shows. `kind`: film, episode, video, song, app, link. `shape`: poster, wide, square.
    // An app is named by its package, and the TV draws its own banner for it.
    static func body(id: String, title: String, line: String = "", art: String = "", kind: String, shape: String = "", pkg: String = "") -> [String: Any] {
        var b: [String: Any] = ["id": id, "title": title, "kind": kind]
        if !pkg.isEmpty { b["pkg"] = pkg }
        if !line.isEmpty, line != title { b["line"] = line }
        if art.hasPrefix("https://") { b["art"] = art }
        if !shape.isEmpty { b["shape"] = shape }
        return b
    }
    // The throw's own lean and speed, as the finger left it (points a second); a tap goes straight up.
    static func thrown(_ b: [String: Any], velocity v: CGSize) -> [String: Any] {
        var b = b
        let speed = (v.width * v.width + v.height * v.height).squareRoot()
        if speed > 50, v.height < 0 { b["vx"] = Double(v.width / speed); b["vy"] = Double(v.height / speed); b["speed"] = Double(speed) }
        else { b["vx"] = 0.0; b["vy"] = -1.0; b["speed"] = 0.0 }
        return b
    }
    // The throw's own time, so the TV's card and this one read as one motion (the contract, tv-flick-contract-1223.md):
    // `flight`, the ms this card takes from his release to being wholly off the top of the phone; `sps`, how fast it
    // leaves in screen-heights a second (a size the TV can use without knowing the phone's); `released`, when he let go by
    // this phone's own clock. `stamped` adds `since`, the ms between the release and the request being built, both off
    // this one clock, so the Mac can take what is already spent off the flight and tell the TV how long to hold its card:
    // it comes up from the bottom edge there as this one goes off the top edge here.
    @MainActor static func timed(_ b: [String: Any], flight: Double, speed: CGFloat) -> [String: Any] {
        var b = b
        guard flight > 0 else { return b }
        b["flight"] = (flight * 1000).rounded()
        // The whole display's height: the app's root view begins under the top bar open upright.
        let h = Hand.shared.screen.maxY
        if h > 100 { b["sps"] = Double((max(speed, ThrowRules.floorSpeed) / h * 100).rounded() / 100) }
        b["released"] = (CACurrentMediaTime() * 1000).rounded()
        return b
    }
    // The same throw sent once more by "Try again": its card as it was (the same id, so the Mac knows it for the same
    // throw), with no flight to time against.
    static func again(_ b: [String: Any]?) -> [String: Any]? {
        guard var b else { return nil }
        for k in ["flight", "sps", "released", "since"] { b[k] = nil }
        b["vx"] = 0.0; b["vy"] = -1.0; b["speed"] = 0.0
        return b
    }
    static func stamped(_ b: [String: Any]) -> [String: Any] {
        guard let at = b["released"] as? Double else { return b }
        var b = b
        b["since"] = max(0, min(5000, (CACurrentMediaTime() * 1000 - at).rounded()))
        b["released"] = nil
        return b
    }
    // One lift at a time, and never the same one twice; the Mac keeps its own count too.
    @MainActor private static var lifted = ""
    @MainActor static func lift(_ b: [String: Any], lands: String?) {
        guard let id = b["id"] as? String, id != lifted else { return }
        lifted = id
        var body: [String: Any] = ["receipt": b]
        if let lands { body["lands"] = lands }
        Task { _ = try? await TVBridge.post("flick-lift", body, timeout: 8) }
    }
    // Put back, or let go anywhere but toward the TV.
    @MainActor static func cancel(_ id: String) {
        guard id == lifted else { return }
        lifted = ""
        Task { _ = try? await TVBridge.post("flick-cancel", ["id": id], timeout: 8) }
    }
    @MainActor static func thrown(_ id: String) { if id == lifted { lifted = "" } }
    // A throw that never went out (no stream, already on): the TV lets the lift go.
    @MainActor static func drop(_ id: String) { if id == lifted { lifted = "" }; Task { _ = try? await TVBridge.post("flick-cancel", ["id": id], timeout: 8) } }
}
// Which file of a title was last started from this phone, by title and episode: so its row can say "Playing", and a pick
// of another row is known to be another stream.
// Kept across launches: a shelf throw plays the stream he last used for a title (Richard, 12-02), not only within one run.
@MainActor enum PlayedStream {
    private static var files: [String: String] = UserDefaults.standard.dictionary(forKey: "playedStreams") as? [String: String] ?? [:]
    static func file(_ key: String) -> String? { files[key] }
    static func set(_ key: String, _ file: String) {
        if files.count > 200 { files.removeAll() }
        files[key] = file
        UserDefaults.standard.set(files, forKey: "playedStreams")
    }
    // And the source a show last played from, for its next episode (SourceRule).
    private static var sources: [String: SourceRule.Source] = UserDefaults.standard.data(forKey: "playedSources").flatMap { try? JSONDecoder().decode([String: SourceRule.Source].self, from: $0) } ?? [:]
    static func source(_ show: String) -> SourceRule.Source? { sources[show] }
    static func setSource(_ show: String, _ s: SourceRule.Source) {
        guard sources[show] != s else { return }
        if sources.count > 100 { sources.removeAll() }
        sources[show] = s
        if let d = try? JSONEncoder().encode(sources) { UserDefaults.standard.set(d, forKey: "playedSources") }
    }
}
// Whether the Mac had begun to answer a send, kept by the send itself: it runs on after the flick screen has closed.
// `unheard`: this try was given up on by the watch (no word from the Mac in time), not lost by the line itself.
// `noMac`: the Mac, asked on the side, did not answer either. `asked`: how many sends of this throw have gone.
// `ever`: an earlier send of this throw had a word from the Mac, so the Mac has had it.
// `stepped`: a step of the start has come on this send's line, so a "playing" after it is that start's (LandRule).
@MainActor final class HeardBox { var yes = false; var stepped = false; var unheard = false; var noMac = false; var asked = 0; var ever = false }

// A video or link on its way, its answer not here yet: whose it is, when it went, and its line.
@MainActor final class PlainOut {
    var lineage: UUID; let id: String, at = Date(); var line: Task<Data, Error>?
    init(_ lineage: UUID, id: String) { self.lineage = lineage; self.id = id }
}

// The finger by the screen's own clock: every touch's timestamp and place (each coalesced sample too), from its
// touch-down, read off the window's own event delivery before any gesture sees it. Nothing is added to the gesture
// system: a recognizer on the window (ef52168) may have kept the lists from scrolling under a swipe in the films. The
// gestures' callbacks come when the main thread gets to them; these say when the finger really moved (FlickHand.real).
enum HandPhase { case moved, ended, cancelled }
#if os(iOS)
extension UIWindow {
    @objc dynamic func tvLedger_sendEvent(_ event: UIEvent) {
        if event.type == .touches { TouchLedger.see(event) }
        tvLedger_sendEvent(event)   // the system's own, after the exchange
    }
}
@MainActor enum TouchLedger {
    private static var follower: ((HandPhase, CGSize) -> Void)?
    private static var followFrom = CGPoint.zero
    // From now until it's lifted, the finger's every move (as its distance from where it is now), its lift and its
    // loss, straight from the window's events: what a thing in the hand follows once its hold is done. No gesture
    // follows it, so a list under it scrolls as freely as anywhere (a drag gesture after the hold, on every row, kept
    // the stream lists from scrolling under a swipe begun on a row: CI 2a45a88). False if the finger is already up.
    @discardableResult static func follow(_ f: @escaping (HandPhase, CGSize) -> Void) -> Bool {
        guard tracked != nil, let last = samples.last else { return false }
        followFrom = last.p
        follower = f
        return true
    }
    private static func offset(_ p: CGPoint) -> CGSize { CGSize(width: p.x - followFrom.x, height: p.y - followFrom.y) }
    private static var samples: [(t: Double, p: CGPoint)] = []
    private static var downAt = 0.0
    private static weak var tracked: UITouch?
    private static var installed = false
    static func install() {
        guard !installed, let a = class_getInstanceMethod(UIWindow.self, #selector(UIWindow.sendEvent(_:))),
              let b = class_getInstanceMethod(UIWindow.self, #selector(UIWindow.tvLedger_sendEvent(_:))) else { return }
        installed = true
        method_exchangeImplementations(a, b)
    }
    static func see(_ event: UIEvent) {
        guard let all = event.allTouches else { return }
        if let t = tracked, all.contains(t) {
            switch t.phase {
            case .moved:
                for c in event.coalescedTouches(for: t) ?? [t] { samples.append((c.timestamp - downAt, c.location(in: nil))) }
                if samples.count > 240 { samples.removeSubrange(1..<(samples.count - 200)) }
                follower?(.moved, offset(t.location(in: nil)))
            case .ended, .cancelled:
                samples.append((t.timestamp - downAt, t.location(in: nil)))
                tracked = nil
                let f = follower; follower = nil
                f?(t.phase == .ended ? .ended : .cancelled, offset(t.location(in: nil)))
            default: break
            }
            return
        }
        // A new touch-down with none tracked: the one this ledger follows until it's lifted.
        guard tracked == nil || tracked?.phase == .ended || tracked?.phase == .cancelled,
              let t = all.first(where: { $0.phase == .began }) else { return }
        tracked = t
        follower = nil
        downAt = t.timestamp
        samples = [(0, t.location(in: nil))]
    }
    // A finger on the glass now.
    static var touching: Bool { tracked.map { $0.phase != .ended && $0.phase != .cancelled } ?? false }
    // The current (or last) touch, seconds from its touch-down; nil when there's none.
    static func feel() -> [(t: Double, p: CGPoint)]? { samples.count > 0 ? samples : nil }
    // Now, by the same clock: seconds since the current touch came down.
    static func sinceDown() -> Double? { samples.count > 0 ? ProcessInfo.processInfo.systemUptime - downAt : nil }
}
#else
enum TouchLedger {
    @MainActor @discardableResult static func follow(_ f: @escaping (HandPhase, CGSize) -> Void) -> Bool { false }
    @MainActor static func install() {}
    @MainActor static func feel() -> [(t: Double, p: CGPoint)]? { nil }
    @MainActor static func sinceDown() -> Double? { nil }
    @MainActor static var touching: Bool { false }
}
#endif

// A pasted link on the flick page: one rounded slab, its page's picture at the TV's 16:9 over its name. Until the page's
// picture comes, the site's own mark on the app's ground, and the site's name where the page's will be: nothing in it
// moves when the name arrives, and the name is said once (the shared poster card printed a link's address twice, once
// as a big serif "cover"). `tile` reports where the picture is, which is what flies.
struct LinkCard: View {
    static let corner: CGFloat = 16
    let title: String?
    let link: String
    let art: String?
    let width: CGFloat
    let tile: (CGRect) -> Void
    var body: some View {
        let site = LinkPeek.site(link)
        let yt = LinkPeek.isYouTube(link)
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                LinearGradient(colors: [Color(hex: 0x3A3152), Color(hex: 0x1E1833)], startPoint: .top, endPoint: .bottom)
                Image(systemName: yt ? "play.rectangle.fill" : "safari.fill")
                    .font(.system(size: width * 0.12, weight: .regular))
                    .foregroundStyle(.white.opacity(0.5))
                if let a = art, let u = URL(string: a) {
                    Art(url: u) { $0.resizable().scaledToFill() } placeholder: { Color.clear }
                }
            }
            .frame(width: width, height: (width * 9 / 16).rounded())
            .clipped()
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("flick")) } action: { tile($0) }
            VStack(alignment: .leading, spacing: 3) {
                WordsInTurn(text: title ?? site) {
                    Text($0).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white).lineLimit(2).multilineTextAlignment(.leading)
                }
                Text(title == nil ? link : site).font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                    .truncationMode(.middle)
            }
            .padding(.horizontal, 14)
            .frame(width: width, height: 70, alignment: .leading)
            .background(Color(white: 0.13))
        }
        .clipShape(RoundedRectangle(cornerRadius: Self.corner, style: .continuous))
        .animation(.easeOut(duration: 0.25), value: title)
        .accessibilityElement(children: .combine)
    }
}

private func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }
private func between(_ a: CGRect, _ b: CGRect, _ t: CGFloat) -> CGRect {
    CGRect(x: a.minX + (b.minX - a.minX) * t, y: a.minY + (b.minY - a.minY) * t,
           width: a.width + (b.width - a.width) * t, height: a.height + (b.height - a.height) * t)
}

// A row of choices whose highlight slides to the one picked.
struct Chips<T: Hashable>: View {
    @Environment(TVModel.self) var model
    let options: [(T, String)]
    @Binding var selected: T
    // Space before the first chip and after the last, inside the row, so a row that runs to the edge scrolls to it.
    var inset: CGFloat = 0
    @Namespace private var pill
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(options, id: \.0) { value, label in
                    Button { if selected != value { Haptic.fire(.tick) }; withAnimation(.spring(response: 0.34, dampingFraction: 0.78)) { selected = value } } label: {
                        Text(label).font(.footnote.weight(.semibold)).padding(.horizontal, 13).frame(height: 32)
                            .foregroundStyle(selected == value ? .black : .white)
                            .background {
                                if selected == value { Capsule().fill(TVLook.accent).matchedGeometryEffect(id: "pill", in: pill) }
                                else { Capsule().fill(.white.opacity(0.1)) }
                            }
                    }
                    .buttonStyle(PressCard())
                    .accessibilityAddTraits(selected == value ? .isSelected : [])
                }
            }
            .padding(.horizontal, inset)
        }
    }
}

// The shape of a row still on its way, breathing until it arrives.
struct PlaceholderRow: View {
    var delay = 0.0
    var thumb = false
    var body: some View {
        HStack(spacing: 11) {
            if thumb { RoundedRectangle(cornerRadius: 6, style: .continuous).frame(width: 82, height: 46) }
            VStack(alignment: .leading, spacing: 7) {
                Capsule().frame(width: 120, height: 11)
                Capsule().frame(width: 190, height: 8)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white.opacity(0.12))
        .padding(.horizontal, 12).frame(height: thumb ? 66 : 64)
        .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        // Its breathing is its opacity alone: as a phase animator, the 0.9 s ease also carried the row's own layout as the
        // page arrived, and the rows trailed in skewed past the left margin.
        // Read off the clock, with no animation in any transaction, so nothing else about the row can be carried by it.
        .modifier(Breathing(delay: delay))
        .accessibilityHidden(true)
    }
}
private struct Breathing: ViewModifier {
    let delay: Double
    @State private var from = Date()
    func body(content: Content) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { ctx in
            let t = max(0, ctx.date.timeIntervalSince(from) - delay)
            content.opacity(0.725 - 0.275 * cos(t / 0.9 * .pi))
        }
    }
}

// Cards give under the finger, as anything you can pick up should. Gently, and easing in, because every scroll starts
// with a touch on some card, and a sharp squeeze there makes the whole row twitch.
struct PressCard: ButtonStyle {
    // The moment a finger lands, before it's a tap: time enough to start asking for what the tap will need.
    var onPress: (() -> Void)? = nil
    // A card that lifts into the hand: it swells toward the lift instead (Hand.swelling), so it never shrinks first.
    var lifts = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !lifts ? 0.965 : 1)
            .brightness(configuration.isPressed ? -0.04 : 0)
            .animation(configuration.isPressed ? .easeOut(duration: 0.18).delay(0.06) : .spring(response: 0.3, dampingFraction: 0.7), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, down in if down { onPress?() } }
    }
}

// A button inside a bar: only the icon gives, so the bar itself stays put.
struct PressIcon: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.82 : 1)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .animation(.spring(response: 0.24, dampingFraction: 0.5), value: configuration.isPressed)
    }
}

// An app's own things, reached from its banner.
struct AppBrowse: View {
    @Environment(TVModel.self) var model
    @Environment(\.paneLayout) private var panes
    let source: MediaSource
    // A row opened from its heading on this page. This page is itself pushed by an item (model.browsing), and a row pushed
    // by value on the same stack re-pushed this page instead: "Continue watching" opened Stremio again (Richard,
    // 2026-11-06: "it shouldnt open the same menu as the one i first accessed"). So its rows open by an item too.
    @State private var row: RowRoute?
    var body: some View {
        Group {
            if panes {
                FoldSplit { BrowseColumn(store: .shared(source), part: .left) } right: { BrowseColumn(store: .shared(source), part: .right) }
            } else {
                BrowseColumn(store: .shared(source))
            }
        }
        .topShade().topFade()
        .environment(\.openRow, { row = $0 })
        .navigationDestination(item: $row) { $0.page.underFlick(barHidden: true) }
        .background { Ambience() }
        .onScreen { on in
            if on { model.mood = source.mood } else if model.mood == source.mood { model.mood = nil }
        }
        // The build's shots: Stremio's first row opened from its heading ("-pose stremiorow"), its own list, not Stremio
        // again; and a title's details page ("-pose details"), pushed with the system's Back, edge to edge.
        .task {
            let pose = UserDefaults.standard.string(forKey: "pose")
            guard pose == "stremiorow" || pose == "details", row == nil else { return }
            let store = BrowseStore.shared(source)
            for _ in 0..<60 where store.rows.isEmpty { try? await Task.sleep(nanoseconds: 100_000_000) }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if pose == "details" {
                if let item = store.rows.flatMap(\.items).first(where: { $0.stremioRef != nil && !$0.isYouTube }) { row = .info(item, source) }
            } else if let first = store.rows.first { row = .media(first, source) }
        }
        .navigationTitle(source.name).toolbar(removing: .title).navigationBarTitleDisplayMode(.inline)
        // The app itself on the TV, in the page's bar; not offered when it's already the app on the TV.
        .barPage {
            if model.status?.app != source.pkg {
                PageBarAction(title: "Open on TV", icon: "tv") { model.post("open", ["pkg": source.pkg]) }
            }
        }
    }
}

// MARK: - The flick from where a thing lives
// Every card that can go to the TV (a shelf's, a search result, Continue watching, Watch's films, Mint's albums) is
// flicked the way a stream row is: held, it lifts off its shelf; thrown up, it goes; let go where it was, it's a tap
// (its page); anywhere else, it goes back. The same FlickHand reads it. A tap still opens its page. The card in the hand
// is drawn over everything (ShelfLiftOverlay), as a shelf clips whatever leaves it.
@MainActor @Observable final class ShelfHand {
    static let shared = ShelfHand()
    // The card that's in the hand or in the air: its own place on the shelf is empty meanwhile, its "i" with it.
    var item: MediaItem?
    var source = MediaSource.stremio
    // A tap iOS reports with the release of a held card is that release, not a second action.
    @ObservationIgnored var handledAt = Date.distantPast
}
// Something that leaves with a card while it's in the hand or in the air (its "i"): only this is redrawn when a card
// lifts, not every card on the page (each card read the hand itself, so a lift redrew them all).
struct HiddenInHand<Content: View>: View {
    let id: String
    @ViewBuilder var content: Content
    var body: some View {
        let w = Hand.shared.swelling
        content
            .scaleEffect(!id.isEmpty && (w == id || w == id + "#w") ? Hand.swellScale : 1)
            .opacity(!id.isEmpty && (Hand.shared.away(id) || Hand.shared.away(id + "#w")) ? 0 : 1)
    }
}
struct ShelfFlick: ViewModifier {
    let item: MediaItem
    let source: MediaSource
    let width: CGFloat
    // Where the picture is, as its button measures it.
    let rect: () -> CGRect
    // On a page that already holds the list (an episode on its show's page): the throw is the page's to make.
    var onThrow: (() -> Void)?
    // Held and let go where it was: the page's own choosing.
    var onTap: (() -> Void)?
    // A row whose own picture is a wide still (an episode's): that still is what lifts.
    var still: String? = nil
    // The pebble (TVHand): held still 0.15 s it lifts and is his finger's, point for point; moved first, the touch is the
    // scroll's and it never lifts (brief 8.2 and 8.3: one touch, one owner).
    func body(content: Content) -> some View {
        content.modifier(Liftable(item: item, source: source, wide: still != nil, art: still, onThrow: onThrow.map { f in { _ in f() } }, onTap: onTap, rect: rect, hides: still == nil, quickUp: still == nil))
    }
}


// MARK: - A throw that needs no page
// A Stremio film or episode thrown from its shelf goes straight to the TV: the stream he'd most likely pick (Best, as the
// page's throwPick has it) out of the list already in hand from the card's press, sent with its two nearest stand-ins and
// the lift's receipt, the card flying on into the Remote's picture. The flick page is built only when there's a choice to
// make: the list not in hand, nothing in it to send, or the card held over the TV until it says "Choose" (Richard,
// 2026-11-12: "flicking is everything"; one continuous motion, no page flashing up between).
@MainActor enum ShelfSend {
    // The one title (imdb/video) the next send starts over rather than resuming.
    static var restart: String?
    // Best, for the TV: the first by the Mac's own order, where it sent each row's place: it knows an add-on that is out of
    // reach, which nothing here does. From a Mac that doesn't send it, the same order by the rows' own words:
    // in the original language first, 1080p ("1080p for tv", Richard, 11-13), then 720p, 4K, a huge 1080p, and below 720p;
    // then a dub, by the same sizes. Within each, the list's own order. One that failed lately only when nothing else is left.
    // (A dub at any size came before the original in 4K for an hour: a Russian 480p was offered beside it, gate B on r35, D1.)
    // The Mac chooses by the same table (ci/start-tests/pick-cases.json). A row he picks himself never comes through here.
    static func best(_ found: [StremioStream], avoid: Set<String> = []) -> StremioStream? {
        let left = found.filter { !avoid.contains($0.token) }
        if left.allSatisfy({ $0.place != nil }) { return left.min { $0.place! < $1.place! } }
        let fresh = left.filter { $0.stalled != true }
        // `min` keeps the first of equals.
        return (fresh.isEmpty ? left : fresh).enumerated().min { ($0.element.tvStep, $0.offset) < ($1.element.tvStep, $1.offset) }?.element
    }
    // The film, or the episode the card names: what can be sent without a page. A show not at an episode needs its page.
    static func ref(_ item: MediaItem, _ source: MediaSource) -> (type: String, imdb: String, video: String)? {
        guard source == .stremio, !item.isYouTube, let r = item.stremioRef else { return nil }
        if r.type == "series" { guard let v = r.video else { return nil }; return (r.type, r.imdb, v) }
        return (r.type, r.imdb, r.imdb)
    }
    static func list(_ item: MediaItem, _ source: MediaSource) -> [StremioStream]? {
        guard let r = ref(item, source), let l = StreamCache.shared.inHand(type: r.type, imdb: r.imdb, video: r.video), !l.isEmpty else { return nil }
        return l
    }
    // "S1 E2", for a card on an episode.
    static func episodeLine(_ item: MediaItem) -> String? {
        guard let r = item.stremioRef, r.type == "series", let v = r.video else { return nil }
        let p = v.split(separator: ":")
        guard p.count == 3, let s = Int(p[1]), let e = Int(p[2]) else { return nil }
        return "S\(s) E\(e)"
    }
    // Where a reading's film is by then. Playing, it has moved on since that reading, which the app keeps for as long as only its
    // clock runs: counted on, as the lip counts it (gate B on r35, F2: 40 minutes on, another stream of it was sent with the old spot).
    static func spot(_ s: TVStatus.Session, till: Date) -> Double? {
        guard var at = s.position, let whole = s.duration, whole > 0 else { return nil }
        if s.playing, let read = s.sampledAt { at += max(0, till.timeIntervalSince1970 * 1000 - read) }
        return min(1, max(0, at / whole))
    }
    // Where he is in it: the card's own, else Stremio's Continue watching (as the page's savedProgress).
    static func progress(_ item: MediaItem) -> Double? {
        guard let r = item.stremioRef else { return item.progress }
        // Left paused on the TV: where the TV says it is, to the second, before any list's older word (gate B on r33, E2: a
        // paused film thrown went without the spot the phone had in its hand, and began again).
        if let m = TVModel.current, m.isOnTV(item, .stremio), let s = m.status?.session, let p = spot(s, till: Date()) { return p }
        // Gone from the TV since: where it was left there, newer than any card's word.
        if let p = TVModel.current?.leftSpot(item) { return p }
        if let p = item.progress { return p }
        let row = BrowseStore.shared(.stremio).rows.first { $0.title == "Continue watching" }
        for i in row?.items ?? [] {
            guard let ir = i.stremioRef, ir.imdb == r.imdb, let p = i.progress else { continue }
            if r.type != "series" || ir.video == r.video { return p }
        }
        return nil
    }
    // The page's order for the same pick: token, what it is, where he was, and the two nearest stand-ins.
    // `fromStart`: Start over, as he had it when he let go, for every send of the throw (gate B on r33, N3: cleared as the
    // first send was built, it was gone from the second, and a throw whose first send was lost began at his old spot).
    static func takeRestart(_ item: MediaItem) -> Bool {
        guard let r = item.stremioRef, let want = restart else { return false }
        guard want == r.imdb + "/" + (r.video ?? "") else { return false }
        restart = nil
        return true
    }
    static func body(_ item: MediaItem, _ stream: StremioStream, _ list: [StremioStream], avoid: Set<String>, fromStart: Bool, spot: Double?) -> [String: Any] {
        guard let r = item.stremioRef else { return ["token": stream.token] }
        var b: [String: Any] = ["token": stream.token, "imdb": r.imdb]
        if stream.isPick {
            b = ["pick": true, "type": r.type, "imdb": r.imdb]
            if let f = PlayedStream.file(r.imdb + "/" + (r.type == "series" ? r.video ?? "" : "")) { b["prefer"] = f }
        }
        if r.type == "series", let v = r.video { b["video"] = v }
        // Start over chosen on the title page's card: from the top, whatever Continue watching says.
        if fromStart { b["restart"] = true }
        else
        // Near the end, it starts over (the page's default there); otherwise it carries on where he was.
        if let p = spot {
            // The same line as the page's "Resumes at…" (TitlePage.resumeWanted): up to 97 % it carries on where he was,
            // and what the page says is what is sent (gate 12-23: the page said "Resumes at" to 97 % and this sent a
            // restart past 90 %). Played to its very end it is said too: with nothing sent, the Mac and Stremio go by their own
            // last word of it, which is the credits.
            if p >= 0.97 { b["restart"] = true } else if SpotRule.resumes(p) { b["resume"] = (p * 1000).rounded() / 1000 }
        }
        let spare = list.filter { $0.token != stream.token && !avoid.contains($0.token) && $0.quality == stream.quality && $0.stalled != true
            && (stream.dubbed == true || $0.dubbed != true) && (stream.huge == true || $0.huge != true) }.prefix(2).map(\.token)
        if !spare.isEmpty { b["fallbacks"] = Array(spare) }
        return b
    }
}
extension TVModel {
    // The start, the model's from the throw: the Remote shows it (poster, ring, phase) and follows it to playing, or dims
    // it with "Choose another", which opens the page at its streams. The request goes now.
    // `again`: "Try again" after an ending that was never the Mac's own answer (never reached, touch lost): the send asks
    // how the earlier one went before anything is started, so the film can't be started twice (gate B on r32, H3).
    func startStream(item: MediaItem, stream first: StremioStream, list: [StremioStream], receipt: [String: Any]?, velocity: CGSize, avoid given: Set<String> = [], again askAgain: Bool = false,
                     thrownAt: Date = Date(), byHand: Bool = true, switching: Bool = false) {
        guard let r = item.stremioRef else { return }
        // His last act: he let go, or he pressed "Try again". What the Mac says of a start is judged against it (AgainRule).
        let pressed = askAgain && byHand, act = pressed ? Date() : thrownAt
        // Where it starts, settled as he lets go and the same in every send of this throw.
        // (Another stream within its last minutes goes with no spot of ours: Stremio's own, never "near the end, so from the top".)
        let fromStart = ShelfSend.takeRestart(item), spot = ShelfSend.progress(item).flatMap { switching && $0 >= 0.97 ? nil : $0 }
        sentOver = fromStart ? spot.map { (item, $0) } : nil
        let target = FlickTarget(item: item, source: .stremio)
        let lineage = target.lineage
        beginStart(.init(title: item.title, art: item.art, line: ShelfSend.episodeLine(item), switching: switching, token: first.token), target: target, flick: receipt?["id"] as? String)
        standIn(item.art)
        // This flick's own clock (FlickClock.begin came just before), never a later flick's.
        let clock = FlickClock.current
        // The Mac's readings have been failing (25 s and more): the throw is still tried, never refused on old news (the
        // app back from the background, the tailnet just up again), and tried as any other is: two sends and the Mac's own
        // answer on the side before anything is said about reach (12-23: one try decided it, and a line that failed at
        // once on a stale connection said "Can't reach" 0.7 s after the release). The lip says what it waits on meanwhile.
        let doubted = Self.tvOut(self)
        if doubted { startPhase("reaching") }
        let rid = receipt?["id"] as? String, began = Date()
        // Kept by the model: a newer start, or this one called off, ends it, so no retry of it is ever sent after something
        // newer (it stops at the same points as the page's own request does on its cancel).
        shelfStart = Task { @MainActor in
            let owns = { self.startingTarget?.lineage == lineage }
            var stream = first, list = list
            // Streams that have already failed for this title (the page's set apart): never sent again as a fallback.
            var avoid = given, resent = false, dropped = 0
            // A send that goes as itself after the Mac has said the earlier one is over or was never seen: once.
            var plainNext = false, plainUsed = false
            // The Mac, asked on the side whether it is there at all (TVBridge.reach), from the second send on.
            var probe: Task<TVBridge.Reach, Never>?
            var upTries = 0
            var receipt = receipt
            let heard = HeardBox()
            // It has played: kept as the stream he used last for this title, and as his last throw.
            let book = { (file: String) in
                if !file.isEmpty { PlayedStream.set(r.imdb + "/" + (r.type == "series" ? r.video ?? "" : ""), file) }
                if r.type == "series", !file.isEmpty { PlayedStream.setSource(r.imdb, stream.isPick ? .init(file: file) : stream.source) }
                RecentFlicks.shared.add(RecentFlick(title: item.title, art: item.art, imdb: r.imdb, type: r.type, video: r.type == "series" ? r.video : nil,
                                                    episode: ShelfSend.episodeLine(item), at: Date()))
                if r.type == "series" { WatchedMarks.shared.sent(r.imdb, video: r.video) }
                NextUp.shared.forget()
                UserDefaults.standard.set(UserDefaults.standard.integer(forKey: "flicksDone") + 1, forKey: "flicksDone")
            }
            // Whether the start an old answer speaks of ended before his act: the answer's own word for when, else (a Mac
            // before r35) the Mac's status, asked now.
            let endedBefore = { (ago: Double?) async -> Bool in
                let at = ago == nil ? await TVBridge.status(timeout: 4)?.lastStart?.at.map { $0 / 1000 } : nil
                return AgainRule.endedBeforeAct(ago: ago, endedAt: at, act: act.timeIntervalSince1970, now: Date().timeIntervalSince1970, pressed: pressed)
            }
            clock.mark("request")
            sendOut = lineage
            defer { if self.sendOut == lineage { self.sendOut = nil } }
            while true {
                if Task.isCancelled { return }
                // Said to have failed while its line was still out (watchReach): that line may yet be answered, and nothing more
                // goes for it but by "Try again".
                if heard.asked > 0, owns(), starting?.failed == true { HandLog.note("the throw has been said to have failed: nothing more is sent for it"); clock.finished(); return }
                // Every send but the first is the phone's own doing, and only while the throw is young (AgainRule): the app
                // back from his pocket never puts on again a film he has watched and stopped (gate B on r33, N2).
                let age = Date().timeIntervalSince(thrownAt)
                if heard.asked > 0 || askAgain, !AgainRule.maySend(age: age, startingThere: false) {
                    await load()
                    if Task.isCancelled { return }
                    let there = (status?.starting).map { $0.imdb == r.imdb && ((r.video ?? "").isEmpty || ($0.video ?? "").isEmpty || $0.video == r.video) } ?? false
                    guard AgainRule.maySend(age: age, startingThere: there) else {
                        HandLog.note(String(format: "%.0f s since the throw: nothing more is sent for it", age))
                        clock.mark("too-old"); clock.finished()
                        // The Mac had it: it has run its course, and the reading says what is on. It never did, and he has
                        // been here all along: said. Not to a phone opened long after, where it is a guess about a film that
                        // may have played (gate B on r34, low).
                        if owns() { if heard.ever || heard.yes || wasAway(since: act) || isPlayingOnTV(item, .stremio) { endQuietly() } else { startLost() } }
                        return
                    }
                }
                let built = CACurrentMediaTime()
                var body = ShelfSend.body(item, stream, list, avoid: avoid, fromStart: fromStart, spot: spot)
                // Stamped with the throw's lean and speed once already when it was taken (FlickAttempt.takeReceipt).
                if let receipt { body["receipt"] = FlickReceipt.stamped(receipt["vy"] != nil ? receipt : FlickReceipt.thrown(receipt, velocity: velocity)) }
                // Every send after a dropped line, and "Try again" after an answer never heard, asks how the first went
                // (`again`): the Mac joins it if it's still starting, answers again if it ended, and starts it only if it
                // never saw it. Whether or not a byte came back first, nothing starts twice.
                let plain = plainNext
                plainNext = false
                if dropped > 0 || askAgain, !plain { body["again"] = true; body["againAge"] = Int(max(0, age) * 1000) }
                // The stream he chose in place of the one playing: every send says so, or the Mac leaves the old one on.
                if switching { body["switch"] = true }
                heard.asked += 1
                heard.stepped = false
                heard.ever = heard.ever || heard.yes
                // The Mac has had this throw: if it knows nothing of it now (it was restarted part way through), it says so
                // (`over`) and starts nothing, rather than taking the question for a throw (gate B on r34, H3: two starts).
                if body["again"] != nil, heard.ever { body["heard"] = true }
                let asksAgain = body["again"] != nil
                do {
                    HandLog.note(String(format: "request built on the main thread in %.1f ms", (CACurrentMediaTime() - built) * 1000) + (body["again"] != nil ? " (again)" : ""))
                    // Started off the main thread, so nothing of the request's setup lands in the flight's frames.
                    // Still ended with this start: a newer one (or one called off) cancels it through to the line.
                    let line = Task.detached(priority: .userInitiated) { try await TVBridge.playStream(body, opened: { _ in heard.yes = true; if owns() { self.startGot = true }; clock.mark("first-byte") }, phase: { p in
                        clock.mark("phase-" + p)
                        guard owns() else { return }
                        self.startPhase(p)
                        // An old yes said once more is settled by its answer, which follows it (AgainRule.oldYes).
                        if p != "playing" { heard.stepped = true } else if !asksAgain || heard.stepped { clock.mark("playing"); self.startPlayed(asksAgain ? .again(stepped: true) : .line) }
                    }) }
                    // No word from the Mac within 3 s of the send. A Mac that says "got" (TVBridge.saysGot, from its own
                    // status) would have said it in one trip's time: the send or its answer is lost, the line is dropped
                    // and asked `again`. An older Mac says nothing until it has looked at the TV, or found a pick's
                    // stream, which can take longer than this on a slow night (gate B on r32, H1: the watch then said
                    // "Can't reach" over a start the Mac was working on). So it is asked on the side: no answer at all
                    // means it can't be reached; an answer means it is up, and its status says whether this start is
                    // under way there. If it is, the line is kept and waited on; if not (lost on the way, or a pick still
                    // being looked up) it is asked `again`, which joins or starts as the Mac finds it. Never "Sending…"
                    // for a minute (the request's own limit), and never "Can't reach" on silence alone.
                    let limit = TVBridge.firstWordWithin, saysGot = TVBridge.saysGot, asked = heard.asked
                    let watch = Task { @MainActor in
                        try? await Task.sleep(nanoseconds: UInt64(limit * 1_000_000_000))
                        guard !Task.isCancelled, !heard.yes else { return }
                        if saysGot { heard.unheard = true; line.cancel(); return }
                        clock.mark("no-word")
                        if owns() { self.startPhase("reaching") }
                        let up = await TVBridge.reach(id: rid, imdb: r.imdb)
                        guard !Task.isCancelled, !heard.yes else { return }
                        HandLog.note("no word from the Mac in \(Int(limit)) s; asked on the side: \(up)")
                        switch up {
                        case .none: heard.noMac = true; heard.unheard = true; line.cancel()
                        // A patched Mac after all: its silence on the line means the send or its answer was lost.
                        case .up: heard.unheard = true; line.cancel()
                        case .old:
                            let s = await TVBridge.status(timeout: 4)
                            guard !Task.isCancelled, !heard.yes else { return }
                            if let st = s?.starting, (st.imdb ?? "").isEmpty || st.imdb == r.imdb {
                                clock.mark("mac-has-it")
                                HandLog.note("the Mac is starting it (\(st.phase ?? "start")): the line is kept")
                                if owns() { self.startPhase(["waking", "player", "playing"].contains(st.phase ?? "") ? st.phase! : "start") }
                            } else if asked < 2 {
                                // Up, and it knows nothing of this throw: asked again, once.
                                heard.unheard = true; line.cancel()
                            } else {
                                HandLog.note("the Mac is up and has been asked twice: the line is kept")
                            }
                        }
                    }
                    defer { watch.cancel() }
                    let answer: Data
                    do { answer = try await withTaskCancellationHandler { try await line.value } onCancel: { line.cancel() } }
                    catch { if heard.unheard, !Task.isCancelled { heard.unheard = false; throw URLError(.timedOut) }; throw error }
                    if Task.isCancelled { return }
                    if let j = try? JSONSerialization.jsonObject(with: answer) as? [String: Any] {
                        if j["alreadyOn"] as? Bool == true { clock.mark("already-on") }
                        if j["joined"] as? Bool == true { clock.mark("joined") }
                        if let t = j["token"] as? String, t != stream.token, let played = list.first(where: { $0.token == t }) { stream = played }
                    }
                    // An old yes: the start it speaks of ended up to two minutes ago (AgainRule).
                    let said = try? JSONSerialization.jsonObject(with: answer) as? [String: Any]
                    if asksAgain, !heard.stepped, said?["joined"] as? Bool != true, said?["again"] as? Bool == true {
                        let before = await endedBefore((said?["ago"] as? Double).map { $0 / 1000 })
                        let on = await playsNow(item)
                        if Task.isCancelled { return }
                        switch AgainRule.oldYes(playsNow: on, endedBeforeAct: before, switching: switching) {
                        case .land: break
                        case .sendAsNew where owns() && byHand && !plainUsed:
                            HandLog.note("the Mac's yes is of an earlier start, ended before this throw: sent as a new throw")
                            plainUsed = true; plainNext = true
                            if receipt != nil { receipt?["id"] = UUID().uuidString }
                            continue
                        // Sent as a new throw once already, and that one lost too: it never got there, and that is said.
                        case .sendAsNew where owns() && byHand:
                            clock.mark("lost-again"); clock.finished()
                            startLost()
                            return
                        default:
                            HandLog.note("it played and the TV isn't playing it now: over, no landing felt, nothing sent")
                            if owns() { endQuietly() }
                            clock.mark("old-yes"); clock.finished()
                            return
                        }
                    }
                    // A stream the Mac picked says which file it was.
                    let file = stream.isPick ? ((try? JSONSerialization.jsonObject(with: answer) as? [String: Any])?["description"] as? String ?? "") : stream.description
                    book(file)
                    if owns() || startingTarget == nil { startPlayed(.line) }
                    clock.mark("answer"); clock.finished()
                    return
                } catch let caught {
                    // Ended from here (a newer start, or called off): nothing more of it, as the page's.
                    if Task.isCancelled { return }
                    // The line has gone after this start's film was on the TV: that is the end of it, whatever he does with the
                    // film from here (gate B on r34, H1: the line died in his pocket, was asked `again`, and the film he had
                    // stopped came back).
                    if hasPlayed(lineage) {
                        HandLog.note("the line went after it had played: nothing more is sent")
                        book(stream.isPick ? "" : stream.description)
                        clock.mark("line-after"); clock.finished()
                        return
                    }
                    var error: Error = caught
                    // An ending heard again. Of a start that was over before his act, it says nothing about this throw, which
                    // goes once as a new start, under a new card; only a stream's own failure, met by "Try again", is told as
                    // that (below). Of a start since his act (Back on the TV's remote, say), it is this throw's own ending:
                    // nothing is started over it, by a rejoin least of all (gate B on r34, H1).
                    if let re = caught as? TVBridge.Reanswer {
                        let itsOwn = re.was is TVBridge.DidNotStart || re.was is TVBridge.NoStreams || re.was is TVBridge.Gone
                        if byHand, !plainUsed, owns(), !(pressed && itsOwn), await endedBefore(re.ago), !Task.isCancelled {
                            plainUsed = true; plainNext = true
                            if receipt != nil { receipt?["id"] = UUID().uuidString }
                            clock.mark("earlier-ended")
                            continue
                        }
                        if Task.isCancelled { return }
                        error = re.was
                    }
                    // Asked `again` and told the Mac never saw it (the line dropped on the way out): it goes once as
                    // itself, while it's still the newest. Never on the Mac's say-so about a send it did see.
                    if error is TVBridge.Unseen, !plainUsed, byHand, owns() { plainUsed = true; plainNext = true; continue }
                    // The Mac says it is over and starts nothing. One it had and has forgotten (restarted part way through) may
                    // still come up on the TV: his starts take 10 s from the link to the picture, so given 15 s to show (at 5 s it
                    // said "Lost touch", with "Try again", over a film that was loading: gate B on r35, F3), it lands; else that touch was lost with it is said, with the
                    // way on. One it never had didn't go through, and that is said (the lead, 12-23). Never a second start.
                    if error is TVBridge.Over {
                        clock.mark("over"); clock.finished()
                        let on = await playsNow(item, within: heard.ever ? 15 : 1)
                        if Task.isCancelled { return }
                        guard owns() else { return }
                        if on, !switching { book(stream.isPick ? "" : stream.description); startPlayed(.line) }
                        else if heard.ever { startForgotten() } else { startLost() }
                        return
                    }
                    if error is CancellationError || error is TVBridge.Unseen {
                        if owns() { clearStart() }; clock.mark("called-off"); clock.finished(); return
                    }
                    // Ended on the TV by something that isn't him, or nothing to play at all: each said as what it is.
                    if error is TVBridge.Covered { if owns() { startCovered() }; clock.mark("covered"); clock.finished(); return }
                    if error is TVBridge.NoStreams { if owns() { failStart("No streams found") }; clock.mark("failed-no-streams"); clock.finished(); return }
                    // Gone: the list fetched afresh and the same file (or the next best) sent once more, silently.
                    if error is TVBridge.Gone, !resent {
                        resent = true
                        let video = r.type == "series" ? r.video ?? r.imdb : r.imdb
                        StreamCache.shared.forget(type: r.type, imdb: r.imdb, video: video)
                        if let fresh = await StreamCache.shared.streams(type: r.type, imdb: r.imdb, video: video, again: true), !fresh.isEmpty,
                           let s = fresh.first(where: { $0.description == stream.description && !avoid.contains($0.token) }) ?? ShelfSend.best(fresh, avoid: avoid) {
                            list = fresh; stream = s; continue
                        }
                        if Task.isCancelled { return }
                    }
                    // The line dropped after the Mac had begun to answer: asked again twice, a moment apart, before the
                    // touch is called lost.
                    if error is URLError, heard.yes, dropped < 2 {
                        dropped += 1
                        clock.mark("line-lost")
                        try? await Task.sleep(nanoseconds: UInt64(dropped) * 700_000_000)
                        continue
                    }
                    // Never a word from the Mac. One more send on a fresh line (the first may have gone into a connection
                    // that died while the app was away), and beside it the Mac is asked whether it is there at all. An
                    // older Mac already asked and silent (the watch above) has answered that.
                    if error is URLError, !heard.yes {
                        if dropped < 1, !heard.noMac {
                            dropped += 1
                            clock.mark("line-lost")
                            if owns() { startPhase("reaching") }
                            try? await Task.sleep(nanoseconds: 700_000_000)
                            if Task.isCancelled { return }
                            let imdb = r.imdb
                            probe = Task.detached { await TVBridge.reach(id: rid, imdb: imdb) }
                            continue
                        }
                        let up: TVBridge.Reach
                        if heard.noMac { up = .none } else if let probe { up = await probe.value } else { up = await TVBridge.reach(id: rid, imdb: r.imdb) }
                        probe = nil
                        if Task.isCancelled { return }
                        HandLog.note("no word from the Mac on \(heard.asked) sends; asked on the side: \(up)")
                        // The Mac answered on the side: it is there, so this is no "can't reach". Asked once more; then
                        // it is the touch that is lost (below), never the reach.
                        if up != .none, upTries < 1 {
                            upTries += 1; dropped += 1
                            clock.mark("mac-up")
                            continue
                        }
                        if up == .none {
                            // Neither send nor the question on the side was answered (about 8 s; under 2 s when the
                            // phone has no network at all, held to 1.5 s so the lip's words can be read): no stream is at
                            // fault, and none is set apart. Said as what it is, with the way on (the same throw, asked
                            // `again`), on the lip, the Remote and the title's page.
                            let shown = Date().timeIntervalSince(began)
                            if shown < 1.5 { try? await Task.sleep(nanoseconds: UInt64((1.5 - shown) * 1_000_000_000)) }
                            if Task.isCancelled { return }
                            clock.mark("unreached"); clock.finished()
                            TriedStreams.last = nil
                            if owns() { startUnreached() }
                            return
                        }
                        clock.mark("touch-lost"); clock.finished()
                        TriedStreams.last = nil
                        if owns() { startTVDown(nil) }
                        return
                    }
                    // Only a stream that was tried and didn't start (the Mac's 422), or one that has gone from the list, is
                    // set apart. Anything else is no stream's fault (the Mac reached but not the TV, the line lost after the
                    // start began, an answer cut short): said as what it is, nothing struck, the same throw the way on.
                    if !(error is TVBridge.DidNotStart || error is TVBridge.Gone) {
                        // A line that failed after the Mac's word and two more asks, or an answer cut short: never the
                        // Mac's own answer, so "Try again" asks before it starts anything. The Mac's own reason is its answer.
                        let down = (error as? TVBridge.TVDown)?.reason
                        clock.mark("tv-down" + (down.map { "-" + $0 } ?? "")); clock.finished()
                        TriedStreams.last = nil
                        if owns() { startTVDown(down) }
                        return
                    }
                    clock.mark("failed"); clock.finished()
                    if error is TVBridge.DidNotStart, let stalled = TriedStreams.last { avoid.formUnion(stalled) } else { avoid.insert(stream.token) }
                    TriedStreams.last = nil
                    // On the Remote: the poster dims, with one way on (Choose another: the page, at its streams).
                    if owns() { startFailed(tokens: Array(avoid)) }
                    return
                }
            }
        }
    }
}

// MARK: - The flick's feel, in numbers
// The build's films only (under a pose), never on his phone. One line per flick, sent with the flick's own timing lines:
// how long the finger rested before the thing was in the hand; the frames the screen drew while he carried it (how many,
// how many came late, the longest); how the hand's picture and the flight's first frame compare (a change of size or
// place at the release is a jump); how fast the flight left against how fast the finger did; how long it stood still on
// the way; and when it landed. Read off the flight's own layer as the render server shows it, frame by frame.
#if os(iOS)
@MainActor final class FlickMeter: NSObject {
    static let shared = FlickMeter()
    static let on = UserDefaults.standard.string(forKey: "pose") != nil || UserDefaults.standard.bool(forKey: "flickFeel")
    private enum Phase { case idle, drag, flight }
    private var phase = Phase.idle
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var kind = "", outcome = "", note = ""
    private var hold = 0.0, liftAt = 0.0, releaseAt = 0.0, finger = 0.0
    private var hand = CGRect.zero
    private var drag = (frames: 0, late: 0, longest: 0.0)
    private var air = (frames: 0, late: 0, longest: 0.0)
    private var trace: [(t: Double, r: CGRect)] = []
    // The card in his hand as it is really drawn: a probe view inside HandOverlay's card, read every display frame (the
    // meter had no flight to read since the render flight went, and every feel line said grow=-1: gate on 02d0d86).
    weak var probe: UIView?
    private var lastHand = CGRect.zero
    private func drawn() -> CGRect? { guard let v = probe, let w = v.window, v.bounds.width > 0 else { return nil }; return v.convert(v.bounds, to: w) }
    struct Probe: UIViewRepresentable {
        func makeUIView(context: Context) -> UIView { let v = UIView(); v.isUserInteractionEnabled = false; MainActor.assumeIsolated { FlickMeter.shared.probe = v }; return v }
        func updateUIView(_ v: UIView, context: Context) { MainActor.assumeIsolated { FlickMeter.shared.probe = v } }
    }
    private var serial = 0
    // In the hand. `hold`: seconds from the touch to the lift, by the finger's own clock.
    func lifted(_ kind: String, hold: Double?) {
        guard Self.on else { return }
        serial += 1
        self.kind = kind; self.hold = hold ?? -1
        phase = .drag; last = 0; liftAt = CACurrentMediaTime()
        drag = (0, 0, 0); air = (0, 0, 0); trace = []; lastHand = .zero; tall = 1; edge = nil
        if link == nil {
            let l = CADisplayLink(target: self, selector: #selector(tick(_:)))
            l.add(to: .main, forMode: .common)
            link = l
        }
    }
    // Let go. `hand`: the thing as it was drawn under the finger (window points); `speed`: the finger's, points a second.
    func released(_ outcome: String, speed: Double, hand: CGRect, note: String = "") {
        guard Self.on, phase == .drag else { return }
        self.outcome = outcome; self.hand = lastHand.width > 1 ? lastHand : hand; finger = speed; self.note = note
        releaseAt = CACurrentMediaTime()
        guard outcome == "thrown" else { report(landed: false); return }
        phase = .flight
        let mine = serial
        Task { try? await Task.sleep(nanoseconds: 5_000_000_000); if serial == mine, phase == .flight { report(landed: false) } }
    }
    // The flight is over: where the card's bottom edge really is, as drawn in the window, before it is taken away. Below 0 it
    // is gone; above, part of it was left standing on the screen (gate A on r34). `tall`: how much taller the card is than
    // what is measured, for a row that has turned into one.
    var tall: CGFloat = 1
    private var edge: CGFloat?
    func gone() {
        guard Self.on, phase == .flight else { return }
        // Laid out now, on the main thread: SwiftUI draws a running animation off it, and the probe stayed where that began, so
        // r35's shelf throws read 161 to 562 pt left on the screen while their films show the card gone whole.
        if let root = probe?.window?.rootViewController?.view { root.setNeedsLayout(); root.layoutIfNeeded() }
        guard let r = drawn() else { return }
        edge = r.midY + r.height / 2 * tall
    }
    func landed() {
        guard Self.on, phase == .flight else { return }
        report(landed: true)
    }
    @objc private func tick(_ l: CADisplayLink) {
        defer { last = l.timestamp }
        guard phase != .idle else { return }
        guard last > 0 else { return }
        let gap = (l.timestamp - last) * 1000, due = max(4, (l.targetTimestamp - l.timestamp) * 1000)
        if phase == .drag { drag.frames += 1; if gap > due * 1.5 { drag.late += 1 }; drag.longest = max(drag.longest, gap); if let r = drawn() { lastHand = r } }
        else { air.frames += 1; if gap > due * 1.5 { air.late += 1 }; air.longest = max(air.longest, gap); if let r = drawn() { trace.append((l.targetTimestamp - releaseAt, r)) } }
    }
    private func report(landed: Bool) {
        let now = CACurrentMediaTime()
        phase = .idle
        link?.invalidate(); link = nil
        var line = String(format: "feel %@ %@ hold=%.0f carry=%.0f frames=%d late=%d longest=%.0f finger=%.0f", kind, outcome, hold * 1000,
                          (releaseAt - liftAt) * 1000, drag.frames, drag.late, drag.longest, finger)
        if outcome == "thrown" {
            // The first frame of the flight against the hand's last: a change of size, or of place.
            var grow = -1.0, shift = -1.0, v0 = -1.0, first = -1.0, parked = 0.0
            if let a = trace.first, hand.height > 1 {
                first = a.t * 1000
                grow = Double(a.r.height / hand.height)
                shift = Double(hypot(a.r.midX - hand.midX, a.r.midY - hand.midY))
                // How fast it left: over its first twentieth of a second in the air.
                if let b = trace.first(where: { $0.t - a.t >= 0.045 }) { v0 = Double(hypot(b.r.midX - a.r.midX, b.r.midY - a.r.midY)) / (b.t - a.t) }
                // Stood still on the way: the longest stretch without moving while still well short of where it ended.
                if let end = trace.last {
                    var from: Double?
                    for i in 1..<max(1, trace.count) {
                        let p = trace[i - 1].r, q = trace[i].r
                        let still = hypot(q.midX - p.midX, q.midY - p.midY) < 0.5 && hypot(q.midX - end.r.midX, q.midY - end.r.midY) > 8
                        if still { if from == nil { from = trace[i - 1].t }; parked = max(parked, trace[i].t - (from ?? 0)) } else { from = nil }
                    }
                }
            }
            line += String(format: " first=%.0f grow=%.2f shift=%.0f v0=%.0f parked=%.0f air=%d airlate=%d airlongest=%.0f land=%.0f", first, grow, shift, v0,
                           parked * 1000, air.frames, air.late, air.longest, landed ? (now - releaseAt) * 1000 : -1)
        }
        if let edge { line += String(format: " edge=%.0f", edge) }
        if !note.isEmpty { line += " " + note }
        print("FEEL " + line)
        HandLog.note("FEEL " + line)
        let e: [String: Any] = ["name": line, "at": Date().timeIntervalSince1970 * 1000]
        Task { _ = try? await TVBridge.post("timing", ["events": [e]], timeout: 5) }
    }
}
#else
@MainActor final class FlickMeter {
    static let shared = FlickMeter()
    func lifted(_ kind: String, hold: Double?) {}
    func released(_ outcome: String, speed: Double, hand: CGRect, note: String = "") {}
    func landed() {}
    func gone() {}
    var tall: CGFloat = 1
}
#endif
