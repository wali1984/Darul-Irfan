import Foundation

// How far back My Day's trackers can be changed by hand, and the one week
// every calendar of My Day draws (owner, 8 December 2026: "we should have an
// option to modify all Self accountability and other trackers for past 90
// days manually"; "Setup one rule whatever is better").
//
// The reach: today and the 89 days before it, 90 days in all. Within it a
// person can mark or clear a practice, a fast and a prayer by hand. A day
// after today is never open, and a day older than the reach is shown as it
// stands but not changed. (The prayer tracker's own year page keeps its year
// back, which holds these 90 days.) The app's own marks follow their own
// rules (`PracticeAutoMarks`).
//
// The week: Saturday to Friday, closing on Jumu'ah, as the prayer tracker on
// the Prayer page has always drawn it (`PrayerTrackerCalendar`). Every week
// row and month grid of My Day, Self-accountability, the Fasting record and
// the prayer tracker's year follows it, whatever the phone's own calendar
// says. Pure, so it is unit-tested. Android MyDayReach.

enum MyDayReach {
    /// Days that can be changed by hand: today and the 89 before it.
    static let editableDays = 90

    /// The oldest day that can be changed: 89 days before today.
    static func firstEditableDay(today: Date, calendar: Calendar) -> Date {
        let start = calendar.startOfDay(for: today)
        return calendar.date(byAdding: .day, value: -(editableDays - 1), to: start) ?? start
    }

    /// Whether `day` can be changed by hand at `today`: within the 90 days,
    /// never after today.
    static func isEditable(_ day: Date, today: Date, calendar: Calendar) -> Bool {
        let start = calendar.startOfDay(for: day)
        return start <= calendar.startOfDay(for: today) && start >= firstEditableDay(today: today, calendar: calendar)
    }

    /// The days of My Day's strip, the oldest first and today last.
    static func days(today: Date, calendar: Calendar) -> [Date] {
        let start = calendar.startOfDay(for: today)
        return (0..<editableDays).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: start) }
    }

    /// A day held within the reach: one after today becomes today, one older
    /// than the reach its first day.
    static func clamped(_ day: Date, today: Date, calendar: Calendar) -> Date {
        let start = calendar.startOfDay(for: day)
        let last = calendar.startOfDay(for: today)
        let first = firstEditableDay(today: today, calendar: calendar)
        return min(last, max(first, start))
    }
}

enum MyDayCalendar {
    /// Saturday, in the Gregorian calendar's numbering (Sunday is 1): the
    /// prayer tracker's week, closing on Jumu'ah.
    static let firstWeekday = PrayerTrackerCalendar.firstWeekday

    /// The calendar of every week and month My Day draws: Gregorian, the
    /// phone's time zone (the day keys' own), Saturday first, and the app's
    /// language for the names of the days and months.
    static func calendar(locale: Locale = .current, timeZone: TimeZone = .current) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        calendar.timeZone = timeZone
        // After the language, which may bring a week of its own.
        calendar.firstWeekday = firstWeekday
        return calendar
    }

    /// The Saturday that begins the week holding `day`. The rule is My Day's
    /// own: it does not follow whatever week the calendar itself keeps.
    static func weekStart(containing day: Date, calendar: Calendar) -> Date {
        let start = calendar.startOfDay(for: day)
        let back = (calendar.component(.weekday, from: start) - firstWeekday + 7) % 7
        return calendar.date(byAdding: .day, value: -back, to: start) ?? start
    }

    /// The seven days, Saturday first, of the week holding `day`.
    static func week(containing day: Date, calendar: Calendar) -> [Date] {
        let start = weekStart(containing: day, calendar: calendar)
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    /// The month holding `month` as a grid of weeks, Saturday first: a nil for
    /// each blank before its first day, then its days.
    static func cells(inMonth month: Date, calendar: Calendar) -> [Date?] {
        let days = PrayerYearCalendar.days(inMonth: monthStart(of: month, calendar: calendar), calendar: calendar)
        guard let first = days.first else { return [] }
        let leading = (calendar.component(.weekday, from: first) - firstWeekday + 7) % 7
        return Array(repeating: nil, count: leading) + days.map { Optional($0) }
    }

    /// The short names of the weekdays over a grid's columns, Saturday first,
    /// in the calendar's language.
    static func weekdaySymbols(calendar: Calendar) -> [String] {
        let symbols = calendar.shortWeekdaySymbols
        guard symbols.count == 7 else { return symbols }
        return (0..<7).map { symbols[($0 + firstWeekday - 1) % 7] }
    }

    /// The first day of the month holding `date`.
    static func monthStart(of date: Date, calendar: Calendar) -> Date {
        calendar.date(from: calendar.dateComponents([.year, .month], from: date)) ?? calendar.startOfDay(for: date)
    }

    /// Whether `day` is a Friday, Jumu'ah.
    static func isJumuah(_ day: Date, calendar: Calendar) -> Bool {
        calendar.component(.weekday, from: day) == 6
    }
}

/// How much of a day is marked, for the strip's small rings and the head's
/// count: the five prayers and the person's practices together. A fast is
/// shown beside them, never counted against a day: not every day is a fast.
enum MyDayProgress {
    static func done(prayed: Int, practicesDone: Int) -> Int {
        max(0, prayed) + max(0, practicesDone)
    }

    static func total(practices: Int) -> Int {
        Prayer.obligatory.count + max(0, practices)
    }

    /// From 0 to 1.
    static func share(prayed: Int, practicesDone: Int, practices: Int) -> Double {
        let whole = total(practices: practices)
        guard whole > 0 else { return 0 }
        return min(1, Double(done(prayed: prayed, practicesDone: practicesDone)) / Double(whole))
    }
}
