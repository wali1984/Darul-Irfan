import Foundation
import Observation

/// The on-device home of My Day: tasks, notes, fasts and the
/// self-accountability marks in one JSON file in Application Support,
/// protected by the device passcode, excluded from nothing and synced to
/// nowhere.
@Observable
@MainActor
final class MyDayStore {
    static let shared = MyDayStore()

    private(set) var document = MyDayDocument()
    private(set) var hasLoaded = false
    private(set) var loadFailed = false
    private(set) var recoveredFile = false
    var canRead: Bool { hasLoaded && !loadFailed }

    @ObservationIgnored private let fileURL: URL
    /// Set when the file could not be decoded and could not be moved aside
    /// either: nothing is saved over it then.
    @ObservationIgnored private var saveBlocked = false

    init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.fileURL = base.appendingPathComponent("MyDay", isDirectory: true)
                .appendingPathComponent("my_day.json")
        }
    }

    /// Reads the file once. The next save rewrites the whole file, so the
    /// store must never start empty over one it could not read: a file that
    /// is there but unreadable for now (before the first unlock after a
    /// restart) is tried again later, and one that does not decode is kept
    /// beside the new one rather than overwritten.
    func loadIfNeeded() {
        guard !hasLoaded || saveBlocked else { return }
        let manager = FileManager.default
        guard manager.fileExists(atPath: fileURL.path) else {
            hasLoaded = true
            loadFailed = false
            saveBlocked = false
            return
        }
        guard let data = try? Data(contentsOf: fileURL) else { loadFailed = true; return }
        hasLoaded = true
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            document = try decoder.decode(MyDayDocument.self, from: data)
            saveBlocked = false
            loadFailed = false
        } catch {
            let aside = fileURL.deletingLastPathComponent()
                .appendingPathComponent("my_day.unreadable-\(Int(Date().timeIntervalSince1970)).json")
            do {
                try manager.moveItem(at: fileURL, to: aside)
                recoveredFile = true
                saveBlocked = false
                loadFailed = false
            } catch {
                saveBlocked = true
                loadFailed = true
            }
        }
    }

    private func save(candidate: MyDayDocument) -> Bool {
        guard hasLoaded, !saveBlocked else {
            return false
        }
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(candidate)
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            document = candidate
            return true
        } catch {
            return false
        }
    }

    // MARK: Tasks

    func tasks(on day: Date, calendar: Calendar = .current) -> [DayTask] {
        document.tasks.filter { $0.occurs(on: day, calendar: calendar) }
    }

    // Every change loads first, so it lands on the stored document rather
    // than replacing it.

    @discardableResult
    func upsert(_ task: DayTask) -> Bool {
        loadIfNeeded()
        var candidate = document
        if let index = candidate.tasks.firstIndex(where: { $0.id == task.id }) {
            candidate.tasks[index] = task
        } else {
            candidate.tasks.append(task)
        }
        return save(candidate: candidate)
    }

    @discardableResult
    func delete(taskID: UUID) -> Bool {
        loadIfNeeded()
        var candidate = document
        candidate.tasks.removeAll { $0.id == taskID }
        return save(candidate: candidate)
    }

    /// One tap: ticks the task on that day, or takes its tick off. A tick
    /// taken off a goal the reader ticks stays off that day (`GoalTicks`).
    @discardableResult
    func toggleDone(taskID: UUID, on day: Date) -> Bool {
        loadIfNeeded()
        var candidate = document
        guard let index = candidate.tasks.firstIndex(where: { $0.id == taskID }) else { return true }
        candidate.tasks[index] = GoalTicks.toggledByHand(candidate.tasks[index], dayKey: DayKey.make(from: day))
        return save(candidate: candidate)
    }

    /// Ticks, for the day of `now`, each goal of reciting a passage that
    /// `reached` says the reader saw read to its end (`GoalTicks.ticking`):
    /// never one ticked already or unticked by hand that day. True when the
    /// file changed; the reminders are then planned again.
    @discardableResult
    func tickGoalsByApp(at now: Date = Date(), calendar: Calendar = .current, reached: (QuranPassage) -> Bool) -> Bool {
        loadIfNeeded()
        guard canRead,
              let candidate = GoalTicks.ticking(document, at: now, calendar: calendar, reached: reached),
              save(candidate: candidate) else { return false }
        NotificationCenter.default.post(name: .myDayGoalsTickedByApp, object: nil)
        return true
    }

    // MARK: Notes

    @discardableResult
    func upsert(_ note: DayNote) -> Bool {
        loadIfNeeded()
        var candidate = document
        var note = note
        note.updatedAt = Date()
        if let index = candidate.notes.firstIndex(where: { $0.id == note.id }) {
            candidate.notes[index] = note
        } else {
            candidate.notes.insert(note, at: 0)
        }
        return save(candidate: candidate)
    }

    @discardableResult
    func delete(noteID: UUID) -> Bool {
        loadIfNeeded()
        var candidate = document
        candidate.notes.removeAll { $0.id == noteID }
        return save(candidate: candidate)
    }

    func notes(about reference: NoteReference) -> [DayNote] {
        document.notes.filter { $0.reference == reference }
    }

    // MARK: Fasting

    func fast(on day: Date) -> FastKind? {
        document.fasts[DayKey.make(from: day)]
    }

    /// Records or clears the day's fast: by hand, for today and the 89 days
    /// before it only (`MyDayReach`). False for any other day.
    @discardableResult
    func setFast(_ kind: FastKind?, on day: Date) -> Bool {
        guard MyDayReach.isEditable(day, today: Date(), calendar: .current) else { return false }
        loadIfNeeded()
        var candidate = document
        candidate.fasts[DayKey.make(from: day)] = kind
        return save(candidate: candidate)
    }

    func fastCount(inYearOf date: Date, kind: FastKind? = nil, calendar: Calendar = .current) -> Int {
        let year = String(format: "%04d", calendar.component(.year, from: date))
        return document.fasts.filter { key, value in
            key.hasPrefix(year) && (kind == nil || value == kind)
        }.count
    }

    // MARK: Self-accountability

    /// The person's list of practices (`SelfAccountability.list`).
    var practices: [AccountabilityPractice] { SelfAccountability.list(in: document) }

    func isMarked(_ practiceID: String, on day: Date) -> Bool {
        document.practiceMarks[DayKey.make(from: day)]?.contains(practiceID) == true
    }

    /// How many of the list's practices are marked on that day.
    func markedCount(on day: Date) -> Int {
        SelfAccountability.marked(in: document, dayKey: DayKey.make(from: day)).count
    }

    /// Whether that day's mark of the practice is one the app made by
    /// itself (`PracticeAutoMarks`).
    func isMarkedByApp(_ practiceID: String, on day: Date) -> Bool {
        PracticeAutoMarks.isByApp(practiceID, dayKey: DayKey.make(from: day), in: document)
    }

    /// One tap: marks the practice on that day, or takes its mark off. The
    /// hand has the last word: the mark is the person's own from then on,
    /// and one taken off is not put back by the app that day. `writer` is
    /// named in the announcement, so that it can pass over its own. Only
    /// for today and the 89 days before it (`MyDayReach`): false for any
    /// other day.
    @discardableResult
    func toggleMark(_ practiceID: String, on day: Date, by writer: AnyObject? = nil) -> Bool {
        guard MyDayReach.isEditable(day, today: Date(), calendar: .current) else { return false }
        loadIfNeeded()
        let candidate = PracticeAutoMarks.toggledByHand(practiceID, dayKey: DayKey.make(from: day), in: document)
        guard save(candidate: candidate) else { return false }
        DevotionalMarks.changed(by: writer)
        return true
    }

    /// The app's own marks, in one write: a practice it saw done on a day
    /// (`adding`), and marks of its own that no longer hold (`withdrawing`).
    /// True when the file changed. Never over the person's hand: see
    /// `PracticeAutoMarks.applying`.
    @discardableResult
    func applyAppMarks(adding: [PracticeDayMark], withdrawing: [PracticeDayMark] = []) -> Bool {
        guard !adding.isEmpty || !withdrawing.isEmpty else { return false }
        loadIfNeeded()
        guard canRead,
              let candidate = PracticeAutoMarks.applying(adding: adding, withdrawing: withdrawing, to: document),
              save(candidate: candidate) else { return false }
        DevotionalMarks.changed()
        return true
    }

    /// The app marks one practice it saw done on that day.
    @discardableResult
    func markByApp(_ practiceID: String, dayKey: String) -> Bool {
        applyAppMarks(adding: [PracticeDayMark(practiceID: practiceID, dayKey: dayKey)])
    }

    /// Adds a practice of the person's own to the end of the list. False
    /// when the name is empty, the list is full, or the file was not saved.
    @discardableResult
    func addPractice(titled raw: String) -> Bool {
        loadIfNeeded()
        guard let title = SelfAccountability.cleanTitle(raw),
              document.ownPractices.count < SelfAccountability.ownLimit else { return false }
        var candidate = document
        candidate.ownPractices.append(OwnPractice(title: title))
        guard save(candidate: candidate) else { return false }
        // The list changed: what counts as every practice marked changed with it.
        DevotionalMarks.changed()
        return true
    }

    /// Takes one of the person's own practices away, with its marks.
    @discardableResult
    func deletePractice(id: UUID) -> Bool {
        loadIfNeeded()
        var candidate = document
        candidate.ownPractices.removeAll { $0.id == id }
        let key = id.uuidString
        for (day, marks) in candidate.practiceMarks where marks.contains(key) {
            let rest = marks.subtracting([key])
            candidate.practiceMarks[day] = rest.isEmpty ? nil : rest
        }
        guard save(candidate: candidate) else { return false }
        DevotionalMarks.changed()
        return true
    }

    /// Takes one of the form's practices off the person's list, or puts it
    /// back. Its marks are kept either way.
    @discardableResult
    func setPractice(_ practiceID: String, hidden: Bool) -> Bool {
        loadIfNeeded()
        guard SelfAccountability.builtIn.contains(where: { $0.id == practiceID }) else { return false }
        var candidate = document
        if hidden {
            candidate.hiddenPractices.insert(practiceID)
        } else {
            candidate.hiddenPractices.remove(practiceID)
        }
        guard save(candidate: candidate) else { return false }
        DevotionalMarks.changed()
        return true
    }

    #if DEBUG
    /// The picture tour's sample days (`MyDaySample`), in one write.
    @discardableResult
    func writeSample(_ change: (inout MyDayDocument) -> Void) -> Bool {
        loadIfNeeded()
        var candidate = document
        change(&candidate)
        guard candidate != document, save(candidate: candidate) else { return false }
        DevotionalMarks.changed()
        return true
    }
    #endif
}

// MARK: - Planning (pure)

/// A task with the time it falls on a given day (nil when untimed).
struct PlannedTask: Identifiable {
    let task: DayTask
    let time: Date?
    var id: UUID { task.id }
}

/// A day of the week ahead with the goals first due on it.
struct UpcomingDay: Identifiable {
    let day: Date
    let tasks: [DayTask]
    var id: Date { day }
}

/// Works out when a task falls, from the clock or from the day's prayer times.
enum MyDayPlanner {
    /// The time of `task` on `day`, or nil for an untimed task or when the
    /// prayer it follows has no time that day.
    static func time(
        of task: DayTask,
        on day: Date,
        schedule: PrayerDaySchedule?,
        calendar: Calendar = .current
    ) -> Date? {
        switch task.timing {
        case .anytime:
            return nil
        case .clock(let hour, let minute):
            return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)
        case .afterPrayer(let prayer, let minutes):
            return schedule?.time(for: prayer)?.addingTimeInterval(TimeInterval(minutes * 60))
        case .beforePrayer(let prayer, let minutes):
            return schedule?.time(for: prayer)?.addingTimeInterval(TimeInterval(-minutes * 60))
        }
    }

    /// Today's tasks in the order they fall: timed ones by time, then the
    /// rest, each group keeping the order they were added in.
    static func ordered(
        _ tasks: [DayTask],
        on day: Date,
        schedule: PrayerDaySchedule?,
        calendar: Calendar = .current
    ) -> [PlannedTask] {
        let timed = tasks.map { PlannedTask(task: $0, time: time(of: $0, on: day, schedule: schedule, calendar: calendar)) }
        return timed.sorted { lhs, rhs in
            switch (lhs.time, rhs.time) {
            case let (l?, r?): return l < r
            case (.some, nil): return true
            case (nil, .some): return false
            case (nil, nil): return lhs.task.createdAt < rhs.task.createdAt
            }
        }
    }

    /// The goals of the `days` days after `day`, Your Goals' "Upcoming": each
    /// goal once, under the first of those days it falls on, so a goal kept
    /// every day is not listed seven times. Days with none are left out.
    static func upcoming(
        _ tasks: [DayTask],
        after day: Date,
        days: Int = 7,
        calendar: Calendar = .current
    ) -> [UpcomingDay] {
        var placed = Set<UUID>()
        var ahead: [UpcomingDay] = []
        let start = calendar.startOfDay(for: day)
        for offset in 1...max(1, days) {
            guard let date = calendar.date(byAdding: .day, value: offset, to: start) else { continue }
            let due = tasks.filter { !placed.contains($0.id) && $0.occurs(on: date, calendar: calendar) }
            guard !due.isEmpty else { continue }
            placed.formUnion(due.map(\.id))
            ahead.append(UpcomingDay(day: date, tasks: due))
        }
        return ahead
    }

    /// The next time a task falls after `now` within the given schedules'
    /// days, skipping days already marked done.
    static func nextOccurrence(
        of task: DayTask,
        after now: Date,
        schedules: [PrayerDaySchedule],
        calendar: Calendar = .current
    ) -> Date? {
        occurrences(of: task, after: now, schedules: schedules, limit: 1, calendar: calendar).first
    }

    /// Up to `limit` times the task falls after `now`, over the nine days the
    /// schedules cover, skipping days already marked done.
    static func occurrences(
        of task: DayTask,
        after now: Date,
        schedules: [PrayerDaySchedule],
        limit: Int,
        calendar: Calendar = .current
    ) -> [Date] {
        var times: [Date] = []
        for offset in 0..<9 where times.count < limit {
            guard let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now)),
                  task.occurs(on: day, calendar: calendar),
                  !task.isDone(on: day, calendar: calendar) else { continue }
            let schedule = schedules.first { daySchedule in
                guard let date = calendar.date(from: daySchedule.date) else { return false }
                return calendar.isDate(date, inSameDayAs: day)
            }
            if let time = time(of: task, on: day, schedule: schedule, calendar: calendar), time > now {
                times.append(time)
            }
        }
        return times
    }

    /// How a task's timing reads, e.g. "After Fajr" or "15 min before Maghrib".
    static func timingText(_ timing: DayTaskTiming, resolved: Date?) -> String {
        switch timing {
        case .anytime:
            return String(localized: "Any time")
        case .clock:
            return resolved?.formatted(date: .omitted, time: .shortened) ?? ""
        case .afterPrayer(let prayer, let minutes):
            let name = String(localized: String.LocalizationValue(prayer.englishName))
            return minutes == 0
                ? String(localized: "After \(name)")
                : String(localized: "\(minutes) min after \(name)")
        case .beforePrayer(let prayer, let minutes):
            let name = String(localized: String.LocalizationValue(prayer.englishName))
            return String(localized: "\(minutes) min before \(name)")
        }
    }
}

// MARK: - Reminders

/// Keeps the next few reminders of each reminding task scheduled. A
/// repeating task used to keep only its next one, so it reminded once and
/// then waited for the app to be opened. Refreshed with the prayer alerts, so
/// a prayer-relative task follows each day's prayer times.
enum MyDayReminders {
    private static let scheduledKey = "myday.scheduledReminderIDs"

    /// Upcoming reminders kept per task.
    static let occurrencesPerTask = 7

    /// All tasks' reminders together, soonest first, so they never crowd the
    /// prayer alerts out of the 64-alert budget.
    static let totalBudget = 21

    @MainActor
    static func refresh(
        store: MyDayStore,
        notifications: any NotificationScheduling,
        schedules: [PrayerDaySchedule],
        now: Date = Date()
    ) async {
        store.loadIfNeeded()
        // A file not readable yet (before the first unlock) leaves the store
        // empty for now: that is not every task being deleted.
        guard store.hasLoaded else { return }
        let previously = Set(UserDefaults.standard.stringArray(forKey: scheduledKey) ?? [])
        let reminding = store.document.tasks.filter { $0.remind && $0.timing.isTimed }
        let soonest = reminding
            .flatMap { task in
                MyDayPlanner.occurrences(of: task, after: now, schedules: schedules, limit: occurrencesPerTask)
                    .map { (taskID: task.id, fire: $0) }
            }
            .sorted { $0.fire < $1.fire }
            .prefix(totalBudget)
        var scheduled: [String] = []
        for task in reminding {
            let id = reminderID(task.id)
            let fires = soonest.filter { $0.taskID == task.id }.map { $0.fire }
            guard let first = fires.first else {
                await notifications.cancelReminder(id: id)
                continue
            }
            await notifications.scheduleReminders(
                id: id,
                title: reminderTitle(of: task),
                body: MyDayPlanner.timingText(task.timing, resolved: first),
                at: fires
            )
            scheduled.append(id)
        }
        // Tasks deleted, finished or switched off since the last refresh.
        for stale in previously.subtracting(scheduled) {
            await notifications.cancelReminder(id: stale)
        }
        UserDefaults.standard.set(scheduled, forKey: scheduledKey)
    }

    static func reminderID(_ taskID: UUID) -> String { "myday.\(taskID.uuidString)" }

    /// A reminder's title: the goal's name as My Day shows it, so a goal
    /// still named after its suggestion is named in the language in use.
    static func reminderTitle(of task: DayTask, inUse: Bundle = .main) -> String {
        GoalSuggestions.shownTitle(of: task, inUse: inUse)
    }
}
