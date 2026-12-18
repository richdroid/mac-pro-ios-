// What DeviceHub shows the accessibility API, for the hub probe (ci/hub-probe.sh): whether this process is trusted,
// whether the session is locked, every on-screen window by owner (a dialog from another process shows here), and
// DeviceHub's windows with their whole element tree. devicehubctl finds the pose buttons as the siblings of the
// AXButton whose identifier is "camera.viewfinder"; "This device has: " with nothing after it means that button
// wasn't in the window at all, and this tree says what is there instead.
// usage: ax-dump [max depth] [max lines]
import Cocoa
import ApplicationServices

let args = CommandLine.arguments
let maxDepth = args.count > 1 ? Int(args[1]) ?? 30 : 30
let maxLines = args.count > 2 ? Int(args[2]) ?? 6000 : 6000
var lines = 0

print("AXIsProcessTrusted: \(AXIsProcessTrusted())")
let session = CGSessionCopyCurrentDictionary() as? [String: Any] ?? [:]
print("CGSession: \(session.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: " "))")

print("-- on-screen windows (CGWindowList)")
let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
for w in info {
  let owner = w[kCGWindowOwnerName as String] as? String ?? "?"
  let name = w[kCGWindowName as String] as? String ?? ""
  let layer = w[kCGWindowLayer as String] as? Int ?? 0
  let b = w[kCGWindowBounds as String] as? [String: Any] ?? [:]
  print("  \(owner) [\(name)] layer=\(layer) bounds=\(b["X"] ?? "?"),\(b["Y"] ?? "?") \(b["Width"] ?? "?")x\(b["Height"] ?? "?")")
}

func attr(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
  var v: CFTypeRef?
  AXUIElementCopyAttributeValue(e, name as CFString, &v)
  return v
}
func str(_ e: AXUIElement, _ name: String) -> String { (attr(e, name) as? String) ?? "" }
func kids(_ e: AXUIElement) -> [AXUIElement] {
  ((attr(e, "AXChildren") as? [AnyObject]) ?? []).compactMap {
    CFGetTypeID($0) == AXUIElementGetTypeID() ? ($0 as! AXUIElement) : nil
  }
}
func walk(_ e: AXUIElement, _ depth: Int) {
  guard lines < maxLines else { return }
  var parts = [str(e, "AXRole")]
  for (k, n) in [("sub", "AXSubrole"), ("id", "AXIdentifier"), ("desc", "AXDescription"), ("title", "AXTitle"), ("help", "AXHelp")] {
    let s = str(e, n)
    if !s.isEmpty { parts.append("\(k)=\"\(s.prefix(80))\"") }
  }
  if let v = attr(e, "AXValue") {
    let s = "\(v)"
    if !s.isEmpty && s.count < 80 { parts.append("value=\"\(s)\"") }
  }
  var names: CFArray?
  if AXUIElementCopyActionNames(e, &names) == .success, let a = names as? [String], !a.isEmpty {
    parts.append("actions=\(a.joined(separator: ","))")
  }
  let k = kids(e)
  if !k.isEmpty { parts.append("(\(k.count))") }
  print(String(repeating: "  ", count: depth) + parts.joined(separator: " "))
  lines += 1
  guard depth < maxDepth else { return }
  for c in k { walk(c, depth + 1) }
}

let hubs = NSWorkspace.shared.runningApplications.filter {
  $0.executableURL?.lastPathComponent == "DeviceHub" || ($0.localizedName ?? "").contains("DeviceHub")
}
if hubs.isEmpty { print("-- DeviceHub isn't running") }
for app in hubs {
  print("-- \(app.localizedName ?? "?") pid=\(app.processIdentifier) id=\(app.bundleIdentifier ?? "?") url=\(app.bundleURL?.path ?? "?") active=\(app.isActive) hidden=\(app.isHidden) policy=\(app.activationPolicy.rawValue) finished=\(app.isFinishedLaunching)")
  let ax = AXUIElementCreateApplication(app.processIdentifier)
  AXUIElementSetMessagingTimeout(ax, 5)
  var role: CFTypeRef?
  let err = AXUIElementCopyAttributeValue(ax, "AXRole" as CFString, &role)
  print("AXRole read: \(err.rawValue) \(role.map { "\($0)" } ?? "nil")")
  if let bar = attr(ax, "AXMenuBar"), CFGetTypeID(bar) == AXUIElementGetTypeID() {
    print("menus: \(kids(bar as! AXUIElement).map { str($0, "AXTitle") }.joined(separator: " | "))")
  }
  let windows = ((attr(ax, "AXWindows") as? [AnyObject]) ?? []).compactMap {
    CFGetTypeID($0) == AXUIElementGetTypeID() ? ($0 as! AXUIElement) : nil
  }
  print("windows: \(windows.count)")
  for w in windows {
    print("== window \"\(str(w, "AXTitle"))\" role=\(str(w, "AXRole")) sub=\(str(w, "AXSubrole")) minimized=\(attr(w, "AXMinimized").map { "\($0)" } ?? "?")")
    walk(w, 0)
  }
}
