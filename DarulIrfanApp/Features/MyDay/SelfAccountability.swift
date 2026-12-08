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
    /// The form's seven practices, in the form's order.
    static let builtIn: [AccountabilityPractice] = [
        AccountabilityPractice(id: "online-zikr", title: "Online Zikr with Hazrat ji (MZA)"),
        AccountabilityPractice(id: "tilawat", title: "Tilawat", detail: "Akram-ut-Tarajum and Akram-ut-Tafaseer"),
        AccountabilityPractice(id: "tahajjud", title: "Tahajjud"),
        AccountabilityPractice(id: "congregation", title: "Five daily prayers in congregation"),
        AccountabilityPractice(id: "istighfar", title: "Istighfar", detail: "Your prescribed or easy number"),
        AccountabilityPractice(id: "durood", title: "Durood Sharif", detail: "Your prescribed or easy number"),
        AccountabilityPractice(id: "personal-zikr", title: "Personal Zikr", detail: "At least 30 minutes"),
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
}
