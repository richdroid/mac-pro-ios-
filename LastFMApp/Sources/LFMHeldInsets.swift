#if canImport(UIKit)
import UIKit
import ObjectiveC

// The pages of the stack, held still while a finger drags one of them back (run 256, edge-back-portrait). At each move of the
// finger UIKit hands the sliding page and the one under it another safe area, though both stand on the glass exactly as they
// did, and each new one is a layout of the whole page. RestInsets has every page keep what it read at rest; what SwiftUI lays out from
// the safe area by itself (a scroll's own margins, a ground that runs past it) could not be kept from in there. So the page's own
// hosting view goes on answering with the insets it had at rest, for as long as a finger has the page and while it is out of
// the window (covered, it was given none, and laid out twice as the drag brought it back). The drag over, it answers with
// the system's again, and is told of a change only if there was one.
//
// Nor is it told, for as long as the finger has it, that it stands elsewhere in the window: SwiftUI works out the place of everything
// on the page again at each step, 20 ms of every frame for both pages (run 258: nothing laid out any more, and still 45 frames a
// second). Where it stood at rest is where it will stand again; should it have come into the window in the middle of the drag,
// it is told once, when it is at rest.
//
// Only for a page's own view, only at the size it was read at, and only the three methods below, put on its class once: at any other moment they
// are the system's own.
@MainActor enum HeldInsets {
    private final class Rest {
        var insets: UIEdgeInsets, size: CGSize, missed = false
        init(_ i: UIEdgeInsets, _ s: CGSize) { insets = i; size = s }
    }
    private static let rests = NSMapTable<UIView, Rest>.weakToStrongObjects()
    // Every page on the stack (one under another may never have been in front), and those not told that they moved.
    private static let pages = NSHashTable<UIView>.weakObjects(), moved = NSHashTable<UIView>.weakObjects()
    private static var known: Set<ObjectIdentifier> = []
    private typealias Get = @convention(c) (UIView, Selector) -> UIEdgeInsets
    private typealias Told = @convention(c) (UIView, Selector) -> Void
    private typealias Moved = @convention(c) (UIView, Selector, UnsafeRawPointer?, UIView?) -> Void
    private static let place = NSSelectorFromString("_geometryChanged:forAncestor:")
    private static let get = #selector(getter: UIView.safeAreaInsets), told = #selector(UIView.safeAreaInsetsDidChange)
    // The system's own answer (the methods below step aside).
    private static var plain = false
    // The build's "before" films: -noHeldInsets YES.
    private static let off = UserDefaults.standard.bool(forKey: "noHeldInsets")
    // For the hitch log: how often a drag's changes were kept from the pages.
    private static var kept = 0, stood = 0

    // The page in front as it stands, with nothing moving (RestHold.settle).
    static func record() {
        guard !off, let nav = TopBar.navigation(), nav.transitionCoordinator == nil, !RestHold.shared.holding,
              let v = nav.topViewController?.viewIfLoaded, v.window != nil, v.bounds.width > 100 else { return }
        for page in nav.viewControllers.compactMap(\.viewIfLoaded) { pages.add(page); put(type(of: page)) }
        plain = true
        let i = v.safeAreaInsets
        plain = false
        if let r = rests.object(forKey: v) { r.insets = i; r.size = v.bounds.size } else { rests.setObject(Rest(i, v.bounds.size), forKey: v) }
    }
    // A drag is over: the pages answer for themselves again.
    static func letGo() {
        if kept + stood > 0 { HitchLog.shared.note("insets kept from a page \(kept) times, its place \(stood)"); kept = 0; stood = 0 }
        for v in moved.allObjects where v.window != nil {
            // Told by the system itself: a point away and back, before anything is drawn.
            CATransaction.begin(); CATransaction.setDisableActions(true)
            let c = v.center
            v.center = CGPoint(x: c.x + 1, y: c.y); v.center = c
            CATransaction.commit()
        }
        moved.removeAllObjects()
        for case let v as UIView in rests.keyEnumerator().allObjects {
            guard let r = rests.object(forKey: v), r.missed else { continue }
            r.missed = false
            guard v.window != nil, v.safeAreaInsets != r.insets || v.bounds.size != r.size else { continue }
            v.safeAreaInsetsDidChange()
        }
    }
    private static func held(_ v: UIView) -> Rest? {
        guard !plain, let r = rests.object(forKey: v), abs(v.bounds.width - r.size.width) < 0.5, abs(v.bounds.height - r.size.height) < 0.5,
              PostureHold.shared.window == nil, v.window == nil || RestHold.shared.holding else { return nil }
        return r
    }
    private static func put(_ c: AnyClass) {
        guard known.insert(ObjectIdentifier(c)).inserted else { return }
        if let was = class_getMethodImplementation(c, get), let m = class_getInstanceMethod(c, get) {
            let own = unsafeBitCast(was, to: Get.self), sel = get
            let new: @convention(block) (UIView) -> UIEdgeInsets = { v in
                guard Thread.isMainThread else { return own(v, sel) }
                return MainActor.assumeIsolated { held(v)?.insets } ?? own(v, sel)
            }
            set(c, get, imp_implementationWithBlock(new), m)
        }
        if let was = class_getMethodImplementation(c, told), let m = class_getInstanceMethod(c, told) {
            let own = unsafeBitCast(was, to: Told.self), sel = told
            let new: @convention(block) (UIView) -> Void = { v in
                if Thread.isMainThread, MainActor.assumeIsolated({
                    guard let r = held(v) else { return false }
                    r.missed = true; kept += 1
                    return true
                }) { return }
                own(v, sel)
            }
            set(c, told, imp_implementationWithBlock(new), m)
        }
        putPlace(c)
    }
    // Its place alone: only for a view that has one of its own to be told of, as the system declares it (an object and a pointer).
    private static func putPlace(_ c: AnyClass) {
        guard let m = class_getInstanceMethod(c, place), let was = class_getMethodImplementation(c, place),
              method_getNumberOfArguments(m) == 4, let e = method_getTypeEncoding(m), String(cString: e).hasPrefix("v") else { return }
        let own = unsafeBitCast(was, to: Moved.self), sel = place
        let new: @convention(block) (UIView, UnsafeRawPointer?, UIView?) -> Void = { v, how, above in
            if Thread.isMainThread, MainActor.assumeIsolated({
                guard v.window != nil, pages.contains(v), PostureHold.shared.window == nil, RestHold.shared.holding else { return false }
                moved.add(v); stood += 1
                return true
            }) { return }
            own(v, sel, how, above)
        }
        set(c, place, imp_implementationWithBlock(new), m)
    }
    // Added to the class itself, or put in the place of its own; never on a class above it.
    private static func set(_ c: AnyClass, _ s: Selector, _ i: IMP, _ m: Method) {
        if !class_addMethod(c, s, i, method_getTypeEncoding(m)) { method_setImplementation(m, i) }
    }
}
#endif
