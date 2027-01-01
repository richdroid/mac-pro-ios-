// spots: what is on the device's screen, each with its middle and size as fractions of the screenshot (where `touch` presses).
if args[1] == "spots" {
  let app = deviceHub(), w = window(for: udid, app), id = selectedUDID(w) ?? simDevice(udid).udid
  let elements = screenElements(w, id), d = liveDisplay(id, override: displayOverride)
  guard let root = screen(w), let r = frame(root), let live = screenshot(id, screenshotNumber(d))?.size,
        let full = (isDuo(id) ? screenshot(id, 3) : screenshot(id, 1))?.size else { fail("no screen") }
  let k = Double(max(r.width, r.height)) / Double(max(full.width, full.height)), bw = Double(live.width) * k, bh = Double(live.height) * k
  for e in elements {
    guard let f = frame(e) else { continue }
    print(String(format: "%.4f %.4f %.4f %.4f", Double(f.midX - r.minX) / bw, Double(f.midY - r.minY) / bh, Double(f.width) / bw, Double(f.height) / bh), str(e, "AXRole").replacingOccurrences(of: "AX", with: ""), "\"\(label(e))\"", value(e).replacingOccurrences(of: "\n", with: " "))
  }
  exit(0)
}
// Added to devicehubctl in the tv-flick workflow, before its touch and drag commands: one finger held, then carried
// through segments. path x y hold [x y seconds ease]...  (fractions of the screenshot; ease 1 slows each segment to a
// stop, as a finger that eases off before it lifts). A segment to the same point is a pause.
if args[1] == "path" {
  let device = simDevice(udid)
  guard device.state == "Booted" else { fail("\(device.name) is \(device.state).") }
  let n = numbers(args[2...])
  guard n.count >= 3, (n.count - 3) % 4 == 0 else { fail("path x y hold [x y seconds ease]...") }
  let d = liveDisplay(device.udid, override: displayOverride)
  touches(device.udid, display: digitizerTarget(d)) { send in
    var at = touchPoint((n[0], n[1]), device.udid, on: d)
    send(.start, at)
    // A hold under nothing (-1): moving from the first event on, a quarter of the first segment along. The next one takes the
    // build's machine 0.08 s and more, so a first move to where the finger already is left it standing 0.26 s, and it picked up
    // the row it was meant to scroll.
    let atOnce = n[2] < 0
    if !atOnce { usleep(useconds_t(n[2] * 1_000_000)) }
    var i = 3
    while i + 3 < n.count {
      let to = touchPoint((n[i], n[i + 1]), device.udid, on: d), seconds = n[i + 2], ease = n[i + 3] > 0
      // Driven by the clock, not by a count of steps: each move is sent at the place the finger is at the moment it's
      // sent, about every 10 ms (or as fast as Device Hub takes them, 25–40 ms each), and the last one exactly at the
      // segment's end. A count of coarse steps made a 0.09 s flick three moves, which read as no speed at all folded.
      let from = at
      let began = Date() - (atOnce && i == 3 ? seconds / 4 : 0)
      while true {
        let e = Date().timeIntervalSince(began)
        var t = seconds > 0 ? min(1, e / seconds) : 1
        if ease { t = 1 - (1 - t) * (1 - t) }
        at = (from.x + (to.x - from.x) * t, from.y + (to.y - from.y) * t)
        send(.move, at)
        if e >= seconds { break }
        let wait = min(0.01, seconds - Date().timeIntervalSince(began))
        if wait > 0 { usleep(useconds_t(wait * 1_000_000)) }
      }
      i += 4
    }
    send(.end, at)
  }
  exit(0)
}
// twice x y gap: two taps in one place, the second beginning that many seconds after the first has let go (two runs of the
// touch command are 2 to 4 s apart on the build's machine).
if args[1] == "twice" {
  let device = simDevice(udid), n = numbers(args[2...])
  guard device.state == "Booted", n.count == 3 else { fail("twice x y gap, on a booted device") }
  let d = liveDisplay(device.udid, override: displayOverride)
  touches(device.udid, display: digitizerTarget(d)) { send in
    let at = touchPoint((n[0], n[1]), device.udid, on: d)
    for i in 0..<2 {
      if i > 0 { usleep(useconds_t(n[2] * 1_000_000)) }
      send(.start, at); usleep(80_000); send(.end, at)
    }
  }
  exit(0)
}
