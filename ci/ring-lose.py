# An app with a hook for the repair's test (test runs only, never the build delivered): -cilose takes away iOS's alarms, all but
# the second ring's repeats, before the app plans anything, and the app's own lists still hold them; a file ci-lose in its
# Documents does the same while it runs. With a file ci-refuse there, iOS's own refusal of a new alarm is acted.
p = 'ChumbyApp/Sources/ChumbyPush.swift'; s = open(p).read()
a = "        RingLink.start()\n        ChumbyBackupAlarm.shared.rearm()"
assert s.count(a) == 1; open(p, 'w').write(s.replace(a, "        CILose.now(); CILose.listen()\n" + a))
p = 'ChumbyApp/Sources/ChumbyBackupAlarm.swift'
s = open(p).read(); b = "    static func schedule(_ e: BackupPlan.Entry) async throws {\n        let title"
assert s.count(b) == 1
open(p, 'w').write(s.replace(b, """    static func schedule(_ e: BackupPlan.Entry) async throws {
        if FileManager.default.fileExists(atPath: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("ci-refuse").path) { throw CocoaError(.featureUnsupported) }
        let title"""))
open(p, 'a').write("""
@MainActor enum CILose {
    // A push put by the test in the app's Documents is handed to the app's own handler, as iOS would, also with the app in the
    // background (kept running there for as long as iOS allows, as a push keeps it). For where the simulator won't deliver one.
    static func listen() {
        #if canImport(UIKit)
        let u = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("ci-push.json")
        var held = UIBackgroundTaskIdentifier.invalid
        _ = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { held = UIApplication.shared.beginBackgroundTask { UIApplication.shared.endBackgroundTask(held) } }
        }
        Task { @MainActor in
            while true {
                try? await Task.sleep(nanoseconds: 500_000_000)
                let gone = u.deletingLastPathComponent().appendingPathComponent("ci-lose")
                if FileManager.default.fileExists(atPath: gone.path) {
                    try? FileManager.default.removeItem(at: gone); lose()
                    await ChumbyRingCard.diag(["from": "test", "press": "alarms taken away", "outcome": UIApplication.shared.applicationState == .background ? "in the background" : "in front", "ms": 0])
                }
                guard let d = try? Data(contentsOf: u), let j = try? JSONSerialization.jsonObject(with: d) as? [AnyHashable: Any] else { continue }
                try? FileManager.default.removeItem(at: u)
                let where_ = UIApplication.shared.applicationState == .background ? "in the background" : "in front"
                await ChumbyRingCard.diag(["from": "test", "press": "push handed over", "outcome": where_, "ms": 0])
                _ = await ChumbyPushDelegate().application(UIApplication.shared, didReceiveRemoteNotification: j)
                await ChumbyRingCard.diag(["from": "test", "press": "push", "outcome": "done", "ms": 0])
            }
        }
        #endif
    }
    static func now() { if ProcessInfo.processInfo.arguments.contains("-cilose") { lose() } }
    static func lose() {
        #if canImport(AlarmKit) && !targetEnvironment(macCatalyst)
        let all = ((try? AlarmManager.shared.alarms) ?? []).map { a -> (id: UUID, at: Date) in
            if case .fixed(let d)? = a.schedule { return (a.id, d) }
            return (a.id, .distantFuture)
        }.sorted { $0.at < $1.at }
        for (i, a) in all.enumerated() where !(9...13).contains(i) { try? AlarmManager.shared.cancel(id: a.id) }
        #endif
    }
}
""")
