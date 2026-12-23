import SwiftUI
#if canImport(UIKit)
import UIKit

// For the build's films only (-typeDemo "glass"; never set on the phone): a word typed into whichever field has the
// keyboard, a letter at a time, so a film shows typing at last (run 185, finding 8c and 12: "search is never typed into in
// any film"; with the phone open upright the keyboard made the page read as turned sideways, the page was built again and
// the field was gone, Shared/Duo.swift PaneReader). The simulator's rig can tap a field but can't be trusted to find keys,
// so the field is given the keyboard by a real tap (or by its page, as search does) and the letters are put in here through
// the field's own insertText, the call the keyboard itself makes. A field that is lost under the keyboard gets no letters,
// and the log says so: "type demo: FIELD LOST after N of M letters".
@MainActor enum FilmType {
    static let text = UserDefaults.standard.string(forKey: "typeDemo") ?? ""
    static func start() {
        guard !text.isEmpty else { return }
        Task { @MainActor in await run() }
    }
    private static func field() -> (UIView & UIKeyInput)? {
        for case let sc as UIWindowScene in UIApplication.shared.connectedScenes {
            for w in sc.windows { if let r = find(w, 0) { return r } }
        }
        return nil
    }
    private static func find(_ v: UIView, _ depth: Int) -> (UIView & UIKeyInput)? {
        if v.isFirstResponder, let k = v as? (UIView & UIKeyInput) { return k }
        guard depth < 60 else { return nil }
        for s in v.subviews { if let r = find(s, depth + 1) { return r } }
        return nil
    }
    private static func run() async {
        // Up to a minute for a field to take the keyboard (the film taps it, or its page asks as it arrives).
        var found = false
        for _ in 0..<240 {
            if field() != nil { found = true; break }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        guard found else { HitchLog.shared.note("type demo: no field took the keyboard"); return }
        HitchLog.shared.note("type demo: a field has the keyboard")
        // The keyboard up and the page at rest under it before the first letter: the fault came as the keyboard did.
        try? await Task.sleep(nanoseconds: 1_800_000_000)
        var typed = 0
        for ch in text {
            guard let f = field() else { HitchLog.shared.note("type demo: FIELD LOST after \(typed) of \(text.count) letters"); return }
            f.insertText(String(ch))
            // insertText is the keyboard's own call and tells the field's listeners; said once more for a field that doesn't
            // (the same words again change nothing).
            (f as? UITextField)?.sendActions(for: .editingChanged)
            typed += 1
            try? await Task.sleep(nanoseconds: 350_000_000)
        }
        let w = Win.bounds.size
        let holds = (field() as? UITextField)?.text ?? "?"
        HitchLog.shared.note("type demo: typed \(typed) of \(text.count) letters, field kept and holds \"\(holds)\" (window \(Int(w.width))x\(Int(w.height)), \(W8.on ? "w8" : "wp"))")
    }
}
#endif
