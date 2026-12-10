import Foundation

// My Day: a person's own tasks, notes, fasts and self-accountability marks.
//
// Everything here is private devotional and personal data. It lives in one
// file on this device, is never synced, needs no account, and is never sent
// anywhere - which is also why it is a plain file rather than a table in the
// content database that the app rebuilds from the bundle.

/// When in the day a task falls.
enum DayTaskTiming: Codable, Sendable, Equatable, Hashable {
    /// No particular time.
    case anytime
    /// A clock time.
    case clock(hour: Int, minute: Int)
    /// Minutes after a prayer's time, e.g. "after Fajr" is `.afterPrayer(.fajr, 0)`.
    case afterPrayer(Prayer, minutes: Int)
    /// Minutes before a prayer's time.
    case beforePrayer(Prayer, minutes: Int)

    var isTimed: Bool { self != .anytime }

    var prayer: Prayer? {
        switch self {
        case .afterPrayer(let prayer, _), .beforePrayer(let prayer, _): return prayer
        case .anytime, .clock: return nil
        }
    }
}

/// How a task repeats.
enum DayTaskRepeat: String, Codable, Sendable, CaseIterable, Identifiable {
    case never
    case daily
    /// Monday to Friday.
    case weekdays
    /// The same weekday as the start day.
    case weekly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .never: return "Does not repeat"
        case .daily: return "Every day"
        case .weekdays: return "Weekdays"
        case .weekly: return "Every week"
        }
    }
}

struct DayTask: Codable, Sendable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    /// The first day the task falls on (start of that day, device calendar).
    var startDay: Date
    var timing: DayTaskTiming = .anytime
    var repeatRule: DayTaskRepeat = .never
    /// Whether a local notification is scheduled for the next occurrence.
    var remind = false
    var note: String?
    /// Days ("yyyy-MM-dd") on which this task was done.
    var completedDays: Set<String> = []
    var createdAt = Date()
    /// The suggested goal it was made from (`GoalSuggestions`), if any.
    var suggestion: String?
    /// Days ("yyyy-MM-dd") whose tick the person took off by hand: the
    /// reader does not tick the goal again on such a day (`GoalTicks`).
    var handClearedDays: Set<String> = []

    /// Whether the task falls on `day` (any instant within it).
    func occurs(on day: Date, calendar: Calendar = .current) -> Bool {
        let start = calendar.startOfDay(for: startDay)
        let target = calendar.startOfDay(for: day)
        guard target >= start else { return false }
        switch repeatRule {
        case .never:
            return target == start
        case .daily:
            return true
        case .weekdays:
            let weekday = calendar.component(.weekday, from: target)
            return (2...6).contains(weekday)
        case .weekly:
            return calendar.component(.weekday, from: target) == calendar.component(.weekday, from: start)
        }
    }

    func isDone(on day: Date, calendar: Calendar = .current) -> Bool {
        completedDays.contains(DayKey.make(from: day, timeZone: calendar.timeZone))
    }
}

/// A private note, optionally tied to what it was written about.
struct DayNote: Codable, Sendable, Identifiable, Equatable {
    var id = UUID()
    var text: String
    var reference: NoteReference?
    var createdAt = Date()
    var updatedAt = Date()
}

/// What a note was written about, so it can be shown beside its source.
struct NoteReference: Codable, Sendable, Equatable, Hashable {
    enum Kind: String, Codable, Sendable {
        case ayah
        case media
        case library
    }

    var kind: Kind
    /// "2:255" for an ayah, otherwise the item's id.
    var itemID: String
    /// What to show, e.g. "Al-Baqarah 2:255".
    var label: String

    func quranReference(ayahCounts: [Int: Int]) -> DuaQuranReference? {
        guard kind == .ayah,
              itemID.range(of: #"\A[0-9]{1,3}:[0-9]{1,3}\z"#, options: .regularExpression) != nil else { return nil }
        return DuaQuranReference.parse("Quran " + itemID, ayahCounts: ayahCounts)
    }
}

/// A recorded fast.
enum FastKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case ramadan
    case qada
    case voluntary

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ramadan: return "Ramadan"
        case .qada: return "Qada (make-up)"
        case .voluntary: return "Voluntary"
        }
    }
}

/// A practice the person added to their self-accountability list.
struct OwnPractice: Codable, Sendable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var createdAt = Date()
}

/// Everything My Day keeps, as one versioned document.
struct MyDayDocument: Codable, Sendable, Equatable {
    var version = 1
    var tasks: [DayTask] = []
    var notes: [DayNote] = []
    /// Fasts by day key ("yyyy-MM-dd").
    var fasts: [String: FastKind] = [:]
    /// Self-accountability: the practices marked done on each day, by day
    /// key; a practice by its id (`SelfAccountability`).
    var practiceMarks: [String: Set<String>] = [:]
    /// Practices the person added to the list themselves.
    var ownPractices: [OwnPractice] = []
    /// The form's practices the person took off their own list.
    var hiddenPractices: Set<String> = []
    /// The marks the app made by itself (`PracticeAutoMarks`), by day key:
    /// a practice it saw done. Each is in `practiceMarks` too; this says
    /// only where the mark came from.
    var autoMarks: [String: Set<String>] = [:]
    /// Marks the person took off by hand, by day key: the app does not put
    /// such a mark back that day.
    var handCleared: [String: Set<String>] = [:]
}

// MARK: - Tolerant decoding

// The whole document is one file that every change rewrites, so a single
// entry this build cannot read (damaged, or written by a newer build with a
// field it does not know) must cost that entry at most, never everything:
// missing fields take their defaults, and an unreadable task, note or fast is
// skipped.

extension MyDayDocument {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = (try? container.decodeIfPresent(Int.self, forKey: .version)) ?? 1
        tasks = ((try? container.decodeIfPresent([Lenient<DayTask>].self, forKey: .tasks)) ?? [])
            .compactMap(\.value)
        notes = ((try? container.decodeIfPresent([Lenient<DayNote>].self, forKey: .notes)) ?? [])
            .compactMap(\.value)
        let storedFasts = (try? container.decodeIfPresent([String: Lenient<FastKind>].self, forKey: .fasts)) ?? [:]
        fasts = storedFasts.compactMapValues(\.value)
        // Written by builds from Phase 1 on; an older file has none of them.
        let storedMarks = (try? container.decodeIfPresent([String: Lenient<Set<String>>].self, forKey: .practiceMarks)) ?? [:]
        practiceMarks = storedMarks.compactMapValues(\.value).filter { !$0.value.isEmpty }
        ownPractices = ((try? container.decodeIfPresent([Lenient<OwnPractice>].self, forKey: .ownPractices)) ?? [])
            .compactMap(\.value)
        hiddenPractices = (try? container.decodeIfPresent(Set<String>.self, forKey: .hiddenPractices)) ?? []
        // Written by builds that mark by themselves; an older file has neither.
        let storedAuto = (try? container.decodeIfPresent([String: Lenient<Set<String>>].self, forKey: .autoMarks)) ?? [:]
        autoMarks = storedAuto.compactMapValues(\.value).filter { !$0.value.isEmpty }
        let storedCleared = (try? container.decodeIfPresent([String: Lenient<Set<String>>].self, forKey: .handCleared)) ?? [:]
        handCleared = storedCleared.compactMapValues(\.value).filter { !$0.value.isEmpty }
    }
}

extension OwnPractice {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? container.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        title = try container.decode(String.self, forKey: .title)
        createdAt = (try? container.decodeIfPresent(Date.self, forKey: .createdAt)) ?? Date()
    }
}

extension DayTask {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? container.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        title = try container.decode(String.self, forKey: .title)
        startDay = try container.decode(Date.self, forKey: .startDay)
        timing = (try? container.decodeIfPresent(DayTaskTiming.self, forKey: .timing)) ?? .anytime
        repeatRule = (try? container.decodeIfPresent(DayTaskRepeat.self, forKey: .repeatRule)) ?? .never
        remind = (try? container.decodeIfPresent(Bool.self, forKey: .remind)) ?? false
        note = try? container.decodeIfPresent(String.self, forKey: .note)
        completedDays = (try? container.decodeIfPresent(Set<String>.self, forKey: .completedDays)) ?? []
        createdAt = (try? container.decodeIfPresent(Date.self, forKey: .createdAt)) ?? startDay
        // Written by builds with Your Goals; an older file has neither.
        suggestion = try? container.decodeIfPresent(String.self, forKey: .suggestion)
        handClearedDays = (try? container.decodeIfPresent(Set<String>.self, forKey: .handClearedDays)) ?? []
    }
}

extension DayNote {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? container.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        text = try container.decode(String.self, forKey: .text)
        reference = try? container.decodeIfPresent(NoteReference.self, forKey: .reference)
        createdAt = (try? container.decodeIfPresent(Date.self, forKey: .createdAt)) ?? Date()
        updatedAt = (try? container.decodeIfPresent(Date.self, forKey: .updatedAt)) ?? createdAt
    }
}

/// Decodes a value or nothing, so one bad element does not fail its array.
private struct Lenient<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: Decoder) throws {
        value = try? Value(from: decoder)
    }
}
