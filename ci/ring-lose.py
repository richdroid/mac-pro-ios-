# Build 364's app with a hook for the repair's test (ring-1229 only): -cilose takes away iOS's alarms, all but the second
# ring's repeats, before the app plans anything, and the app's own lists still hold them.
p = 'ChumbyApp/Sources/ChumbyPush.swift'; s = open(p).read()
a = "        RingLink.start()\n        ChumbyBackupAlarm.shared.rearm()"
assert s.count(a) == 1; open(p, 'w').write(s.replace(a, "        CILose.now()\n" + a))
p = 'ChumbyApp/Sources/ChumbyBackupAlarm.swift'
open(p, 'a').write("""
enum CILose {
    static func now() {
        #if canImport(AlarmKit) && !targetEnvironment(macCatalyst)
        guard ProcessInfo.processInfo.arguments.contains("-cilose") else { return }
        let all = ((try? AlarmManager.shared.alarms) ?? []).map { a -> (id: UUID, at: Date) in
            if case .fixed(let d)? = a.schedule { return (a.id, d) }
            return (a.id, .distantFuture)
        }.sorted { $0.at < $1.at }
        for (i, a) in all.enumerated() where !(9...13).contains(i) { try? AlarmManager.shared.cancel(id: a.id) }
        #endif
    }
}
""")
