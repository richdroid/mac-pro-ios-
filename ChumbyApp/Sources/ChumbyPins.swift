import SwiftUI
import ImageIO
#if canImport(UIKit)
import UIKit
#endif
#if canImport(SafariServices) && canImport(UIKit)
import SafariServices
#endif

// Pinned articles (Richard, 12-08: "instead of the email, just have a section of the app dedicated to articles that I've
// pinned as me wanting to read in the widget"). "Pin for later" on a Chumby news widget sends the article to the Mac
// (mac-dash chumby-pins.js, an append-only list); this reads them back, newest first, and takes one off.
// 12-20 (Richard): "more like latest pin as a cover with photo titles etc and u can see the full list with a button and
// like u can scroll a list of pins", "it should also be faster to show when i pin rn its slow". The Mac now reads each
// article's card (picture, summary, author, date) a second or two after the pin and serves the picture itself; a new pin
// is a notification that wakes the app, which asks for the list at once and again for the card.
struct Pin: Decodable, Identifiable, Equatable {
    let id: String, source: String, title: String, url: String
    let t: Double
    // The article's card, read by the Mac (all optional: rows from before 12-20 have none, and a page may say nothing).
    var image: Flag?
    var desc: String?
    var summary: String?          // the widget's own words, for when the page says nothing
    var author: String?
    var published: Double?        // ms since 1970, 0 when unknown
    var headline: String?
    var site: String?
    var enriched: Flag?
    var tries: Int?
    var when: Date { Date(timeIntervalSince1970: t / 1000) }
    var hasImage: Bool { image?.on == true }
    var publishedAt: Date? { published.flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0 / 1000) : nil } }
    // The page's own headline without the site's name tacked on (" | POLITICO", " - The New York Times"), else the
    // widget's title.
    var shownTitle: String {
        guard var h = headline?.trimmingCharacters(in: .whitespacesAndNewlines), !h.isEmpty else { return title }
        for name in [site, source].compactMap({ $0?.trimmingCharacters(in: .whitespaces) }) where !name.isEmpty {
            for sep in [" | ", " - ", " – ", " — "] where h.lowercased().hasSuffix((sep + name).lowercased()) { h = String(h.dropLast(sep.count + name.count)) }
        }
        return h.isEmpty ? title : h
    }
    var blurb: String? {
        for s in [desc, summary] { if let s = s?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty, s != title, s != shownTitle { return s } }
        return nil
    }
    // A true/false the Mac may write as true, 1 or "1".
    struct Flag: Decodable, Equatable {
        let on: Bool
        init(from d: Decoder) throws {
            let c = try d.singleValueContainer()
            if let b = try? c.decode(Bool.self) { on = b }
            else if let n = try? c.decode(Double.self) { on = n != 0 }
            else if let s = try? c.decode(String.self) { on = s == "1" || s == "true" }
            else { on = false }
        }
        init(_ on: Bool) { self.on = on }
    }
}

@MainActor final class PinStore: ObservableObject {
    static let shared = PinStore()
    @Published private(set) var pins: [Pin] = []
    @Published private(set) var loaded = false
    @Published private(set) var failed = false
    // A pin's notification tapped: Tinker opens that article once the list has it.
    @Published var opening: String?
    // A removal the Mac didn't take: said once, in plain words, where the pin comes back (gate B 12-20: it came back with
    // no word).
    @Published var refused: String?
    // Taken off here and not yet gone from the Mac's answer: kept off the list, so a reading that crosses the delete
    // never brings the row back for a moment.
    private var removed: Set<String> = []
    // The list as last read, shown at once on the next launch (12-20: "it should also be faster to show").
    nonisolated private static var keptFile: URL { FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("chumby-pins.json") }
    private init() {
        // For the build's shots and films (-pose pins, pinsedit): a few pins of several ages, no pictures (the placeholders).
        // -pose pinsone, pinsoneedit: his real list as it stood on 12-21, one pin with its photo (the Politico article
        // of 12-15; CI puts its picture in Caches before launch), so the one-pin cover and "Edit pins" are seen on real data.
        if ChumbyModel.pose.hasPrefix("pinsone") {
            pins = [Pin(id: "44f676a46b", source: "Politico", title: "Josh Hawley is praying about America. And maybe his political future.",
                        url: "https://www.politico.com/news/2026/12/15/josh-hawley-fast-prayer-2028-future-01210892", t: 1797364582440,
                        image: Pin.Flag(true), desc: "The Missouri senator will host a fasting and prayer service in Washington as he weighs a White House bid.",
                        author: "Samuel Benson", published: 1797328800000, headline: "Josh Hawley is praying about America. And maybe his political future.",
                        enriched: Pin.Flag(true))]
            loaded = true
            return
        }
        if ChumbyModel.pose.hasPrefix("pins") {
            let now = Date().timeIntervalSince1970 * 1000, h = 3_600_000.0
            func pin(_ i: Int, _ src: String, _ title: String, _ ago: Double, desc: String? = nil, author: String? = nil) -> Pin {
                Pin(id: String(format: "%010x", i), source: src, title: title, url: "https://example.com/\(i)", t: now - ago * h,
                    desc: desc, author: author, published: now - (ago + 2) * h)
            }
            pins = [pin(1, "Politico", "Senate leaders strike a late deal to keep the government open into the new year", 0.1,
                        desc: "The agreement, reached after a day of talks, funds agencies through March and sets up another fight in the spring.", author: "Jane Doe"),
                    pin(2, "NYT World", "A small town in Japan bets its future on a night train", 5),
                    pin(3, "Wikipedia", "Chumby", 30),
                    pin(4, "The Hill", "What the new transit budget means for the Bronx", 60),
                    pin(5, "NYT Opinion", "The case for reading the long article", 24 * 12)]
            loaded = true
            return
        }
        if let d = try? Data(contentsOf: Self.keptFile), let list = try? JSONDecoder().decode([Pin].self, from: d) {
            pins = list
            loaded = !list.isEmpty
        }
    }
    static func request(_ path: String, method: String) -> URLRequest? {
        guard let base = URL(string: MacMusic.address), let host = base.host,
              let url = URL(string: MacMusic.address.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/api/chumby/pins" + path) else { return nil }
        var r = URLRequest(url: url); r.httpMethod = method; r.timeoutInterval = 15; r.cachePolicy = .reloadIgnoringLocalCacheData
        r.setValue("\(base.scheme ?? "https")://\(host)\(base.port.map { ":\($0)" } ?? "")", forHTTPHeaderField: "Origin")
        r.setValue("1", forHTTPHeaderField: "x-dash")
        return r
    }
    // Asked until it answers (Richard, 12-14, at 3:07 PM: "why cant pinned articles reach the mac pro rn"; it was one try,
    // and a launch while Tailscale was still waking left "Can't reach the Mac" up for good). Asked again every 2 s, and only
    // once nothing has answered for `MacMusic.patience` is it said; then asked on every 5 s while Tinker is open. Each
    // call takes over from the one before; Tinker calls it as it appears and as the app comes to the front.
    private var asking = 0
    func load() async {
        asking += 1
        let mine = asking, began = Date()
        // A new ask has its own patience: an earlier one's "Can't reach the Mac" goes back to looking (gate 12-14).
        if failed { failed = false; loaded = pins.isEmpty ? false : loaded }
        while !Task.isCancelled, mine == asking {
            if await fetch() { return }
            if Task.isCancelled || mine != asking { return }
            if Date().timeIntervalSince(began) >= MacMusic.patience {
                if !failed { failed = true }
                if !loaded { loaded = true }
            }
            try? await Task.sleep(nanoseconds: (failed ? 5 : 2) * 1_000_000_000)
        }
    }
    // Pull to refresh, the app coming to the front: one ask. A miss says nothing; the patient ask above is still going.
    func refresh() async { _ = await fetch() }
    // A new pin (its notification, or the Mac's wake): the list at once, then again at +2.5 s and +8 s for its card (the
    // Mac reads the article's picture and summary 0.5–2 s after the pin, longer for a slow site). A second pin in that
    // time starts the three over. Its picture is fetched as soon as the card says there is one.
    private var arriving: Task<Void, Never>?
    func pinArrived() async {
        arriving?.cancel()
        let job = Task { @MainActor in
            for wait in [0.0, 2.5, 5.5] {
                if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
                if Task.isCancelled { return }
                _ = await fetch()
                if let p = pins.first { await PinArt.shared.fetch(p) }
            }
        }
        arriving = job
        await job.value
    }
    // One ask: true once the Mac has answered with the list.
    private func fetch() async -> Bool {
        guard let r = Self.request("", method: "GET") else { return false }
        struct Answer: Decodable { var pins: [Pin]? }
        guard let (data, resp) = try? await URLSession.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200,
              let a = try? JSONDecoder().decode(Answer.self, from: data), let all = a.pins else { return false }
        removed.formIntersection(all.map(\.id))
        let list = all.filter { !removed.contains($0.id) }
        if list != pins {
            withAnimation(.snappy) { pins = list }
            keep(list)
        }
        if failed { failed = false }
        if !loaded { loaded = true }
        return true
    }
    private func keep(_ list: [Pin]) {
        struct Row: Encodable { let p: Pin
            func encode(to e: Encoder) throws {
                var c = e.container(keyedBy: K.self)
                try c.encode(p.id, forKey: .id); try c.encode(p.source, forKey: .source); try c.encode(p.title, forKey: .title)
                try c.encode(p.url, forKey: .url); try c.encode(p.t, forKey: .t); try c.encode(p.hasImage, forKey: .image)
                try c.encodeIfPresent(p.desc, forKey: .desc); try c.encodeIfPresent(p.summary, forKey: .summary)
                try c.encodeIfPresent(p.author, forKey: .author); try c.encodeIfPresent(p.published, forKey: .published)
                try c.encodeIfPresent(p.headline, forKey: .headline); try c.encodeIfPresent(p.site, forKey: .site)
            }
            enum K: String, CodingKey { case id, source, title, url, t, image, desc, summary, author, published, headline, site }
        }
        let rows = list.map(Row.init), f = Self.keptFile
        Task.detached(priority: .utility) { if let d = try? JSONEncoder().encode(rows) { try? d.write(to: f, options: .atomic) } }
    }
    // Off the list at once (the caller animates it: the List's own row removal), then off the Mac. One the Mac didn't
    // take off comes back on the next reading, so the list never says it's gone when it isn't.
    func remove(_ p: Pin) {
        removed.insert(p.id)
        pins.removeAll { $0.id == p.id }
        keep(pins)
        PinArt.shared.forget(p.id)
        if refused != nil { refused = nil }
        // The build's sample pins (-pose pins…) live only here.
        guard !ChumbyModel.pose.hasPrefix("pins"), let r = Self.request("/" + p.id, method: "DELETE") else { return }
        Task {
            let ok = ((try? await URLSession.shared.data(for: r))?.1 as? HTTPURLResponse).map { $0.statusCode == 200 || $0.statusCode == 404 } ?? false
            guard !ok else { return }
            // Back in its place at once, said once, then the Mac's own list.
            removed.remove(p.id)
            let t = p.shownTitle, short = t.count > 48 ? String(t.prefix(46)).trimmingCharacters(in: .whitespaces) + "…" : t
            withAnimation(.snappy) {
                if !pins.contains(where: { $0.id == p.id }) { pins.append(p); pins.sort { $0.t > $1.t } }
                refused = "The Mac didn’t take “\(short)” off, so it’s still pinned."
            }
            keep(pins)
            await refresh()
        }
    }
}

// The articles' pictures, from the Mac (GET /api/chumby/pins/<id>/image, a JPEG of about 1200 px): kept on disk, and
// decoded off the main thread at the size they're drawn (a cover's width, a thumbnail's 56 pt), so a list that moves
// never decodes a photo in the middle of a frame.
@MainActor final class PinArt: ObservableObject {
    static let shared = PinArt()
    enum Size: String { case cover, thumb
        var pixels: CGFloat { self == .cover ? 1100 : 200 }
    }
    @Published private(set) var images: [String: PlatformImage] = [:]
    private var asked = Set<String>()
    nonisolated private static func file(_ id: String) -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("chumby-pin-\(id).jpg")
    }
    private static func key(_ id: String, _ s: Size) -> String { id + "/" + s.rawValue }
    func image(_ p: Pin, _ s: Size) -> PlatformImage? { images[Self.key(p.id, s)] }
    // Asked for by a row as it appears; once per pin and size.
    func want(_ p: Pin, _ s: Size) {
        guard p.hasImage, images[Self.key(p.id, s)] == nil, !asked.contains(Self.key(p.id, s)) else { return }
        asked.insert(Self.key(p.id, s))
        Task {
            if await !Self.onDisk(p.id) { await fetch(p) }
            guard let img = await Self.decode(Self.file(p.id), max: s.pixels) else { asked.remove(Self.key(p.id, s)); return }
            withAnimation(.easeOut(duration: 0.2)) { images[Self.key(p.id, s)] = img }
        }
    }
    // Every pin's thumbnail and the newest one's cover, decoded off the main thread while Tinker shows, so See all's rows
    // arrive with their pictures in the push's first frame instead of a frame or more later (gate 12-20).
    func prepare(_ pins: [Pin]) {
        for (i, p) in pins.enumerated() where p.hasImage {
            if i == 0 { want(p, .cover) }
            want(p, .thumb)
        }
    }
    // The picture onto the disk (from a push too, so the cover is ready before the app is opened).
    func fetch(_ p: Pin) async {
        guard p.hasImage, await !Self.onDisk(p.id), let r = PinStore.request("/\(p.id)/image", method: "GET"),
              let (d, resp) = try? await URLSession.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200, !d.isEmpty else { return }
        let f = Self.file(p.id)
        await Task.detached(priority: .utility) { try? d.write(to: f, options: .atomic) }.value
    }
    func forget(_ id: String) {
        for s in [Size.cover, .thumb] { images[Self.key(id, s)] = nil; asked.remove(Self.key(id, s)) }
        let f = Self.file(id)
        Task.detached(priority: .utility) { try? FileManager.default.removeItem(at: f) }
    }
    nonisolated private static func onDisk(_ id: String) async -> Bool {
        FileManager.default.fileExists(atPath: file(id).path)
    }
    // Decoded and scaled down in the background, drawn ready (no lazy decode on the first frame it shows in).
    nonisolated private static func decode(_ url: URL, max: CGFloat) async -> PlatformImage? {
        await Task.detached(priority: .userInitiated) { () -> PlatformImage? in
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                         kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: max]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
            #if canImport(UIKit)
            return UIImage(cgImage: cg)
            #else
            return NSImage(cgImage: cg, size: .zero)
            #endif
        }.value
    }
}

#if canImport(SafariServices) && canImport(UIKit)
struct ReaderSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ vc: SFSafariViewController, context: Context) {}
}
#endif
struct ReaderItem: Identifiable { let url: URL; var id: String { url.absoluteString } }
extension Pin {
    var reader: ReaderItem? { URL(string: url).flatMap { $0.scheme?.hasPrefix("http") == true ? ReaderItem(url: $0) : nil } }
}

// A pin's picture, or in its place the source's own colour with its name: never an empty or broken frame. The photo
// crossfades in over it when it arrives.
struct PinPicture: View {
    let pin: Pin
    let size: PinArt.Size
    @ObservedObject private var art = PinArt.shared
    // A colour per source, the same every time: a few deep tones that carry white words in light and dark.
    static func tone(_ source: String) -> Color {
        let tones: [UInt32] = [0x1f4589, 0x2a6f6b, 0x6b3a7a, 0xa2452f, 0x2f6b3a, 0x7a5a1f, 0x3a4f7a]
        let s = source.lowercased()
        if s.contains("politico") { return ChumbyPalette.hex(0xb3261e) }
        if s.contains("times") || s.contains("nyt") { return ChumbyPalette.hex(0x222831) }
        if s.contains("wiki") { return ChumbyPalette.hex(0x4a5566) }
        var h: UInt32 = 2166136261
        for b in s.utf8 { h = (h ^ UInt32(b)) &* 16777619 }
        return ChumbyPalette.hex(tones[Int(h % UInt32(tones.count))])
    }
    var body: some View {
        let tone = Self.tone(pin.source)
        ZStack {
            LinearGradient(colors: [tone.opacity(0.85), tone], startPoint: .topLeading, endPoint: .bottomTrailing)
            if size == .cover {
                VStack(spacing: 6) {
                    Image(systemName: "newspaper.fill").font(.system(size: 30, weight: .semibold))
                    Text(pin.source).font(.custom("Trebuchet MS", size: 20).weight(.bold)).lineLimit(1).minimumScaleFactor(0.7)
                }
                .foregroundStyle(.white.opacity(0.9)).padding(.horizontal, 16)
            } else {
                Text(String(pin.source.prefix(1)).uppercased()).font(.custom("Trebuchet MS", size: 24).weight(.bold)).foregroundStyle(.white.opacity(0.9))
            }
            if let img = art.image(pin, size) {
                #if canImport(UIKit)
                Image(uiImage: img).resizable().scaledToFill().transition(.opacity)
                #else
                Image(nsImage: img).resizable().scaledToFill().transition(.opacity)
                #endif
            }
        }
        .clipped()
        .accessibilityHidden(true)
        .onAppear { art.want(pin, size) }
        .onChange(of: pin.hasImage) { _, has in if has { art.want(pin, size) } }
    }
}

// How long ago, in the app's own units ("22 min ago", "3 h ago", "Yesterday", "3 days ago"), never the formatter's
// "3 hr. ago" with its full stops (polish 12-15).
func pinAgo(_ d: Date, now: Date = Date()) -> String {
    let s = max(now.timeIntervalSince(d), 0)
    if s < 60 { return "Just now" }
    if s < 3600 { return "\(Int(s / 60)) min ago" }
    if s < 86400 { return "\(Int(s / 3600)) h ago" }
    let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: d), to: Calendar.current.startOfDay(for: now)).day ?? 0
    if days <= 1 { return "Yesterday" }
    if days < 7 { return "\(days) days ago" }
    return d.formatted(.dateTime.month(.abbreviated).day())
}

// The newest pin as a cover: its photo across the card, then the source and when it was pinned, the headline, two or
// three lines of what it's about, and who wrote it and when. A tap opens the article, as a row does.
struct PinCover: View {
    let pin: Pin
    let open: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let dark = scheme == .dark
        Button(action: open) {
            // Every part at its ideal height and the whole set from the row's top: folded, the list gave the row a few
            // points less than the words wanted, the summary lost its third line and what was left sat centred, a 10 pt
            // band of glass over the photo and as much again under the byline (gate 12-20, pins-*-closed).
            VStack(alignment: .leading, spacing: 0) {
                Color.clear.aspectRatio(16 / 9, contentMode: .fit)
                    .overlay { PinPicture(pin: pin, size: .cover) }
                    // The card's own top corners (the list's section corner), so the photo fills its rounded square.
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: SoloCard.radius, topTrailingRadius: SoloCard.radius, style: .continuous))
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(pin.source) · \(pinnedWhen)")
                        .font(.footnote.weight(.semibold)).foregroundStyle(ChumbyPalette.acc(dark)).lineLimit(1)
                    Text(pin.shownTitle).font(.custom("Trebuchet MS", size: 21).weight(.bold)).foregroundStyle(ChumbyPalette.ink(dark))
                        .multilineTextAlignment(.leading).lineLimit(4).fixedSize(horizontal: false, vertical: true)
                    if let b = pin.blurb {
                        Text(b).font(.subheadline).foregroundStyle(ChumbyPalette.sub(dark)).multilineTextAlignment(.leading).lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let by = byline { Text(by).font(.footnote).foregroundStyle(ChumbyPalette.sub(dark)).lineLimit(1).fixedSize(horizontal: false, vertical: true) }
                }
                .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the article")
    }
    // "Pinned 5 min ago", "Pinned yesterday", "Pinned Dec 6"
    var pinnedWhen: String {
        let a = pinAgo(pin.when)
        return "Pinned " + (a == "Just now" || a == "Yesterday" ? a.lowercased() : a)
    }
    // "By Jane Doe · Dec 19": the author and the date it was published, when the page says them.
    var byline: String? {
        var parts: [String] = []
        if let a = pin.author?.trimmingCharacters(in: .whitespaces), !a.isEmpty { parts.append(a.lowercased().hasPrefix("by ") ? a : "By " + a) }
        if let d = pin.publishedAt {
            parts.append(Calendar.current.isDate(d, equalTo: Date(), toGranularity: .year) ? d.formatted(.dateTime.month(.abbreviated).day()) : d.formatted(.dateTime.month(.abbreviated).day().year()))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

// A pin as a row: the headline (two lines), the source and when, and its picture as a thumbnail at the end. In Edit
// (the full page) the thumbnail gives its room to the disc at the start, so the words keep one width and never re-wrap
// while Edit and Done slide them (gate 1, 12-15).
struct PinRow: View {
    let pin: Pin
    var editing = false
    var remove: (() -> Void)?
    let open: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let dark = scheme == .dark
        HStack(spacing: 0) {
            if let remove {
                LeadingRemove(editing: editing, label: "Remove \(pin.shownTitle)", action: remove).padding(.trailing, editing ? -7 : 0)
            }
            Button(action: open) {
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(pin.shownTitle).font(.body.weight(.semibold)).foregroundStyle(ChumbyPalette.ink(dark)).multilineTextAlignment(.leading).lineLimit(2)
                        Text("\(pin.source) · \(pinAgo(pin.when))").font(.footnote).foregroundStyle(ChumbyPalette.sub(dark)).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    // 12 pt and the 56 pt thumbnail at rest; in Edit 31 pt held empty (the disc's 37 pt plus these 31 make
                    // the same 68 pt).
                    ZStack(alignment: .trailing) {
                        PinPicture(pin: pin, size: .thumb).frame(width: 56, height: 56)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .opacity(editing ? 0 : 1)
                    }
                    .frame(width: editing ? 31 : 68, alignment: .trailing)
                    .clipped()
                }
                .padding(.vertical, 2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .allowsHitTesting(!editing)
            .accessibilityHint(editing ? "" : "Opens the article")
        }
    }
}

// The Pinned section on Tinker: the newest pin as a cover, the next three as rows, and "See all" opening every pin:
// pushed folded and open upright, Tinker's right pane open flat (PinsNav). Pins are taken off on that page, the way
// every list in the app is (11-18): Edit, the red disc at the row's start, never a swipe.
struct PinnedSection: View {
    @ObservedObject private var store = PinStore.shared
    @Environment(\.colorScheme) private var scheme
    @Environment(\.paneLayout) private var wide
    @Binding var reading: ReaderItem?
    var dark: Bool { scheme == .dark }
    static func ago(_ d: Date, now: Date = Date()) -> String { pinAgo(d, now: now) }
    var body: some View {
        Section {
            if let first = store.pins.first {
                PinCover(pin: first) { reading = first.reader }
                    .listRowInsets(EdgeInsets())
                    .id("cover " + first.id)
                ForEach(store.pins.dropFirst().prefix(3)) { p in
                    PinRow(pin: p) { reading = p.reader }
                }
                // From one pin on, so the only pin can be taken off too (gate 12-20): removal lives on that page. With one
                // pin there is nothing more to see, so the row says what it's for, and the page opens in Edit (gate A
                // 12-21: three taps to take off his only pin).
                Button {
                    PinsNav.shared.open(wide: wide, edit: store.pins.count == 1)
                } label: {
                    HStack {
                        Text(store.pins.count == 1 ? "Edit pins" : "See all \(store.pins.count)").font(.body.weight(.semibold)).foregroundStyle(.tint)
                        Spacer(minLength: 8)
                        NavChevron()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .id("pinsall")
                if let r = store.refused { FailNote(text: r, dismiss: { store.refused = nil }) }
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    Text(store.loaded ? (store.failed ? "Can’t reach the Mac" : "Nothing pinned yet") : "Looking for your pins…").font(.body.weight(.semibold))
                    Text(store.failed ? "Your pinned articles show here when it answers." : "Tap Pin for later on a news widget on the Chumby, and the article waits here.")
                        .font(.footnote).foregroundStyle(ChumbyPalette.sub(dark))
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
            }
        } header: { SectionHead(icon: "pin.fill", text: "Pinned to read") }
    }
}

// Where every pin is open: pushed over Tinker (folded, open upright), or in Tinker's right pane (open flat), as the
// app's other pages are there, with Tinker's cover and rows left beside it (gate A 12-21: one full-width list across
// the hinge). Its own object, watched by Observation property by property: the push is watched only by PinsPagePush,
// the pane's fade only by the pane itself, so opening See all never works out all of Tinker in the turn the slide
// should start (the 12-21 swipe logs: a later push still 85-140 ms late; the AlarmsNav lesson of 11-27).
@MainActor @Observable final class PinsNav {
    static let shared = PinsNav()
    // Folded and open upright: See all pushed.
    var pushed = false { didSet { if pushed != oldValue { SwipeLog.note("pins pushed \(pushed)"); if PinsBisect.has("oo"), PinsPushOO.shared.pushed != pushed { PinsPushOO.shared.pushed = pushed } } } }
    // Open flat: Tinker's right pane shows every pin.
    var pane = false
    // The right pane mid-change: faded out, the pages swapped unseen, faded in (the app's pane rule, 11-10: one
    // animated change traded two pages' rows through each other).
    var faded = false
    // The page's Edit, kept here so the pose's film and a fold or turn carry it with the page.
    @ObservationIgnored private(set) var edit = PinsEdit()
    @ObservationIgnored private var swapping = false
    // The page on screen and still (pushed and slid in, or the pane faded in): the film's steps are timed from it.
    @ObservationIgnored var landed = false
    func open(wide: Bool, edit startEditing: Bool) {
        SwipeLog.mark("pins: push asked")
        landed = false
        if wide {
            guard !pane, !swapping else { return }
            edit = PinsEdit(editing: startEditing)
            swap(to: true)
        } else {
            guard !pushed else { return }
            edit = PinsEdit(editing: startEditing)
            pushed = true
        }
    }
    func closePane() { if pane, !swapping { swap(to: false) } }
    // Turned or folded with the page open: it goes with him, from the pane to a push or back, at once.
    func carry(wide: Bool) {
        var still = Transaction(); still.disablesAnimations = true
        withTransaction(still) {
            if wide, pushed { pushed = false; pane = true; faded = false }
            else if !wide, pane { pane = false; faded = false; pushed = true }
        }
    }
    private func swap(to open: Bool) {
        swapping = true
        ChumbyModel.holdStill(0.6)
        withAnimation(.easeOut(duration: 0.12)) { faded = true }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 130_000_000)
            var still = Transaction(); still.disablesAnimations = true
            withTransaction(still) { pane = open }
            // The new page laid out unseen, then shown.
            await PoseClock.frames(1)
            if open { SwipeLog.mark("pins: page drawn") }
            withAnimation(.easeIn(duration: 0.2)) { faded = false }
            try? await Task.sleep(nanoseconds: 200_000_000)
            swapping = false
            if open { SwipeLog.mark("pins: push landed"); landed = true }
        }
    }
}

// The page's Edit and the rows on their way out. A removal: the leaving row's words and disc go first, in 80 ms, and
// only then is it removed, so what the next row covers is empty glass (gate 12-20: the List's removal printed two
// headlines over each other for about 100 ms). Polled readings wait while Edit, Done or a removal moves the rows
// (ChumbyModel.holdStill): a reading landing in that turn worked out Tinker on top of the animation's first frame (the
// 12-21 open-flat log: Edit 147 ms and Done 170 ms late, each right after "state landed").
@MainActor @Observable final class PinsEdit {
    var editing: Bool
    var leaving: Set<String> = []
    init(editing: Bool = false) { self.editing = editing }
    func toggle() {
        ChumbyModel.holdStill(0.6)
        withAnimation(.snappy) { editing.toggle() }
    }
    func takeOff(_ p: Pin) {
        guard !leaving.contains(p.id) else { return }
        ChumbyModel.holdStill(1.0)
        withAnimation(.linear(duration: 0.08)) { _ = leaving.insert(p.id) }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 90_000_000)
            let store = PinStore.shared
            withAnimation(.snappy) {
                store.remove(p)
                if store.pins.isEmpty { editing = false }
            }
            // Kept hidden until the row has closed (its cell is drawn as it was for the whole removal), then let go, so a
            // pin the Mac refused comes back seen.
            try? await Task.sleep(nanoseconds: 700_000_000)
            leaving.remove(p.id)
        }
    }
}

// Every pin, newest first, by when it was pinned: Today, This week, Earlier, under the page's title row with Edit / Done
// (and Close, in the pane). The same rows pushed and in the pane.
struct PinsList: View {
    let edit: PinsEdit
    @Binding var reading: ReaderItem?
    var pane = false
    @ObservedObject private var store = PinStore.shared
    struct PinGroup: Identifiable { let id: String; let icon: String; let pins: [Pin] }
    static func groups(_ pins: [Pin], now: Date = Date()) -> [PinGroup] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        let week = cal.date(byAdding: .day, value: -6, to: today) ?? today
        var t: [Pin] = [], w: [Pin] = [], e: [Pin] = []
        for p in pins { if p.when >= today { t.append(p) } else if p.when >= week { w.append(p) } else { e.append(p) } }
        return [PinGroup(id: "Today", icon: "sun.max.fill", pins: t), PinGroup(id: "This week", icon: "calendar", pins: w), PinGroup(id: "Earlier", icon: "clock", pins: e)].filter { !$0.pins.isEmpty }
    }
    var body: some View {
        let _ = SwipeLog.mark(pane ? "pins: pane body" : "pins: list body")
        let editing = edit.editing
        PageTitle("Pinned to read") {
            HStack(spacing: 18) {
                if !store.pins.isEmpty || editing {
                    Button(editing ? "Done" : "Edit") { edit.toggle() }
                        .font(.body.weight(editing ? .semibold : .regular)).foregroundStyle(.tint)
                }
                // The pane's way back to Tinker's own right pane (the song picker's Close, 11-12); kept in its place in
                // Edit, only faded, so Edit / Done never moves.
                if pane {
                    Button("Close") { PinsNav.shared.closePane() }
                        .font(.body.weight(.semibold)).foregroundStyle(.tint)
                        .opacity(editing ? 0 : 1).disabled(editing)
                        .animation(.easeOut(duration: 0.15), value: editing)
                }
            }
            .buttonStyle(.borderless)
        }
        if let r = store.refused {
            FailNote(text: r, dismiss: { store.refused = nil }).listRowBackground(GlassRow())
        }
        if store.pins.isEmpty {
            Text("Nothing pinned now.").foregroundStyle(.secondary).listRowBackground(GlassRow())
        }
        ForEach(PinsBisect.has("norows") ? [] : Self.groups(store.pins)) { g in
            Section {
                ForEach(g.pins) { p in
                    PinRow(pin: p, editing: editing, remove: { edit.takeOff(p) }) { reading = p.reader }
                        .opacity(edit.leaving.contains(p.id) ? 0 : 1)
                }
                .listRowBackground(GlassRow())
            } header: { SectionHead(icon: g.icon, text: g.id) }
        }
    }
}

// Every pin as its own page, pushed from Tinker (the system's Back and edge swipe), folded and open upright.
// No @Environment(\.dismiss): read in a pushed page it re-ran the page's body every few milliseconds through the whole
// first push open flat (226 times in 1.3 s, the 12-21 swipe log); the pose's Back closes it through PinsNav.
struct PinsPage: View {
    // Made once off screen ahead of his tap (PageWarm, see PinsWarm): no film, no asking the Mac.
    var warm = false
    let edit: PinsEdit
    @State private var reading: ReaderItem?
    var body: some View {
        let _ = SwipeLog.mark(warm ? "pins: warm body" : "pins: page body")
        if PinsBisect.has("bare") {
            // The rows with none of the page's dress or tasks.
            List { PinsList(edit: edit, reading: $reading) }
        } else if PinsBisect.has("noextras") {
            List { PinsList(edit: edit, reading: $reading) }
                .pushedPage("pins", title: "Pinned to read")
        } else if PinsBisect.has("lazy") {
            ScrollView { LazyVStack(alignment: .leading) { PinsList(edit: edit, reading: $reading) }.padding(.horizontal, 20) }
                .pushedPage("pins", title: "Pinned to read")
        } else {
        List { PinsList(edit: edit, reading: $reading) }
            .pushedPage("pins", title: "Pinned to read")
            .refreshable { await PinStore.shared.refresh() }
            #if canImport(SafariServices) && canImport(UIKit)
            .fullScreenCover(item: $reading) { ReaderSheet(url: $0.url).ignoresSafeArea() }
            #endif
            .task {
                guard !warm else { return }
                await PoseClock.frames()
                SwipeLog.mark("pins: page drawn")
                var waited = 0
                while NavTransit.shared.inFlight, waited < 100 { waited += 1; try? await Task.sleep(nanoseconds: 50_000_000) }
                SwipeLog.mark("pins: push landed")
                PinsNav.shared.landed = true
                // Asked once it has landed: a list that changes reorders rows, and mid-slide that was work on the slide's turn.
                if !ChumbyModel.pose.hasPrefix("pins") { await PinStore.shared.refresh() }
            }
        }
    }
}

// For the build's films (-pose pinsedit, pinsone): from the page having landed (its first drawn frames, then the slide
// or the pane's fade over), Edit, the second pin taken off, the last pin of a group taken off (its heading goes too),
// Done, then Back (Close in the pane). Run from Tinker, so the pushed page and the pane get the same steps.
@MainActor enum PinsFilm {
    static func run() async {
        let nav = PinsNav.shared, store = PinStore.shared
        var waited = 0
        while waited < 200, !nav.landed { waited += 1; try? await Task.sleep(nanoseconds: 50_000_000) }
        let edit = nav.edit
        try? await Task.sleep(nanoseconds: 1_500_000_000); if !edit.editing { edit.toggle() }
        try? await Task.sleep(nanoseconds: 1_500_000_000); if store.pins.count > 1 { Haptic.fire(.tick); edit.takeOff(store.pins[1]) }
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        if let alone = PinsList.groups(store.pins).last(where: { $0.pins.count == 1 })?.pins.first, store.pins.count > 1 { Haptic.fire(.tick); edit.takeOff(alone) }
        try? await Task.sleep(nanoseconds: 2_000_000_000); if edit.editing { edit.toggle() }
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        if nav.pane { nav.closePane() } else { nav.pushed = false }
    }
}

// For the build's bisect of See all's first push only (-pinsBisect a,b,c with -pose pinsbisect; never on the phone): which
// part of the page or its wiring the first push's freeze goes with (12-22, fix round 5). Removed once it is found.
enum PinsBisect {
    static let flags = Set((UserDefaults.standard.string(forKey: "pinsBisect") ?? "").split(separator: ",").map(String.init))
    static func has(_ f: String) -> Bool { flags.contains(f) }
    nonisolated(unsafe) static var dest = 0, gets = 0, sets = 0, bodies = 0
    @MainActor static var started = false
    @MainActor static func counts() -> String { "dest \(dest) get \(gets) set \(sets) push body \(bodies)" }
    // The pose: Tinker drawn, the first push, landed, back, the second push, landed. Each step is in the swipe log.
    @MainActor static func run(wide: Bool) async {
        let nav = PinsNav.shared
        let wait = has("delay") ? 8.0 : 2.5
        try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
        for round in 1...2 {
            SwipeLog.mark("bisect: push \(round) asked [\(flags.sorted().joined(separator: ","))]")
            nav.open(wide: wide, edit: false)
            await PoseClock.frames()
            SwipeLog.mark("bisect: push \(round) drawn")
            var waited = 0
            while NavTransit.shared.inFlight, waited < 200 { waited += 1; try? await Task.sleep(nanoseconds: 20_000_000) }
            SwipeLog.mark("bisect: push \(round) landed \(counts())")
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if nav.pane { nav.closePane() } else { nav.pushed = false }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
        }
        SwipeLog.mark("bisect: done \(counts())")
    }
}
// The bisect's stand-in for the Observation wiring: the push kept on an ObservableObject, as Alarms' is (AlarmsNav).
@MainActor final class PinsPushOO: ObservableObject {
    static let shared = PinsPushOO()
    @Published var pushed = false { didSet { if PinsNav.shared.pushed != pushed { PinsNav.shared.pushed = pushed } } }
}
struct PinsPagePushOO: ViewModifier {
    @ObservedObject private var oo = PinsPushOO.shared
    func body(content: Content) -> some View {
        content.navigationDestination(isPresented: $oo.pushed) { PinsDestination() }
    }
}
struct PinsDestination: View {
    var body: some View {
        let _ = (PinsBisect.dest += 1)
        if PinsBisect.has("trivial") { Text("Pinned to read") }
        else if PinsBisect.has("plainlist") { List { ForEach(0..<12, id: \.self) { Text("Row \($0)") } } }
        else if PinsBisect.has("pushedlist") { List { PageTitle("Pinned to read"); ForEach(0..<12, id: \.self) { Text("Row \($0)").listRowBackground(GlassRow()) } }.pushedPage("pins", title: "Pinned to read") }
        else if PinsBisect.has("nohold") { PinsPage(edit: PinsNav.shared.edit) }
        else { PinsPage(edit: PinsNav.shared.edit).holdsWhileMoving("pins") }
    }
}

// See all pushed over Tinker: watched here, not by Tinker (see PinsNav).
struct PinsPagePush: ViewModifier {
    func body(content: Content) -> some View {
        let nav = PinsNav.shared
        let shown = nav.pushed
        let _ = (PinsBisect.bodies += 1)
        if PinsBisect.has("oo") {
            content.modifier(PinsPagePushOO())
        } else if PinsBisect.has("direct") {
            // As rounds 3 and 4 had it: the page made in the destination's own closure.
            content.navigationDestination(isPresented: Binding(get: { shown }, set: { if nav.pushed != $0 { nav.pushed = $0 } })) {
                PinsPage(edit: nav.edit).holdsWhileMoving("pins")
            }
        } else if PinsBisect.has("livebind") {
            // The binding reads the object itself, not the value this body saw.
            content.navigationDestination(isPresented: Binding(get: { nav.pushed }, set: { if nav.pushed != $0 { nav.pushed = $0 } })) { PinsDestination() }
        } else {
            content.navigationDestination(isPresented: Binding(get: { PinsBisect.gets += 1; return shown }, set: { PinsBisect.sets += 1; if nav.pushed != $0 { nav.pushed = $0 } })) {
                PinsDestination()
            }
        }
    }
}

#if canImport(UIKit)
// See all's views made once, off screen, ahead of his tap (PageWarm), the page alone, exactly as Calendar settings' are
// (that warm took Calendar settings' first push from 1.6-2.4 s to about 0.2 s). The first push of a launch was 0.33 s
// late folded, 0.91 s open upright and 1.35 s open flat against about 0.1 s for every later one (the 12-21 swipe logs).
// Round 3 warmed it inside a NavigationStack of its own, so the bar would be made too: a navigation stack hosted outside
// the app's controllers and let go, and the first push then froze 2.1 s folded and 1.7 s open upright (CI 46d7d1f), all
// of it in SwiftUI's navigation and layout under one layer commit after the page had laid out. No stack here.
enum PinsWarm {
    @MainActor static func run(_ model: ChumbyModel) {
        guard !PageWarm.asked("pins") else { return }
        if PinsBisect.has("warmpush") { PageWarm.run("pins", [AnyView(Host().environmentObject(model))]); return }
        if PinsBisect.has("warmreal") { PageWarm.run("pins", [AnyView(RealHost().environmentObject(model))]); return }
        PageWarm.run("pins", [AnyView(PinsPage(warm: true, edit: PinsEdit()).environmentObject(model))])
    }
    // The page pushed in a stack of its own the way Tinker pushes it: a bar-less root, the destination a view of its own.
    private struct RealHost: View {
        var body: some View {
            NavigationStack {
                Color.clear.toolbar(.hidden, for: .navigationBar)
                    .navigationDestination(isPresented: .constant(true)) { WarmDestination() }
            }
        }
    }
    private struct WarmDestination: View {
        var body: some View { PinsPage(warm: true, edit: PinsEdit()).holdsWhileMoving("pins warm") }
    }
    // Round 3's warm-up, for the bisect: the page pushed in a stack of its own.
    private struct Host: View {
        @State private var path = [1]
        var body: some View {
            NavigationStack(path: $path) {
                Color.clear.navigationDestination(for: Int.self) { _ in PinsPage(warm: true, edit: PinsEdit()) }
            }
        }
    }
}
#endif

// For the build's films: waits for frames the display has really drawn (two display ticks after the call), so a pose's
// clock starts from what's on screen, never from a view's appearing while the launch or a push still holds the frame.
@MainActor enum PoseClock {
    static func frames(_ n: Int = 2) async {
        #if canImport(UIKit)
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in FrameTicker(n) { c.resume() }.start() }
        #endif
    }
}
#if canImport(UIKit)
@MainActor private final class FrameTicker: NSObject {
    private var left: Int
    private let done: () -> Void
    private var link: CADisplayLink?
    init(_ n: Int, _ done: @escaping () -> Void) { left = max(n, 1); self.done = done }
    // The link holds the ticker until the last tick lets it go.
    func start() { let l = CADisplayLink(target: self, selector: #selector(tick)); link = l; l.add(to: .main, forMode: .common) }
    @objc private func tick() {
        left -= 1
        guard left <= 0 else { return }
        link?.invalidate(); link = nil
        done()
    }
}
#endif
