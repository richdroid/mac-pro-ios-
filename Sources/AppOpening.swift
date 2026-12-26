import Foundation

// An app he asked the Mac to open, from the press to what may be said of it (12-23). "X is open" is only ever said when
// the Mac itself lists it, in a reading asked for after the press; everything else is said as not known. In plain values,
// so every case is run without a phone or a Mac (ci/launch-tests.swift).
struct AppOpening {
    struct Listed { let name: String; let bundle: String; let pid: Int }
    enum End: Equatable { case open, refused(String?), unlisted, unheard }
    let name: String
    // The apps open before it was asked for; nil when that isn't known (nothing read yet, or only an old reading).
    private var before: Set<Int>?
    init(_ name: String, before: Set<Int>?) { self.name = name; self.before = before }

    // Whether the Mac's list has it. By the same name, always. By a name that is part of his ("Visual Studio Code" is
    // listed as "Code") or by its bundle's own name, only an app that wasn't open before: without knowing what was, a
    // look-alike long open ("Code", when he pressed Xcode) passed for his.
    mutating func isIn(_ list: [Listed]) -> Bool {
        if list.contains(where: { Self.plain($0.name) == Self.plain(name) }) { return true }
        // The first list since the press stands in for the one before it: an app still to come is new against that.
        guard let had = before else { before = Set(list.map(\.pid)); return false }
        let his = Self.words(name)
        return list.contains { a in
            guard !had.contains(a.pid) else { return false }
            let listed = Self.words(a.name)
            return (!listed.isEmpty && listed.isSubset(of: his)) || Self.plain(String(a.bundle.split(separator: ".").last ?? "")) == Self.plain(name)
        }
    }
    static func plain(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
    // Whole words, a version's number left off ("iTerm2" is iTerm): by letters, "Xcode" held "Code".
    static func words(_ s: String) -> Set<String> {
        Set(s.lowercased().split { !$0.isLetter && !$0.isNumber }.map { w in
            let bare = String(w.reversed().drop { $0.isNumber }.reversed())
            return bare.isEmpty ? String(w) : bare
        })
    }
    func words(_ e: End) -> String {
        switch e {
        case .open: return "\(name) is open"
        case .refused(let why): return why.map { "\(name) didn’t open: \($0)." } ?? "\(name) didn’t open. Try again in a moment."
        // A menu bar app is never on the Mac's list, so this isn't a failure either.
        case .unlisted: return "The Mac was asked, but doesn’t list \(name) as open"
        case .unheard: return "The Mac was asked to open \(name), but hasn’t answered since"
        }
    }
}
