import SwiftUI
import CryptoKit

// What Claude writes about his listening: a portrait of what he plays and the threads through it, a note on his week,
// artists to hear next chosen from Last.fm's similar artists, and a short answer to a question about his own music.
// Written on the Mac by the bridge (lastfm-claude.js, through the local Claude CLI on his plan; Richard, 2026-11-25:
// "dont use api key, figure out alternative way for now") and read here from it over the tailnet address baked into
// the build (DefaultAddress): /api/lastfm/claude for the pieces, /api/lastfm/claude/ask for a question. No key is in the
// app. The last good answers are kept on disk and shown from disk first, so the pieces stay when the Mac can't be
// reached; a piece written while he's in the app shows when he next comes back to it. The mock shows written samples
// about the mock's own artists, for the build's shots.

// MARK: - Kept answers

struct TasteThread: Codable, Hashable { let name: String; let artists: [String]; let note: String }
struct TastePick: Codable, Hashable { let artist: String; let like: String; let why: String }
struct TasteAsked: Codable, Hashable { let q: String; let answer: String; let day: Int }

struct TasteKept: Codable {
    struct Piece<T: Codable>: Codable { var data: T; var at: Date; var sig: String }
    var portrait: Piece<[String]>?
    var threads: [TasteThread] = []
    var week: Piece<String>?
    var discovery: Piece<[TastePick]>?
    var tried: [String: Date] = [:]
    var asked: [TasteAsked] = []
    var asks = (day: 0, n: 0)
    var spend = (day: 0, dollars: 0.0)
    enum K: String, CodingKey { case portrait, threads, week, discovery, tried, asked, asksDay, asksN, spendDay, spendDollars }
    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        portrait = try? c.decode(Piece<[String]>.self, forKey: .portrait)
        threads = (try? c.decode([TasteThread].self, forKey: .threads)) ?? []
        week = try? c.decode(Piece<String>.self, forKey: .week)
        discovery = try? c.decode(Piece<[TastePick]>.self, forKey: .discovery)
        tried = (try? c.decode([String: Date].self, forKey: .tried)) ?? [:]
        asked = (try? c.decode([TasteAsked].self, forKey: .asked)) ?? []
        asks = ((try? c.decode(Int.self, forKey: .asksDay)) ?? 0, (try? c.decode(Int.self, forKey: .asksN)) ?? 0)
        spend = ((try? c.decode(Int.self, forKey: .spendDay)) ?? 0, (try? c.decode(Double.self, forKey: .spendDollars)) ?? 0)
    }
    func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: K.self)
        try c.encodeIfPresent(portrait, forKey: .portrait); try c.encode(threads, forKey: .threads)
        try c.encodeIfPresent(week, forKey: .week); try c.encodeIfPresent(discovery, forKey: .discovery)
        try c.encode(tried, forKey: .tried); try c.encode(asked, forKey: .asked)
        try c.encode(asks.day, forKey: .asksDay); try c.encode(asks.n, forKey: .asksN)
        try c.encode(spend.day, forKey: .spendDay); try c.encode(spend.dollars, forKey: .spendDollars)
    }
}

// MARK: - The model the screens read

@MainActor @Observable final class Taste {
    static let shared = Taste()
    static let askMax = 200

    // The Mac's bridge, or nil (a build with no address): then nothing of this shows.
    @ObservationIgnored private let bridge: URL? = {
        var a = (UserDefaults.standard.string(forKey: "address") ?? "").trimmingCharacters(in: .whitespaces)
        if a.isEmpty { a = (Bundle.main.object(forInfoDictionaryKey: "DefaultAddress") as? String ?? "").trimmingCharacters(in: .whitespaces) }
        guard !a.isEmpty else { return nil }
        if !a.contains("://") { a = "https://" + a }
        while a.hasSuffix("/") { a.removeLast() }
        return URL(string: a + "/api/lastfm/")
    }()
    let mock = LastFM.shared.mock
    var on: Bool { mock || bridge != nil || store.portrait != nil }
    // The day's questions as the bridge counts them (three on the plan).
    private(set) var asksADay = 3

    // What the screens show, and what is kept on disk: a piece written while he's in the app goes to disk and is shown
    // when he next comes back to it, never landing at the head of a page while he reads it (run 48 gate, blocker 7).
    private(set) var kept = TasteKept()
    @ObservationIgnored private var store = TasteKept()
    // Plays of each thread's artists, all time, for the captions under their covers.
    private(set) var plays: [String: Int] = [:]
    // Covers for the threads' artists, found once they're known so the row draws whole.
    private(set) var art: [String: ArtRef] = [:]
    private(set) var asking = false
    private(set) var askError: String?
    @ObservationIgnored private var busy: Set<String> = []

    private static var file: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(LastFM.shared.mock ? "taste-mock.json" : "taste.json")
    }

    init() {
        if mock { store = Self.sample() } else if let d = try? Data(contentsOf: Self.file), let k = try? JSONDecoder().decode(TasteKept.self, from: d) { store = k }
        kept = store
        Task { await findArt() }
    }

    // Back in the app: what was written since is shown now, before he has scrolled anywhere.
    func show() {
        guard !mock else { return }
        kept = store
        Task { await findArt() }
    }

    private func save() {
        guard !mock, let d = try? JSONEncoder().encode(store) else { return }
        try? d.write(to: Self.file, options: .atomic)
    }

    // The bridge's count when it last answered; on a new day, the whole day's.
    var asksLeft: Int { store.asks.day == LocalDay.today ? max(0, asksADay - store.asks.n) : asksADay }

    // MARK: Refresh

    // On launch and on coming back: the bridge's pieces as it holds them now (it writes them again behind the answer when
    // they're due). Nothing reached: the kept ones stand.
    func refresh() async {
        guard let bridge, !mock, !busy.contains("all") else { return }
        busy.insert("all"); defer { busy.remove("all") }
        var r = URLRequest(url: bridge.appendingPathComponent("claude")); r.timeoutInterval = 20
        guard let (d, resp) = try? await URLSession.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200,
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return }
        func at(_ p: [String: Any]) -> Date { Date(timeIntervalSince1970: (p["at"] as? Double ?? 0) / 1000) }
        func ready(_ k: String) -> [String: Any]? { (o[k] as? [String: Any]).flatMap { $0["ready"] as? Bool == true ? $0 : nil } }
        let first = store.portrait == nil && store.week == nil && store.discovery == nil
        if let p = ready("portrait"), let lines = p["lines"] as? [String], !lines.isEmpty {
            store.portrait = .init(data: lines.map(Self.line), at: at(p), sig: String(p["at"] as? Int ?? 0))
            store.threads = ((p["threads"] as? [[String: Any]]) ?? []).compactMap { t in
                guard let n = t["name"] as? String, let a = t["artists"] as? [String] else { return nil }
                return TasteThread(name: n, artists: a, note: t["note"] as? String ?? "")
            }
        }
        if let p = ready("week"), let note = p["note"] as? String, !note.isEmpty { store.week = .init(data: Self.line(note), at: at(p), sig: String(p["at"] as? Int ?? 0)) }
        if let p = ready("discovery"), let picks = p["picks"] as? [[String: Any]] {
            let list = picks.compactMap { x -> TastePick? in
                guard let a = x["artist"] as? String else { return nil }
                return TastePick(artist: a, like: x["like"] as? String ?? "", why: x["why"] as? String ?? "")
            }
            if !list.isEmpty { store.discovery = .init(data: list, at: at(p), sig: String(p["at"] as? Int ?? 0)) }
        }
        if let a = o["ask"] as? [String: Any] { counted(a) }
        save()
        // Nothing was showing yet: shown now (nothing on the page to move).
        if first { kept = store; await findArt() }
    }

    // The bridge's count of the day's questions.
    private func counted(_ a: [String: Any]) {
        if let n = a["aDay"] as? Int, n > 0 { asksADay = n }
        if let left = a["left"] as? Int { store.asks = (LocalDay.today, max(0, asksADay - left)) }
    }

    // MARK: Ask

    // True when there's an answer to show: the field keeps his words otherwise, so a failed question isn't typed again.
    @discardableResult func ask(_ question: String) async -> Bool {
        let q = Self.line(question).prefix(Self.askMax).description
        guard q.count >= 3, !asking else { return false }
        askError = nil
        if let same = store.asked.first(where: { $0.day == LocalDay.today && $0.q.lowercased() == q.lowercased() }) {
            store.asked.removeAll { $0 == same }; store.asked.insert(same, at: 0)
            withAnimation(kept.asked.isEmpty ? .linear(duration: W8.fadeIn) : nil) { kept.asked = store.asked }; return true
        }
        if mock {
            store.asked.insert(TasteAsked(q: q, answer: "You have played Nadia Sorel 2,790 times, most of it this year, and first played them in February 2019.", day: LocalDay.today), at: 0)
            withAnimation(kept.asked.isEmpty ? .linear(duration: W8.fadeIn) : nil) { kept.asked = store.asked }
            return true
        }
        guard let bridge else { return false }
        guard asksLeft > 0 else { askError = "That’s the \(asksADay) questions for today."; return false }
        asking = true; defer { asking = false }
        var r = URLRequest(url: bridge.appendingPathComponent("claude/ask"))
        r.httpMethod = "POST"; r.timeoutInterval = 90
        r.setValue("application/json", forHTTPHeaderField: "content-type")
        r.httpBody = try? JSONSerialization.data(withJSONObject: ["q": q])
        guard let (d, resp) = try? await URLSession.shared.data(for: r) else { askError = "Couldn’t reach the Mac. Try again in a while."; return false }
        guard (resp as? HTTPURLResponse)?.statusCode == 200, let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else {
            askError = "Couldn’t answer that one. Try asking another way."; return false
        }
        counted(o)
        let answer = Self.line(o["answer"] as? String ?? "")
        guard o["ok"] as? Bool == true, !answer.isEmpty else {
            let reason = o["reason"] as? String ?? ""
            askError = reason.contains("for today") ? "That’s the \(asksADay) questions for today." : "Couldn’t answer just now. Try again in a while."
            save(); return false
        }
        store.asked.insert(TasteAsked(q: q, answer: answer, day: LocalDay.today), at: 0)
        store.asked = Array(store.asked.prefix(3)); save()
        withAnimation(kept.asked.isEmpty ? .linear(duration: W8.fadeIn) : nil) { kept.asked = store.asked }
        return true
    }

    // MARK: Helpers

    private func findArt() async {
        let names = Set(kept.threads.flatMap(\.artists)).subtracting(art.keys)
        guard !names.isEmpty else { return }
        var found: [String: ArtRef] = [:], counts: [String: Int] = [:]
        for n in names { found[n] = await ArtistArt.ref(n); counts[n] = await HistoryDB.reader.plays(of: n, from: 0, to: Int.max) }
        // Pictures and counts that come late fade into their places (A38/B17: 250 ms linear).
        withAnimation(.linear(duration: W8.fadeIn)) { art.merge(found) { a, _ in a }; plays.merge(counts) { a, _ in a } }
    }

    private static func sig(_ s: [String]) -> String {
        SHA256.hash(data: Data(s.joined(separator: "\n").utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }
    private static func line(_ s: String) -> String {
        s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private static func json(_ text: String) -> [String: Any]? {
        guard let a = text.firstIndex(of: "{"), let b = text.lastIndex(of: "}"), a < b else { return nil }
        return (try? JSONSerialization.jsonObject(with: Data(text[a...b].utf8))) as? [String: Any]
    }

    // The mock's own artists, so the build's shots show each piece in place (never his data: the repo is public).
    private static func sample() -> TasteKept {
        var k = TasteKept()
        k.portrait = .init(data: [
            "This week belongs to Nadia Sorel, with Glass Harbor close behind and Low Tide cutting in between.",
            "The older base is warm 2010s synth pop, while the newer listening is slower, hazier guitar records.",
            "Against the week before, June Halverson came back and Cassio Vale stepped aside.",
        ], at: Clock.now, sig: "")
        k.threads = [
            TasteThread(name: "after hours synth", artists: ["Nadia Sorel", "Glass Harbor"], note: "Bright melodies over drum machines, the heart of most weeks."),
            TasteThread(name: "slow guitar haze", artists: ["Low Tide", "June Halverson"], note: "Quieter records that have grown through the autumn."),
            TasteThread(name: "late night rap", artists: ["Cassio Vale", "Electric Rivers"], note: "Your oldest habit, still cutting through the quieter material."),
        ]
        k.week = .init(data: "A heavier week than usual, and Nadia Sorel took most of it, with Glass Harbor keeping close as a regular.", at: Clock.now, sig: "")
        k.discovery = .init(data: [
            TastePick(artist: "Marrow Lane", like: "Nadia Sorel", why: "same glow, slower and more hushed"),
            TastePick(artist: "Juniper Static", like: "Low Tide", why: "the same blur with a drum machine"),
            TastePick(artist: "Hollis Wren", like: "June Halverson", why: "brighter, more tuneful"),
            TastePick(artist: "Saltwater Hymns", like: "Glass Harbor", why: "colder, drier edges"),
            TastePick(artist: "Night Ferry", like: "Cassio Vale", why: "hazier, chopped and underground"),
        ], at: Clock.now, sig: "")
        k.asked = [TasteAsked(q: "How much Nadia Sorel have I played this year?", answer: "You have played Nadia Sorel 2,790 times in all, 912 of them this year, and first played them in February 2019.", day: LocalDay.today)]
        return k
    }
}

// MARK: - The pieces on screen (Zune: large light words hung from the left edge, no card, no label saying who wrote it)

// The portrait under his figures, then its threads: each a lowercase head, his artists' covers, a line under them.
struct TastePortrait: View {
    private var t: Taste { Taste.shared }
    var body: some View {
        if t.on, let lines = t.kept.portrait?.data {
            VStack(alignment: .leading, spacing: S.section) {
                VStack(alignment: .leading, spacing: S.inner) {
                    ForEach(lines, id: \.self) { l in
                        Text(l).font(.zune(size: WP.pt(22), .light)).foregroundStyle(.white.opacity(0.94)).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, S.margin)
                .id("portrait")
                ForEach(t.kept.threads, id: \.self) { th in
                    VStack(alignment: .leading, spacing: S.pair) {
                        Panorama(title: th.name, items: th.artists.map { a in
                            let r = t.art[a]
                            return Entry(kind: .artists, artist: a, album: r?.album ?? "", track: "", plays: t.plays[a] ?? 0, image: r?.url)
                        }, tiles: true) { e in e.plays > 0 ? "\(number(e.plays)) \(e.plays == 1 ? "play" : "plays")" : " " }
                        Text(th.note).font(.zune(.subheadline)).foregroundStyle(S.soft).padding(.horizontal, S.margin).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .transition(.opacity)
        }
    }
}

// The week's note: one paragraph above what he's been playing, no title.
struct TasteWeekNote: View {
    private var t: Taste { Taste.shared }
    var body: some View {
        if t.on, let note = t.kept.week?.data {
            Text(note).font(.zune(size: WP.pt(22), .light)).foregroundStyle(.white.opacity(0.94))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, S.margin)
                // The pivot's first line, beside the strip's Back folded (run 164 review, #52: "Nadia Sorel" cut at Back).
                .clearOfBox()
                .transition(.opacity)
        }
    }
}

// A question about his own listening, at the foot of his page: one field, what's left today, the answers inline.
// The keyboard ask raised: up or not, and where the field is, so a tap anywhere else on his page puts it away (it left
// only by Send; run 49 gate). Read by StartTab, which holds the tap.
@MainActor @Observable final class AskKeyboard {
    static let shared = AskKeyboard()
    var up = false
    @ObservationIgnored var field: CGRect = .null
    // Room under the ask while the keyboard is up, where its page is at its end with the row still under the keys.
    private(set) var room: CGFloat = 0
    func give(_ r: CGFloat) { let r = min(600, max(0, r)); if abs(room - r) > 0.5 { room = r } }
    func dismiss() {
        #if canImport(UIKit)
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        #endif
    }
}

// The ask's row whole above the keys, with air under it. The scroll brings the words being typed above the keyboard and no more,
// so the field's lower edge and half of the send ring stood behind it (run 198). The first cure looked once, at the keyboard's
// own notices, and gave up without a word if anything wasn't ready: upright the keyboard came up in one stall of 1.3 s, both
// notices went by, the scroll moved the page half a second after them, and nothing was done or said (run 207).
// Now it is a watch, not a moment: from any sign of typing (a notice, the field's focus, a letter, the row growing) the row is
// measured against the keys every 60 ms for two and a half seconds, and moved whenever it stands too low and the page is at
// rest, whatever moved it there. Where the page has no room left to scroll it is given some under the row
// (AskKeyboard.room). Every keyboard ends in one line in the log, moved or not.
private struct AboveKeyboard: ViewModifier {
    let typing: Bool
    let text: String
    func body(content: Content) -> some View {
        #if canImport(UIKit)
        content.background(AboveKeyboardProbe(typing: typing, text: text).allowsHitTesting(false).accessibilityHidden(true))
        #else
        content
        #endif
    }
}
#if canImport(UIKit)
// Where the keyboard is, kept by one listener for the app's life: a row made while the keyboard comes up has missed its notices.
@MainActor final class KeyboardPlace: NSObject {
    static let shared = KeyboardPlace()
    // Its frame on the screen while it is up, and what was heard of it.
    private(set) var frame: CGRect?
    private(set) var heard = ""
    private(set) var count = 0
    static let moved = Notification.Name("rotation.keyboardMoved")
    private override init() {
        super.init()
        let c = NotificationCenter.default
        c.addObserver(self, selector: #selector(place(_:)), name: UIResponder.keyboardWillShowNotification, object: nil)
        c.addObserver(self, selector: #selector(place(_:)), name: UIResponder.keyboardDidShowNotification, object: nil)
        c.addObserver(self, selector: #selector(place(_:)), name: UIResponder.keyboardDidChangeFrameNotification, object: nil)
        c.addObserver(self, selector: #selector(gone), name: UIResponder.keyboardWillHideNotification, object: nil)
        c.addObserver(self, selector: #selector(down), name: UIResponder.keyboardDidHideNotification, object: nil)
    }
    @objc private func place(_ n: Notification) {
        guard let r = (n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue else { return }
        let will = n.name == UIResponder.keyboardWillShowNotification, did = n.name == UIResponder.keyboardDidShowNotification
        // (A frame changing as the keyboard goes away says nothing of one that is up.)
        guard will || did || frame != nil else { return }
        if frame == nil { count += 1; heard = "" }
        frame = r
        heard += will ? "will " : did ? "did " : "frame "
        NotificationCenter.default.post(name: Self.moved, object: nil)
    }
    @objc private func gone() { frame = nil; NotificationCenter.default.post(name: Self.moved, object: nil) }
    @objc private func down() { PushTurn.shared.keysDown() }
    // Its top in a window; nil when it is down or leaves the window whole.
    func top(in w: UIWindow) -> CGFloat? {
        guard let frame else { return nil }
        // (As the screen's place in the window; as given, should the two not agree which way up the screen is.)
        return [w.convert(frame, from: w.screen.coordinateSpace).minY, frame.minY].first { $0 > 40 && $0 < w.bounds.height - 40 }
    }
}
// The ground behind the keyboard on a page of rows. Windows Phone's keyboard was a solid dark board; the system's is glass, and
// the rows under it showed through its keys. Pinned to the window's own keyboard guide, so it comes, goes and follows a drag with it.
struct KeyboardGround: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let v = UIView(), plate = UIView()
        v.isUserInteractionEnabled = false
        plate.backgroundColor = .black
        plate.translatesAutoresizingMaskIntoConstraints = false
        v.addSubview(plate)
        // Down, it has no height: its top is the page's own foot, not the safe area's.
        v.keyboardLayoutGuide.usesBottomSafeArea = false
        NSLayoutConstraint.activate([
            plate.leadingAnchor.constraint(equalTo: v.leadingAnchor), plate.trailingAnchor.constraint(equalTo: v.trailingAnchor),
            plate.topAnchor.constraint(equalTo: v.keyboardLayoutGuide.topAnchor), plate.bottomAnchor.constraint(equalTo: v.bottomAnchor),
        ])
        return v
    }
    func updateUIView(_ v: UIView, context: Context) {}
}
extension View { func keyboardGround() -> some View { overlay { KeyboardGround().ignoresSafeArea() } } }
private struct AboveKeyboardProbe: UIViewRepresentable {
    let typing: Bool
    let text: String
    final class Probe: UIView {
        var typing = false
        var text = ""
        private var until: CFTimeInterval = 0
        private var began: CFTimeInterval = 0
        private var running = false
        private var tall: CGFloat = 0
        // The page's place at the last look (it is moved only when at rest), what this keyboard needed, and the one last spoken of.
        private var was: CGFloat?
        private var moves = 0, moved = 0.0
        private var gave: Double?
        // This keyboard is this row's.
        private var ours = false
        private var said = -1, current = -1, saidWhole = true
        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            _ = KeyboardPlace.shared
            NotificationCenter.default.addObserver(self, selector: #selector(keys), name: KeyboardPlace.moved, object: nil)
        }
        required init?(coder: NSCoder) { fatalError() }
        @objc private func keys() {
            if KeyboardPlace.shared.frame == nil {
                // Gone before the watch was over: said all the same.
                if running, ours, current != said, let w = window { say(w, keys: nil) }
                until = 0; AskKeyboard.shared.give(0)
            } else { watch() }
        }
        override func layoutSubviews() {
            super.layoutSubviews()
            if bounds.height != tall { tall = bounds.height; watch() }
        }
        // Whether the field with the keyboard is this row's: by where it is, since the focus can be told late.
        private func mine(_ w: UIWindow) -> Bool {
            if typing { return true }
            // (A pivot keeps copies of its pages off to the side.)
            guard convert(bounds, to: w).intersects(w.bounds.insetBy(dx: 24, dy: -4000)), let f = Self.typed(w, 0) else { return false }
            return f.convert(f.bounds, to: w).intersects(convert(bounds, to: w))
        }
        private static func typed(_ v: UIView, _ depth: Int) -> UIView? {
            if v.isFirstResponder { return v is UIKeyInput ? v : nil }
            guard depth < 60 else { return nil }
            for s in v.subviews { if let r = typed(s, depth + 1) { return r } }
            return nil
        }
        func watch() {
            guard window != nil else { return }
            let now = CACurrentMediaTime()
            until = now + 2.5
            if current != KeyboardPlace.shared.count { current = KeyboardPlace.shared.count; began = now; moves = 0; moved = 0; was = nil; gave = nil; ours = false }
            guard !running else { return }
            running = true
            // The first look in the turn after this one: the page's own answer to the keyboard is set by then.
            DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.look(first: true) } }
        }
        private func again() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in MainActor.assumeIsolated { self?.look(first: false) } } }
        private func look(first: Bool) {
            guard let w = window, CACurrentMediaTime() < until else {
                running = false
                if let w = window, let top = KeyboardPlace.shared.top(in: w), mine(w) { say(w, keys: top) }
                return
            }
            if let top = KeyboardPlace.shared.top(in: w), mine(w), let sv = scroll {
                ours = true
                // His own finger on the page is never pulled against.
                if sv.isTracking || sv.isDragging || sv.isDecelerating { until = 0; again(); return }
                let foot = Double(convert(bounds, to: w).maxY), y = sv.contentOffset.y
                let rest = first || was.map { abs($0 - y) < 0.5 } ?? false
                was = y
                if rest, AskRule.lift(foot: foot, keys: Double(top)) > 0.5 {
                    let most = Double(sv.contentSize.height + sv.adjustedContentInset.bottom - sv.bounds.height)
                    let r = AskRule.move(foot: foot, keys: Double(top), at: Double(y), most: most)
                    // (Once for each length the page has: what was given takes a layout to show.)
                    if r.room > 0.5, gave.map({ abs($0 - most) > 0.5 }) ?? true { gave = most; AskKeyboard.shared.give(AskKeyboard.shared.room + CGFloat(r.room)) }
                    if r.to - Double(y) > 0.5 {
                        moves += 1; moved += r.to - Double(y)
                        UIView.animate(withDuration: 0.2, delay: 0, options: [.beginFromCurrentState, .curveEaseOut, .allowUserInteraction]) { sv.contentOffset.y = CGFloat(r.to) }
                        was = sv.contentOffset.y
                    }
                }
                // Said after its two and a half seconds, though he types on.
                if current != said, CACurrentMediaTime() - began > 2.5 { say(w, keys: top) }
            }
            again()
        }
        // The page's own scroll: the nearest that runs down (a pivot's or a hub's runs across, wider than itself).
        private var scroll: UIScrollView? {
            var up = superview, tallest: UIScrollView?
            while let u = up {
                if let s = u as? UIScrollView {
                    if s.contentSize.width <= s.bounds.width + 1 { return s }
                    if tallest == nil, s.contentSize.height > s.bounds.height + 1 { tallest = s }
                }
                up = u.superview
            }
            return tallest
        }
        // One line for each keyboard, and one more if what it said has changed for the worse or been put right.
        private func say(_ w: UIWindow, keys top: CGFloat?) {
            let row = convert(bounds, to: w), air = top.map { Double($0 - row.maxY) }
            let whole = air.map { $0 >= AskRule.least } ?? false
            guard current != said || whole != saidWhole else { return }
            said = current; saidWhole = whole
            let how = air == nil ? "not measured: the keyboard went first, or its place is not known"
                : whole ? "whole above the keyboard" : "NOT CLEAR of the keyboard"
            let sv = scroll
            HitchLog.shared.note(String(format: "ask row %@: air %.0f pt (foot %.0f, keys %.0f), moved %d times by %.0f pt, room given %.0f, page %.0f of %.0f, heard %@, frame %@, window %.0fx%.0f", how, air ?? 0, row.maxY, top ?? 0,
                                        moves, moved, AskKeyboard.shared.room, sv?.contentOffset.y ?? -1, sv.map { $0.contentSize.height + $0.adjustedContentInset.bottom - $0.bounds.height } ?? -1,
                                        KeyboardPlace.shared.heard, KeyboardPlace.shared.frame.map { "\(Int($0.minX)),\(Int($0.minY)) \(Int($0.width))x\(Int($0.height))" } ?? "none", w.bounds.width, w.bounds.height))
        }
    }
    func makeUIView(context: Context) -> Probe { let v = Probe(); v.typing = typing; v.text = text; return v }
    func updateUIView(_ v: Probe, context: Context) {
        let news = v.typing != typing || v.text != text
        v.typing = typing; v.text = text
        if news, typing { v.watch() }
    }
}
#else
extension View { func keyboardGround() -> some View { self } }
#endif

struct TasteAsk: View {
    private var t: Taste { Taste.shared }
    @State private var q = ""
    @FocusState private var focused: Bool
    private var ready: Bool { q.trimmingCharacters(in: .whitespaces).count >= 3 }
    var body: some View {
        if t.on {
            VStack(alignment: .leading, spacing: S.head) {
                SectionHead(text: "ask", trailing: "\(t.asksLeft) left today")
                HStack(spacing: S.gap) {
                    TextField("", text: $q, prompt: Text("How much did I play this year?").foregroundStyle(S.soft), axis: .vertical)
                        .lineLimit(1...3)
                        .font(.zune(.body)).foregroundStyle(.white)
                        .focused($focused)
                        .submitLabel(.send)
                        .onChange(of: q) { _, v in
                            if v.contains("\n") { q = v.replacingOccurrences(of: "\n", with: ""); send() }
                            else if v.count > Taste.askMax { q = String(v.prefix(Taste.askMax)) }
                        }
                        .padding(.vertical, 12).padding(.horizontal, 14)
                        .background(Rectangle().fill(.white.opacity(0.08)))
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { AskKeyboard.shared.field = $0 }
                        .onChange(of: focused) { _, f in AskKeyboard.shared.up = f }
                        .modifier(FilmAim(name: "ask-field"))
                    // Windows Phone's dots while it waits, in the button's own place (an iOS wheel stood here: warden's gap 10).
                    if t.asking { WPDots(wait: 0).frame(width: 44, height: 44).accessibilityLabel("Asking") }
                    else {
                        // Dimmed until there's a question to send.
                        Button(action: send) { Image(systemName: "arrow.up").font(.system(size: 17)).foregroundStyle(.white).frame(width: 42, height: 42).overlay { Circle().strokeBorder(.white, lineWidth: 2) }.opacity(ready ? 1 : 0.3) }
                            .frame(width: 44, height: 44)
                            .disabled(!ready)
                            .accessibilityLabel("Ask")
                    }
                }
                .modifier(AboveKeyboard(typing: focused, text: q))
                if let e = t.askError { Text(e).font(.zune(.subheadline)).foregroundStyle(S.soft) }
                ForEach(t.kept.asked.prefix(3), id: \.self) { a in
                    VStack(alignment: .leading, spacing: S.pair) {
                        Text(a.q).font(.zune(.subheadline)).foregroundStyle(S.soft)
                        Text(a.answer).font(.zune(size: WP.pt(20), .light)).foregroundStyle(.white.opacity(0.94)).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.top, S.pair)
                }
            }
            .padding(.horizontal, S.margin)
            .id("ask")
            .padding(.bottom, AskKeyboard.shared.room)
        }
    }
    // The words stay in the field until an answer comes; a question that failed is still there to send again.
    private func send() {
        let text = q
        guard ready else { return }
        focused = false
        Task { if await Taste.shared.ask(text), q == text { q = "" } }
    }
}
