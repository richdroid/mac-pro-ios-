// The Mac's status read by Sources/API.swift, with rows and fields a real Mac can send wrong: an app on the phone with no
// version, a package whose build is a number, an alert with a field missing, a peer with no name, a null in a list.
// Each used to take its whole list, or the whole status, with it.
//   swiftc -swift-version 5 -parse-as-library Shared/Phrases.swift Sources/MacReach.swift Sources/MacReply.swift Sources/API.swift ci/status-read-tests.swift -o /tmp/status-read-tests && /tmp/status-read-tests
import Foundation

// What API.swift names from other files and these checks never touch.
struct TrendPoint: Decodable {}
struct BuildNotes: Decodable {}
struct IPAAnswer: Decodable {}
struct MacProcess: Decodable { let pid = 0, start = 0.0; private enum K: CodingKey {}; init(from d: Decoder) throws {} }
struct ProcessReport: Decodable {}

var n = 0, bad = 0
func check(_ what: String, _ ok: Bool) { n += 1; if !ok { bad += 1 }; print(ok ? "  ok   \(what)" : "  FAIL \(what)") }

let whole = #"""
{"model":"Mac Pro","macos":"26.7.2","uptime":100,"cpu":{"total":5,"per":[5]},"mem":{"used":1,"total":2},"disk":{"total":3,"used":1,"free":2},
 "net":{"iface":"en0","kind":"Ethernet","ip":"10.0.0.2","rxRate":0,"txRate":0},"hist":{"cpu":[],"mem":[],"rx":[],"tx":[]},
 "apps":APPS,"tailscale":TAILSCALE,"claude":CLAUDE,"alerts":ALERTS,"iosApps":IOS,"procs":PROCS}
"""#
func status(apps: String = "[]", tailscale: String = #"{"state":"Running","peers":[]}"#,
            claude: String = #"{"remoteControl":true,"desktop":false,"version":"2","keepAlive":true,"sessions":[]}"#,
            alerts: String = "[]", ios: String = "null", procs: String = "[]") -> Status? {
    let j = whole.replacingOccurrences(of: "APPS", with: apps).replacingOccurrences(of: "TAILSCALE", with: tailscale).replacingOccurrences(of: "CLAUDE", with: claude)
        .replacingOccurrences(of: "ALERTS", with: alerts).replacingOccurrences(of: "IOS", with: ios).replacingOccurrences(of: "PROCS", with: procs)
    do { return try JSONDecoder().decode(Status.self, from: Data(j.utf8)) } catch { print("    \(error)"); return nil }
}
func ios(_ rows: String, rest: String = #""reachable":false,"via":"","checkedAt":1,"seeding":"","#) -> String { "{\(rest)\"apps\":\(rows)}" }
let good = #"{"file":"Lantern.ipa","name":"Lantern","version":"2.1","build":"25","phoneBuild":"24","installedAt":1,"expires":2,"state":"waiting","message":"","own":true,"ota":"itms-services://x","sign":{"state":"ready"}}"#

@main struct Main {
    static func main() {
        check("a plain status is read", status() != nil)

        // The apps: one odd row never takes the others.
        var s = status(ios: ios("[\(good)]"))
        check("a whole app row is read as before", s?.iosApps?.apps.first.map { $0.name == "Lantern" && $0.build == "25" && $0.phoneBuild == "24" && $0.state == "waiting" && $0.own && $0.ota == "itms-services://x" && $0.sign?.state == "ready" } == true)
        s = status(ios: ios(#"[\#(good),{"file":"","name":"Odd","build":"7","phoneBuild":"7","installedAt":0,"expires":0,"state":"external","message":"","own":false}]"#))
        check("an app on the phone with no version keeps its row and the others", s?.iosApps?.apps.map(\.name) == ["Lantern", "Odd"])
        check("  and stays one the Mac has no package for", s?.iosApps?.apps.last.map { !$0.own && $0.state == "external" && $0.version.isEmpty } == true)
        s = status(ios: ios(#"[{"file":"Kite.ipa","name":"Kite","version":3.2,"build":160,"phoneBuild":159,"installedAt":1,"expires":2,"state":"update","message":"","own":true},\#(good)]"#))
        check("a build written as a number is read as that number", s?.iosApps?.apps.first.map { $0.build == "160" && $0.phoneBuild == "159" && $0.version == "3.2" } == true)
        check("  and the row after it stands", s?.iosApps?.apps.count == 2)
        s = status(ios: ios(#"[null,7,"x",{"version":"1"},\#(good)]"#))
        check("nulls, numbers, words and a row with no file or name are left out", s?.iosApps?.apps.map(\.name) == ["Lantern"])
        s = status(ios: ios(#"[{"file":"Pebble.ipa","own":true}]"#))
        check("a row with only its file is named by it, with nothing offered", s?.iosApps?.apps.first.map { $0.name == "Pebble" && $0.state.isEmpty && $0.build.isEmpty && ($0.ota ?? "").isEmpty } == true)
        s = status(ios: ios("[\(good)]", rest: ""))
        check("the list without the phone's own facts is still the list", s?.iosApps.map { $0.apps.count == 1 && !$0.reachable && $0.seeding.isEmpty } == true)
        s = status(ios: #"{"reachable":true}"#)
        check("no list at all is no reading of the apps", s != nil && s?.iosApps == nil)

        // Alerts: one that can't be read never hides the others.
        s = status(alerts: #"[{"id":"disk","level":"warn","kind":"disk","title":"Disk nearly full","detail":"21 GB free","since":1},{"id":"odd","level":"warn"},null]"#)
        check("an alert with fields missing leaves the others standing", s?.alerts?.map(\.id) == ["disk"])
        check("no alerts stays an empty list, not 'not said'", status(alerts: "[]")?.alerts?.isEmpty == true)

        // The parts no tab can do without: a bad row no longer takes the whole status.
        s = status(apps: #"[{"name":"Music","pid":41,"cpu":1,"mem":2},{"pid":42},{"name":null,"pid":43},{"name":"Finder","pid":44,"cpu":null,"mem":null}]"#)
        check("an open app with no name is left out, the status stands", s?.apps.map(\.pid) == [41, 44])
        s = status(tailscale: #"{"state":"Running","name":"mac","peers":[{"name":"phone","os":"iOS","online":true},{"os":"linux","online":false},{"name":"tv","os":"android","online":"yes"}]}"#)
        check("a peer with no name is left out, the status stands", s?.tailscale.peers.map(\.name) == ["phone"])
        check("Tailscale with nothing said is 'Unavailable'", status(tailscale: "{}")?.tailscale.state == "Unavailable")
        s = status(claude: #"{"remoteControl":true,"version":2.1,"sessions":[{"name":"a","status":"idle","cwd":"/x","remote":true,"key":"a"},{"name":"b"}]}"#)
        check("a session with fields missing is left out, the status stands", s?.claude.sessions.map(\.name) == ["a"] && s?.claude.remoteControl == true && s?.claude.keepAlive == false)
        s = status(procs: #"[{"pid":1,"cpu":1,"mem":1,"name":"a"},{"pid":2}]"#)
        check("a process with fields missing is left out", s?.procs.map(\.pid) == [1])

        // What must still fail: a status that isn't one.
        check("a page that isn't a status is still not one", (try? JSONDecoder().decode(Status.self, from: Data(#"{"ok":true}"#.utf8))) == nil)
        check("a list that isn't a list is still not read", status(apps: #"{"a":1}"#) == nil)

        print("\(n - bad) of \(n)"); exit(bad == 0 ? 0 : 1)
    }
}
