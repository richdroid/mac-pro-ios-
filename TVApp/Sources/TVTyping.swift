import SwiftUI
#if os(iOS)
import UIKit
import QuartzCore

// Typing on the TV from the Remote (round 3 of tv-pass-1209). Three things made typing move what it must not:
// 1. Every SwiftUI host above the Remote made room for the keyboard: the tab's page went 644 → 374 pt as it came, and
//    for a frame or two the whole Remote was drawn 40–80 pt off its place before settling (gate on a3b1645, folded,
//    sideways and open flat; the build's own log never saw it). The Remote's hosts now leave the keyboard out of their
//    safe area altogether (KeyboardRoom), so no view above the keyboard has anything to answer.
// 2. The keys that ride on the keyboard were a SwiftUI keyboard toolbar, which went the moment typing ended while the
//    keyboard itself took 0.4 s to leave. They are now the field's own accessory row, which UIKit moves with the keyboard.
// 3. Focus went through SwiftUI's FocusState (a view built, then focus set on the next turn), which cost a turn or two on
//    the way in and, refocused after a fold, raced itself into a show/hide loop. The field is one UIKit text field for the
//    whole app's life: typing takes it at once, ending typing lets it go at once, and it never takes the keyboard on its
//    own (canBecomeFirstResponder is false unless typing is on).

@MainActor final class RemoteField: UITextField, UITextFieldDelegate {
    static let shared = RemoteField()
    // Only while typing is on may the field have the keyboard: the system can't hand it back after typing ended.
    private(set) var allowFocus = false
    var onKey: (String) -> Void = { _ in }
    var onDone: () -> Void = {}
    var onReturn: () -> Void = {}
    var onEdit: (String) -> Void = { _ in }
    // When the last ask for the keyboard was made (the build's timing: ask to the keyboard's notice).
    var askedAt = Date.distantPast
    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        autocorrectionType = .no; autocapitalizationType = .none; spellCheckingType = .no
        smartQuotesType = .no; smartDashesType = .no; smartInsertDeleteType = .no
        returnKeyType = .default
        keyboardAppearance = .dark
        font = .systemFont(ofSize: 17)
        textColor = .white
        tintColor = UIColor(TVLook.accent)
        attributedPlaceholder = NSAttributedString(string: "Type on the TV", attributes: [.foregroundColor: UIColor.white.withAlphaComponent(0.55)])
        accessibilityLabel = "Type on the TV"
        addTarget(self, action: #selector(edited), for: .editingChanged)
        inputAccessoryView = Self.bar(self)
    }
    required init?(coder: NSCoder) { fatalError("not from a storyboard") }
    override var canBecomeFirstResponder: Bool { allowFocus }
    @objc private func edited() { onEdit(text ?? "") }
    func textFieldShouldReturn(_ textField: UITextField) -> Bool { onReturn(); return false }
    // The keys still wanted while typing, on the keyboard itself (rework spec 1202, 5.4.3): left, right, OK, Back, and
    // Done at the end. A toolbar as the field's accessory: drawn by iOS in its glass groups, and it arrives and leaves
    // in the keyboard's own move, in step, because it is part of the keyboard.
    private static func bar(_ f: RemoteField) -> UIToolbar {
        let t = UIToolbar(frame: CGRect(x: 0, y: 0, width: 400, height: 44))
        func key(_ symbol: String, _ label: String, _ name: String) -> UIBarButtonItem {
            let i = UIBarButtonItem(image: UIImage(systemName: symbol), primaryAction: UIAction { [weak f] _ in f?.onKey(name) })
            i.accessibilityLabel = label
            return i
        }
        let ok = UIBarButtonItem(title: "OK", primaryAction: UIAction { [weak f] _ in f?.onKey("ok") })
        ok.setTitleTextAttributes([.font: UIFont.systemFont(ofSize: 17, weight: .semibold)], for: .normal)
        ok.accessibilityLabel = "OK"
        let done = UIBarButtonItem(title: "Done", primaryAction: UIAction { [weak f] _ in f?.onDone() })
        done.setTitleTextAttributes([.font: UIFont.systemFont(ofSize: 17, weight: .semibold)], for: .normal)
        t.items = [key("chevron.left", "Left", "left"), key("chevron.right", "Right", "right"), ok,
                   key("arrow.uturn.backward", "Back", "back"), .flexibleSpace(), done]
        t.tintColor = UIColor(TVLook.accent)
        t.sizeToFit()
        t.autoresizingMask = [.flexibleWidth]
        return t
    }
    // Typing on: the keyboard, now. Asked again by the Remote after the system put it away (a fold).
    func focus(_ why: String) {
        allowFocus = true
        guard !isFirstResponder else { return }
        guard window != nil else { TypingLog.note("field: \(why), not in a window yet"); return }
        askedAt = Date()
        let ok = becomeFirstResponder()
        TypingLog.note("field: \(why), asked for the keyboard (\(ok ? "taken" : "refused"))")
    }
    // Typing off: the keyboard goes now, its accessory row with it.
    func unfocus() {
        allowFocus = false
        if isFirstResponder { resignFirstResponder() }
    }
}

// Where the one field lives: in whichever Remote is on screen. A fold may build the Remote afresh; the field moves into
// the new one (moving it lets the keyboard go, and the Remote asks for it again).
struct RemoteFieldHost: UIViewRepresentable {
    let text: String
    let typing: Bool
    func makeUIView(context: Context) -> UIView {
        let v = FieldBox()
        v.backgroundColor = .clear
        return v
    }
    func updateUIView(_ v: UIView, context: Context) {
        let f = RemoteField.shared
        if f.text != text { f.text = text }
        if f.superview !== v {
            f.removeFromSuperview()
            f.frame = v.bounds
            f.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            v.addSubview(f)
            // Moved while typing: taken again once it is in the new window.
            if typing { DispatchQueue.main.async { if typing, !f.isFirstResponder { f.focus("moved") } } }
        }
    }
    final class FieldBox: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil, RemoteField.shared.superview === self, RemoteField.shared.allowFocus, !RemoteField.shared.isFirstResponder {
                RemoteField.shared.focus("window")
            }
        }
    }
}

// The Remote's hosts leave the keyboard out of their safe area: SwiftUI then never lays anything out again for it, and
// there is nothing to draw off its place mid-move. Every hosting controller from the Remote up to the window is told;
// what was told is told back when the Remote goes, so Search keeps the system's room for its field. "-keyboardRoom NO"
// leaves it as it was (the build's before film).
@MainActor protocol HostingRegions: AnyObject { var safeAreaRegions: SafeAreaRegions { get set } }
extension UIHostingController: HostingRegions {}
@MainActor enum KeyboardRoom {
    static let off = UserDefaults.standard.object(forKey: "keyboardRoom") as? Bool == false
    private static let told = NSHashTable<UIViewController>.weakObjects()
    static func leaveOut(from view: UIView?, _ why: String) {
        guard !off, let view else { return }
        var r: UIResponder? = view
        var names: [String] = []
        while let cur = r {
            if let vc = cur as? UIViewController, let h = vc as? HostingRegions {
                if h.safeAreaRegions.contains(.keyboard) { h.safeAreaRegions = .container; told.add(vc); names.append(String("\(type(of: vc))".prefix(40))) }
            }
            r = cur.next
        }
        if !names.isEmpty { TypingLog.note("keyboard room left out (\(why)): \(names.joined(separator: ", "))") }
    }
    static func giveBack() {
        for vc in told.allObjects { (vc as? HostingRegions)?.safeAreaRegions = .all }
        told.removeAllObjects()
    }
}
// A spot inside the Remote, for KeyboardRoom to start from.
struct KeyboardRoomSpot: UIViewRepresentable {
    final class Spot: UIView {
        static weak var current: Spot?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { Spot.current = self; KeyboardRoom.leaveOut(from: self, "appear") }
        }
    }
    func makeUIView(context: Context) -> Spot { let s = Spot(); s.isUserInteractionEnabled = false; return s }
    func updateUIView(_ v: Spot, context: Context) {}
}

// The build's diagnosis (TypingLog only): for 1.4 s after typing or the keyboard changes, every display frame, the
// largest layers in the window drawn away from where they were at the start (model or presentation, in window points),
// outermost only, so whatever moves the Remote is named.
@MainActor final class LayerWatch: NSObject {
    static let shared = LayerWatch()
    private var link: CADisplayLink?
    private var until = Date.distantPast
    private var start = Date()
    private var base: [ObjectIdentifier: CGRect] = [:]
    private var why = ""
    static let on = UserDefaults.standard.bool(forKey: "layerWatch")
    func watch(_ why: String) {
        guard Self.on else { return }
        self.why = why
        start = Date(); until = start.addingTimeInterval(1.4)
        base = [:]
        snapshot { id, r in base[id] = r }
        if link == nil { let l = CADisplayLink(target: self, selector: #selector(tick)); l.add(to: .main, forMode: .common); link = l }
    }
    private func window() -> UIWindow? {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
    }
    // Each layer's drawn rect in the window, from the presentation tree, outermost first.
    private func snapshot(_ each: (ObjectIdentifier, CGRect) -> Void) {
        guard let w = window(), let root = w.layer.presentation() ?? Optional(w.layer) else { return }
        var count = 0
        func walk(_ l: CALayer, _ depth: Int) {
            count += 1
            guard count < 6000, depth < 60 else { return }
            let p = l.presentation() ?? l
            let r = p.convert(p.bounds, to: root)
            if r.width >= 40 && r.height >= 40 { each(ObjectIdentifier(l), r) }
            for s in l.sublayers ?? [] { walk(s, depth + 1) }
        }
        walk(w.layer, 0)
    }
    @objc private func tick() {
        if Date() > until { link?.invalidate(); link = nil; base = [:]; return }
        var moved: [(CGRect, CGRect, String)] = []
        var seen = Set<ObjectIdentifier>()
        guard let w = window() else { return }
        func walk(_ l: CALayer, _ depth: Int, _ parentMoved: Bool) {
            guard seen.count < 6000, depth < 60 else { return }
            let id = ObjectIdentifier(l); seen.insert(id)
            let p = l.presentation() ?? l
            let r = p.convert(p.bounds, to: w.layer.presentation() ?? w.layer)
            var me = false
            if let b = base[id], r.width >= 40, r.height >= 40, abs(r.minY - b.minY) > 2 || abs(r.minX - b.minX) > 2 || abs(r.height - b.height) > 2 {
                me = true
                if !parentMoved, moved.count < 6 {
                    let d = l.delegate.map { "\(type(of: $0))" } ?? "\(type(of: l))"
                    moved.append((b, r, String(d.prefix(36))))
                }
            }
            for s in l.sublayers ?? [] { walk(s, depth + 1, parentMoved || me) }
        }
        walk(w.layer, 0, false)
        guard !moved.isEmpty else { return }
        let t = Int(Date().timeIntervalSince(start) * 1000)
        TypingLog.note("layers \(why) +\(t) ms: " + moved.map { "\($0.2) \(Int($0.0.minX)),\(Int($0.0.minY)) \(Int($0.0.width))x\(Int($0.0.height)) → \(Int($0.1.minX)),\(Int($0.1.minY)) \(Int($0.1.width))x\(Int($0.1.height))" }.joined(separator: " | "))
    }
}
#endif
