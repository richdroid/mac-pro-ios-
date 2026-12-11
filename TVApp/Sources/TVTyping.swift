import SwiftUI
#if os(iOS)
import UIKit
import QuartzCore
import GameController
#endif

// Typing on the Remote, round 5 of tv-pass-1209 (gate of 2026-12-11 on f244ef2: the arrival came in two steps with a blank
// Remote between, the keys row arrived late open upright and sideways, the leave showed an empty Remote, a ghost and a
// snap). The cause was the same in each: typing was SwiftUI state on the whole Remote, so every change re-laid the whole
// Remote while the keyboard request held the main thread, and SwiftUI's fades (which the main thread drives) stalled with
// it. Now:
// - What typing shows is TypingLook, read only by the small views it changes (the keyboard key, the field, the typing keys
//   and the modifier on each piece that steps away). Turning typing on or off works out those views alone.
// - The change itself is one dissolve run by Core Animation (RemoteTyping.dissolve): a still of the Remote as it is is laid
//   over it, the change is made under the still with no animation, and the still fades. The render server runs the fade,
//   so a main thread held by the keyboard can't stall it, and there is never a ghost or a snap.
// - The keys he needs while typing (left, right, OK, Back, Done) are the Remote's own, in the pad's place, five on the
//   transport's five places; not a row riding on the keyboard, which iOS showed after the keyboard (upright, sideways) or
//   alone (after a fold).

// What typing shows. Read only by the small views it changes, never by the Remote's own body.
@MainActor @Observable final class TypingLook {
    static let shared = TypingLook()
    // Typing is on: the keyboard key lit.
    var on = UserDefaults.standard.string(forKey: "pose") == "type"
    // The pad, the transport, the keys by the pad and the tiles stepped away; the field on the picture's foot and the typing
    // keys in the pad's place.
    var away = UserDefaults.standard.string(forKey: "pose") == "type"
}
// Gone while typing: the pad, the transport, the keys by the pad, the tiles, the bar on the picture's foot.
struct AwayWhileTyping: ViewModifier {
    private let look = TypingLook.shared
    func body(content: Content) -> some View {
        content.opacity(look.away ? 0 : 1).allowsHitTesting(!look.away).accessibilityHidden(look.away)
    }
}
// There only while typing: the field and the typing keys.
struct ShownWhileTyping: ViewModifier {
    private let look = TypingLook.shared
    func body(content: Content) -> some View {
        content.opacity(look.away ? 1 : 0).allowsHitTesting(look.away).accessibilityHidden(!look.away)
    }
}

// Typing's one owner: on and off, the keyboard asked for and let go, the system's own hides (a fold), and the dissolve.
@MainActor final class RemoteTyping: NSObject {
    static let shared = RemoteTyping()
    private(set) var on = UserDefaults.standard.string(forKey: "pose") == "type"
    // Opened by the TV wanting text: closed by itself when the TV lets go.
    private(set) var auto = false
    // Where the Remote and its picture are on screen (SwiftUI's global space, the window's), for the dissolve's still.
    var remote = CGRect.zero
    var pic = CGRect.zero
    // Where the keyboard's top is (infinity while it is down), for the build's frame log.
    private(set) var keyboardTop = CGFloat.infinity
    private var pressedAt = Date.distantPast
    private var endedAt = Date.distantPast
    private var refocusTimes: [Date] = []
    private var refocusGen = 0
    override private init() {
        super.init()
        #if os(iOS)
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(frameChanged(_:)), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        nc.addObserver(self, selector: #selector(willShow(_:)), name: UIResponder.keyboardWillShowNotification, object: nil)
        nc.addObserver(self, selector: #selector(willHide(_:)), name: UIResponder.keyboardWillHideNotification, object: nil)
        RemoteField.shared.onLost = { RemoteTyping.shared.end("keyboard lost") }
        #endif
    }
    // Typing on: the field and the typing keys in, the pad away, in one dissolve; the keyboard asked for once the
    // dissolve's first frame is drawn, so the request (150-360 ms of a held main thread on CI) never holds its start.
    func begin(_ why: String, auto: Bool = false, animated: Bool = true) {
        guard !on else { return }
        on = true; self.auto = auto
        pressedAt = Date()
        TypingLog.note("typing on (\(why))")
        #if os(iOS)
        KeyboardRoom.leaveOut(from: KeyboardRoomSpot.Spot.current, why)
        #endif
        let look = TypingLook.shared
        dissolve(animated ? 0.2 : 0, "in") { look.on = true; look.away = true }
        #if os(iOS)
        RemoteField.shared.focus(why, afterFade: animated ? 0.02 : 0)
        #endif
    }
    // Typing off: the pad back and the field and typing keys gone in one dissolve, the keyboard let go once its first frame
    // is drawn. The pad is whole under the keyboard as the keyboard leaves: no empty Remote, no ghost, no snap.
    func end(_ why: String, animated: Bool = true) {
        guard on else { return }
        on = false; auto = false
        endedAt = Date()
        TypingLog.note("typing off (\(why))")
        let look = TypingLook.shared
        dissolve(animated ? 0.25 : 0, "out") { look.on = false; look.away = false }
        #if os(iOS)
        RemoteField.shared.unfocus(afterFrame: animated)
        #endif
    }
    func toggle(_ why: String) { if on { end(why) } else { begin(why) } }
    // The Remote's tab is shown again with typing still on (a pose's launch): the keyboard asked for.
    func retake(_ why: String) {
        #if os(iOS)
        if on, !RemoteField.shared.isFirstResponder { RemoteField.shared.focus(why, afterFade: 0) }
        #endif
    }
    // The change made under a still of the Remote as it was, the still faded by Core Animation.
    private func dissolve(_ d: Double, _ why: String, _ change: () -> Void) {
        var t = Transaction(); t.disablesAnimations = true
        #if os(iOS)
        if d > 0, let still = still(why) {
            withTransaction(t, change)
            UIView.animate(withDuration: d * RemoteTab.slow, delay: 0, options: [.curveEaseInOut, .allowUserInteraction]) {
                still.alpha = 0
            } completion: { [weak self] _ in
                still.removeFromSuperview()
                self?.stills.removeAll { $0 === still }
            }
            return
        }
        #endif
        withTransaction(t, change)
    }
    #if os(iOS)
    private var stills: [UIView] = []
    // What the Remote shows now, as a still in the window over it: all of it but the picture above its foot (the TV's live
    // picture keeps running; the foot is where the field and the bar trade places).
    private func still(_ why: String) -> UIView? {
        guard remote.width > 1, remote.height > 1, let w = KeyboardRoomSpot.Spot.current?.window ?? RemoteField.shared.window else { return nil }
        let r = remote.intersection(w.bounds)
        guard !r.isEmpty, let snap = w.resizableSnapshotView(from: r, afterScreenUpdates: false, withCapInsets: .zero) else { return nil }
        snap.frame = r
        snap.isUserInteractionEnabled = false
        snap.accessibilityElementsHidden = true
        let live = CGRect(x: pic.minX, y: pic.minY, width: pic.width, height: max(0, pic.height - 64)).intersection(r)
        if !live.isEmpty {
            let m = CAShapeLayer()
            let p = UIBezierPath(rect: CGRect(origin: .zero, size: r.size))
            p.append(UIBezierPath(rect: live.offsetBy(dx: -r.minX, dy: -r.minY)))
            m.path = p.cgPath
            m.fillRule = .evenOdd
            snap.layer.mask = m
        }
        // A dissolve still running is in this still already.
        for s in stills { s.removeFromSuperview() }
        stills = [snap]
        w.addSubview(snap)
        TypingLog.note("dissolve \(why) over \(Int(r.minX)),\(Int(r.minY)) \(Int(r.width))x\(Int(r.height)) pic \(Int(pic.minX)),\(Int(pic.minY)) \(Int(pic.width))x\(Int(pic.height)) window \(Int(w.bounds.width))x\(Int(w.bounds.height))")
        return snap
    }
    private var ours: Bool { on || RemoteField.shared.allowFocus || Date().timeIntervalSince(endedAt) < 1.5 }
    @objc private func frameChanged(_ n: Notification) {
        guard ours, let r = n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect, r.height > 0 else { return }
        RemoteTab.slowWindows()
        let screen = UIScreen.main.bounds
        keyboardTop = r.minY < screen.height - 1 ? r.minY : .infinity
        // How far the keyboard reaches up at this screen size, kept once it has gone (folded sideways the picture is sized
        // to end above it).
        if r.minY < screen.height - 1, r.height > 100 { RemoteTab.reachSeen[RemoteTab.screenKey] = screen.height - r.minY }
        TypingLog.note("keyboard \(Int(r.minY))+\(Int(r.height)) after \(Int(Date().timeIntervalSince(pressedAt) * 1000)) ms (asked \(Int(Date().timeIntervalSince(RemoteField.shared.askedAt) * 1000)) ms ago)")
    }
    @objc private func willShow(_ n: Notification) {
        guard on else { return }
        LayerWatch.shared.watch("show")
    }
    @objc private func willHide(_ n: Notification) {
        // The reach measured while it was up, taken in now it has gone, so the picture never changes size while it is up.
        // A change under 4 pt is not taken (fresh install, folded sideways: 241 against 242 grew the picture 1-2 pt).
        for (k, v) in RemoteTab.reachSeen {
            let old = RemoteTab.keyboardReach[k] ?? RemoteTab.defaultReach(UIScreen.main.bounds.height)
            if abs(v - old) >= 4 { RemoteTab.keyboardReach[k] = v }
        }
        UserDefaults.standard.set(RemoteTab.keyboardReach.mapValues { Double($0) }, forKey: RemoteTab.reachKey)
        guard ours else { return }
        let f = RemoteField.shared
        // The field letting the keyboard go to take it again at once (its keeper): not a hide.
        if f.cycling { return }
        // Put away by the system while the field keeps its focus (the cover display): the system's to bring back; the
        // field's keeper takes it afresh if it has not come back within a second.
        if on, f.isFirstResponder {
            let r = n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
            TypingLog.note("keyboard hidden by the system (\(Int(r?.minY ?? -1))+\(Int(r?.height ?? -1))) with the field still focused: left to come back")
            f.expectKeyboard("hidden by the system", within: 1.0)
            return
        }
        keyboardTop = .infinity
        LayerWatch.shared.watch("hide")
        keyboardWent("keyboard hidden")
    }
    // The keyboard went with typing still on and the field without its focus (a fold built the Remote afresh): asked again
    // 150 ms after the last hide of a burst, at most four times in 3 s, so nothing can loop.
    private func keyboardWent(_ why: String) {
        guard on else { TypingLog.note("\(why): typing was off"); return }
        refocusGen += 1
        let gen = refocusGen, now = Date()
        refocusTimes = refocusTimes.filter { now.timeIntervalSince($0) < 3 } + [now]
        guard refocusTimes.count <= 4 else { TypingLog.note("\(why): keyboard NOT asked again (four in 3 s): typing ends"); end("keyboard kept going"); return }
        TypingLog.note("\(why): typing kept, keyboard asked again")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self, self.on, gen == self.refocusGen, !RemoteField.shared.isFirstResponder else { return }
            RemoteField.shared.focus("asked again", afterFade: 0)
        }
    }
    #endif
}

#if os(iOS)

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
    // A copy that only loads the keyboard as this field has it (dark, its keys row), out of sight (KeyboardWarm).
    var warmer = false
    // True while the field lets the keyboard go and takes it again itself: the Remote's notices ignore that hide.
    private(set) var cycling = false
    var onKey: (String) -> Void = { _ in }
    var onDone: () -> Void = {}
    var onReturn: () -> Void = {}
    var onEdit: (String) -> Void = { _ in }
    // The keeper gave up (three retakes in 5 s and still no keyboard): typing ends, so the pad and its keyboard key come back.
    var onLost: () -> Void = {}
    // When the last ask for the keyboard was made (the build's timing: ask to the keyboard's notice).
    var askedAt = Date.distantPast
    // When the full keyboard was last seen on its way up (not the keys row alone): what the keeper below checks.
    private(set) var shownAt = Date.distantPast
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
        inputAccessoryView = Self.canary()
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardFrame(_:)), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(becameKey(_:)), name: UIWindow.didBecomeKeyNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(sceneActive(_:)), name: UIScene.didActivateNotification, object: nil)
    }
    required init?(coder: NSCoder) { fatalError("not from a storyboard") }
    override var canBecomeFirstResponder: Bool { allowFocus || warmer }
    @objc private func edited() { onEdit(text ?? "") }
    func textFieldShouldReturn(_ textField: UITextField) -> Bool { onReturn(); return false }
    // No keys row on the keyboard any more (round 5): the typing keys are the Remote's own, in the pad's place. One clear
    // point is left as the field's accessory, so a keyboard that comes back as its accessory alone (reopening after a
    // fold: 903+48, the keyboard itself never came) is still seen, and taken afresh after 0.3 s (keyboardFrame).
    private static func canary() -> UIView {
        let v = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 1))
        v.backgroundColor = .clear
        v.isUserInteractionEnabled = false
        v.autoresizingMask = [.flexibleWidth]
        return v
    }
    // The full keyboard on its way up (taller than the keys row, its top on screen), whoever asked.
    @objc private func keyboardFrame(_ n: Notification) {
        guard !warmer, let r = n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        let screen = window?.screen.bounds.height ?? UIScreen.main.bounds.height
        if r.height > 100, r.minY < screen - 100 { shownAt = Date() }
        // The keys row alone on screen with no full keyboard since the ask (reopening after a fold: 903+48, the keyboard
        // itself never came, 2.6 s until the keeper's 1.5 s retake brought it): taken afresh after 0.3 s. Not on the cover
        // display's blips, which come after the full keyboard has shown.
        else if allowFocus, isFirstResponder, pending == nil, r.height > 0, r.height <= 100, r.minY < screen, shownAt < askedAt {
            expectKeyboard("keys row alone", within: 0.3)
        }
    }
    // Ready to take the keyboard: in a window that is key, in a scene that is in front. Asked before that, iOS made the
    // field first responder and never brought the keyboard (reopening after a fold, round 3: two asks, "taken", no
    // keyboard notice); the ask now waits for the window or the scene, and the keeper checks it came.
    private var ready: Bool {
        guard let w = window else { return false }
        return w.isKeyWindow && w.windowScene?.activationState == .foregroundActive
    }
    @objc private func becameKey(_ n: Notification) {
        guard allowFocus, let w = n.object as? UIWindow, w === window else { return }
        settle("window key")
    }
    @objc private func sceneActive(_ n: Notification) {
        guard allowFocus, let sc = n.object as? UIScene, sc === window?.windowScene else { return }
        settle("scene in front")
    }
    // The window or the scene became ready: the keyboard asked for now if it is not up.
    private func settle(_ why: String) {
        guard allowFocus, pending == nil else { return }
        if !isFirstResponder { focus(why) } else if shownAt < askedAt { expectKeyboard(why, within: 0.15) }
    }
    // Typing on: the keyboard, now. Asked again by the Remote after the system put it away (a fold).
    func focus(_ why: String) {
        allowFocus = true
        guard !isFirstResponder else { return }
        guard window != nil else { TypingLog.note("field: \(why), not in a window yet"); return }
        // Not ready: asked when the window or scene says so, or after 0.9 s whatever they say (three looks 0.3 s apart).
        if !ready && notReady < 3 {
            notReady += 1
            TypingLog.note("field: \(why), window not key or not in front yet: asked once it is")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self, self.allowFocus, !self.isFirstResponder, self.pending == nil else { return }
                self.focus(why)
            }
            return
        }
        notReady = 0
        askedAt = Date()
        let ok = becomeFirstResponder()
        TypingLog.note("field: \(why), asked for the keyboard (\(ok ? "taken" : "refused")) in \(Int(Date().timeIntervalSince(askedAt) * 1000)) ms")
        if ok { expectKeyboard(why) }
    }
    // Typing on, from the Remote (HOLD 1 of round 3): the Remote fades its pad at once, and the keyboard is asked for only
    // once a frame drawn at or after the fade's end is on screen. Asking at once blocked the app 140-450 ms inside
    // becomeFirstResponder while the system keyboard already moved, so the pad's fade started late and the keys row rode
    // over the pad and the transport for 100-200 ms.
    private var pending: (why: String, at: CFTimeInterval)?
    private var link: CADisplayLink?
    func focus(_ why: String, afterFade fade: Double) {
        allowFocus = true
        guard !isFirstResponder else { return }
        // One ask at a time: typing's own turn on after the key's touch-down keeps the first.
        if pending != nil { return }
        pending = (why, CACurrentMediaTime() + fade)
        if link == nil {
            let l = CADisplayLink(target: self, selector: #selector(frameDrawn(_:)))
            l.add(to: .main, forMode: .common)
            link = l
        }
    }
    // l.timestamp is when the last frame went on screen.
    @objc private func frameDrawn(_ l: CADisplayLink) {
        guard let p = pending, allowFocus else { pending = nil; link?.invalidate(); link = nil; return }
        guard l.timestamp >= p.at else { return }
        pending = nil; link?.invalidate(); link = nil
        focus(p.why)
    }
    var asking: Bool { pending != nil }
    // The keeper (HOLD 2 and 3 of round 3): after an ask, or after a hide the system made while the field kept its focus,
    // the full keyboard must show within a moment. If it does not, the field lets the keyboard go and takes it again,
    // at most three times in 5 s, so neither the system nor the app can keep the other going.
    private var expectGen = 0
    private var notReady = 0
    private var retakes: [Date] = []
    func expectKeyboard(_ why: String, within: Double = 1.0) {
        // A hardware keyboard shows the keys row alone by design: nothing to bring back.
        if GCKeyboard.coalesced != nil { return }
        expectGen += 1
        let gen = expectGen, since = Date()
        DispatchQueue.main.asyncAfter(deadline: .now() + within) { [weak self] in
            guard let self, gen == self.expectGen, self.allowFocus, self.pending == nil, self.window != nil else { return }
            guard self.shownAt < since else { return }
            let now = Date()
            self.retakes = self.retakes.filter { now.timeIntervalSince($0) < 5 } + [now]
            guard self.retakes.count <= 3 else { TypingLog.note("keyboard still away (\(why)): not taken again, three in 5 s; typing ends"); self.onLost(); return }
            guard self.ready else { TypingLog.note("keyboard still away (\(why)): waiting for the window to be key"); return }
            TypingLog.note("keyboard never came (\(why)): the field takes it afresh")
            self.cycling = true
            if self.isFirstResponder { self.resignFirstResponder() }
            self.cycling = false
            self.focus("taken afresh")
        }
    }
    // Typing off: the keyboard goes now, or once the next frame is drawn (the dissolve's first, so letting the keyboard go
    // never holds its start). Nothing can take it again in between.
    func unfocus(afterFrame: Bool = false) {
        allowFocus = false
        pending = nil; link?.invalidate(); link = nil
        expectGen += 1
        guard isFirstResponder else { return }
        guard afterFrame else { resignFirstResponder(); return }
        let gen = expectGen
        let l = CADisplayLink(target: FrameOnce { [weak self] in
            guard let self, gen == self.expectGen, !self.allowFocus, self.isFirstResponder else { return }
            self.resignFirstResponder()
        }, selector: #selector(FrameOnce.fire(_:)))
        l.add(to: .main, forMode: .common)
    }
}

// Runs once, at the next display frame, then lets its link go.
final class FrameOnce: NSObject {
    private let run: () -> Void
    private var frames = 0
    init(_ run: @escaping () -> Void) { self.run = run }
    @objc func fire(_ l: CADisplayLink) {
        frames += 1
        // The second frame: the first is the one being drawn as the link starts, the change not yet on screen.
        guard frames >= 2 else { return }
        l.invalidate()
        MainActor.assumeIsolated { run() }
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
                // Not from inside the layout pass that moved it: the next turn, once the window is ready (RemoteField.ready).
                DispatchQueue.main.async { let f = RemoteField.shared; if f.allowFocus, !f.isFirstResponder, f.superview === self { f.focus("window") } }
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
