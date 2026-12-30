import Foundation
import Darwin
import MachO
#if canImport(UIKit)
import QuartzCore

// For the build's films only (-hitchLog YES, never on the phone): what the main thread was doing when it missed frames,
// so a hitch is named from its stack rather than guessed (Time Profiler's exports timed out on the runner, profile run 1).
// A watchdog thread watches the display link's heartbeat; once the main thread is more than 25 ms late it samples the
// main thread's stack every 2 ms until the heartbeat returns (names are worked out later, off this thread). While the main thread is suspended nothing is
// allocated (the samples go into a buffer made up front): a lock the main thread holds would never be released.
// Caches/stalls.txt gets each stall over 40 ms: its start (seconds on the hitch log's clock), length, and every sample's
// frames, app frames as image+offset for atos (ci/lfm-stall-stacks.py), the rest as library`symbol.
// The calling thread's own CPU time so far (user + system, ms), for the hitch log's "moves at" and fold lines: run 178's
// tap-to-motion grew 471 -> 755 -> 649 ms over runs 175/176/178 while the same 176 build measured 374 ms on probe 177, so
// a wall time alone can't tell more work from a busier runner. Beside each wall time the main thread's CPU over the same
// span: equal CPU and a longer wall is the runner (or a wait on the render server); more CPU is more work.
enum ThreadCPU {
    static func ms() -> Double {
        var info = thread_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { thread_info(pthread_mach_thread_np(pthread_self()), thread_flavor_t(THREAD_BASIC_INFO), $0, &count) }
        }
        guard kr == KERN_SUCCESS else { return 0 }
        return Double(info.user_time.seconds + info.system_time.seconds) * 1000 + Double(info.user_time.microseconds + info.system_time.microseconds) / 1000
    }
}

// The host's CPU ticks (the runner's own, as the simulator runs on it), for the films' runner load beside each tap (run 179
// review #33b): a starved runner shows little idle and a large wall-minus-cpu gap; real work in the app shows neither.
enum HostLoad {
    static func ticks() -> (idle: Double, total: Double) {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count) }
        }
        guard kr == KERN_SUCCESS else { return (0, 0) }
        let t = info.cpu_ticks
        let idle = Double(t.2)
        return (idle, Double(t.0) + Double(t.1) + idle + Double(t.3))
    }
    // Idle % of the host between two readings ("-" if unreadable).
    static func idle(since a: (idle: Double, total: Double)) -> String {
        let b = ticks()
        let dt = b.total - a.total
        return dt > 0 ? String(format: "%.0f%%", (b.idle - a.idle) / dt * 100) : "-"
    }
}

final class StallSampler: @unchecked Sendable {
    static let shared = StallSampler()
    // Written by the display link on the main thread every frame; read by the watchdog. A plain double: a torn read
    // only shortens or lengthens one wait.
    nonisolated(unsafe) static var beat: CFTimeInterval = 0
    nonisolated(unsafe) static var origin: CFTimeInterval = 0
    // Sampling only while armed: always in the build's films (HitchLog), only inside a touch's episode on the phone
    // (MotionProbe, whose display link runs only then: with no heartbeat between episodes it would read as one stall).
    nonisolated(unsafe) static var armed = false
    nonisolated(unsafe) static var always = false
    // When the last stall ended (the sampling thread writes it, the namer reads it): names wait until the main thread has
    // been on time for half a second.
    nonisolated(unsafe) static var lastStall: CFTimeInterval = 0
    private var main: thread_act_t = 0
    private let depth = 48
    private let capacity = 600_000
    private let buf: UnsafeMutablePointer<UInt64>
    private var used = 0
    private var started = false
    private init() { buf = .allocate(capacity: 600_000) }

    // Called on the main thread.
    func start() {
        guard !started else { return }
        started = true
        main = mach_thread_self()
        StallSampler.beat = CACurrentMediaTime()
        let t = Thread { [self] in run() }
        t.qualityOfService = .userInteractive
        t.start()
    }

    private func run() {
        while true {
            usleep(2_000)
            let now = CACurrentMediaTime()
            guard StallSampler.armed, StallSampler.beat > 0, now - StallSampler.beat > 0.025 else { continue }
            // A stall: sampled until the heartbeat moves again.
            let began = StallSampler.beat
            let from = used
            var n = 0
            while StallSampler.beat == began, StallSampler.armed, used + depth + 2 < capacity {
                sample(); n += 1
                // Every 2 ms (was 1): each sample suspends the main thread for its stack walk (up to 48 reads), and at
                // 1 ms that took a measurable share of the very stalls being sampled (probe 170: 340 ms of sampling).
                usleep(2_000)
                if CACurrentMediaTime() - began > 8 { break }
            }
            let ms = (CACurrentMediaTime() - began) * 1000
            StallSampler.lastStall = CACurrentMediaTime()
            if ms >= 40, n > 0, StallSampler.armed { write(from: from, to: used, start: began - StallSampler.origin, ms: ms, at: began) }
            else { used = from }
        }
    }

    // One sample: the main thread suspended, its registers read, its frame-pointer chain walked into the buffer.
    private func sample() {
        guard thread_suspend(main) == KERN_SUCCESS else { return }
        let at = used
        buf[at] = UInt64(CACurrentMediaTime() * 1_000_000)
        var k = 0
        var pc: UInt64 = 0, fp: UInt64 = 0, lr: UInt64 = 0
        #if arch(arm64)
        var st = arm_thread_state64_t()
        var count = mach_msg_type_number_t(MemoryLayout<arm_thread_state64_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &st) { p in p.withMemoryRebound(to: natural_t.self, capacity: Int(count)) { thread_get_state(main, ARM_THREAD_STATE64, $0, &count) } }
        if kr == KERN_SUCCESS { pc = st.__pc; fp = st.__fp; lr = st.__lr }
        #elseif arch(x86_64)
        var st = x86_thread_state64_t()
        var count = mach_msg_type_number_t(MemoryLayout<x86_thread_state64_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &st) { p in p.withMemoryRebound(to: natural_t.self, capacity: Int(count)) { thread_get_state(main, x86_THREAD_STATE64, $0, &count) } }
        if kr == KERN_SUCCESS { pc = st.__rip; fp = st.__rbp }
        #endif
        let mask: UInt64 = 0x0000_FFFF_FFFF_FFFF
        if pc != 0 { buf[at + 2 + k] = pc & mask; k += 1 }
        if lr != 0 { buf[at + 2 + k] = lr & mask; k += 1 }
        var frame = (UInt64(0), UInt64(0))
        while fp != 0, k < depth {
            var got: vm_size_t = 0
            let r = withUnsafeMutableBytes(of: &frame) { b in
                vm_read_overwrite(mach_task_self_, vm_address_t(fp), vm_size_t(16), vm_address_t(UInt(bitPattern: b.baseAddress!)), &got)
            }
            guard r == KERN_SUCCESS, got == 16 else { break }
            let next = frame.0, ret = frame.1 & mask
            if ret == 0 { break }
            buf[at + 2 + k] = ret; k += 1
            guard next > fp else { break }
            fp = next
        }
        thread_resume(main)
        buf[at + 1] = UInt64(k)
        used = at + 2 + k
    }

    // Each frame named: the app's own as image+offset (atos names them on the runner), the system's by dladdr.
    // Off the sampling thread, on a utility queue, never while a stall is running, a few names at a time (probe run 170's
    // all-thread profile of posture-home: write's dladdr took 411 ms inside the 3.5 s fold stall at userInteractive, and
    // in the half second it ran hardest the main thread ran 1 ms: dladdr holds dyld's loader lock, which the main
    // thread's library load at the scene change needs. The rig's own sampler was lengthening the stall it measured).
    // Background, and only after half a second without a stall (run 178, prof-walk-hub-open: the namer took 860 ms of CPU
    // in the two seconds after the open-flat tap, 148-175 ms of every 250, dladdr 510 of it, beside the main thread
    // building the page on a runner of few cores: the rig lengthened the very stalls it names, and the films' tap times).
    private let namer = DispatchQueue(label: "rotation.stalls.namer", qos: .background)
    private var names: [UInt64: String] = [:]
    // The loaded images' __TEXT ranges, read once from their headers: a frame's image and offset found without dladdr, whose
    // symbol search (NListSymbolTable::findClosestDefinedSymbol over the simulator's unshared libraries) burned 60-96 ms of
    // every 250 ms for the first 6 s after launch, holding dyld's lock the main thread's library loads wait on (run 172
    // review, prof-posture-home: dladdr 1,304 ms). Only the four frames nearest the leaf still get a symbol by dladdr.
    private struct Img { let lo: UInt64; let hi: UInt64; let name: String; let app: Bool }
    private var imgs: [Img] = []
    private func loadImages() { imgs = readImages() }
    private func readImages() -> [Img] {
        var out: [Img] = []
        for i in 0..<_dyld_image_count() {
            guard let h = _dyld_get_image_header(i), let c = _dyld_get_image_name(i) else { continue }
            let path = String(cString: c)
            let slide = UInt64(bitPattern: Int64(_dyld_get_image_vmaddr_slide(i)))
            var p = UnsafeRawPointer(h).advanced(by: MemoryLayout<mach_header_64>.size)
            for _ in 0..<h.pointee.ncmds {
                let lc = p.assumingMemoryBound(to: load_command.self).pointee
                if lc.cmd == UInt32(LC_SEGMENT_64) {
                    let seg = p.assumingMemoryBound(to: segment_command_64.self).pointee
                    let segname = withUnsafeBytes(of: seg.segname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
                    if segname == "__TEXT" {
                        let lo = seg.vmaddr &+ slide
                        out.append(Img(lo: lo, hi: lo &+ seg.vmsize, name: (path as NSString).lastPathComponent,
                                       app: path.contains(".app/") && !path.contains("/Frameworks/")))
                        break
                    }
                }
                p = p.advanced(by: Int(lc.cmdsize))
            }
        }
        return out.sorted { $0.lo < $1.lo }
    }
    private func image(_ a: UInt64) -> Img? { Self.image(a, in: imgs) }
    private static func image(_ a: UInt64, in imgs: [Img]) -> Img? {
        var lo = 0, hi = imgs.count - 1
        while lo <= hi {
            let m = (lo + hi) / 2
            if a < imgs[m].lo { hi = m - 1 } else if a >= imgs[m].hi { lo = m + 1 } else { return imgs[m] }
        }
        return nil
    }
    private func name(_ a: UInt64, symbol: Bool) -> String {
        if let n = names[a] { return n }
        if imgs.isEmpty { loadImages() }
        if let img = image(a), img.app || !symbol {
            // The app's frames for atos on the runner; the system's deeper frames as image+offset (the Time Profiler names them).
            let n = String(format: "@%@+0x%llx", img.name, a - img.lo)
            if img.app { names[a] = n; return n }
            return img.name + "`+" + String(format: "0x%llx", a - img.lo)
        }
        var info = Dl_info()
        var out = String(format: "0x%llx", a)
        if dladdr(UnsafeRawPointer(bitPattern: UInt(a)), &info) != 0, let f = info.dli_fname {
            let path = String(cString: f)
            let lib = (path as NSString).lastPathComponent
            if path.contains(".app/") && !path.contains("/Frameworks/") {
                out = String(format: "@%@+0x%llx", lib, a - UInt64(UInt(bitPattern: info.dli_fbase)))
            } else if let s = info.dli_sname {
                out = lib + "`" + String(cString: s)
            } else { out = lib + "`?" }
        }
        names[a] = out
        return out
    }
    // Waits (on the namer queue) until the main thread's heartbeat is fresh, i.e. no stall is running now.
    private func quiet() {
        var n = 0
        while StallSampler.armed, n < 400 {
            let now = CACurrentMediaTime()
            if now - StallSampler.beat <= 0.02, now - StallSampler.lastStall > 0.5 { break }
            usleep(5_000); n += 1
        }
    }
    private func named(_ stack: [UInt64], _ count: inout Int) -> [String] {
        stack.enumerated().map { i, a in
            if names[a] == nil, i < 4 {
                count += 1
                // A breath every 16 new names, and none while the main thread is late.
                if count % 16 == 0 { usleep(1_000); quiet() }
            }
            return name(a, symbol: i < 4)
        }
    }

    // After a long drag (films only): its stalls are written out at once, by their images and offsets alone (the app's own
    // frames are named on the runner by atos, as ever; no symbol is looked up here). The namer runs at background priority and
    // looks symbols up with dladdr, slow on the simulator's unshared libraries, so that it never lengthens the stall it
    // names; on a runner with no idle time the launch's own stall can then take it longer than the film lasts. Run 217 has a
    // stall file for 14 of its 63 folded films and none for either drag from the edge, whose every second missed 8 to 27
    // frames. What is written here the namer passes over.
    private let keepLock = NSLock()
    private var recent: [(at: CFTimeInterval, start: Double, ms: Double, raw: [[UInt64]])] = []
    private var written = Set<UInt64>()
    private let dragQueue = DispatchQueue(label: "rotation.stalls.drag", qos: .utility)
    private var dragImgs: [Img] = []
    private static func key(_ at: CFTimeInterval) -> UInt64 { UInt64(max(0, at) * 1_000_000) }
    private static let fileLock = NSLock()
    private static func append(_ lines: [String]) {
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("stalls.txt")
        let data = Data((lines.joined(separator: "\n") + "\n").utf8)
        fileLock.lock(); defer { fileLock.unlock() }
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(data); try? h.close() }
        else { try? data.write(to: url) }
    }
    // -nameStacks YES (a run that films only what is named, [just ...]): the system's own methods by name, which atos cannot
    // tell from an offset (the simulator's libraries are one file without their private symbols). Every method of these images
    // by its address, made once on the queue that writes the stalls; a frame is the last one that begins before it.
    private static let naming = UserDefaults.standard.bool(forKey: "nameStacks")
    private static let methods: [(at: UInt64, name: String)] = {
        var out: [(UInt64, String)] = []
        for i in 0..<_dyld_image_count() {
            guard let c = _dyld_get_image_name(i) else { continue }
            let path = String(cString: c)
            guard ["UIKitCore", "SwiftUI", "SwiftUICore", "QuartzCore", "UIFoundation"].contains((path as NSString).lastPathComponent) else { continue }
            var n: UInt32 = 0
            guard let names = objc_copyClassNamesForImage(c, &n) else { continue }
            for k in 0..<Int(n) {
                guard let cls = objc_getClass(names[k]) as? AnyClass else { continue }
                for (of, sign) in [(cls as AnyClass?, "-"), (object_getClass(cls), "+")] {
                    var m: UInt32 = 0
                    guard let of, let list = class_copyMethodList(of, &m) else { continue }
                    for j in 0..<Int(m) { out.append((UInt64(UInt(bitPattern: method_getImplementation(list[j]))) & 0x0000_FFFF_FFFF_FFFF, "\(sign)[\(String(cString: names[k])) \(NSStringFromSelector(method_getName(list[j])))]")) }
                    free(list)
                }
            }
            free(names)
        }
        return out.sorted { $0.0 < $1.0 }.map { (at: $0.0, name: $0.1) }
    }()
    private static func method(_ a: UInt64, _ image: String) -> String? {
        guard naming else { return nil }
        var best: (at: UInt64, name: String)?
        var lo = 0, hi = methods.count
        while lo < hi { let m = (lo + hi) / 2; if methods[m].at <= a { lo = m + 1 } else { hi = m } }
        if lo > 0, a - methods[lo - 1].at < 0x3000 { best = methods[lo - 1] }
        var info = Dl_info()
        if dladdr(UnsafeRawPointer(bitPattern: UInt(a)), &info) != 0, let s = info.dli_sname, let at = info.dli_saddr {
            let v = UInt64(UInt(bitPattern: at)), n = String(cString: s)
            let before = best?.at ?? 0, near = a >= v && (a &- v) < 0x3000
            if n != "<redacted>", near, v > before { best = (v, n) }
        }
        return best?.name
    }
    // `since`: when the finger came down (the touch's own stamp, the display link's clock).
    func flush(since t: CFTimeInterval) {
        guard StallSampler.always else { return }
        dragQueue.async { [self] in
            keepLock.lock()
            let mine = recent.filter { $0.at >= t - 0.05 }
            for m in mine { written.insert(Self.key(m.at)) }
            recent.removeAll { $0.at >= t - 0.05 }
            keepLock.unlock()
            guard !mine.isEmpty else { return }
            if dragImgs.isEmpty { dragImgs = readImages() }
            var lines: [String] = []
            for m in mine {
                lines.append(String(format: "stall t %.2f ms %.0f", m.start, m.ms))
                for st in m.raw {
                    lines.append("  " + st.map { a -> String in
                        guard let img = Self.image(a, in: dragImgs) else { return String(format: "0x%llx", a) }
                        if img.app { return String(format: "@%@+0x%llx", img.name, a - img.lo) }
                        return Self.method(a, img.name).map { img.name + "`" + $0 } ?? img.name + "`+" + String(format: "0x%llx", a - img.lo)
                    }.joined(separator: " | "))
                }
            }
            Self.append(lines)
        }
    }

    // Called on the sampling thread: the stall's raw addresses copied out, the buffer free again at once, and the naming
    // and writing done by the namer.
    private func write(from: Int, to: Int, start: Double, ms: Double, at: CFTimeInterval) {
        var raw: [[UInt64]] = []
        var i = from
        while i < to {
            let k = Int(buf[i + 1])
            raw.append(Array(UnsafeBufferPointer(start: UnsafePointer(buf + i + 2), count: k)))
            i += 2 + k
        }
        used = from
        guard !raw.isEmpty else { return }
        let always = StallSampler.always
        if always {
            // Kept raw for a while, for flush(): the last 30 s, 600 stalls at most.
            keepLock.lock()
            recent.append((at, start, ms, raw))
            recent.removeAll { $0.at < at - 30 }
            if recent.count > 600 { recent.removeFirst(recent.count - 600) }
            keepLock.unlock()
        }
        namer.async { [self] in
            if always {
                keepLock.lock(); let done = written.contains(Self.key(at)); keepLock.unlock()
                if done { return }
            }
            quiet()
            var count = 0
            // On the phone: only the stall's middle sample is kept (with the episode it fell in), so only it is named.
            if !always {
                #if canImport(UIKit)
                MotionProbe.stall(ms, at: at, frames: named(raw[raw.count / 2], &count))
                #endif
                return
            }
            var lines = [String(format: "stall t %.2f ms %.0f", start, ms)]
            for st in raw { lines.append("  " + named(st, &count).joined(separator: " | ")) }
            Self.append(lines)
        }
    }
}
#endif
