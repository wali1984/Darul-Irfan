import Foundation

// Self-accountability: the Silsila's form (owner, 2026-12-06: "to track
// their progress but stays only locally for them with no tracking or save
// options with an ability to add more sections", "Only ibadat fields no
// notes", "somewhere with easy access").
//
// The form is a month's sheet: seven practices down the side, the days across,
// a mark for each practice done. Here each day is a list the person taps: one
// tap marks a practice, another takes the mark off. Nothing is submitted and
// nothing leaves the phone: the marks live in My Day's own file with the
// tasks, notes and fasts. The person may take one of the form's practices off
// their own list and add practices of their own. Android SelfAccountability.
//
// The five daily prayers count prayed alone or in congregation (owner, 8
// December 2026: "Prayer read and congressional both fill the requirement");
// the practice keeps its old key, "congregation", so the marks already made
// stay where they are.

/// One practice of the list.
struct AccountabilityPractice: Identifiable, Equatable, Sendable {
    /// What a mark is kept under: a name for one of the form's practices, a
    /// UUID for one of the person's own.
    let id: String
    /// One of the form's: its name as a catalogue key. The person's own: the
    /// words they typed.
    let title: String
    /// The form's own words beside a practice ("minimum 30 minutes"), as a
    /// catalogue key.
    var detail: String? = nil
    var isBuiltIn = true
}

enum SelfAccountability {
    /// The form's seven practices, in the form's order. Their names are the
    /// owner's of 9 December 2026, each under a catalogue key of its own;
    /// the ids never change, so every mark, the app's own marks and the
    /// reminders' buttons stay where they are. The names before them stay in
    /// the catalogue while a Tasbih counter may still hold one
    /// (`PracticeCounters.formerTitles`).
    static let builtIn: [AccountabilityPractice] = [
        AccountabilityPractice(id: "online-zikr", title: "Daily Online Zikr with Sheikh-ul-Mukarram"),
        AccountabilityPractice(id: "tilawat", title: "Recite Qur'an", detail: "Akram-ut-Tarajum and Akram-ut-Tafaseer"),
        AccountabilityPractice(id: "tahajjud", title: "Nightly Prayer (Tahajjud)"),
        AccountabilityPractice(id: "congregation", title: "Daily Obligatory Prayers (Five Farz Prayers)", detail: "Alone or in congregation"),
        AccountabilityPractice(id: "istighfar", title: "Tasbih - Astaghfar", detail: "Your prescribed or easy number"),
        AccountabilityPractice(id: "durood", title: "Tasbih - Durood Sharif", detail: "Your prescribed or easy number"),
        AccountabilityPractice(id: "personal-zikr", title: "Your Daily Personal Zikr", detail: "At least 30 minutes"),
    ]

    /// The longest name a practice of the person's own may have.
    static let titleLimit = 60
    /// How many practices of their own a person may add.
    static let ownLimit = 20

    /// The person's list: the form's practices they kept, in the form's
    /// order, then their own in the order they added them.
    static func list(in document: MyDayDocument) -> [AccountabilityPractice] {
        builtIn.filter { !document.hiddenPractices.contains($0.id) }
            + document.ownPractices.map { AccountabilityPractice(id: $0.id.uuidString, title: $0.title, isBuiltIn: false) }
    }

    /// The practices of the list marked on the day with that key. A mark
    /// given to a practice since taken off the list is kept, not counted.
    static func marked(in document: MyDayDocument, dayKey: String) -> Set<String> {
        let listed = Set(list(in: document).map(\.id))
        return (document.practiceMarks[dayKey] ?? []).intersection(listed)
    }

    /// How a day stands, for the month's calendar.
    enum DayState: Equatable {
        case unmarked
        case partly
        case full
    }

    static func state(in document: MyDayDocument, dayKey: String) -> DayState {
        let total = list(in: document).count
        let done = marked(in: document, dayKey: dayKey).count
        if done == 0 || total == 0 { return .unmarked }
        return done >= total ? .full : .partly
    }

    /// On how many of those days a practice was marked.
    static func count(of practiceID: String, in document: MyDayDocument, dayKeys: [String]) -> Int {
        dayKeys.filter { document.practiceMarks[$0]?.contains(practiceID) == true }.count
    }

    /// A name as it is kept: trimmed, one line, within the limit; nil when
    /// nothing is left.
    static func cleanTitle(_ raw: String) -> String? {
        let oneLine = raw.components(separatedBy: .newlines).joined(separator: " ")
        let trimmed = oneLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(titleLimit))
    }

    /// The day keys of the month `date` is in, the first day first.
    static func dayKeys(inMonthOf date: Date, calendar: Calendar = .current) -> [String] {
        guard let range = calendar.range(of: .day, in: .month, for: date),
              let first = calendar.date(from: calendar.dateComponents([.year, .month], from: date)) else { return [] }
        return range.compactMap { day in
            calendar.date(byAdding: .day, value: day - 1, to: first).map { DayKey.make(from: $0, timeZone: calendar.timeZone) }
        }
    }

    // MARK: The last days

    /// The spans the summary offers: the last week and the last month.
    static let summarySpans = [7, 30]

    /// How the list stands over the last `days` days, the one `today` falls
    /// on among them: for every practice on the person's list (their own
    /// included) the days it was marked. A practice taken off the list is
    /// left out, as it is from the day's count.
    static func summary(
        in document: MyDayDocument,
        days: Int,
        endingAt today: Date,
        timeZone: TimeZone = .current
    ) -> PracticeSummary {
        let keys = DayKey.trailing(max(0, days), endingAt: today, timeZone: timeZone)
        let lines = list(in: document).map { practice in
            PracticeSummary.Line(
                practice: practice,
                days: keys.map { document.practiceMarks[$0]?.contains(practice.id) == true }
            )
        }
        return PracticeSummary(dayKeys: keys, lines: lines)
    }
}

/// The last days of the list at a glance (owner, 8 December 2026: "I should
/// be able to see the last 7 days and 30 days summary of Self Accountability
/// (including if i add any manual tasks)"). What was done, counted: nothing
/// is compared, scored or sent.
struct PracticeSummary: Equatable {
    /// One practice over the days.
    struct Line: Equatable, Identifiable {
        let practice: AccountabilityPractice
        /// One for each day, the oldest first: whether the practice was
        /// marked that day.
        let days: [Bool]

        var id: String { practice.id }
        /// On how many of the days it was marked.
        var count: Int { days.filter { $0 }.count }
    }

    /// The days looked at, the oldest first; the last is today.
    let dayKeys: [String]
    let lines: [Line]

    var span: Int { dayKeys.count }
    /// Every practice's marks over the days, together.
    var total: Int { lines.reduce(0) { $0 + $1.count } }
    /// As many marks as the list could hold over the days.
    var possible: Int { span * lines.count }
    /// From 0 to 1: the share of `possible` marked.
    var share: Double { possible > 0 ? Double(total) / Double(possible) : 0 }
}
