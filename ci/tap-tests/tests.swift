
var bad = 0
func want(_ drag: Bool, _ what: String, from: CGFloat?, moved: CGFloat, cancelled: Bool, age: TimeInterval = 0.05) {
    if TapJudge.drag(from: from, moved: moved, cancelled: cancelled, age: age) != drag { bad += 1; print("FAILED: \(what)") }
}
want(false, "a still tap", from: 0, moved: 0, cancelled: false)
want(false, "a thumb that rolls 8 pt while the bar has the touch", from: 8, moved: 7, cancelled: true)
want(false, "a thumb that rolls 14 pt", from: 14, moved: 14, cancelled: true)
want(false, "a thumb that rolls 24 pt", from: 24, moved: 24, cancelled: false)
want(false, "a finger that slid out and came back to where it pressed", from: 5, moved: 60, cancelled: false)
want(true, "a drag up off the bar, taken over early", from: 180, moved: 9, cancelled: true)
want(true, "a drag off the bar, seen whole", from: 238, moved: 238, cancelled: false)
want(false, "the touch gone, its trail short", from: nil, moved: 10, cancelled: true)
want(true, "the touch gone, on its way when taken over", from: nil, moved: 30, cancelled: true)
want(false, "a tab chosen by the app long after a swipe", from: 200, moved: 200, cancelled: false, age: 5)
func miss(_ m: Bool, _ what: String, onTab: Bool = true, away: CGFloat, held: TimeInterval = 0.1, heard: Bool = false) {
    if TapJudge.missed(onTab: onTab, away: away, held: held, heard: heard) != m { bad += 1; print("FAILED: \(what)") }
}
miss(true, "a rolled tap nobody heard of", away: 14)
miss(true, "a rolled tap of 24 pt nobody heard of", away: 24, held: 0.3)
miss(false, "a tap the system handed back", away: 14, heard: true)
miss(false, "a drag off the bar", away: 190, held: 0.35)
miss(true, "a slow rolled press", away: 20, held: 0.75)
miss(false, "a finger resting on the tab", away: 2, held: 1.3)
miss(false, "a tap on the page", onTab: false, away: 0)
print(bad == 0 ? "tap tests: all pass" : "tap tests: \(bad) failed"); exit(bad == 0 ? 0 : 1)
