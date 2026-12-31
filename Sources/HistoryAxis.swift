import Foundation

// The history charts' time axis (12-22: "the times r seemingly random and make it hard to follow exactly when
// each reading on the chart was recorded"). Ticks on round clock times, the way Health and Stocks mark theirs:
// 1 hour every 15 minutes (:00 :15 :30 :45), 6 hours every 1 or 2 round hours (whichever gives about four labels in the
// width), 24 hours every 6 hours (12 AM, 6 AM, 12 PM, 6 PM). Every tick is a gridline; each gets its label unless the
// label would be cut by the plot's edge, when only that label goes. Short labels in the phone's own clock: "11:15" and
// "12 AM" on the hour; "7 PM" for 6 and 24 hours; 24-hour clocks "23:15", "19:00".
// Foundation only, so the build's test runs it on its own (ci/history-axis/main.swift).
enum HistoryAxis {
    struct Tick: Equatable { let date: Date; let label: String? }

    // The step for a period, in minutes, given the plot's width in points.
    static func stepMinutes(hours: Int, width: Double) -> Int {
        switch hours {
        case ...1: return 15
        case ...6: return width >= 6 * 72 ? 60 : 120  // six labels where each has 72 pt, else three
        default: return 360
        }
    }

    static func uses24Hour(_ locale: Locale) -> Bool {
        !(DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: locale) ?? "h a").contains("a")
    }

    static func label(_ d: Date, hours: Int, calendar: Calendar, locale: Locale) -> String {
        var f = Date.FormatStyle(date: .omitted, time: .omitted, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        let minute = calendar.component(.minute, from: d)
        if uses24Hour(locale) {
            f = f.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)
        } else if hours <= 1 && minute != 0 {
            // "11:15": the time with its AM/PM field taken out (amPM .omitted pads the hour, "01:45", in en_US).
            var s = d.formatted(f.hour(.defaultDigits(amPM: .abbreviated)).minute(.twoDigits).attributedStyle)
            for r in s.runs.reversed() where r.foundation.dateField == .amPM { s.removeSubrange(r.range) }
            return String(s.characters).trimmingCharacters(in: .whitespaces)
        } else {
            f = f.hour(.defaultDigits(amPM: .abbreviated))
        }
        return d.formatted(f)
    }

    // Every round time inside the domain, oldest first, each with its label or nil where it would be cut.
    // `width` is the plot's width in points; `charWidth` the label font's average character width.
    // `now` is the width of the word at the right end, which is always there: a time that would touch it keeps only its line.
    // `measure` gives a label's drawn width in points (the chart passes its own font's); without it, `charWidth` a character.
    static func ticks(domain: ClosedRange<Date>, hours: Int, width: Double, calendar: Calendar = .autoupdatingCurrent,
                      locale: Locale = .autoupdatingCurrent, charWidth: Double = 6.2, now: Double = 0, measure: ((String) -> Double)? = nil) -> [Tick] {
        let step = stepMinutes(hours: hours, width: width)
        let span = domain.upperBound.timeIntervalSince(domain.lowerBound)
        guard span > 0 else { return [] }
        // The local quarter hour (or hour) at or before the start; stepped in absolute time from there, each candidate is
        // kept by its own local clock reading, so a DST change shifts nothing off the round times.
        var c = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: domain.lowerBound)
        c.minute = step < 60 ? (c.minute ?? 0) / step * step : 0
        c.second = 0
        guard var t = calendar.date(from: c) else { return [] }
        let stride: TimeInterval = step < 60 ? Double(step) * 60 : 3600
        var out: [Tick] = []
        while t <= domain.upperBound {
            if t >= domain.lowerBound {
                let m = calendar.component(.minute, from: t), h = calendar.component(.hour, from: t)
                let round = step < 60 ? m % step == 0 : m == 0 && h % (step / 60) == 0
                if round {
                    let text = label(t, hours: hours, calendar: calendar, locale: locale)
                    let x = t.timeIntervalSince(domain.lowerBound) / span * width
                    let half = (measure?(text) ?? Double(text.count) * charWidth) / 2 + 1
                    // Centred on its line (the chart draws it so, HistoryChart's overlay): kept only if it fits inside the
                    // plot at both ends.
                    out.append(Tick(date: t, label: x - half >= 0 && x + half <= width - (now > 0 ? now + 6 : 0) ? text : nil))
                }
            }
            t = t.addingTimeInterval(stride)
        }
        return out
    }
}
