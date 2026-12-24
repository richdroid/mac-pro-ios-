import SwiftUI

// Any stretch he chooses (Richard, 11-11: "it should be like u can do whatever like i just wanna pull from the past day or
// whatever"; warden #61). On the "any time" page above his weeks: the past day, yesterday, the past three days, last month,
// and any days from one date to another, each as a chart (a pivot page of its own in Charts, a collage with it) or a report.
// The dates are chosen on WP7's DatePicker (Silverlight Toolkit): three columns, month, day and year, of square cells, the
// chosen one filled with the accent, the number large and Semilight at the top left and its name small at the foot.
// The two ends chosen, kept while he goes to WP's date page and back.
@MainActor @Observable final class RangeChoice {
    static let shared = RangeChoice()
    var fromDay = LocalDay.today - 6
    var toDay = LocalDay.today
}

struct AnyDays: View {
    // Open flat the any-time page is a Windows 8.1 hub (run 164 review, #6/#61): the stretches in one section, the custom
    // from-to in the next, each under the hub's own section header. Folded and upright, one WP page with both.
    enum Part { case all, stretches, custom }
    var part: Part = .all
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openRoute) private var open
    @Environment(\.paneLayout) private var pane
    private var c: RangeChoice { RangeChoice.shared }
    private var fromDay: Int { c.fromDay }
    private var toDay: Int { c.toDay }
    private var m: ChartsModel { ChartsModel.shared }
    private var now: Int { Int(Clock.now.timeIntervalSince1970) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if part == .all { SectionHead(text: "any days").padding(.bottom, S.head) }
            if part != .custom {
                // His presets (12-16, "Presets + custom"), shortest first (12-23: "past day" stood fourth, under "november"):
                // the rolling ones Charts also has as pivot pages, with the calendar ones it can't have among them.
                let r = Period.rolling
                if let day = r.first { rolling(day) }
                quick("yesterday") { LocalDay.span(LocalDay.today - 1, LocalDay.today - 1, now: now) }
                quick("the past 3 days") { LocalDay.span(LocalDay.today - 2, LocalDay.today, now: now) }
                ForEach(Array(r.dropFirst().prefix(2)), id: \.self) { p in rolling(p) }
                quick(Self.lastMonthName) { LocalDay.lastMonth(now: now) }
                ForEach(Array(r.dropFirst(3)), id: \.self) { p in rolling(p) }
            }
            if part != .stretches { custom }
        }
    }
    @ViewBuilder private var custom: some View {
        VStack(alignment: .leading, spacing: 0) {
            if pane {
                // Open flat Windows 8.1's own DatePicker: month, day and year as three drop-downs in the page (run 157 early
                // review: WP's black full-page picker open flat).
                W8DateField(header: "from", day: Binding(get: { c.fromDay }, set: { c.fromDay = $0 })).padding(.top, S.head)
                W8DateField(header: "to", day: Binding(get: { c.toDay }, set: { c.toDay = $0 })).padding(.top, S.pair)
            } else {
                dateRow("from", fromDay, true).padding(.top, S.head)
                dateRow("to", toDay, false)
            }
            HStack(spacing: S.gap) {
                wordButton("chart") { let n = chosenName; go { chart($0, name: n) } }
                wordButton("report") { let n = chosenName; go { open.span($0.from, $0.to, n) } }
            }
            .padding(.top, S.head)
        }
    }
    // The days he chose, opened once it's known he played something in them: never an empty chart or a report of noughts.
    // (A look in his own history, a few milliseconds; while the history is still being read it opens, and says so there.)
    private func go(_ then: @escaping ((from: Int, to: Int)) -> Void) {
        let c = chosen
        Task {
            if HistorySync.shared.complete, await HistoryDB.pages.between(c.from, c.to) == 0 {
                PressNote.show("You played nothing then. Try other days.")
            } else { then(c) }
        }
    }
    private func rolling(_ p: Period) -> some View {
        Button { m.period = p; dismiss() } label: {
            Text(p.name).font(.zune(size: S.large, .light)).foregroundStyle(.white).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, S.pair)
                .contentShape(Rectangle())
        }
        .buttonStyle(Press())
        .modifier(FilmAim(name: "preset-" + p.name.replacingOccurrences(of: " ", with: "-")))
    }

    private var chosen: (from: Int, to: Int) { LocalDay.span(fromDay, toDay, now: now) }
    private var chosenName: String {
        let lo = min(fromDay, toDay), hi = max(fromDay, toDay)
        return lo == hi ? Self.say(lo) : Self.say(lo) + " – " + Self.say(hi, year: LocalDay.parts(lo).year != LocalDay.parts(hi).year)
    }
    // Charts' "report" word: the same look first, for the stretch Charts stands on.
    static func report(on p: Period, _ open: OpenRoute) {
        let w = ChartsModel.shared.window(p)
        var whole = false
        if case .all = p { whole = true }
        let st = Stretch(from: w.from, to: w.to, prevFrom: whole ? 0 : w.prevFrom, prevTo: whole ? 0 : w.prevTo, name: p.name.lowercased(), before: p.before)
        Task {
            if HistorySync.shared.complete, await HistoryDB.pages.between(st.from, st.to) == 0 {
                PressNote.show("You played nothing then. Try another stretch.")
            } else { open.stretch(st) }
        }
    }
    // The calendar month before this one by its name ("november"), never "last month" beside the pivot's "30 days".
    static var lastMonthName: String {
        Date(timeIntervalSince1970: TimeInterval(LocalDay.lastMonth(now: Int(Clock.now.timeIntervalSince1970)).from + 86400))
            .formatted(.dateTime.month(.wide)).lowercased()
    }
    static func say(_ day: Int, year: Bool = false) -> String {
        let d = LocalDay.date(day)
        let thisYear = LocalDay.parts(day).year == LocalDay.parts(LocalDay.today).year
        return (year || !thisYear ? d.formatted(.dateTime.month(.abbreviated).day().year()) : d.formatted(.dateTime.month(.abbreviated).day())).lowercased()
    }

    private func chart(_ r: (from: Int, to: Int), name: String) {
        m.period = .week(ChartWeek(from: r.from, to: r.to, name: name))
        dismiss()
    }

    // A preset: WP's list item, Semilight 32 over nothing; tapped, Charts shows it.
    private func quick(_ name: String, _ range: @escaping () -> (from: Int, to: Int)) -> some View {
        Button { chart(range(), name: name) } label: {
            Text(name).font(.zune(size: S.large, .light)).foregroundStyle(.white).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, S.pair)
                .contentShape(Rectangle())
        }
        .buttonStyle(Press())
        .modifier(FilmAim(name: "preset-" + name.replacingOccurrences(of: " ", with: "-")))
    }

    // "from dec 3": WP's DatePicker as it sits on a page, its header small and subtle and its value in a box; tapped, WP's
    // full-page picker opens (Richard 12-16: "a full-page WP picker, not an iOS sheet").
    private func dateRow(_ word: String, _ day: Int, _ from: Bool) -> some View {
        Button { open.datePick(from) } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(word).font(.zune(size: WP.pt(20))).foregroundStyle(S.soft)
                Text(Self.say(day, year: true)).font(.zune(size: WP.pt(25.333))).foregroundStyle(.black).monospacedDigit()
                    .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    .background(Rectangle().fill(.white.opacity(0.75)))
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, S.pair)
            .contentShape(Rectangle())
        }
        .buttonStyle(Press())
        .modifier(FilmAim(name: "range-" + word))
        .accessibilityLabel("\(word) \(Self.say(day, year: true))")
    }

    private func wordButton(_ word: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(word).font(.zune(size: WP.pt(20))).foregroundStyle(.white).lineLimit(1)
                .padding(.horizontal, 24).frame(height: 48).wpButton()
        }
        .buttonStyle(Press())
        .modifier(FilmAim(name: "range-" + word))
    }
}

// WP7's DatePickerPage (Silverlight Toolkit): "CHOOSE DATE" as the page's small title, the three columns filling the page,
// and the choice kept only on "done" (Back leaves it as it was).
struct DatePickPage: View {
    let from: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.paneLayout) private var pane
    @State private var day = LocalDay.today
    var body: some View {
        Group {
            if pane { w8 } else { phone }
        }
        .sensoryFeedback(.selection, trigger: day)
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { day = from ? RangeChoice.shared.fromDay : RangeChoice.shared.toDay; PushTurn.shared.pageReady() }
    }
    // Open flat Windows 8.1's own: a hub headed "choose date", the DatePicker's three drop-downs and a Done button (run 164
    // review, #6/#61: lfm-date-open was still WP's black page of cells).
    private var w8: some View {
        W8Hub(title: "choose date", sections: [
            Panel(0, from ? "from" : "to") {
                VStack(alignment: .leading, spacing: S.section) {
                    W8DateField(header: "", day: $day)
                    Button {
                        if from { RangeChoice.shared.fromDay = day } else { RangeChoice.shared.toDay = day }
                        dismiss()
                    } label: {
                        // A word button standing alone, as "chart" and "report" on the page it came from (it was 34 high at 15).
                        Text("done").font(.zune(size: WP.pt(20))).foregroundStyle(.white).padding(.horizontal, 24).frame(height: 48).wpButton()
                    }
                    .buttonStyle(W8Press())
                    .modifier(FilmAim(name: "date-done"))
                }
                .padding(.horizontal, S.margin)
            },
            // The month around the day, as Windows 8.1's Calendar shows a month (run 173 review, #4: the drop-downs alone
            // left two thirds of the screen empty): each day tinted by how much he played it, the stretch he is choosing
            // marked, the day chosen outlined; a tap chooses a day.
            // Headed by the month it shows (it was "the month" over "december 2026").
            Panel(1, W8Month.name(day)) { W8Month(day: $day, from: from).padding(.horizontal, S.margin) },
        ], width: { $0 == 0 ? 400 : 460 })
        .background { Backdrop(ref: Ground.hubs.pick?.ref) }
    }
    private var phone: some View {
        Page(capsRow: true) {
            VStack(alignment: .leading, spacing: S.section) {
                // Which day it is, the page's title, as every other pushed page has one: it was 20 pt in the subtle grey, and folded
                // it stood alone in 200 pt of black over the picker, which waits for Back's foot. (The toolkit's page has none: own.)
                VStack(alignment: .leading, spacing: 0) {
                    AppTitle(text: "choose date", besideBack: true)
                    HubTitle(text: from ? "from" : "to", size: WP.pt(72))
                }
                .padding(.bottom, S.head - S.section)
                WPDatePicker(day: $day).padding(.horizontal, S.margin).belowStripBox()
                Button {
                    if from { RangeChoice.shared.fromDay = day } else { RangeChoice.shared.toDay = day }
                    dismiss()
                } label: {
                    Text("done").font(.zune(size: WP.pt(20))).foregroundStyle(.white).padding(.horizontal, 24).frame(height: 48).wpButton()
                }
                .buttonStyle(Press())
                .modifier(FilmAim(name: "date-done"))
                .padding(.horizontal, S.margin)
            }
        }
        .background(Color.black)
    }
}

// WP7's DatePicker columns (Silverlight Toolkit LoopingSelector): month and day loop, the year runs from his first year to
// this one. Swiped, a column lands on a cell; tapped, a cell becomes the choice. Never past today.
struct WPDatePicker: View {
    @Binding var day: Int
    @Environment(\.pageWidth) private var pageWidth
    // The cell for the page's width (less its margins): the three columns fill it, as the Toolkit's page does (run 164
    // review: upright the picker took three quarters of the width).
    // Folded, a little less than the width, so three rows and "done" under them end on the screen (12-23: run 181 cut "done" at
    // the foot; the picker starts under Back there, at 229 pt).
    private var cellGuess: CGFloat {
        let wide = min(210, max(80, (pageWidth - 2 * S.margin - 24) / 3)), h = Win.bounds.height
        return pageWidth < 560 && h > 400 ? min(wide, max(80, (h - StripBox.folded - S.section - 48 - S.section - 12) / 3)) : wide
    }
    // Five rows where they fit under the page's head with "done" still on the screen, else three, the chosen row in the
    // middle either way (upright five 200 pt rows ran the chosen month off the foot: "december" cut).
    private var rows: Int {
        let room = Win.bounds.height - 330
        return room >= cellGuess * 5 + 24 ? 5 : 3
    }
    @State private var year = 2026
    @State private var month = 1
    @State private var date = 1
    private var firstYear: Int {
        let joined = Store.shared.profile.map { Calendar.current.component(.year, from: $0.registered) } ?? 2002
        return min(joined, LocalDay.parts(LocalDay.today).year)
    }
    var body: some View {
        GeometryReader { g in
            let cell = min(cellGuess, (g.size.width - 2 * 12) / 3)
            HStack(alignment: .top, spacing: 12) {
                WPLoopColumn(values: Array(1...12), value: $month, cell: cell, rows: rows, loops: true,
                             top: { String(format: "%02d", $0) }, foot: { Calendar.current.monthSymbols[$0 - 1].lowercased() })
                    .id("m-\(cell)")
                WPLoopColumn(values: Array(1...LocalDay.daysIn(month: month, year: year)), value: $date, cell: cell, rows: rows, loops: true,
                             top: { String(format: "%02d", $0) }, foot: { weekday($0) })
                    .id("\(year)-\(month)-\(cell)")
                WPLoopColumn(values: Array(firstYear...LocalDay.parts(LocalDay.today).year), value: $year, cell: cell, rows: rows, loops: false,
                             top: { String($0) }, foot: { _ in "" })
                    .id("y-\(cell)")
            }
        }
        .frame(height: cellGuess * CGFloat(rows) + 6 * CGFloat(rows - 1))
        .onAppear { let p = LocalDay.parts(day); year = p.year; month = p.month; date = p.day }
        .onChange(of: year) { _, _ in commit() }
        .onChange(of: month) { _, _ in commit() }
        .onChange(of: date) { _, _ in commit() }
    }
    private func weekday(_ d: Int) -> String {
        let k = LocalDay.key(year: year, month: month, day: min(d, LocalDay.daysIn(month: month, year: year)))
        return LocalDay.date(k).formatted(.dateTime.weekday(.wide)).lowercased()
    }
    private func commit() {
        let d = min(date, LocalDay.daysIn(month: month, year: year))
        if d != date { date = d; return }
        let k = min(LocalDay.key(year: year, month: month, day: d), LocalDay.today)
        if k != day { day = k }
    }
}

// One LoopingSelector column: square cells 6 pt apart, the chosen one filled with the accent and the rest outlined.
struct WPLoopColumn: View {
    let values: [Int]
    @Binding var value: Int
    let cell: CGFloat
    var rows = 5
    let loops: Bool
    let top: (Int) -> String
    let foot: (Int) -> String
    @State private var pos: Int?
    private var reps: Int { loops ? 41 : 1 }
    var body: some View {
        let n = max(1, values.count)
        ScrollView(.vertical) {
            LazyVStack(spacing: 6) {
                ForEach(0..<(n * reps), id: \.self) { i in
                    let v = values[i % n]
                    face(v, on: v == value)
                        .frame(width: cell, height: cell)
                        .contentShape(Rectangle())
                        // A tapped cell comes to the middle over 500 ms on ExponentialEase in-out, exponent 2 (animation-sources D4:
                        // Silverlight Toolkit Primitives/LoopingSelector.cs:31-37), here a cubic through that ease's first and
                        // middle slopes (0.313 and 2.31).
                        .onTapGesture { withAnimation(.timingCurve(0.655, 0.205, 0.345, 0.795, duration: 0.5)) { pos = i } }
                        .id(i)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $pos, anchor: .center)
        .contentMargins(.vertical, CGFloat(rows / 2) * (cell + 6), for: .scrollContent)
        .scrollIndicators(.hidden)
        .frame(width: cell, height: cell * CGFloat(rows) + 6 * CGFloat(rows - 1))
        // Set once laid out as well (run 157 review: a column set before its first layout sat a row off the others).
        .onAppear { pos = (reps / 2) * n + (values.firstIndex(of: value) ?? 0) }
        // Set again once laid out, twice, with a frame between letting go and setting (run 164 review: upright the month and
        // year sat two rows below the day: nil and the same cell in one update are no change at all, so the column was never
        // moved again after its first, unlaid-out setting).
        .task(id: cell) {
            for wait in [60, 250] as [UInt64] {
                try? await Task.sleep(nanoseconds: wait * 1_000_000)
                let want = (pos.map { ($0 / n) * n } ?? (reps / 2) * n) + (values.firstIndex(of: value) ?? 0)
                pos = nil
                try? await Task.sleep(nanoseconds: 20_000_000)
                pos = want
            }
        }
        .onChange(of: pos) { _, p in if let p, values[p % n] != value { value = values[p % n] } }
        .onChange(of: value) { _, v in
            // Clamped from outside (the 31st in a 30-day month): the column follows.
            if let p = pos, values[p % n] != v, let k = values.firstIndex(of: v) { pos = (p / n) * n + k }
        }
    }
    private func face(_ v: Int, on: Bool) -> some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(on ? S.accent : .clear)
            if !on { Rectangle().strokeBorder(.white.opacity(0.35), lineWidth: 3) }
            VStack(alignment: .leading, spacing: 0) {
                Text(top(v)).font(.zune(size: WP.pt(42.667), .light)).monospacedDigit().foregroundStyle(.white.opacity(on ? 1 : 0.6))
                Spacer(minLength: 0)
                Text(foot(v)).font(.zune(size: WP.pt(18.667))).foregroundStyle(.white.opacity(on ? 1 : 0.6)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// Windows 8.1's DatePicker (XAML): month, day and year as three ComboBoxes side by side under one header; never past today.
struct W8DateField: View {
    let header: String
    @Binding var day: Int
    var body: some View {
        let p = LocalDay.parts(day), today = LocalDay.parts(LocalDay.today)
        let first = Store.shared.profile.map { Calendar.current.component(.year, from: $0.registered) } ?? 2002
        // The header once, over the three (XAML's DatePicker); each field its own width, side by side from the margin.
        VStack(alignment: .leading, spacing: 6) {
            if !header.isEmpty { Text(header).font(.w8UI(15)).foregroundStyle(.white.opacity(0.8)) }
            HStack(alignment: .top, spacing: 10) {
                W8DropDown(header: "", items: Array(1...12), selection: Binding(get: { p.month }, set: { set(p.year, $0, p.day) }),
                           label: { Calendar.current.monthSymbols[$0 - 1].lowercased() }, width: 140)
                W8DropDown(header: "", items: Array(1...LocalDay.daysIn(month: p.month, year: p.year)), selection: Binding(get: { p.day }, set: { set(p.year, p.month, $0) }),
                           label: { String($0) }, width: 64)
                W8DropDown(header: "", items: Array(LocalDay.through(min(first, today.year), today.year)), selection: Binding(get: { p.year }, set: { set($0, p.month, p.day) }),
                           label: { String($0) }, width: 84)
            }
        }
        .fixedSize()
    }
    private func set(_ y: Int, _ m: Int, _ d: Int) {
        day = min(LocalDay.key(year: y, month: m, day: min(d, LocalDay.daysIn(month: m, year: y))), LocalDay.today)
    }
}

// A month as Windows 8.1's Calendar sets it, under its name (the section's header): the weekdays' initials, the days in squares. Each day
// carries his plays as the accent's strength; the stretch being chosen (from the other end to this day) is lit; the chosen day
// is outlined; days to come are dim and can't be chosen.
struct W8Month: View {
    @Binding var day: Int
    let from: Bool
    @Environment(\.pageWidth) private var pageWidth
    static func name(_ day: Int) -> String {
        let p = LocalDay.parts(day)
        return "\(Calendar.current.monthSymbols[p.month - 1].lowercased()) \(String(p.year))"
    }
    var body: some View {
        let p = LocalDay.parts(day)
        let first = LocalDay.key(year: p.year, month: p.month, day: 1)
        let n = LocalDay.daysIn(month: p.month, year: p.year)
        let cal = Calendar.current
        let wd = cal.component(.weekday, from: LocalDay.date(first).addingTimeInterval(43200))
        let lead = (wd - cal.firstWeekday + 7) % 7
        let days = Store.shared.insights.days
        let peak = max(1, (0..<n).map { days[first + $0] ?? 0 }.max() ?? 1)
        let other = from ? RangeChoice.shared.toDay : RangeChoice.shared.fromDay
        let lo = min(day, other), hi = max(day, other)
        let today = LocalDay.today
        let names = cal.veryShortStandaloneWeekdaySymbols
        // Seven across the section, whatever its width (at 52 pt each the last column was cut in half open flat).
        let gap: CGFloat = 4
        let cell: CGFloat = min(52, max(36, ((pageWidth - 2 * S.margin - 6 * gap) / 7).rounded(.down)))
        VStack(alignment: .leading, spacing: 12) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(cell), spacing: gap), count: 7), alignment: .leading, spacing: gap) {
                // Each kind of cell its own ids: a lazy grid takes one id once, and 0 to 6 were the weekday names, the blanks and
                // the first days all at once, so the 1st to the 7th of every month were never drawn and couldn't be chosen.
                ForEach((0..<7).map { "w\($0)" }, id: \.self) { w in
                    let i = Int(w.dropFirst()) ?? 0
                    Text(names[(i + cal.firstWeekday - 1) % 7].lowercased()).font(.w8UI(13)).foregroundStyle(Z.subtle)
                        .frame(width: cell, alignment: .leading)
                }
                ForEach((0..<lead).map { "b\($0)" }, id: \.self) { _ in Color.clear.frame(width: cell, height: cell) }
                ForEach((0..<n).map { "d\(first + $0)" }, id: \.self) { d in
                    let k = Int(d.dropFirst()) ?? first
                    let i = k - first
                    let plays = days[k] ?? 0
                    let ahead = k > today
                    Button { if !ahead { day = k } } label: {
                        ZStack(alignment: .topLeading) {
                            Rectangle().fill(S.accent.opacity(plays > 0 ? 0.18 + 0.72 * Double(plays) / Double(peak) : 0.06))
                            if k >= lo && k <= hi { Rectangle().fill(.white.opacity(0.12)) }
                            Text("\(i + 1)").font(.w8UI(15)).foregroundStyle(.white.opacity(ahead ? 0.3 : 1)).padding(6)
                        }
                        .frame(width: cell, height: cell)
                        .overlay(Rectangle().strokeBorder(.white, lineWidth: k == day ? 2 : 0))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(W8Press())
                    .disabled(ahead)
                    // (The films choose the month's third day, or today when that is sooner.)
                    .modifier(FilmAim(name: i == min(2, max(0, today - first)) ? "day-pick" : ""))
                    .accessibilityLabel("\(i + 1), \(plays == 1 ? "1 play" : "\(plays) plays")")
                }
            }
        }
    }
}
