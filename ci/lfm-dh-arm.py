# devicehubctl's touch, made ready before the app is opened, so that it lands when it is meant to: its own start (a picture of each
# display, the connection) takes 10 to 20 s on a loaded machine, and taps meant for 1 and 2 s after Start was drawn landed at 14 to 26 s
# (run 271). python3 ci/lfm-dh-arm.py MAIN.SWIFT, before it is built. With DH_ARM (a file the app writes to) and DH_LINES ("this|or
# this") set, a touch connects, says so in /tmp/dh-armed, and is sent DH_AFTER seconds after one of those lines is in the file.
# DH_SHAPE (WxH): the shape the app stands in, instead of a picture of the display.
import sys
p = sys.argv[1]
t = open(p).read()
a = """  usleep(300_000)
  gesture { phase, point in"""
b = "  guard let size = screenshot(udid, screenshotNumber(d))?.size else { return turns }\n  let landscape"
assert t.count(a) == 1 and t.count(b) == 1
t = t.replace(a, """  usleep(300_000)
  armed()
  gesture { phase, point in""")
t = t.replace(b, """  let given = ProcessInfo.processInfo.environment["DH_SHAPE"]?.split(separator: "x").compactMap { Double($0) } ?? []
  guard let size = given.count == 2 ? CGSize(width: given[0], height: given[1]) : screenshot(udid, screenshotNumber(d))?.size else { return turns }
  let landscape""")
t = t.replace("func touches(_ udid", """func armed() {
  let e = ProcessInfo.processInfo.environment
  guard let file = e["DH_ARM"], let lines = e["DH_LINES"]?.components(separatedBy: "|") else { return }
  FileManager.default.createFile(atPath: "/tmp/dh-armed", contents: nil)
  let start = Date()
  while Date().timeIntervalSince(start) < 90 {
    if let s = try? String(contentsOfFile: file, encoding: .utf8), lines.contains(where: { s.contains($0) }) { break }
    usleep(10_000)
  }
  usleep(useconds_t((Double(e["DH_AFTER"] ?? "0") ?? 0) * 1_000_000))
}

func touches(_ udid""", 1)
open(p, "w").write(t)
