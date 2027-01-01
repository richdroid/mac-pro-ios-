// The build's eyes, for the evening's films only: copied into the app by .github/workflows/tv-evening-1229.yml and never part of
// a build that is installed. Asked through a file, it writes what is on screen, each element with its words and its place, so
// a real finger lands where the words are; and it types, one letter at a time, into the field that has the keyboard.
#if os(iOS)
import SwiftUI
import UIKit

// Every touch as the window gets it, in the hand log: where, and what view is under it. A finger that did nothing was either not
// given to the app, given beside the key, or taken by it and not acted on.
extension UIWindow {
    @objc dynamic func eyes_sendEvent(_ event: UIEvent) {
        if event.type == .touches {
            for t in event.allTouches ?? [] where t.window === self && t.phase != .moved && t.phase != .stationary {
                let p = t.location(in: self), v = t.phase == .began ? hitTest(p, with: nil).map { " on " + String(describing: Swift.type(of: $0)).prefix(60) } ?? " on nothing" : ""
                HandLog.note(String(format: "the window has a finger %@ at %.0f,%.0f, %.2f s old", ["down", "moved", "still", "up", "CANCELLED"][min(4, t.phase.rawValue)], p.x, p.y, ProcessInfo.processInfo.systemUptime - t.timestamp) + v)
            }
        }
        eyes_sendEvent(event)   // the system's own, after the exchange
    }
}
private final class LastTurn: @unchecked Sendable {
    private let lock = NSLock()
    private var at = Date().timeIntervalSince1970
    func set() { lock.lock(); at = Date().timeIntervalSince1970; lock.unlock() }
    func get() -> Double { lock.lock(); defer { lock.unlock() }; return at }
}
// Where a thread stands, read from inside the app: the calls it is in, innermost first. While it is held nothing here may ask for
// memory (it may be holding the lock on it), so the addresses go into room set aside before.
enum Stand {
    static let deep = 90
    static func calls(_ t: thread_t, into room: UnsafeMutablePointer<UInt>) -> Int {
        guard thread_suspend(t) == KERN_SUCCESS else { return 0 }
        defer { thread_resume(t) }
        var n = 0, fp: UInt = 0
        #if arch(arm64)
        var s = arm_thread_state64_t(), c = mach_msg_type_number_t(MemoryLayout<arm_thread_state64_t>.size / 4)
        let ok = withUnsafeMutablePointer(to: &s) { $0.withMemoryRebound(to: natural_t.self, capacity: Int(c)) { thread_get_state(t, thread_state_flavor_t(ARM_THREAD_STATE64), $0, &c) } }
        guard ok == KERN_SUCCESS else { return 0 }
        room[0] = UInt(s.__pc); room[1] = UInt(s.__lr); n = 2; fp = UInt(s.__fp)
        #else
        var s = x86_thread_state64_t(), c = mach_msg_type_number_t(MemoryLayout<x86_thread_state64_t>.size / 4)
        let ok = withUnsafeMutablePointer(to: &s) { $0.withMemoryRebound(to: natural_t.self, capacity: Int(c)) { thread_get_state(t, thread_state_flavor_t(x86_THREAD_STATE64), $0, &c) } }
        guard ok == KERN_SUCCESS else { return 0 }
        room[0] = UInt(s.__rip); n = 1; fp = UInt(s.__rbp)
        #endif
        var pair: (UInt, UInt) = (0, 0)
        while n < deep, fp != 0 {
            var got: vm_size_t = 0
            guard withUnsafeMutablePointer(to: &pair, { vm_read_overwrite(mach_task_self_, vm_address_t(fp), 16, vm_address_t(UInt(bitPattern: $0)), &got) }) == KERN_SUCCESS, pair.1 != 0 else { break }
            room[n] = pair.1 & 0x7fffffffffff; n += 1
            guard pair.0 > fp else { break }
            fp = pair.0
        }
        return n
    }
    static func names(_ room: UnsafeMutablePointer<UInt>, _ n: Int) -> String {
        (0..<n).map { i in
            var d = Dl_info()
            guard dladdr(UnsafeRawPointer(bitPattern: room[i]), &d) != 0 else { return "  ?" }
            return "  " + (d.dli_fname.map { (String(cString: $0) as NSString).lastPathComponent } ?? "?") + " " + (d.dli_sname.map { String(cString: $0) } ?? "?")
        }.joined(separator: "\n")
    }
}
@MainActor enum Eyes {
    private static var dir: URL { FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0] }
    // "-eyesWipe YES": everything the app has saved goes, and the app with it, so each film starts from a phone that has just
    // been given it. One film's ticks stood in the next one's list.
    private static func wipe() {
        let fm = FileManager.default
        for d in [FileManager.SearchPathDirectory.cachesDirectory, .applicationSupportDirectory, .documentDirectory] {
            for u in fm.urls(for: d, in: .userDomainMask) { for f in (try? fm.contentsOfDirectory(at: u, includingPropertiesForKeys: nil)) ?? [] { try? fm.removeItem(at: f) } }
        }
        if let id = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: id); UserDefaults.standard.synchronize() }
        try? Data("wiped".utf8).write(to: dir.appendingPathComponent("eyes-wiped.txt"))
        _exit(0)
    }
    // "-beat YES": a line every half second from a thread of its own, so a stall of the app is told from a stall of the
    // machine: the clock, how long ago the main thread last had a turn, and the processor time used so far by the main
    // thread and by all of them (a main thread that spins uses it, one that waits doesn't).
    private static func beat() {
        let url = dir.appendingPathComponent("beat.txt")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        guard let out = try? FileHandle(forWritingTo: url) else { return }
        let main = pthread_mach_thread_np(pthread_self()), last = LastTurn()
        // When the process began, by the system's own book; then every spell of 0.1 s or more between two turns of the main thread.
        var kp = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride, mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        sysctl(&mib, 4, &kp, &size, nil, 0)
        let began = kp.kp_proc.p_un.__p_starttime
        out.write(Data(String(format: "began %.2f, here %.2f\n", Double(began.tv_sec) + Double(began.tv_usec) / 1e6, Date().timeIntervalSince1970).utf8))
        let t = Timer(timeInterval: 0.05, repeats: true) { _ in
            let now = Date().timeIntervalSince1970, was = last.get()
            if now - was >= 0.1 { out.write(Data(String(format: "stood %.2f for %.2f\n", was, now - was).utf8)) }
            last.set()
        }
        RunLoop.main.add(t, forMode: .common)
        // A main thread with no turn for 0.3 s: where it stands, then and every 0.3 s until it has one, in stacks.txt.
        let to = dir.appendingPathComponent("stacks.txt")
        FileManager.default.createFile(atPath: to.path, contents: nil)
        if let stacks = try? FileHandle(forWritingTo: to) {
            let watch = Thread {
                let room = UnsafeMutablePointer<UInt>.allocate(capacity: Stand.deep)
                while true {
                    let late = Date().timeIntervalSince1970 - last.get()
                    if late > 0.3 {
                        let now = Date().timeIntervalSince1970, n = Stand.calls(main, into: room)
                        stacks.write(Data((String(format: "== %.2f main without a turn for %.2f s\n", now, late) + Stand.names(room, n) + "\n").utf8))
                    }
                    Thread.sleep(forTimeInterval: late > 0.3 ? 0.3 : 0.05)
                }
            }
            watch.qualityOfService = .userInteractive; watch.start()
        }
        Thread.detachNewThread {
            while true {
                let now = Date().timeIntervalSince1970
                var info = thread_basic_info(), n = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<integer_t>.size), all = rusage()
                _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { thread_info(main, thread_flavor_t(THREAD_BASIC_INFO), $0, &n) } }
                getrusage(RUSAGE_SELF, &all)
                let mine = Double(info.user_time.seconds + info.system_time.seconds) + Double(info.user_time.microseconds + info.system_time.microseconds) / 1e6
                let whole = Double(all.ru_utime.tv_sec + all.ru_stime.tv_sec) + Double(all.ru_utime.tv_usec + all.ru_stime.tv_usec) / 1e6
                out.write(Data(String(format: "%.2f main %.2f s ago, used %.2f of %.2f\n", now, now - last.get(), mine, whole).utf8))
                Thread.sleep(forTimeInterval: 0.5)
            }
        }
    }
    static func start() {
        if UserDefaults.standard.bool(forKey: "eyesWipe") { wipe() }
        if UserDefaults.standard.bool(forKey: "beat") { beat() }
        if HandLog.on, let a = class_getInstanceMethod(UIWindow.self, #selector(UIWindow.sendEvent(_:))), let b = class_getInstanceMethod(UIWindow.self, #selector(UIWindow.eyes_sendEvent(_:))) { method_exchangeImplementations(a, b) }
        // As UI tests switch it on: without it SwiftUI keeps no tree of its elements.
        let root = ProcessInfo.processInfo.environment["IPHONE_SIMULATOR_ROOT"] ?? ""
        if let lib = dlopen(root + "/usr/lib/libAccessibility.dylib", RTLD_NOW), let f = dlsym(lib, "_AXSSetAutomationEnabled") {
            unsafeBitCast(f, to: (@convention(c) (Int32) -> Void).self)(1)
        }
        let ask = dir.appendingPathComponent("eyes-ask.txt")
        try? FileManager.default.removeItem(at: ask)
        Task { @MainActor in
            while true {
                try? await Task.sleep(nanoseconds: 50_000_000)
                let what = await Task.detached { () -> String? in
                    guard let s = try? String(contentsOf: ask, encoding: .utf8), s.hasSuffix("\n") else { return nil }
                    try? FileManager.default.removeItem(at: ask); return s.trimmingCharacters(in: .newlines)
                }.value
                guard let what else { continue }
                let parts = what.split(separator: " ", maxSplits: 1).map(String.init)
                if parts.count == 2, parts[1].hasPrefix("type ") { await type(String(parts[1].dropFirst(5))) }
                try? look().write(to: dir.appendingPathComponent("eyes-\(parts[0]).txt"), atomically: true, encoding: .utf8)
            }
        }
    }
    static func type(_ s: String) async {
        for c in s {
            (windows.lazy.compactMap { first($0) }.first as? UIKeyInput)?.insertText(String(c))
            try? await Task.sleep(nanoseconds: 140_000_000)
        }
    }
    private static func first(_ v: UIView) -> UIView? { v.isFirstResponder ? v : v.subviews.lazy.compactMap { first($0) }.first }
    private static var windows: [UIWindow] { UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.windows }.flatMap { $0 }.filter { !$0.isHidden } }
    static func look() -> String {
        guard let key = windows.first(where: \.isKeyWindow) ?? windows.first else { return "" }
        let screen = key.bounds
        var out = [String(format: "#window\t\t%.0f\t%.0f\t0\t0", screen.width, screen.height)], seen = Set<ObjectIdentifier>()
        func say(_ o: NSObject) {
            let label = (o.accessibilityLabel ?? "").replacingOccurrences(of: "\n", with: " "), value = (o.accessibilityValue ?? "").replacingOccurrences(of: "\n", with: " ")
            let f = o.accessibilityFrame
            guard !(label + value).isEmpty, f.width > 0, f.height > 0, f.intersects(screen) else { return }
            out.append(String(format: "%@\t%@\t%.4f\t%.4f\t%.4f\t%.4f\t%@", label, value, f.midX / screen.width, f.midY / screen.height, f.width / screen.width, f.height / screen.height, o.accessibilityTraits.contains(.notEnabled) ? "off" : ""))
        }
        func walk(_ o: NSObject, _ depth: Int) {
            guard depth < 90, seen.insert(ObjectIdentifier(o)).inserted, !o.accessibilityElementsHidden else { return }
            if let v = o as? UIView, v.isHidden || v.alpha < 0.02 { return }
            if o.isAccessibilityElement { say(o); return }
            if let kids = o.accessibilityElements, !kids.isEmpty { for k in kids { if let k = k as? NSObject { walk(k, depth + 1) } }; if !(o is UIView) { return } }
            else {
                let n = o.accessibilityElementCount()
                if n != NSNotFound, n > 0, n < 2000 { for i in 0..<n { if let k = o.accessibilityElement(at: i) as? NSObject { walk(k, depth + 1) } } }
            }
            (o as? UIView)?.subviews.forEach { walk($0, depth + 1) }
        }
        windows.forEach { walk($0, 0) }
        return out.joined(separator: "\n") + "\n"
    }
}
#endif
