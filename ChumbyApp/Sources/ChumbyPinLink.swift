import Foundation

// A pin's notification, tapped (Richard, 12-22: "when I get a notification for a pinned article it obviously should not
// just open the app; tapping it must open that article"). The Mac's notice (mac-dash chumby-pins.js) is alert id
// "chumby-pin-<id>" with `pin: <id>`; from 12-22 it also carries the article's `url`, `title` and `source`, so the article
// opens even before the list has been read. A notice from before then has only the id, and the article is looked up in the
// pin list. Foundation only, so ci/chumby-tests.sh can test it.
enum PinLink {
    static let prefix = "chumby-pin-"
    // The Mac's category for the notice: its one action opens the article, as a tap does.
    static let category = "CHUMBY_PIN", readAction = "PIN_READ"

    struct Target: Equatable {
        var id: String?
        var url: URL?
        var title: String?
        var source: String?
    }

    static func isPin(_ info: [AnyHashable: Any], id: String) -> Bool {
        info["pin"] is String || (info["alert"] as? String)?.hasPrefix(prefix) == true || id.hasPrefix(prefix)
    }

    // What a tapped notice points at; nil when it isn't a pin's.
    static func target(_ info: [AnyHashable: Any], id: String) -> Target? {
        guard isPin(info, id: id) else { return nil }
        func text(_ k: String) -> String? {
            guard let s = (info[k] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
            return s
        }
        let alert = text("alert").flatMap { $0.hasPrefix(prefix) ? $0 : nil } ?? (id.hasPrefix(prefix) ? id : nil)
        let pin = text("pin") ?? alert.map { String($0.dropFirst(prefix.count)) }.flatMap { $0.isEmpty ? nil : $0 }
        return Target(id: pin, url: text("url").flatMap(web), title: text("title"), source: text("source"))
    }

    // Only a web page opens in the in-app Safari.
    static func web(_ s: String) -> URL? {
        guard let u = URL(string: s), let scheme = u.scheme?.lowercased(), scheme == "http" || scheme == "https", u.host != nil else { return nil }
        return u
    }

    // The page to open for a tap, from the pins known (id, url). The list's own copy wins (it is what the Mac keeps); a
    // notice that names its page opens it even when the list can't be read or doesn't have it yet. A notice with only the
    // id whose pin isn't on the list (taken off since, or the Mac out of reach) opens nothing: Pinned to read shows instead.
    static func page(for t: Target, pins: [(id: String, url: String)]) -> URL? {
        if let id = t.id, let p = pins.first(where: { $0.id == id }), let u = web(p.url) { return u }
        return t.url
    }
    // Whether the list must be asked for before deciding (the pin isn't on the list as kept, and the notice has no page).
    static func needsList(_ t: Target, pins: [(id: String, url: String)]) -> Bool {
        page(for: t, pins: pins) == nil && t.id != nil
    }
}
