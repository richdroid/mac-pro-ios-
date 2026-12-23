import Foundation
import Security
import SwiftUI
import CoreText
import AppIntents
import CryptoKit
import WidgetKit
#if canImport(MediaPlayer) && !os(macOS)
import MediaPlayer
#endif

// His week against his usual by the same moment, as the app and the widgets say it: nothing where the usual isn't known yet,
// "level" where the difference rounds to none (never "↑ 0% more than usual"), else the arrow, the figure and the words.
struct Against: Equatable {
    let known: Bool
    let percent: Int                  // signed
    init(now: Int, usual: Int) {
        known = usual > 0
        percent = usual > 0 ? Int((Double(now - usual) / Double(usual) * 100).rounded()) : 0
    }
    var arrow: String? { percent == 0 ? nil : percent > 0 ? "↑" : "↓" }
    var figure: String { percent == 0 ? "level" : "\(abs(percent))%" }
    var words: String { percent == 0 ? "the same as usual" : percent > 0 ? "more than usual" : "less than usual" }
}

// Shared by the app and its widgets (and the CI gallery): the links a widget opens, and the few figures only his whole
// history can give (the streak, his usual week), which the app hands the widgets.

enum LinkScheme {
    static let scheme = "rotation"
    static func url(_ host: String, _ q: [String: String?] = [:]) -> URL {
        var c = URLComponents()
        c.scheme = scheme; c.host = host
        let items = q.compactMap { k, v in v.map { URLQueryItem(name: k, value: $0) } }.sorted { $0.name < $1.name }
        if !items.isEmpty { c.queryItems = items }
        return c.url ?? URL(string: "\(scheme)://you")!
    }
    static var you: URL { url("you") }
    static var now: URL { url("now") }
    static func charts(_ period: String) -> URL { url("charts", ["period": period]) }
    static func artist(_ name: String) -> URL { url("artist", ["name": name]) }
    static func album(_ artist: String, _ album: String) -> URL { url("album", ["artist": artist, "album": album]) }
    static func track(_ artist: String, _ title: String, album: String, image: String?) -> URL {
        url("track", ["artist": artist, "title": title, "album": album, "image": image])
    }
}

// The name of the week that is set against his usual (the widget, the profile's card): it runs from the first day of the
// calendar's week, where "this week" everywhere else is his last seven days (the week rule, 12-23), so on a Monday the two
// stood side by side as "this week 790" and "this week 35". "since sunday"; on that day itself, "today".
enum WeekSoFar {
    static func name(now: Date = Date(), _ cal: Calendar = .current) -> String {
        cal.component(.weekday, from: now) == cal.firstWeekday ? "today" : "since " + cal.weekdaySymbols[cal.firstWeekday - 1].lowercased()
    }
}

// What the app knows from his history that Last.fm can't say in one cheap call: worked out in the app with everything
// else, handed over through the Keychain group the TestFlight signing gives the app and each of its extensions
// (store-sign.sh: "<team>.local.macpro.LastFM.shared"). No App Group needed. Never on a build without a team (CI, the
// simulator): the widgets then go without the streak and the usual band.
struct WidgetFacts: Codable, Equatable {
    var at: Double                    // when the app worked these out
    var day: Int                      // the day they were worked out on (days since 1970, local)
    var playedThatDay: Bool           // whether the streak already counted that day
    var streak: Int?
    var best: Int?
    var weekStart: Double             // the week the figures below belong to
    var weekPlays: Int?
    var usual: Int?                   // the usual by that moment of the week
    var weeks: Int?
    var thisWeek: [Int] = []          // cumulative by day through that day
    var usualMid: [Int] = []          // the usual weeks, cumulative by day
    var usualLo: [Int] = []
    var usualHi: [Int] = []

    // Days since 1970 on his own calendar, as the app counts them (LocalDay.key).
    static func localDay(_ d: Date) -> Int {
        let off = TimeZone.current.secondsFromGMT(for: d)
        return Int(((d.timeIntervalSince1970 + Double(off)) / 86400).rounded(.down))
    }

    // The streak as it stands now: the app's last word, carried forward over the days since by the days he played
    // (local days with a play, read back as far as `covered`). Counting today once it has a play, else from yesterday,
    // as the app does. Nil when the days between can't be known.
    func streakNow(played: Set<Int>, covered: Int, now: Date = Date()) -> Int? {
        guard let s = streak else { return nil }
        let today = Self.localDay(now)
        guard today > day else { return s }
        var count = 0
        var d = today
        if played.contains(today) { count = 1 }
        d -= 1
        while d > day {
            guard d >= covered else { return nil }
            if !played.contains(d) { return count }
            count += 1; d -= 1
        }
        // That day itself: counted already if he'd played by then; if he played later that day, it counts now.
        if playedThatDay { return count + s }
        if played.contains(day) { return count + s + 1 }
        return day >= covered ? count : nil
    }

    private static var group: String? {
        let prefix = (Bundle.main.object(forInfoDictionaryKey: "AppIdentifierPrefix") as? String)?.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard let team = prefix.flatMap({ $0.isEmpty ? nil : Substring($0) }) ?? Bundle.main.bundleIdentifier?.split(separator: ".").first(where: { $0.count == 10 && $0.allSatisfy { $0.isUppercase || $0.isNumber } }) else { return nil }
        return "\(team).local.macpro.LastFM.shared"
    }
    private static var base: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "local.macpro.LastFM.widgets", kSecAttrAccount as String: "facts"]
    }
    static func read() -> WidgetFacts? {
        guard let g = group else { return nil }
        var q = base
        q[kSecAttrAccessGroup as String] = g
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return try? JSONDecoder().decode(WidgetFacts.self, from: d)
    }
    // Written only when something a widget shows has changed; true when it was.
    @discardableResult func write() -> Bool {
        guard let g = Self.group, let d = try? JSONEncoder().encode(self) else { return false }
        if var old = Self.read() { old.at = at; if old == self { return false } }
        var q = Self.base
        q[kSecAttrAccessGroup as String] = g
        SecItemDelete(q as CFDictionary)
        q[kSecValueData as String] = d
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
}

// The song Apple Music has on, as the app last saw it (the scrobbler's live watch), for the now-playing widget: what it
// is, its cover small, when it began and how long it runs, and Last.fm's figures for it once known. Through the same
// Keychain group as the facts above, so only on a signed build; the widget falls back to Last.fm's own now playing.
struct PlayingFacts: Codable, Equatable {
    var at: Double
    var title: String
    var artist: String
    var album: String
    var started: Double
    var duration: Double
    var playing: Bool
    var cover: Data? = nil
    var listeners: Int? = nil
    var scrobbles: Int? = nil
    var yours: Int? = nil
    // Loved on Last.fm, as the app or the widget's heart last set it (nil: not known).
    var loved: Bool? = nil
    // When that heart was pressed, so an older word never undoes a newer one.
    var lovedAt: Double? = nil
    // The name a love of this song is under on Last.fm, when it is another than the player's: an artist with more than one
    // spelling there (the app works it out, Loves.name). nil: the player's own; a song handed over by an older build has
    // no such field and reads as nil.
    var loveArtist: String? = nil
    // What a love or unlove of it is sent with.
    var loveAs: String { loveArtist.flatMap { $0.isEmpty ? nil : $0 } ?? artist }
    // The same for a press on the widget's heart, which names the song it was drawn with: the app's latest word if that
    // song is still the one on (`facts`), else the name the widget was drawn with (`given`), else the player's.
    static func sends(artist: String, title: String, given: String?, facts: PlayingFacts?) -> String {
        if let f = facts, f.artist == artist, f.title == title { return f.loveAs }
        return given.flatMap { $0.isEmpty ? nil : $0 } ?? artist
    }
    // For "Love this song" (Siri, Shortcuts, the Action button), which asks the player and can name a song the app has not
    // handed over: the app's own rule (Loves.name), set as the app starts, since the intent runs in its process. nil in the
    // widget's process, where only the song handed over is known.
    @MainActor static var inApp: ((_ artist: String, _ title: String) -> String)?
    @MainActor static func under(_ artist: String, _ title: String) -> String {
        sends(artist: artist, title: title, given: inApp?(artist, title), facts: read())
    }

    // Still on: playing, and not past its end (with a minute's grace for a pause the app didn't see).
    func current(now: Date = Date()) -> Bool {
        playing && (duration <= 0 || now.timeIntervalSince1970 < started + duration + 60) && now.timeIntervalSince1970 - at < 6 * 3600
    }

    private static var base: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "local.macpro.LastFM.widgets", kSecAttrAccount as String: "playing"]
    }
    private static var group: String? {
        let prefix = (Bundle.main.object(forInfoDictionaryKey: "AppIdentifierPrefix") as? String)?.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard let team = prefix.flatMap({ $0.isEmpty ? nil : Substring($0) }) ?? Bundle.main.bundleIdentifier?.split(separator: ".").first(where: { $0.count == 10 && $0.allSatisfy { $0.isUppercase || $0.isNumber } }) else { return nil }
        return "\(team).local.macpro.LastFM.shared"
    }
    static func read() -> PlayingFacts? {
        guard let g = group else { return nil }
        var q = base
        q[kSecAttrAccessGroup as String] = g
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return try? JSONDecoder().decode(PlayingFacts.self, from: d)
    }
    @discardableResult func write() -> Bool {
        guard let g = Self.group, let d = try? JSONEncoder().encode(self) else { return false }
        if var old = Self.read() { old.at = at; if old == self { return false } }
        var q = Self.base
        q[kSecAttrAccessGroup as String] = g
        SecItemDelete(q as CFDictionary)
        q[kSecValueData as String] = d
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
    static func clear() {
        guard let g = group else { return }
        var q = base
        q[kSecAttrAccessGroup as String] = g
        SecItemDelete(q as CFDictionary)
    }
}

// Zune's face for the app, its widgets and the gallery: Selawik (Microsoft, SIL OFL 1.1; LastFMApp/Fonts), registered from
// the bundle on first use, so no target needs a plist entry. Weights onto Zune's four: Light, Semilight, Regular, Semibold.
enum Z {
    static let registered: Bool = {
        // Every face in the bundle: Selawik (in the repo), and on his phone Zune's own (SegoeZ and its all-caps and
        // all-lowercase cuts, from the Zune 4.8 installer) and Segoe UI, put in at signing by preset-ipa.sh, never in the
        // repo or CI. Already listed in UIAppFonts there, which makes this a no-op for them.
        for ext in ["ttf", "otf"] {
            for u in Bundle.main.urls(forResourcesWithExtension: ext, subdirectory: nil) ?? [] { CTFontManagerRegisterFontsForURL(u as CFURL, .process, nil) }
        }
        return true
    }()
    private static func has(_ n: String) -> Bool { (CTFontCopyPostScriptName(CTFontCreateWithName(n as CFString, 12, nil)) as String) == n }
    // Zune's own type (Richard, 2026-11-25: "use the og font"): SegoeZ when it's in the bundle; else Segoe UI (Regular
    // only); else Selawik, its open metric twin, in CI and the gallery.
    static let zuneFaces: Bool = { _ = registered; return has("SegoeZ") && has("SegoeZLC-Light") }()
    static let segoe: Bool = { _ = registered; return has("SegoeUI") }()
    // Windows 8.1's own family (Segoe UI Light, Semilight, Regular, Semibold), from the Windows Server 2012 R2 evaluation
    // media (download.microsoft.com, build 9600, SHA-1 checked), baked at signing like the rest; Selawik's cuts otherwise.
    static let segoeFamily: Bool = { _ = registered; return has("SegoeUI-Light") && has("SegoeUI-Semilight") && has("SegoeUI-Semibold") }()
    static func w8(_ w: Font.Weight) -> String {
        _ = registered
        switch w {
        case .ultraLight, .thin, .light: return segoeFamily ? "SegoeUI-Light" : "Selawik-Light"
        case .medium: return segoeFamily ? "SegoeUI-Semilight" : "Selawik-Semilight"
        case .regular: return segoe ? "SegoeUI" : "Selawik-Regular"
        default: return segoeFamily ? "SegoeUI-Semibold" : "Selawik-Semibold"
        }
    }
    // Open flat the app is Windows 8.1 and its words are Segoe UI, not Zune's face (fidelity-audit-1214 F14): the app says
    // when (W8.on); the widgets never are.
    nonisolated(unsafe) static var w8Now: () -> Bool = { false }
    private static func cut(_ base: String, _ w: Font.Weight) -> String {
        switch w {
        case .ultraLight, .thin, .light: return base + "-Light"
        case .regular, .medium: return base
        case .semibold: return base + "-SemiBold"
        default: return base + "-Bold"
        }
    }
    // Body, labels and figures: SegoeZ (Light for the big figures, Regular, SemiBold, Bold).
    static func name(_ w: Font.Weight) -> String {
        _ = registered
        if w8Now() { return w8(w) }
        if zuneFaces { return cut("SegoeZ", w) }
        if segoe { return "SegoeUI" }
        switch w {
        case .ultraLight, .thin, .light: return "Selawik-Light"
        case .regular: return "Selawik-Regular"
        case .medium: return "Selawik-Semilight"
        case .semibold: return "Selawik-Semibold"
        default: return "Selawik-Bold"
        }
    }
    // Zune's all-lowercase cut, for the huge lowercase words (pivot and panorama headers, the menu, page titles).
    static func lower(_ w: Font.Weight = .light) -> String { zuneFaces && !w8Now() ? cut("SegoeZLC", w) : name(w) }
    // Zune's all-caps cut, for the small capitals (the application title, labels).
    static func caps(_ w: Font.Weight = .regular) -> String { zuneFaces && !w8Now() ? cut("SegoeZUC", w) : name(w) }
    static func size(_ s: Font.TextStyle) -> CGFloat {
        switch s {
        case .largeTitle: return 34
        case .title: return 28
        case .title2: return 22
        case .title3: return 20
        case .headline, .body: return 17
        case .callout: return 16
        case .subheadline: return 15
        case .footnote: return 13
        case .caption: return 12
        case .caption2: return 11
        default: return 17
        }
    }
}

extension Font {
    // Huge lowercase words in Zune's lowercase cut; small capitals in its caps cut (both SegoeZ elsewhere).
    static func zuneLower(size: CGFloat, _ weight: Font.Weight = .light) -> Font { .custom(Z.lower(weight), fixedSize: size) }
    static func zuneLower(_ style: Font.TextStyle, _ weight: Font.Weight = .light) -> Font { .custom(Z.lower(weight), size: Z.size(style), relativeTo: style) }
    static func zuneCaps(size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .custom(Z.caps(weight), fixedSize: size) }
    static func zuneCaps(_ style: Font.TextStyle, _ weight: Font.Weight = .regular) -> Font { .custom(Z.caps(weight), size: Z.size(style), relativeTo: style) }
    static func zune(_ style: Font.TextStyle, _ weight: Font.Weight = .regular) -> Font {
        .custom(Z.name(weight), size: Z.size(style), relativeTo: style)
    }
    static func zune(size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .custom(Z.name(weight), fixedSize: size)
    }
    static func zune(scaled size: CGFloat, _ weight: Font.Weight = .regular, relativeTo style: Font.TextStyle = .largeTitle) -> Font {
        .custom(Z.name(weight), size: size, relativeTo: style)
    }
}



// MARK: - Love from the widget, the Lock Screen, Shortcuts and Siri (warden #69/#70; function-audit power 1)

// What a signed Last.fm call needs, handed by the app to its widget through the same Keychain group as the facts above
// (on his phone only; the key and secret are baked at signing, the session key is his). Never in the repo or CI.
struct LastFMSigner: Codable, Equatable {
    var key: String
    var secret: String
    var session: String
    private static var base: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "local.macpro.LastFM.widgets", kSecAttrAccount as String: "signer"]
    }
    private static var group: String? {
        let prefix = (Bundle.main.object(forInfoDictionaryKey: "AppIdentifierPrefix") as? String)?.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard let team = prefix.flatMap({ $0.isEmpty ? nil : Substring($0) }) ?? Bundle.main.bundleIdentifier?.split(separator: ".").first(where: { $0.count == 10 && $0.allSatisfy { $0.isUppercase || $0.isNumber } }) else { return nil }
        return "\(team).local.macpro.LastFM.shared"
    }
    static func read() -> LastFMSigner? {
        guard let g = group else { return nil }
        var q = base
        q[kSecAttrAccessGroup as String] = g
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return try? JSONDecoder().decode(LastFMSigner.self, from: d)
    }
    func write() {
        guard let g = Self.group, let d = try? JSONEncoder().encode(self), Self.read() != self else { return }
        var q = Self.base
        q[kSecAttrAccessGroup as String] = g
        SecItemDelete(q as CFDictionary)
        q[kSecValueData as String] = d
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(q as CFDictionary, nil)
    }
    static func clear() {
        guard let g = group else { return }
        var q = base
        q[kSecAttrAccessGroup as String] = g
        SecItemDelete(q as CFDictionary)
    }
    // track.love / track.unlove, signed as Last.fm asks (sorted names, secret last, MD5), as a form POST.
    func love(_ on: Bool, artist: String, title: String) async -> Bool {
        var p = ["method": on ? "track.love" : "track.unlove", "api_key": key, "sk": session, "artist": artist, "track": title]
        let base = p.keys.sorted().map { $0 + (p[$0] ?? "") }.joined() + secret
        p["api_sig"] = Insecure.MD5.hash(data: Data(base.utf8)).map { String(format: "%02x", $0) }.joined()
        p["format"] = "json"
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        var req = URLRequest(url: URL(string: "https://ws.audioscrobbler.com/2.0/")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = p.keys.sorted().map { "\($0)=\(p[$0]!.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }.joined(separator: "&").data(using: .utf8)
        req.timeoutInterval = 15
        guard let (d, r) = try? await URLSession.shared.data(for: req), (r as? HTTPURLResponse)?.statusCode == 200,
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], j["error"] == nil else { return false }
        return true
    }
}

// What the widget's heart, Siri or a Shortcut loved or unloved, for the app to take up when it next comes to the front: the
// app keeps its own word on each song for two days, so without this it went on showing the heart as it was before (and could
// send it back). Newest press for each song only, two days at most, cleared on signing out. Same Keychain group as the facts.
struct WidgetLoves: Codable, Equatable {
    struct One: Codable, Equatable { var artist: String; var title: String; var loved: Bool; var at: Double }
    var list: [One] = []

    private static var base: [String: Any]? {
        let prefix = (Bundle.main.object(forInfoDictionaryKey: "AppIdentifierPrefix") as? String)?.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard let team = prefix.flatMap({ $0.isEmpty ? nil : Substring($0) }) ?? Bundle.main.bundleIdentifier?.split(separator: ".").first(where: { $0.count == 10 && $0.allSatisfy { $0.isUppercase || $0.isNumber } }) else { return nil }
        return [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "local.macpro.LastFM.widgets", kSecAttrAccount as String: "loves",
                kSecAttrAccessGroup as String: "\(team).local.macpro.LastFM.shared"]
    }
    static func read() -> [One] {
        guard var q = base else { return [] }
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return [] }
        return (try? JSONDecoder().decode(WidgetLoves.self, from: d))?.list ?? []
    }
    // The list with this press in it: the newest for its song, nothing older than two days.
    static func adding(_ one: One, to list: [One], now: Double) -> [One] {
        let same = { (x: One) in x.artist.lowercased() == one.artist.lowercased() && x.title.lowercased() == one.title.lowercased() }
        if list.contains(where: { same($0) && $0.at > one.at }) { return list }
        return list.filter { !same($0) && now - $0.at < 2 * 86400 } + [one]
    }
    static func add(_ one: One) {
        guard var q = base, let d = try? JSONEncoder().encode(WidgetLoves(list: adding(one, to: read(), now: Date().timeIntervalSince1970))) else { return }
        SecItemDelete(q as CFDictionary)
        q[kSecValueData as String] = d
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(q as CFDictionary, nil)
    }
    static func clear() { if let q = base { SecItemDelete(q as CFDictionary) } }
    // Last.fm said yes to a press made outside the app: kept for the app, and on the widget's own song.
    static func confirmed(artist: String, title: String, loved: Bool, at: Double) {
        add(One(artist: artist, title: title, loved: loved, at: at))
        guard var f = PlayingFacts.read(), f.artist == artist, f.title == title, (f.lovedAt ?? 0) <= at else { return }
        f.loved = loved; f.lovedAt = at
        f.write()
    }
}

enum LoveTrouble: Error, CustomLocalizedStringResourceConvertible {
    case notConnected, noAnswer
    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .notConnected: return "Open the app and connect your profile first."
        case .noAnswer: return "That didn't go through. Try again in a moment."
        }
    }
}

// The heart on the now-playing widget: loves (or unloves) the song shown, without opening the app. The widget's Toggle fills
// the heart at the press; when Last.fm doesn't take it, this fails, so the widget is drawn again from what is really so.
struct LoveSongIntent: AppIntent {
    static let title: LocalizedStringResource = "Love Song"
    static let description = IntentDescription("Loves or unloves a song on your music profile.")
    static let isDiscoverable = false
    @Parameter(title: "Artist") var artist: String
    @Parameter(title: "Title") var song: String
    @Parameter(title: "Love") var love: Bool
    // The name the love is under, when it is another than the player's (PlayingFacts.loveArtist).
    @Parameter(title: "Loved As") var loveArtist: String?
    init() {}
    init(artist: String, title: String, love: Bool, loveArtist: String? = nil) { self.artist = artist; self.song = title; self.love = love; self.loveArtist = loveArtist }
    func perform() async throws -> some IntentResult {
        let at = Date().timeIntervalSince1970
        guard let s = LastFMSigner.read() else {
            WidgetCenter.shared.reloadTimelines(ofKind: "now")
            throw LoveTrouble.notConnected
        }
        // Sent under the name the love is under; kept for the app, and on the widget's song, under the player's name.
        guard await s.love(love, artist: PlayingFacts.sends(artist: artist, title: song, given: loveArtist, facts: PlayingFacts.read()), title: song) else {
            WidgetCenter.shared.reloadTimelines(ofKind: "now")
            throw LoveTrouble.noAnswer
        }
        WidgetLoves.confirmed(artist: artist, title: song, loved: love, at: at)
        return .result()
    }
}

// What Apple Music has on this moment, asked of the player itself. nil where it can't be: in the widget's own process, before
// he has allowed it, or with nothing playing.
enum PlayerNow {
    static func song() -> (artist: String, title: String)? {
        #if canImport(MediaPlayer) && !os(macOS)
        guard Bundle.main.bundleURL.pathExtension != "appex", MPMediaLibrary.authorizationStatus() == .authorized else { return nil }
        let p = MPMusicPlayerController.systemMusicPlayer
        guard p.playbackState == .playing, let it = p.nowPlayingItem, let t = it.title, let a = it.artist ?? it.albumArtist else { return nil }
        return (a, t)
        #else
        return nil
        #endif
    }
}

// "Love this song" from Shortcuts, Siri, the Action button or a Control: the song Apple Music has on now, else as the app last
// saw it. (It went by the app's last sight alone: two songs after he had left the app it said "Nothing's playing" over music.)
struct LoveNowPlayingIntent: AppIntent {
    static let title: LocalizedStringResource = "Love This Song"
    static let description = IntentDescription("Loves the song that's playing on your music profile.")
    init() {}
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let at = Date().timeIntervalSince1970
        let seen = PlayingFacts.read().flatMap { $0.current() ? (artist: $0.artist, title: $0.title) : nil }
        guard let on = await MainActor.run(body: { PlayerNow.song() }) ?? seen else { return .result(dialog: "Nothing's playing.") }
        guard let s = LastFMSigner.read() else { return .result(dialog: "Open the app and connect your profile first.") }
        // Sent under the name the love is under, for a song the app has handed over and for one it has not (PlayingFacts.under).
        // Kept for the app under the player's name either way.
        let under = await PlayingFacts.under(on.artist, on.title)
        guard await s.love(true, artist: under, title: on.title) else { return .result(dialog: "That didn't go through. Try again in a moment.") }
        WidgetLoves.confirmed(artist: on.artist, title: on.title, loved: true, at: at)
        WidgetCenter.shared.reloadTimelines(ofKind: "now")
        return .result(dialog: "Loved \(on.title) by \(on.artist).")
    }
}
