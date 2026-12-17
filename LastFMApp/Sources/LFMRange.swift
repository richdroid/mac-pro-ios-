import SwiftUI

// Any stretch he chooses (Richard, 11-11: "it should be like u can do whatever like i just wanna pull from the past day or
// whatever"; warden #61). On the "any time" page above his weeks: the past day, yesterday, the past three days, last month,
// and any days from one date to another, each as a chart (a pivot page of its own in Charts, a collage with it) or a report.
// The dates are chosen on WP7's DatePicker (Silverlight Toolkit): three columns, month, day and year, of square cells, the
// chosen one filled with the accent, the number large and Semilight at the top left and its name small at the foot.
struct AnyDays: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openRoute) private var open
    @State private var fromDay = LocalDay.today - 6
    @State private var toDay = LocalDay.today
    @State private var editing: End?
    enum End { case from, to }
    private var m: ChartsModel { ChartsModel.shared }
    private var now: Int { Int(Clock.now.timeIntervalSince1970) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHead(text: "any days").padding(.bottom, S.head)
            quick("the past day") { LocalDay.pastDay(now: now) }
            quick("yesterday") { LocalDay.span(LocalDay.today - 1, LocalDay.today - 1, now: now) }
            quick("the past 3 days") { LocalDay.span(LocalDay.today - 2, LocalDay.today, now: now) }
            quick("last month") { LocalDay.lastMonth(now: now) }
            dateRow("from", fromDay, .from).padding(.top, S.head)
            if editing == .from { WPDatePicker(day: $fromDay).padding(.vertical, S.pair * 2).transition(.opacity) }
            dateRow("to", toDay, .to)
            if editing == .to { WPDatePicker(day: $toDay).padding(.vertical, S.pair * 2).transition(.opacity) }
            HStack(spacing: S.gap) {
                wordButton("chart") { chart(chosen, name: chosenName) }
                wordButton("report") { let c = chosen; open.span(c.from, c.to, chosenName) }
            }
            .padding(.top, S.head)
        }
        .sensoryFeedback(.selection, trigger: fromDay)
        .sensoryFeedback(.selection, trigger: toDay)
    }

    private var chosen: (from: Int, to: Int) { LocalDay.span(fromDay, toDay, now: now) }
    private var chosenName: String {
        let lo = min(fromDay, toDay), hi = max(fromDay, toDay)
        return lo == hi ? Self.say(lo) : Self.say(lo) + " – " + Self.say(hi, year: LocalDay.parts(lo).year != LocalDay.parts(hi).year)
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
            Text(name).font(.zune(size: 32, .light)).foregroundStyle(.white).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, S.pair)
                .contentShape(Rectangle())
        }
        .buttonStyle(Press())
    }

    // "from dec 3": the word small and subtle, the date as WP's DatePicker shows its value; tapped, its columns open.
    private func dateRow(_ word: String, _ day: Int, _ end: End) -> some View {
        Button { withAnimation(.easeOut(duration: 0.2)) { editing = editing == end ? nil : end } } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(word).font(.zune(size: 20)).foregroundStyle(S.soft)
                Text(Self.say(day, year: true)).font(.zune(size: 32, .light))
                    .foregroundStyle(editing == end ? S.accent : .white).monospacedDigit()
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, S.pair)
            .contentShape(Rectangle())
        }
        .buttonStyle(Press())
        .accessibilityLabel("\(word) \(Self.say(day, year: true))")
    }

    private func wordButton(_ word: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(word).font(.zune(size: 20)).foregroundStyle(.white).lineLimit(1)
                .padding(.horizontal, 24).frame(height: 48).wpButton()
        }
        .buttonStyle(Press())
    }
}

// WP7's DatePicker columns (Silverlight Toolkit LoopingSelector): month and day loop, the year runs from his first year to
// this one. Swiped, a column lands on a cell; tapped, a cell becomes the choice. Never past today.
struct WPDatePicker: View {
    @Binding var day: Int
    @State private var year = 2026
    @State private var month = 1
    @State private var date = 1
    private var firstYear: Int {
        let joined = Store.shared.profile.map { Calendar.current.component(.year, from: $0.registered) } ?? 2002
        return min(joined, LocalDay.parts(LocalDay.today).year)
    }
    var body: some View {
        GeometryReader { g in
            let cell = min(132, (g.size.width - 2 * 12) / 3)
            HStack(alignment: .top, spacing: 12) {
                WPLoopColumn(values: Array(1...12), value: $month, cell: cell, loops: true,
                             top: { String(format: "%02d", $0) }, foot: { Calendar.current.monthSymbols[$0 - 1].lowercased() })
                WPLoopColumn(values: Array(1...LocalDay.daysIn(month: month, year: year)), value: $date, cell: cell, loops: true,
                             top: { String(format: "%02d", $0) }, foot: { weekday($0) })
                    .id("\(year)-\(month)")
                WPLoopColumn(values: Array(firstYear...LocalDay.parts(LocalDay.today).year), value: $year, cell: cell, loops: false,
                             top: { String($0) }, foot: { _ in "" })
            }
        }
        .frame(height: 132 * 3 + 12)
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
                        .onTapGesture { withAnimation(.easeOut(duration: 0.25)) { pos = i } }
                        .id(i)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $pos, anchor: .center)
        .contentMargins(.vertical, cell + 6, for: .scrollContent)
        .scrollIndicators(.hidden)
        .frame(width: cell, height: cell * 3 + 12)
        .onAppear { pos = (reps / 2) * n + (values.firstIndex(of: value) ?? 0) }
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
                Text(top(v)).font(.zune(size: 42.667, .light)).monospacedDigit().foregroundStyle(.white.opacity(on ? 1 : 0.6))
                Spacer(minLength: 0)
                Text(foot(v)).font(.zune(size: 18.667)).foregroundStyle(.white.opacity(on ? 1 : 0.6)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
