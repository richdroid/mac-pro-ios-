// The build's eyes, for the evening's films only: copied into the app by .github/workflows/tv-evening-1229.yml and never part of
// a build that is installed. Asked through a file, it writes what is on screen, each element with its words and its place, so
// a real finger lands where the words are; and it types, one letter at a time, into the field that has the keyboard.
#if os(iOS)
import SwiftUI
import UIKit

private final class LastTurn: @unchecked Sendable {
    private let lock = NSLock()
    private var at = Date().timeIntervalSince1970
    func set() { lock.lock(); at = Date().timeIntervalSince1970; lock.unlock() }
    func get() -> Double { lock.lock(); defer { lock.unlock() }; return at }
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
        let t = Timer(timeInterval: 0.05, repeats: true) { _ in last.set() }
        RunLoop.main.add(t, forMode: .common)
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
