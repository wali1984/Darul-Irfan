import Foundation
import Observation

// My Day's prayer tracker (owner, 8 December 2026: "Add Prayer Tracker as
// well which can go back up to 1 year and an ability to update multiple
// prayers and days (Should be integrated to our main prayer tracker)").
//
// One record: the marks are the Prayer page's own (`prayer_log`, through the
// tracker repository), read and written under the same day keys, so a mark
// made here shows there and a mark made there shows here. What My Day adds
// is the reach (a year back, month by month), several days and prayers set
// together, and that batch undone.
//
// Never ahead of the day: a day after today cannot be marked, and neither
// can a prayer of today whose time has not begun (where the person's place
// is known). Android MyDayPrayerTracker.

// MARK: - The year's reach (pure)

enum PrayerYearCalendar {
    /// How many months back from this one the tracker shows.
    static let monthsBack = 12
    /// The reach in days, for one read of it: a year (a leap year too) and
    /// today.
    static let reachDays = 367

    /// The first day within reach: the same date a year ago.
    static func firstDay(today: Date, calendar: Calendar) -> Date {
        let start = calendar.startOfDay(for: today)
        return calendar.date(byAdding: .year, value: -1, to: start) ?? start
    }

    /// Whether a day lies within reach: from a year ago up to today.
    static func isWithinReach(_ day: Date, today: Date, calendar: Calendar) -> Bool {
        let start = calendar.startOfDay(for: day)
        return start <= calendar.startOfDay(for: today) && start >= firstDay(today: today, calendar: calendar)
    }

    /// Paging stays within the reach: 0 is this month, -12 the oldest.
    static func clampedMonthOffset(_ offset: Int) -> Int {
        min(0, max(-monthsBack, offset))
    }

    /// The first day of the month `offset` months from the one holding
    /// today, held within the reach.
    static func month(offset: Int, today: Date, calendar: Calendar) -> Date {
        let thisMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: today))
            ?? calendar.startOfDay(for: today)
        return calendar.date(byAdding: .month, value: clampedMonthOffset(offset), to: thisMonth) ?? thisMonth
    }

    /// The days of the month that begins at `month`.
    static func days(inMonth month: Date, calendar: Calendar) -> [Date] {
        guard let range = calendar.range(of: .day, in: .month, for: month) else { return [] }
        return range.compactMap { calendar.date(byAdding: .day, value: $0 - 1, to: month) }
    }

    /// The month as a grid of weeks: a nil for each blank before its first
    /// day. Weeks begin on the calendar's first weekday (Saturday, as the
    /// tracker's weeks do).
    static func cells(inMonth month: Date, calendar: Calendar) -> [Date?] {
        let days = days(inMonth: month, calendar: calendar)
        guard let first = days.first else { return [] }
        let weekday = calendar.component(.weekday, from: first)
        let leading = (weekday - calendar.firstWeekday + 7) % 7
        let blanks: [Date?] = Array(repeating: nil, count: leading)
        return blanks + days.map { Optional($0) }
    }

    /// The weekday names over the grid's columns, in the grid's order and
    /// in the calendar's language.
    static func weekdaySymbols(calendar: Calendar) -> [String] {
        let symbols = calendar.shortWeekdaySymbols
        guard symbols.count == 7 else { return symbols }
        return (0..<7).map { symbols[($0 + calendar.firstWeekday - 1) % 7] }
    }

    /// Whether `prayer` on `day` can be marked at `now`: a day within reach,
    /// and on today itself only a prayer whose time has begun. With no place
    /// set there are no times, and the whole of today is open, as on the
    /// Prayer page.
    static func canMark(
        _ prayer: Prayer,
        on day: Date,
        now: Date,
        todaySchedule: PrayerDaySchedule?,
        calendar: Calendar
    ) -> Bool {
        guard isWithinReach(day, today: now, calendar: calendar) else { return false }
        guard calendar.isDate(day, inSameDayAs: now) else { return true }
        guard let time = todaySchedule?.time(for: prayer) else { return true }
        return time <= now
    }
}

// MARK: - Several days and prayers together (pure)

/// One prayer of one day changed by a batch, with the mark it had.
struct PrayerMarkChange: Equatable, Sendable {
    let dayKey: String
    let prayer: Prayer
    let from: PrayerCompletion
    let to: PrayerCompletion
}

enum PrayerBatch {
    /// What setting `mark` on the chosen days and prayers changes: one entry
    /// for each prayer that may be marked and whose mark differs. Days in
    /// order, a day's prayers in the day's order; a day named twice counts
    /// once.
    static func changes(
        days: [Date],
        prayers: Set<Prayer>,
        mark: PrayerCompletion,
        current: [String: [Prayer: PrayerCompletion]],
        now: Date,
        todaySchedule: PrayerDaySchedule?,
        calendar: Calendar
    ) -> [PrayerMarkChange] {
        var seen: Set<String> = []
        var changes: [PrayerMarkChange] = []
        for day in days.sorted() {
            let key = DayKey.make(from: day, timeZone: calendar.timeZone)
            guard seen.insert(key).inserted else { continue }
            for prayer in Prayer.obligatory where prayers.contains(prayer) {
                guard PrayerYearCalendar.canMark(
                    prayer, on: day, now: now, todaySchedule: todaySchedule, calendar: calendar
                ) else { continue }
                let from = current[key]?[prayer] ?? .unmarked
                if from != mark {
                    changes.append(PrayerMarkChange(dayKey: key, prayer: prayer, from: from, to: mark))
                }
            }
        }
        return changes
    }

    /// What puts a batch back: each prayer to the mark it had, wherever its
    /// mark is still the batch's. A prayer marked again since is left alone.
    static func undoing(
        _ changes: [PrayerMarkChange],
        current: [String: [Prayer: PrayerCompletion]]
    ) -> [PrayerMarkChange] {
        changes.compactMap { change in
            let standing = current[change.dayKey]?[change.prayer] ?? .unmarked
            guard standing == change.to else { return nil }
            return PrayerMarkChange(dayKey: change.dayKey, prayer: change.prayer, from: change.to, to: change.from)
        }
    }

    /// The tracker's rows for a set of changes.
    static func entries(_ changes: [PrayerMarkChange], at now: Date) -> [PrayerLogEntry] {
        changes.map {
            PrayerLogEntry(dayKey: $0.dayKey, prayer: $0.prayer, completion: $0.to, updatedAt: now)
        }
    }

    /// On how many days a set of changes falls.
    static func dayCount(_ changes: [PrayerMarkChange]) -> Int {
        Set(changes.map(\.dayKey)).count
    }
}

// MARK: - The model

/// The prayer marks My Day shows and changes, read from and written to the
/// tracker repository the Prayer page uses.
@Observable
@MainActor
final class MyDayPrayerModel {
    @ObservationIgnored private let tracker: any TrackerRepositoryProtocol
    @ObservationIgnored private let devotionalMetrics: DevotionalMetricsSyncService?
    /// The prayer times of a day at the person's place; nil with no place.
    @ObservationIgnored private let schedule: @MainActor (Date) -> PrayerDaySchedule?
    @ObservationIgnored private let clock: () -> Date

    /// Saturday-first weeks in the phone's time zone, as the Prayer page's.
    let calendar: Calendar

    /// The marks read so far, by day key.
    private(set) var marks: [String: [Prayer: PrayerCompletion]] = [:]
    /// The days whose stored marks have been read.
    private(set) var loadedKeys: Set<String> = []
    private(set) var summary: PrayerStreakSummary?
    /// The last batch, while it can still be undone.
    private(set) var lastBatch: [PrayerMarkChange] = []
    private(set) var isSaving = false
    var saveFailed = false

    /// Reads in flight, each with the days marked while it ran.
    @ObservationIgnored private var readsInFlight: [Int: Set<String>] = [:]
    @ObservationIgnored private var readCount = 0

    init(
        tracker: any TrackerRepositoryProtocol,
        devotionalMetrics: DevotionalMetricsSyncService? = nil,
        schedule: @escaping @MainActor (Date) -> PrayerDaySchedule? = { _ in nil },
        clock: @escaping () -> Date = { Date() },
        calendar: Calendar = PrayerTrackerCalendar.calendar()
    ) {
        self.tracker = tracker
        self.devotionalMetrics = devotionalMetrics
        self.schedule = schedule
        self.clock = clock
        self.calendar = calendar
    }

    convenience init(dependencies: AppDependencies, appState: AppState) {
        self.init(
            tracker: dependencies.trackerRepository,
            devotionalMetrics: dependencies.devotionalMetrics,
            schedule: { day in
                MyDayPrayerTimes.schedule(on: day, dependencies: dependencies, appState: appState)
            }
        )
    }

    // MARK: Reading

    var now: Date { clock() }

    func dayKey(_ day: Date) -> String {
        DayKey.make(from: day, timeZone: calendar.timeZone)
    }

    func completion(for prayer: Prayer, on day: Date) -> PrayerCompletion {
        marks[dayKey(day)]?[prayer] ?? .unmarked
    }

    /// How many of the day's five are prayed, alone or in congregation.
    func prayedCount(on day: Date) -> Int {
        let dayMarks = marks[dayKey(day)] ?? [:]
        return Prayer.obligatory.filter { dayMarks[$0]?.countsAsPrayed == true }.count
    }

    func isLoaded(_ day: Date) -> Bool {
        loadedKeys.contains(dayKey(day))
    }

    func canMark(_ prayer: Prayer, on day: Date) -> Bool {
        let moment = now
        guard calendar.isDate(day, inSameDayAs: moment) else {
            return PrayerYearCalendar.isWithinReach(day, today: moment, calendar: calendar)
        }
        return PrayerYearCalendar.canMark(
            prayer, on: day, now: moment, todaySchedule: todaySchedule(at: moment), calendar: calendar
        )
    }

    /// The prayer times of the phone's own day at the person's place. Asked
    /// for at noon, which names the same date wherever the place is: the
    /// marks are kept under the phone's day, so it is that date's prayers
    /// whose times count.
    private func todaySchedule(at moment: Date) -> PrayerDaySchedule? {
        schedule(calendar.date(bySettingHour: 12, minute: 0, second: 0, of: moment) ?? moment)
    }

    /// Today and the days before it, the oldest first.
    func recentDays(_ count: Int) -> [Date] {
        let today = calendar.startOfDay(for: now)
        return (0..<count).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
    }

    /// Reads the stored marks of those days.
    @discardableResult
    func load(days: [Date]) async -> Bool {
        await read(days.map { dayKey($0) })
    }

    /// Reads again every day read so far, and the streak: a mark was made
    /// somewhere (the Prayer page, a notice's button, this page).
    func reload() async {
        if !loadedKeys.isEmpty {
            await read(Array(loadedKeys))
        }
        await readSummary()
    }

    func readSummary() async {
        let today = dayKey(now)
        if let read = try? await tracker.streakSummary(endingAt: today, windowDays: PrayerYearCalendar.reachDays) {
            summary = read
        }
    }

    // MARK: Marking

    /// One tap: the prayer's next mark (not marked, prayed, in congregation,
    /// qaza, and round again), saved under that day's key.
    func cycle(_ prayer: Prayer, on day: Date) async {
        let key = dayKey(day)
        guard loadedKeys.contains(key), canMark(prayer, on: day) else { return }
        let stamp = now
        let current = marks[key]?[prayer] ?? .unmarked
        let next = PrayerTrackerCalendar.nextMark(after: current)
        marks[key, default: [:]][prayer] = next
        noteWrite([key])
        do {
            try await tracker.savePrayerLog(
                PrayerLogEntry(dayKey: key, prayer: prayer, completion: next, updatedAt: stamp)
            )
        } catch {
            if marks[key]?[prayer] == next {
                marks[key]?[prayer] = current
            }
            saveFailed = true
            return
        }
        DevotionalMarks.changed()
        await afterWrite(reference: stamp)
    }

    /// Sets `mark` on the chosen prayers of the chosen days, in one write.
    /// Returns the changes made (none when every chosen prayer already
    /// stood so), or nil when the write failed and nothing was changed.
    @discardableResult
    func applyBatch(days: [Date], prayers: Set<Prayer>, mark: PrayerCompletion) async -> [PrayerMarkChange]? {
        let missing = days.map { dayKey($0) }.filter { !loadedKeys.contains($0) }
        if !missing.isEmpty {
            guard await read(missing) else {
                saveFailed = true
                return nil
            }
        }
        let stamp = now
        let changes = PrayerBatch.changes(
            days: days, prayers: prayers, mark: mark, current: marks,
            now: stamp, todaySchedule: todaySchedule(at: stamp), calendar: calendar
        )
        guard !changes.isEmpty else { return [] }
        guard await write(changes, at: stamp) else { return nil }
        lastBatch = changes
        return changes
    }

    /// Puts the last batch back. True when it is undone, or there was none.
    @discardableResult
    func undoLastBatch() async -> Bool {
        let back = PrayerBatch.undoing(lastBatch, current: marks)
        guard !back.isEmpty else {
            lastBatch = []
            return true
        }
        guard await write(back, at: now) else { return false }
        lastBatch = []
        return true
    }

    /// The undo is offered until the person lets it go.
    func forgetLastBatch() {
        lastBatch = []
    }

    // MARK: Private

    /// One write for a set of changes, then one notice to the listeners.
    private func write(_ changes: [PrayerMarkChange], at stamp: Date) async -> Bool {
        isSaving = true
        defer { isSaving = false }
        do {
            try await tracker.savePrayerLogs(PrayerBatch.entries(changes, at: stamp))
        } catch {
            saveFailed = true
            return false
        }
        for change in changes {
            marks[change.dayKey, default: [:]][change.prayer] = change.to
        }
        noteWrite(Set(changes.map(\.dayKey)))
        DevotionalMarks.changed()
        await afterWrite(reference: stamp)
        return true
    }

    private func afterWrite(reference: Date) async {
        await readSummary()
        await devotionalMetrics?.refresh(reference: reference)
    }

    /// A day marked while a read is in flight keeps its newer marks.
    private func noteWrite(_ keys: Set<String>) {
        for token in readsInFlight.keys {
            readsInFlight[token]?.formUnion(keys)
        }
    }

    @discardableResult
    private func read(_ keys: [String]) async -> Bool {
        guard !keys.isEmpty else { return true }
        readCount += 1
        let token = readCount
        readsInFlight[token] = []
        defer { readsInFlight[token] = nil }
        guard let entries = try? await tracker.prayerLog(dayKeys: keys) else { return false }
        marks = PrayerTrackerCalendar.merge(
            read: entries,
            keys: keys,
            into: marks,
            changedDuringRead: readsInFlight[token] ?? []
        )
        loadedKeys.formUnion(keys)
        return true
    }
}
