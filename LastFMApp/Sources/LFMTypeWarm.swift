import Foundation
import SwiftUI
import MachO

// The types of the app's screens resolved off the main thread (#42, #33, #32). SwiftUI makes a view by asking the Swift
// runtime what each of its fields and parts is ("does this type conform to DynamicProperty, to View …"), and the first
// time each is asked the runtime reads through every library's tables to answer. In run 180's films that was about 40 % of
// all the main thread did in its stalls (5,563 samples: DynamicPropertyCache.fields 2,300, TupleTypeDescription 400,
// TypeConformance 340): the launch's first frame, every page's first opening, the first fold.
// The answers are kept by the runtime for the whole process, whoever asked, so they are asked here first, on a thread of
// their own, while the launch goes on: every view type in the app, its body's type, and every type those are made of.
// Nothing is built or drawn, no value of any type is made, and no state of the app is touched; only the runtime's own
// (thread-safe) lookups run. OffscreenWarm built whole pages on the main thread for the same end, 100-430 ms at a time.
//
// How the parts of a type are found: its stored fields by the runtime's own mirror functions (looked up by name, so a
// system without them just skips this), and a generic type's parameters from its metadata, whose layout is part of
// Swift's stable ABI (docs/ABI/TypeMetadata.rst). A launch that dies while this runs turns it off for the next ones
// (`typewarm.on` left set), so it can never keep the app from opening. `-typeWarm NO` turns it off for a film.
enum TypeWarm {
    private static let flag = "typewarm.on"
    static var on: Bool { UserDefaults.standard.string(forKey: "typeWarm") != "NO" }

    // The app's start. `first` are the types the first frame needs, walked before the rest.
    static func start(first: [Any.Type]) {
        guard on else { return }
        let d = UserDefaults.standard
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0"
        // The last launch of this very build ended while the walk ran: left off until a new build.
        if d.string(forKey: flag) == build { LaunchLog.mark("types: off, the last walk never ended"); return }
        d.set(build, forKey: flag)
        let t = Thread {
            let w = TypeWalker()
            let t0 = DispatchTime.now().uptimeNanoseconds
            func ms() -> Double { Double(DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000 }
            for x in first { w.visit(x) }
            LaunchLog.mark(String(format: "types: first screen %d (%d asked) in %.0f ms", w.count, w.asks, ms()))
            // The walk of everything else gives way to a finger, and to everything the app is doing on screen.
            w.yields = true
            pthread_set_qos_class_self_np(QOS_CLASS_UTILITY, 0)
            for x in TypeWalker.appTypes() { w.visit(x) }
            UserDefaults.standard.removeObject(forKey: flag)
            let n = w.count, all = ms(), img = _dyld_image_count()
            LaunchLog.mark(String(format: "types: all %d in %.0f ms", n, all))
            note(String(format: "types warm %d (%d asked) in %.0f ms (off main)", n, w.asks, all))
            // A "no" is only kept until another library is loaded (it might have held the yes): asked again once the
            // launch's own libraries are in. Seconds later, and only the lookups.
            var seen = img
            for wait in [3.0, 6.0] {
                Thread.sleep(forTimeInterval: wait)
                let now = _dyld_image_count()
                guard now != seen else { continue }
                seen = now
                let t1 = DispatchTime.now().uptimeNanoseconds
                w.again()
                note(String(format: "types again %d in %.0f ms (off main)", n, Double(DispatchTime.now().uptimeNanoseconds - t1) / 1_000_000))
            }
        }
        t.stackSize = 4 << 20
        t.qualityOfService = .userInitiated
        t.name = "TypeWarm"
        t.start()
    }
    // A type met only at run time (a pivot page's content, handed on as AnyView): walked the first time it is seen.
    private static let queue = DispatchQueue(label: "TypeWarm.late", qos: .utility)
    private nonisolated(unsafe) static var late: TypeWalker?      // on `queue` only
    private nonisolated(unsafe) static var met: Set<ObjectIdentifier> = []   // main thread only
    @MainActor static func also(_ t: Any.Type) {
        guard on, met.insert(ObjectIdentifier(t)).inserted else { return }
        queue.async { let w = late ?? TypeWalker(); late = w; w.yields = true; w.visit(t) }
    }
    private static func note(_ s: String) {
        #if canImport(UIKit)
        DispatchQueue.main.async { HitchLog.shared.note(s) }
        #endif
    }
}

// Walks types to their parts, asking the runtime SwiftUI's own questions once each. Used on one thread at a time.
// Only what SwiftUI will ask: every question not in the cache is a read through every library's tables (1 to 2 ms on
// this Mac), so asking three of each of the ten thousand types cost 45 s of processor; most are SwiftUI's own building
// blocks (ModifiedContent, VStack, TupleView …), about which it asks nothing. Asked here: whether each field of a view,
// modifier or property that has a body or an update of its own is a DynamicProperty (DynamicPropertyCache.fields), and
// whether each part of a list of views is a View (TupleTypeDescription). A generic type is judged once by its kind.
final class TypeWalker {
    private var seen: Set<UnsafeRawPointer> = []
    private var fielded: Set<UnsafeRawPointer> = []
    private var asked: [(type: Any.Type, view: Bool)] = []
    private(set) var count = 0
    var asks: Int { asked.count }
    var yields = false
    // What a kind of type (its description, shared by every use of a generic one) turned out to be.
    private enum Kind { case plain, leaf, view, modifier }
    private var kinds: [UnsafeRawPointer: Kind] = [:]

    func visit(_ root: Any.Type) {
        // A list, not recursion: SwiftUI's types nest hundreds deep.
        var todo: [Any.Type] = [root]
        while let t = todo.popLast() {
            let m = unsafeBitCast(t, to: UnsafeRawPointer.self)
            guard count < 60_000, seen.insert(m).inserted else { continue }
            count += 1
            if yields, count % 16 == 0 { giveWay() }
            if let d = TypeParts.description(m) {
                switch kinds[d] ?? judge(t, d) {
                case .plain: break
                case .leaf: fields(m)
                case .view: if let v = t as? any View.Type { fields(m); todo.append(Self.body(v)) }
                case .modifier: if let v = t as? any ViewModifier.Type { fields(m); todo.append(Self.body(v)) }
                }
            } else if TypeParts.isTuple(m) {
                for p in TypeParts.of(m) where TypeParts.description(unsafeBitCast(p, to: UnsafeRawPointer.self)) != nil { ask(p, view: true) }
            }
            todo.append(contentsOf: TypeParts.of(m))
        }
    }
    private func judge(_ t: Any.Type, _ d: UnsafeRawPointer) -> Kind {
        var k = Kind.plain
        // (One with no body of its own: SwiftUI's own blocks, about which nothing is asked, or his UIKit views, whose fields are.)
        if let v = t as? any View.Type { k = Self.body(v) != Never.self ? .view : TypeParts.isGeneric(d) ? .plain : .leaf }
        else if let v = t as? any ViewModifier.Type { if Self.body(v) != Never.self { k = .modifier } }
        kinds[d] = k
        return k
    }
    // A view's stored properties; those that are DynamicProperties are looked into the same way (a State's box, an
    // Environment's content, a property wrapper of his own).
    private func fields(_ m: UnsafeRawPointer) {
        guard fielded.insert(m).inserted else { return }
        for f in TypeParts.fields(m) where ask(f, view: false) { fields(unsafeBitCast(f, to: UnsafeRawPointer.self)) }
    }
    private var answers: [UnsafeRawPointer: Bool] = [:]
    @discardableResult private func ask(_ t: Any.Type, view: Bool) -> Bool {
        let m = unsafeBitCast(t, to: UnsafeRawPointer.self)
        let key = view ? m + 1 : m
        if let a = answers[key] { return a }
        let a = view ? t is any View.Type : t is any DynamicProperty.Type
        answers[key] = a
        asked.append((t, view))
        return a
    }
    func again() {
        for (i, a) in asked.enumerated() {
            if i % 16 == 0 { giveWay() }
            _ = a.view ? a.type is any View.Type : a.type is any DynamicProperty.Type
        }
    }
    // A finger on the glass has the processor to itself (3 s at most: a hold, a long drag).
    private func giveWay() {
        var n = 0
        while TouchClock.shared.fingers > 0, n < 100 { usleep(30_000); n += 1 }
    }
    private static func body<V: View>(_ v: V.Type) -> Any.Type { V.Body.self }
    private static func body<M: ViewModifier>(_ m: M.Type) -> Any.Type { M.Body.self }

    // Every plain (not generic) struct and enum of the app itself, from the table of types in its own binary.
    static func appTypes() -> [Any.Type] {
        var out: [Any.Type] = []
        for i in 0..<_dyld_image_count() {
            guard let h = _dyld_get_image_header(i), h.pointee.filetype == UInt32(MH_EXECUTE) else { continue }
            let mh = UnsafeRawPointer(h).assumingMemoryBound(to: mach_header_64.self)
            var size: UInt = 0
            guard let p = getsectiondata(mh, "__TEXT", "__swift5_types", &size) else { continue }
            let table = UnsafeRawPointer(p)
            for k in 0..<Int(size) / 4 {
                let at = table + k * 4
                let rel = at.load(as: Int32.self)
                // A type record's two low bits say how it points at the type: 0 is directly (all of the app's own are).
                guard rel & 3 == 0 else { continue }
                let desc = at + Int(rel)
                let flags = desc.load(as: UInt32.self)
                guard flags & 0x80 == 0, [17, 18].contains(flags & 0x1f) else { continue }
                // The type's own accessor function: asked for the finished type (request 0), it returns it.
                let fn = desc + 12
                let off = fn.load(as: Int32.self)
                guard off != 0 else { continue }
                typealias Accessor = @convention(c) (Int) -> UnsafeRawPointer?
                let f = unsafeBitCast(fn + Int(off), to: Accessor.self)
                if let m = f(0) { out.append(unsafeBitCast(m, to: Any.Type.self)) }
            }
        }
        return out
    }
}

// What a type is made of, read from the runtime's own description of it.
enum TypeParts {
    private typealias Count = @convention(c) (UnsafeRawPointer) -> Int
    private typealias Child = @convention(c) (UnsafeRawPointer, Int, UnsafeMutableRawPointer) -> UnsafeRawPointer?
    private static let anywhere = UnsafeMutableRawPointer(bitPattern: -2)   // RTLD_DEFAULT
    private static let countOf: Count? = dlsym(anywhere, "swift_reflectionMirror_recursiveCount").map { unsafeBitCast($0, to: Count.self) }
    private static let childOf: Child? = dlsym(anywhere, "swift_reflectionMirror_recursiveChildMetadata").map { unsafeBitCast($0, to: Child.self) }
    // An address with a signed pointer's upper bits taken off (none are set in an arm64 process; harmless there).
    private static func plain(_ p: UInt) -> UnsafeRawPointer? { UnsafeRawPointer(bitPattern: p & 0x0000_7fff_ffff_ffff) }
    private static let kinds: Set<UInt> = [0, 0x200, 0x201, 0x202, 0x203, 0x300, 0x301, 0x302, 0x303, 0x304, 0x305, 0x306, 0x307]

    // The description a struct or enum shares with every use of the same generic type; nil for anything else.
    static func description(_ m: UnsafeRawPointer) -> UnsafeRawPointer? {
        guard [0x200, 0x201, 0x202].contains(m.load(as: UInt.self)) else { return nil }
        return plain(m.load(fromByteOffset: 8, as: UInt.self))
    }
    static func isGeneric(_ d: UnsafeRawPointer) -> Bool { d.load(as: UInt32.self) & 0x80 != 0 }
    static func isTuple(_ m: UnsafeRawPointer) -> Bool { m.load(as: UInt.self) == 0x301 }
    static func of(_ m: UnsafeRawPointer) -> [Any.Type] {
        switch m.load(as: UInt.self) {
        case 0x200: return fields(m) + parameters(m)
        case 0x201, 0x202: return parameters(m)
        case 0x301:
            // A tuple: how many, its labels, then each element's type and place.
            let n = m.load(fromByteOffset: 8, as: Int.self)
            guard n > 0, n < 256 else { return [] }
            return (0..<n).compactMap { type(m.load(fromByteOffset: 24 + $0 * 16, as: UInt.self)) }
        default: return []
        }
    }
    private static func type(_ raw: UInt) -> Any.Type? {
        guard raw != 0, raw & 7 == 0, let p = plain(raw) else { return nil }
        let k = p.load(as: UInt.self)
        // A kind the runtime has, or a class (its first word is a class pointer).
        guard kinds.contains(k) || k > 0x7ff else { return nil }
        return unsafeBitCast(p, to: Any.Type.self)
    }
    static func fields(_ m: UnsafeRawPointer) -> [Any.Type] {
        guard m.load(as: UInt.self) == 0x200, let countOf, let childOf else { return [] }
        let n = countOf(m)
        guard n > 0, n < 512 else { return [] }
        // Room for the field's name, its freeing function and two flags (more than the runtime writes).
        let out = UnsafeMutableRawPointer.allocate(byteCount: 64, alignment: 16)
        defer { out.deallocate() }
        var r: [Any.Type] = []
        for i in 0..<n {
            out.initializeMemory(as: UInt8.self, repeating: 0, count: 64)
            guard let c = childOf(m, i, out) else { continue }
            let free = out.load(fromByteOffset: 8, as: UInt.self)
            if free != 0 { unsafeBitCast(free, to: (@convention(c) (UnsafePointer<CChar>?) -> Void).self)(out.load(as: UnsafePointer<CChar>?.self)) }
            r.append(unsafeBitCast(c, to: Any.Type.self))
        }
        return r
    }
    // A generic struct's or enum's type parameters: after its two first words, in the order its description gives them.
    private static func parameters(_ m: UnsafeRawPointer) -> [Any.Type] {
        guard let d = plain(m.load(fromByteOffset: 8, as: UInt.self)) else { return [] }
        let flags = d.load(as: UInt32.self)
        guard flags & 0x80 != 0, [17, 18].contains(flags & 0x1f) else { return [] }
        // The description: 28 bytes for a struct or an enum, two offsets, then how many parameters and which are types.
        let g = d + 28 + 8
        let params = Int(g.load(as: UInt16.self)), keys = Int(g.load(fromByteOffset: 4, as: UInt16.self)), more = g.load(fromByteOffset: 6, as: UInt16.self)
        // With parameter packs the words that follow are counts first; those types are reached by their fields instead.
        guard params > 0, params < 64, keys > 0, more & 1 == 0 else { return [] }
        var r: [Any.Type] = [], at = 0
        for i in 0..<params {
            let p = (g + 8 + i).load(as: UInt8.self)
            guard p & 0x80 != 0 else { continue }
            defer { at += 1 }
            guard p & 0x3f == 0, at < keys else { continue }
            if let t = type(m.load(fromByteOffset: 16 + at * 8, as: UInt.self)) { r.append(t) }
        }
        return r
    }
}
