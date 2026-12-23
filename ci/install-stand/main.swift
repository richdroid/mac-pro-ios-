import Foundation
// The rows' rule and the follow-up of a press, checked without a phone:
//   swiftc Sources/InstallStand.swift ci/install-stand/main.swift -o /tmp/install-stand && /tmp/install-stand
typealias S = InstallStand
var n = 0, bad = 0
func eq<T: Equatable>(_ a: T, _ b: T, _ why: String) { n += 1; if a != b { bad += 1; print("FAILED \(why): \(a) is not \(b)") } }
func f(_ set: (inout S.Facts) -> Void) -> S { var x = S.Facts(); x.build = "31"; set(&x); return S.of(x) }

// 12-21, as it was: the Mac can't see the phone, a signed copy is ready.
var s = f { $0.state = "unknown"; $0.hasLink = true }
eq(s.act, .install("Install", strong: true), "an app the Mac can't place installs when its copy is ready")
s = f { $0.state = "waiting"; $0.phoneBuild = "24"; $0.hasLink = true; $0.ready = "ready" }
eq(s, S(line: "Build 24 → 31", act: .install("Update", strong: true)), "an update shows both builds")
s = f { $0.state = "waiting"; $0.hasLink = true; $0.ready = "ready" }
eq(s, S(line: "Build 31", act: .install("Install", strong: true)), "a first copy installs")
s = f { $0.state = "missing"; $0.hasLink = true; $0.reachable = true }
eq([s.line], ["Not on this iPhone"], "missing"); eq(s.act, .install("Install", strong: true), "missing, over the air")
s = f { $0.state = "missing"; $0.reachable = true }; eq(s.act, .wifi("Install"), "an older Mac at home still installs over Wi-Fi")
s = f { $0.state = "waiting"; $0.phoneBuild = "24" }; eq(s, S(line: "Build 31 installs on home Wi\u{2011}Fi", note: "Not ready to install from away yet. The button shows here when it is."), "an older Mac away from home says so, with no dead key")
for st in ["unknown", "missing"] { s = f { $0.state = st }; eq(s.act, .none, "\(st): no key"); eq(s.note, "Not ready to install from away yet. The button shows here when it is.", "\(st), on an older Mac with no copy yet: never a row with neither a key nor a reason") }
// Getting it ready, and what stops it.
s = f { $0.state = "waiting"; $0.phoneBuild = "24"; $0.ready = "working" }; eq(s, S(line: "Build 24 → 31", act: .busy, note: "Getting it ready…"), "getting ready")
s = f { $0.state = "waiting"; $0.phoneBuild = "24"; $0.ready = "signin"; $0.readySay = "Sign in to Apple again to get Lantern ready."; $0.appleOut = true }
eq(s, S(line: "Build 24 → 31", act: .signIn, note: "Sign in to Apple again to get Lantern ready."), "the sign-in is the key on the row")
s = f { $0.state = "waiting"; $0.ready = "failed"; $0.readySay = "Apple turned this app down." }; eq(s, S(line: "Build 31", act: .again, note: "Apple turned this app down.", noteBad: true), "turned down")
let soon = Date().addingTimeInterval(300)
s = f { $0.state = "waiting"; $0.ready = "waiting"; $0.readySay = "The Mac can’t reach Apple right now."; $0.nextAt = soon }
eq(s.note, "The Mac can’t reach Apple right now. It tries again at \(S.time(soon)).", "and when it tries again"); eq(s.act, .again, "or now")
s = f { $0.state = "waiting"; $0.phoneBuild = "24"; $0.hasLink = true; $0.ready = "ready"; $0.left = ["Widgets"]; $0.appleOut = true }
eq(s, S(line: "Build 24 → 31", act: .install("Update", strong: true), note: "Left out until you sign in to Apple again: widgets."), "what was left out is named, and it installs all the same")
// His press.
for (w, line, act) in [(S.Way.starting, "Starting…", S.Act.busy), (.downloading(0.429), "Downloading 42%", .busy), (.sent, "Build 31 sent to this iPhone", .install("Install", strong: false))] {
    eq(f { $0.state = "waiting"; $0.phoneBuild = "24"; $0.hasLink = true; $0.way = w }, S(line: line, act: act), "\(w)")
}
s = f { $0.state = "waiting"; $0.phoneBuild = "24"; $0.hasLink = true; $0.way = .failed("The download stopped part way. Try again.") }
eq(s, S(line: "Build 24 → 31", act: .install("Update", strong: true), note: "The download stopped part way. Try again.", noteBad: true), "a failure says so and gives the key back")
s = f { $0.state = "current"; $0.phoneBuild = "31"; $0.hasLink = true; $0.sentAt = Date().addingTimeInterval(-600) }
eq(s, S(line: "Build 31 sent to this iPhone", act: .install("Install", strong: false)), "sent is not installed, and can be sent again")
s = f { $0.state = "current"; $0.phoneBuild = "31"; $0.hasLink = true; $0.sentAt = Date().addingTimeInterval(-90000) }; eq(s, S(line: "Build 31"), "a day later it's only its build")
s = f { $0.state = "update"; $0.phoneBuild = "24"; $0.hasLink = true; $0.wasOpened = true }; eq(s.act, .install("Update", strong: true), "the phone seen with the old build: Update again, whatever was tapped before")
s = f { $0.state = "update"; $0.phoneBuild = "24"; $0.hasLink = true; $0.reachable = true; $0.message = "The last install didn’t finish on this iPhone." }
eq(s, S(line: "Build 24 → 31", act: .install("Update", strong: true), note: "The last install didn’t finish on this iPhone.", noteBad: true), "sent, and the phone still on the old build: said")
// The Mac's own word on an app, as build 344 showed it on every row, with nothing newer to install.
s = f { $0.phoneBuild = "31"; $0.message = "Installed at home last night." }; eq(s, S(line: "Build 31", note: "Installed at home last night."), "its message, in grey")
s = f { $0.state = "waiting"; $0.phoneBuild = "24"; $0.hasLink = true; $0.message = S.didNotWork }; eq(s, S(line: "Build 24 → 31", act: .install("Update", strong: true), note: S.didNotWork, noteBad: true), "a last install that failed, on an older Mac")
// Renewing.
s = f { $0.phoneBuild = "31"; $0.daysLeft = 340 }; eq(s, S(line: "Build 31"), "a year ahead says nothing")
s = f { $0.phoneBuild = "31"; $0.daysLeft = 1; $0.hasLink = true }; eq(s, S(line: "Build 31 · 1 day left", tone: .orange, act: .install("Renew", strong: true)), "renewed from anywhere")
s = f { $0.phoneBuild = "31"; $0.daysLeft = 0 }; eq(s, S(line: "Build 31 · Expired", tone: .bad), "expired")

// Following a press.
func go(_ st: String, ago: Double = 0, got: Double = 0, began: Double, back: Double = 99, asking: Bool = false, byLink: Bool = false) -> S.Way? { S.follow(state: st, ago: ago, got: got, size: 100, began: began, back: back, asking: asking, byLink: byLink) }
eq(go("none", began: 5), nil, "nothing yet"); eq(go("none", began: 60, asking: true), nil, "iOS's question is up: waits as long as he does")
eq(go("none", began: 16), .failed("This iPhone couldn’t get it from the Mac. Check that Tailscale is on, then try again."), "never reached the Mac")
eq(go("none", began: 16, byLink: true), .failed("Installing needs Tailscale. Turn it on, then try again."), "on the public link")
eq(go("sent", ago: 500, began: 5), nil, "the last press's end isn't this one's")
eq(go("asked", ago: 2, began: 6, back: 3), nil, "just answered"); eq(go("asked", ago: 30, began: 32, back: 25), .quiet("Not started."), "Cancel")
eq(go("taking", ago: 4, got: 40, began: 9), .downloading(0.4), "how far"); eq(go("stopped", ago: 1, got: 40, began: 20), .failed("The download stopped part way. Try again."), "stopped")
eq(go("sent", ago: 1, began: 60), .sent, "sent")
print(bad == 0 ? "\(n) checks passed" : "\(bad) of \(n) FAILED"); exit(bad == 0 ? 0 : 1)
