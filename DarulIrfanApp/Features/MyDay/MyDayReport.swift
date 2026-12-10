import Foundation

// The My Day report (owner's list of 9 December 2026, 2a: "add an option to
// share Report by Month, quarter and Year").
//
// What the person marked over a calendar month, quarter or year, counted:
// each practice on their list (their own included), the days every practice
// was marked, the five prayers, the fasts by kind, and the days their goals
// fell on and were done. Never a note, never the name of a goal or a task, no
// score and no comparison: counts only. The report is put together on the
// phone from My Day's own file and the prayer tracker, and it leaves the
// phone only when the person shares it themselves.

/// The spans a report covers.
enum MyDayReportSpan: String, CaseIterable, Identifiable, Hashable, Sendable {
    case month = "Month"
    case quarter = "Quarter"
    case year = "Year"

    var id: String { rawValue }

    /// How many months the span holds.
    var months: Int {
        switch self {
        case .month: return 1
        case .quarter: return 3
        case .year: return 12
        }
    }

    /// Its name, as a catalogue key.
    var title: String { rawValue }

    /// The way back's name for VoiceOver, as a catalogue key.
    var previousLabel: String {
        switch self {
        case .month: return "Previous month"
        case .quarter: return "Previous quarter"
        case .year: return "Previous year"
        }
    }

    /// The way forward's name for VoiceOver, as a catalogue key.
    var nextLabel: String {
        switch self {
        case .month: return "Next month"
        case .quarter: return "Next quarter"
        case .year: return "Next year"
        }
    }
}

/// One calendar month, quarter or year of the Gregorian calendar, as the
/// phone's time zone has it. Quarters run January to March, April to June,
/// July to September and October to December.
struct MyDayReportPeriod: Hashable, Sendable {
    let span: MyDayReportSpan
    let year: Int
    /// The period's first month, 1 to 12.
    let firstMonth: Int

    /// The period of that span `date` falls in, by the day it is in
    /// `calendar`'s time zone.
    static func holding(_ date: Date, span: MyDayReportSpan, calendar: Calendar) -> MyDayReportPeriod {
        let parts = gregorian(calendar.timeZone).dateComponents([.year, .month], from: date)
        return MyDayReportPeriod(span: span, year: parts.year ?? 1970, month: parts.month ?? 1)
    }

    /// The period of that span that holds `month` of `year`.
    init(span: MyDayReportSpan, year: Int, month: Int) {
        let month = min(max(month, 1), 12)
        self.span = span
        self.year = year
        switch span {
        case .month: firstMonth = month
        case .quarter: firstMonth = (month - 1) / 3 * 3 + 1
        case .year: firstMonth = 1
        }
    }

    init(span: MyDayReportSpan, year: Int, firstMonth: Int) {
        self.init(span: span, year: year, month: firstMonth)
    }

    /// The period `steps` spans later, or earlier when `steps` is negative.
    func shifted(by steps: Int) -> MyDayReportPeriod {
        let index = year * 12 + (firstMonth - 1) + steps * span.months
        let (whole, rest) = index.quotientAndRemainder(dividingBy: 12)
        // Counted down from the year's first month, even before year 0.
        let newYear = rest < 0 ? whole - 1 : whole
        let newMonth = rest < 0 ? rest + 12 : rest
        return MyDayReportPeriod(span: span, year: newYear, month: newMonth + 1)
    }

    /// The period of another span to show when the person picks it: the
    /// one holding this period's last day counted (today, while this period
    /// runs).
    func respanned(to span: MyDayReportSpan, today: Date, calendar: Calendar) -> MyDayReportPeriod {
        if isCurrent(today: today, calendar: calendar) {
            return Self.holding(today, span: span, calendar: calendar)
        }
        return MyDayReportPeriod(span: span, year: year, month: firstMonth + self.span.months - 1)
    }

    /// Every day in it, the first first: its key ("yyyy-MM-dd") and its date.
    var days: [(key: String, month: Int, day: Int)] {
        (firstMonth..<(firstMonth + span.months)).flatMap { month in
            (1...Self.length(of: month, in: year)).map { day in
                (key: Self.key(year, month, day), month: month, day: day)
            }
        }
    }

    /// Every day's key, the first first.
    var dayKeys: [String] { days.map { $0.key } }

    var firstDayKey: String { Self.key(year, firstMonth, 1) }

    var lastDayKey: String {
        let month = firstMonth + span.months - 1
        return Self.key(year, month, Self.length(of: month, in: year))
    }

    /// Whether today falls in it.
    func isCurrent(today: Date, calendar: Calendar) -> Bool {
        let todayKey = DayKey.make(from: today, timeZone: calendar.timeZone)
        return firstDayKey <= todayKey && todayKey <= lastDayKey
    }

    /// Whether the period after it has begun: the way forward stops at the
    /// period today is in.
    func hasNext(today: Date, calendar: Calendar) -> Bool {
        shifted(by: 1).firstDayKey <= DayKey.make(from: today, timeZone: calendar.timeZone)
    }

    /// The keys of the days a report counts: the whole period once it is
    /// over, its days up to today while it runs, and none before it begins.
    func countedDayKeys(today: Date, calendar: Calendar) -> [String] {
        let todayKey = DayKey.make(from: today, timeZone: calendar.timeZone)
        return dayKeys.filter { $0 <= todayKey }
    }

    /// Its name in the language of `locale`, the digits Western in every
    /// language: "December 2026", "October - December 2026", "2026".
    func label(locale: Locale) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        let names = calendar.standaloneMonthSymbols
        func name(_ month: Int) -> String {
            names.indices.contains(month - 1) ? names[month - 1] : String(month)
        }
        let year = String(self.year)
        switch span {
        case .month: return name(firstMonth) + " " + year
        case .quarter: return name(firstMonth) + " - " + name(firstMonth + 2) + " " + year
        case .year: return year
        }
    }

    // MARK: The calendar's arithmetic

    /// How many days `month` of `year` has.
    static func length(of month: Int, in year: Int) -> Int {
        switch month {
        case 2: return isLeap(year) ? 29 : 28
        case 4, 6, 9, 11: return 30
        default: return 31
        }
    }

    static func isLeap(_ year: Int) -> Bool {
        (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
    }

    private static func key(_ year: Int, _ month: Int, _ day: Int) -> String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    fileprivate static func gregorian(_ timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }
}

/// What a period holds, counted.
struct MyDayReport: Equatable {
    /// One practice of the list: on how many of the days counted it was
    /// marked.
    struct PracticeLine: Equatable, Identifiable {
        let practice: AccountabilityPractice
        let days: Int

        var id: String { practice.id }
    }

    /// The five daily prayers over the days counted.
    struct Prayers: Equatable {
        /// Marked prayed, alone or in congregation.
        let prayed: Int
        /// Five for each day counted.
        let possible: Int
        let inCongregation: Int
        let qaza: Int
    }

    /// The fasts of one kind.
    struct FastLine: Equatable, Identifiable {
        let kind: FastKind
        let days: Int

        var id: String { kind.rawValue }
    }

    /// The person's goals over the days counted, all of them together.
    struct Goals: Equatable {
        /// A day a goal was done, for each goal.
        let done: Int
        /// A day a goal fell on (or was done), for each goal.
        let planned: Int
    }

    let period: MyDayReportPeriod
    /// The days counted: the period's, up to today while it runs.
    let dayKeys: [String]
    /// Whether the period is still running.
    let isCurrent: Bool
    /// Every practice on the person's list, in the list's order. A practice
    /// taken off the list is left out, as it is from the day's count.
    let practices: [PracticeLine]
    /// The days on which every practice on the list was marked.
    let fullDays: Int
    /// Nil when the prayer tracker could not be read.
    let prayers: Prayers?
    /// Only the kinds kept in the period, in `FastKind`'s order.
    let fasts: [FastLine]
    let goals: Goals

    /// The report of `period` on `today`. `prayerLog` is the prayer
    /// tracker's record of the days counted, or nil when it could not be
    /// read.
    static func make(
        period: MyDayReportPeriod,
        document: MyDayDocument,
        prayerLog: [PrayerLogEntry]?,
        today: Date,
        calendar: Calendar
    ) -> MyDayReport {
        let todayKey = DayKey.make(from: today, timeZone: calendar.timeZone)
        let days = period.days.filter { $0.key <= todayKey }
        let keys = days.map { $0.key }
        let counted = Set(keys)

        let list = SelfAccountability.list(in: document)
        let practices = list.map { practice in
            PracticeLine(practice: practice, days: SelfAccountability.count(of: practice.id, in: document, dayKeys: keys))
        }
        let fullDays = list.isEmpty ? 0 : keys.filter { SelfAccountability.state(in: document, dayKey: $0) == .full }.count

        let prayers = prayerLog.map { log -> Prayers in
            // One mark for each prayer of each day: the latest.
            var marks: [String: PrayerLogEntry] = [:]
            for entry in log where entry.prayer.isObligatory && counted.contains(entry.dayKey) {
                if let held = marks[entry.id], held.updatedAt > entry.updatedAt { continue }
                marks[entry.id] = entry
            }
            let completions = marks.values.map(\.completion)
            return Prayers(
                prayed: completions.filter(\.countsAsPrayed).count,
                possible: keys.count * Prayer.obligatory.count,
                inCongregation: completions.filter { $0 == .jamaat }.count,
                qaza: completions.filter { $0 == .qaza }.count
            )
        }

        let fasts = FastKind.allCases.compactMap { kind -> FastLine? in
            let count = keys.filter { document.fasts[$0] == kind }.count
            return count > 0 ? FastLine(kind: kind, days: count) : nil
        }

        // Each day at noon, where no change of the clock can move it.
        let gregorian = MyDayReportPeriod.gregorian(calendar.timeZone)
        let noons = days.compactMap { day -> (key: String, date: Date)? in
            gregorian.date(from: DateComponents(year: period.year, month: day.month, day: day.day, hour: 12))
                .map { (key: day.key, date: $0) }
        }
        var done = 0
        var planned = 0
        for goal in document.tasks {
            for day in noons {
                let isDone = goal.completedDays.contains(day.key)
                if isDone { done += 1 }
                if isDone || goal.occurs(on: day.date, calendar: calendar) { planned += 1 }
            }
        }

        return MyDayReport(
            period: period,
            dayKeys: keys,
            isCurrent: period.isCurrent(today: today, calendar: calendar),
            practices: practices,
            fullDays: fullDays,
            prayers: prayers,
            fasts: fasts,
            goals: Goals(done: done, planned: planned)
        )
    }
}

/// The report in words, in one language: what the card shows, and the text
/// shared beside its picture. Numbers are in Western digits in every
/// language.
struct MyDayReportText: Equatable {
    struct Row: Equatable, Identifiable {
        let id: String
        let label: String
        let value: String
    }

    struct Section: Equatable, Identifiable {
        let id: String
        let title: String
        var rows: [Row] = []
        /// Said when there is nothing to count.
        var note: String?
    }

    /// "My Day report".
    let title: String
    /// The name the person keeps (More > Name), if any.
    let name: String?
    /// "December 2026".
    let period: String
    /// "9 days so far", "30 days".
    let days: String
    let sections: [Section]
    /// "Darul Irfan".
    let footer: String
    /// Urdu: right to left.
    let rightToLeft: Bool

    /// The words of `report` in the language of `locale`, from `strings`
    /// (the app's own, which follow the language chosen).
    init(report: MyDayReport, name: String?, locale: Locale, strings: Bundle = .main) {
        func word(_ key: String) -> String {
            strings.localizedString(forKey: key, value: key, table: nil)
        }
        func format(_ key: String, _ values: [CVarArg]) -> String {
            String(format: word(key), locale: Locale(identifier: "en_US_POSIX"), arguments: values)
        }
        func of(_ count: Int, _ total: Int) -> String { format("%lld of %lld", [count, total]) }
        func dayCount(_ count: Int) -> String { format(count == 1 ? "%lld day" : "%lld days", [count]) }

        let counted = report.dayKeys.count
        rightToLeft = DIBrand.readsUrdu(locale)
        title = word("My Day report")
        self.name = name.flatMap(PersonalProfile.cleanName)
        period = report.period.label(locale: locale)
        days = report.isCurrent
            ? format(counted == 1 ? "%lld day so far" : "%lld days so far", [counted])
            : dayCount(counted)

        var sections: [Section] = []
        if !report.practices.isEmpty {
            var rows = report.practices.map { line in
                Row(
                    id: "practice-" + line.practice.id,
                    // The form's practices by their catalogue names; the
                    // person's own as they wrote them.
                    label: line.practice.isBuiltIn ? word(line.practice.title) : line.practice.title,
                    value: of(line.days, counted)
                )
            }
            rows.append(Row(id: "full-days", label: word("Every practice marked"), value: dayCount(report.fullDays)))
            sections.append(Section(id: "practices", title: word("Self-accountability"), rows: rows))
        }
        if let prayers = report.prayers {
            sections.append(Section(id: "prayers", title: word("Prayers"), rows: [
                Row(id: "prayed", label: word("Prayed"), value: of(prayers.prayed, prayers.possible)),
                Row(id: "in-congregation", label: word("In congregation"), value: String(prayers.inCongregation)),
                Row(id: "qaza", label: word("Qaza"), value: String(prayers.qaza)),
            ]))
        }
        let fastRows = report.fasts.map { line in
            Row(id: "fast-" + line.kind.rawValue, label: word(Self.fastName(line.kind)), value: dayCount(line.days))
        }
        sections.append(Section(
            id: "fasts",
            title: word("Fasting record"),
            rows: fastRows,
            note: fastRows.isEmpty ? word("No fast recorded") : nil
        ))
        if report.goals.planned > 0 {
            sections.append(Section(id: "goals", title: word("Your Goals"), rows: [
                Row(id: "goals-done", label: word("Completed"), value: of(report.goals.done, report.goals.planned)),
            ]))
        } else {
            sections.append(Section(id: "goals", title: word("Your Goals"), note: word("Nothing planned.")))
        }
        self.sections = sections
        footer = word("Darul Irfan")
    }

    /// A kind of fast by the name the Fasting record gives it.
    static func fastName(_ kind: FastKind) -> String {
        switch kind {
        case .ramadan: return "Ramadan"
        case .qada: return "Qaza"
        case .voluntary: return "Voluntary"
        }
    }

    /// The text shared beside the picture: a line for each thing, each line
    /// begun with its language's direction mark, so Urdu reads from the
    /// right in any app it lands in, even a line that starts with a name in
    /// English letters.
    var plainText: String {
        var lines = [title]
        if let name { lines.append(name) }
        lines.append(period)
        lines.append(days)
        for section in sections {
            lines.append("")
            lines.append(section.title)
            lines += section.rows.map { $0.label + ": " + $0.value }
            if let note = section.note { lines.append(note) }
        }
        lines.append("")
        lines.append(footer)
        let mark = Self.directionMark(rightToLeft: rightToLeft)
        return lines.map { $0.isEmpty ? $0 : mark + $0 }.joined(separator: "\n")
    }

    /// The right-to-left mark (U+200F) or the left-to-right mark (U+200E),
    /// made from its number: the marks cannot be seen, so the source never
    /// holds them.
    static func directionMark(rightToLeft: Bool) -> String {
        Unicode.Scalar(rightToLeft ? UInt32(0x200F) : UInt32(0x200E)).map { String(Character($0)) } ?? ""
    }
}
