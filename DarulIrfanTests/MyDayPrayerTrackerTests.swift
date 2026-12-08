import Foundation
import XCTest
@testable import DarulIrfan

/// My Day's prayer tracker (owner, 8 December 2026: "can go back up to 1 year
/// and an ability to update multiple prayers and days (Should be integrated
/// to our main prayer tracker)"): the year's reach, the month as a grid,
/// never a day to come or a prayer whose time has not begun, several days
/// and prayers set together in one write and that batch undone, all on the
/// Prayer page's own record. Android MyDayPrayerTrackerTest.
@MainActor
final class MyDayPrayerTrackerTests: XCTestCase {

    // MARK: - Fixtures

    private let utc = PrayerTrackerCalendar.calendar(timeZone: TestDates.utc)

    private func day(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0, minute: Int = 0) -> Date {
        TestDates.make(year: year, month: month, day: day, hour: hour, minute: minute, timeZone: TestDates.utc)
    }

    private func key(_ date: Date) -> String {
        DayKey.make(from: date, timeZone: TestDates.utc)
    }

    /// Tuesday 8 December 2026, one in the afternoon.
    private var now: Date { day(2026, 12, 8, hour: 13) }

    /// That day's prayer times: Fajr and Dhuhr have begun by one o'clock.
    private var today: PrayerDaySchedule {
        PrayerDaySchedule(
            date: DateComponents(year: 2026, month: 12, day: 8),
            location: TestPlaces.karachi,
            times: [
                .fajr: day(2026, 12, 8, hour: 5, minute: 30),
                .sunrise: day(2026, 12, 8, hour: 6, minute: 50),
                .dhuhr: day(2026, 12, 8, hour: 12, minute: 10),
                .asr: day(2026, 12, 8, hour: 15),
                .maghrib: day(2026, 12, 8, hour: 17, minute: 30),
                .isha: day(2026, 12, 8, hour: 19),
            ]
        )
    }

    private let five = Set(Prayer.obligatory)

    private func change(
        _ dayKey: String, _ prayer: Prayer, _ from: PrayerCompletion, _ to: PrayerCompletion
    ) -> PrayerMarkChange {
        PrayerMarkChange(dayKey: dayKey, prayer: prayer, from: from, to: to)
    }

    /// How often the listeners were told of a written mark.
    private final class Heard {
        var times = 0
        var token: NSObjectProtocol?

        func listen() {
            token = NotificationCenter.default.addObserver(
                forName: .devotionalMarksChanged, object: nil, queue: nil
            ) { [weak self] _ in self?.times += 1 }
        }

        func stop() {
            if let token { NotificationCenter.default.removeObserver(token) }
            token = nil
        }
    }

    /// The days the model asked the prayer times of.
    private final class Asked {
        var days: [Date] = []
    }

    private func makeModel(
        _ tracker: TrackerRepository,
        schedule: PrayerDaySchedule?,
        asked: Asked? = nil
    ) -> MyDayPrayerModel {
        let moment = now
        return MyDayPrayerModel(
            tracker: tracker,
            schedule: { day in
                asked?.days.append(day)
                return schedule
            },
            clock: { moment },
            calendar: utc
        )
    }

    // MARK: - One year back

    func testTheTrackerReachesBackOneYear() {
        XCTAssertEqual(PrayerYearCalendar.firstDay(today: now, calendar: utc), day(2025, 12, 8))
        XCTAssertTrue(PrayerYearCalendar.isWithinReach(now, today: now, calendar: utc))
        XCTAssertTrue(PrayerYearCalendar.isWithinReach(day(2025, 12, 8), today: now, calendar: utc))
        XCTAssertTrue(PrayerYearCalendar.isWithinReach(day(2025, 12, 8, hour: 23), today: now, calendar: utc))
        // The day before that is beyond it, and so is tomorrow.
        XCTAssertFalse(PrayerYearCalendar.isWithinReach(day(2025, 12, 7, hour: 23), today: now, calendar: utc))
        XCTAssertFalse(PrayerYearCalendar.isWithinReach(day(2026, 12, 9), today: now, calendar: utc))

        // Twelve months back, month by month, and never past this month.
        XCTAssertEqual(PrayerYearCalendar.clampedMonthOffset(0), 0)
        XCTAssertEqual(PrayerYearCalendar.clampedMonthOffset(1), 0)
        XCTAssertEqual(PrayerYearCalendar.clampedMonthOffset(-5), -5)
        XCTAssertEqual(PrayerYearCalendar.clampedMonthOffset(-12), -12)
        XCTAssertEqual(PrayerYearCalendar.clampedMonthOffset(-13), -12)
        XCTAssertEqual(PrayerYearCalendar.month(offset: 0, today: now, calendar: utc), day(2026, 12, 1))
        XCTAssertEqual(PrayerYearCalendar.month(offset: -1, today: now, calendar: utc), day(2026, 11, 1))
        XCTAssertEqual(PrayerYearCalendar.month(offset: -12, today: now, calendar: utc), day(2025, 12, 1))
        XCTAssertEqual(PrayerYearCalendar.month(offset: -40, today: now, calendar: utc), day(2025, 12, 1))
        XCTAssertEqual(PrayerYearCalendar.month(offset: 3, today: now, calendar: utc), day(2026, 12, 1))
    }

    func testOneReadCoversTheWholeReachInALeapYearToo() {
        // 366 days in all from 8 December 2025 to 8 December 2026.
        let plain = DayKey.trailing(PrayerYearCalendar.reachDays, endingAt: now, timeZone: TestDates.utc)
        XCTAssertEqual(plain.last, "2026-12-08")
        XCTAssertTrue(plain.contains(key(PrayerYearCalendar.firstDay(today: now, calendar: utc))))

        // 29 February 2028 lies between: 367 days in all, the whole of the read.
        let leapToday = day(2028, 12, 8, hour: 13)
        let leap = DayKey.trailing(PrayerYearCalendar.reachDays, endingAt: leapToday, timeZone: TestDates.utc)
        XCTAssertEqual(PrayerYearCalendar.firstDay(today: leapToday, calendar: utc), day(2027, 12, 8))
        XCTAssertEqual(leap.first, "2027-12-08")
        XCTAssertEqual(leap.last, "2028-12-08")

        // A year before 29 February is 28 February.
        XCTAssertEqual(PrayerYearCalendar.firstDay(today: day(2028, 2, 29, hour: 9), calendar: utc), day(2027, 2, 28))
    }

    // MARK: - The month as a grid

    func testAMonthIsAGridOfSaturdayFirstWeeks() {
        // December 2026 begins on a Tuesday: Saturday, Sunday and Monday stand empty before it.
        let december = PrayerYearCalendar.cells(inMonth: day(2026, 12, 1), calendar: utc)
        XCTAssertEqual(december.count, 3 + 31)
        XCTAssertEqual(december.prefix(3).filter { $0 == nil }.count, 3)
        XCTAssertEqual(december[3], day(2026, 12, 1))
        XCTAssertEqual(december.last ?? nil, day(2026, 12, 31))

        // February 2027 begins on a Monday.
        let february = PrayerYearCalendar.cells(inMonth: day(2027, 2, 1), calendar: utc)
        XCTAssertEqual(february.count, 2 + 28)
        XCTAssertEqual(february[2], day(2027, 2, 1))

        // August 2026 begins on a Saturday: nothing stands before it.
        let august = PrayerYearCalendar.cells(inMonth: day(2026, 8, 1), calendar: utc)
        XCTAssertEqual(august.count, 31)
        XCTAssertEqual(august.first ?? nil, day(2026, 8, 1))

        let days = PrayerYearCalendar.days(inMonth: day(2026, 12, 1), calendar: utc)
        XCTAssertEqual(days.count, 31)
        XCTAssertEqual(days.first.map { key($0) }, "2026-12-01")
        XCTAssertEqual(days.last.map { key($0) }, "2026-12-31")
        for date in days {
            XCTAssertEqual(utc.startOfDay(for: date), date)
        }
    }

    func testWeekdayNamesStandInTheGridsOrder() {
        var english = utc
        english.locale = Locale(identifier: "en_US_POSIX")
        XCTAssertEqual(
            PrayerYearCalendar.weekdaySymbols(calendar: english),
            ["Sat", "Sun", "Mon", "Tue", "Wed", "Thu", "Fri"]
        )
    }

    // MARK: - Never ahead of the day

    func testNeverADayToComeOrAPrayerWhoseTimeHasNotBegun() {
        func canMark(_ prayer: Prayer, on date: Date, schedule: PrayerDaySchedule?) -> Bool {
            PrayerYearCalendar.canMark(prayer, on: date, now: now, todaySchedule: schedule, calendar: utc)
        }
        // Today at one o'clock: Fajr and Dhuhr have begun, the other three have not.
        XCTAssertTrue(canMark(.fajr, on: now, schedule: today))
        XCTAssertTrue(canMark(.dhuhr, on: now, schedule: today))
        XCTAssertFalse(canMark(.asr, on: now, schedule: today))
        XCTAssertFalse(canMark(.maghrib, on: now, schedule: today))
        XCTAssertFalse(canMark(.isha, on: day(2026, 12, 8), schedule: today))
        // A prayer opens at the moment its time begins.
        let asrBegins = day(2026, 12, 8, hour: 15)
        XCTAssertTrue(PrayerYearCalendar.canMark(.asr, on: asrBegins, now: asrBegins, todaySchedule: today, calendar: utc))

        for prayer in Prayer.obligatory {
            // A day gone by is wholly open, back to the first day of the reach.
            XCTAssertTrue(canMark(prayer, on: day(2026, 12, 7), schedule: today), prayer.rawValue)
            XCTAssertTrue(canMark(prayer, on: day(2025, 12, 8), schedule: today), prayer.rawValue)
            // A day to come is closed, and so is a day older than the year.
            XCTAssertFalse(canMark(prayer, on: day(2026, 12, 9), schedule: today), prayer.rawValue)
            XCTAssertFalse(canMark(prayer, on: day(2025, 12, 7), schedule: today), prayer.rawValue)
            // With no place set there are no times: the whole of today is open.
            XCTAssertTrue(canMark(prayer, on: now, schedule: nil), prayer.rawValue)
        }
    }

    // MARK: - Several days and prayers together

    func testABatchChangesOnlyWhatMayBeMarkedAndDiffers() {
        let current: [String: [Prayer: PrayerCompletion]] = [
            "2026-12-06": [.fajr: .prayed, .dhuhr: .jamaat],
            "2026-12-08": [.fajr: .jamaat],
        ]
        let changes = PrayerBatch.changes(
            days: [
                day(2026, 12, 8),
                day(2026, 12, 6),
                day(2026, 12, 6, hour: 9),   // the same day named twice
                day(2026, 12, 9),            // a day to come
                day(2025, 12, 1),            // older than the year
            ],
            prayers: [.fajr, .dhuhr, .asr],
            mark: .jamaat,
            current: current,
            now: now,
            todaySchedule: today,
            calendar: utc
        )
        XCTAssertEqual(changes, [
            change("2026-12-06", .fajr, .prayed, .jamaat),
            change("2026-12-06", .asr, .unmarked, .jamaat),
            // Today: Fajr stands so already, and Asr has not begun.
            change("2026-12-08", .dhuhr, .unmarked, .jamaat),
        ])
        XCTAssertEqual(PrayerBatch.dayCount(changes), 2)

        // "Not marked" takes marks off, and touches nothing that carries none.
        let cleared = PrayerBatch.changes(
            days: [day(2026, 12, 6)], prayers: five, mark: .unmarked,
            current: current, now: now, todaySchedule: today, calendar: utc
        )
        XCTAssertEqual(cleared, [
            change("2026-12-06", .fajr, .prayed, .unmarked),
            change("2026-12-06", .dhuhr, .jamaat, .unmarked),
        ])

        // No prayer chosen, or sunrise alone: nothing.
        for prayers: Set<Prayer> in [[], [.sunrise]] {
            XCTAssertTrue(PrayerBatch.changes(
                days: [day(2026, 12, 6)], prayers: prayers, mark: .prayed,
                current: current, now: now, todaySchedule: today, calendar: utc
            ).isEmpty)
        }

        // The rows written for a batch carry its mark and its moment.
        let rows = PrayerBatch.entries(changes, at: now)
        XCTAssertEqual(rows.map(\.id), ["2026-12-06|fajr", "2026-12-06|asr", "2026-12-08|dhuhr"])
        XCTAssertTrue(rows.allSatisfy { $0.completion == .jamaat && $0.updatedAt == now })
    }

    func testUndoPutsBackOnlyWhatStillStandsAsTheBatchLeftIt() {
        let batch = [
            change("2026-12-06", .fajr, .prayed, .jamaat),
            change("2026-12-06", .asr, .unmarked, .jamaat),
            change("2026-12-08", .dhuhr, .unmarked, .jamaat),
        ]
        // Since the batch the person marked the 6th's Asr again by hand.
        let current: [String: [Prayer: PrayerCompletion]] = [
            "2026-12-06": [.fajr: .jamaat, .dhuhr: .jamaat, .asr: .qaza],
            "2026-12-08": [.fajr: .jamaat, .dhuhr: .jamaat],
        ]
        XCTAssertEqual(PrayerBatch.undoing(batch, current: current), [
            change("2026-12-06", .fajr, .jamaat, .prayed),
            change("2026-12-08", .dhuhr, .jamaat, .unmarked),
        ])
        XCTAssertTrue(PrayerBatch.undoing([], current: current).isEmpty)
    }

    // MARK: - The model, on the Prayer page's own record

    func testABatchIsOneWriteToldOnceAndCanBeUndone() async throws {
        let database = try await AppDatabase.inMemory()
        let tracker = TrackerRepository(database: database)
        // The Prayer page's tracker holds a mark already.
        try await tracker.savePrayerLog(
            PrayerLogEntry(dayKey: "2026-12-06", prayer: .fajr, completion: .prayed, updatedAt: day(2026, 12, 6, hour: 6))
        )
        let model = makeModel(tracker, schedule: today)
        let week = model.recentDays(7)
        XCTAssertEqual(week.map { key($0) }, [
            "2026-12-02", "2026-12-03", "2026-12-04", "2026-12-05", "2026-12-06", "2026-12-07", "2026-12-08",
        ])
        let loaded = await model.load(days: week)
        XCTAssertTrue(loaded)
        XCTAssertEqual(model.completion(for: .fajr, on: day(2026, 12, 6)), .prayed)
        XCTAssertEqual(model.prayedCount(on: day(2026, 12, 6)), 1)

        let heard = Heard()
        heard.listen()
        defer { heard.stop() }

        // Three days, all five prayers, in congregation.
        let chosen = [day(2026, 12, 6), day(2026, 12, 7), day(2026, 12, 8)]
        let made = await model.applyBatch(days: chosen, prayers: five, mark: .jamaat)
        let changes = try XCTUnwrap(made)
        // Five on the 6th and the 7th; today only the two that have begun.
        XCTAssertEqual(changes.count, 12)
        XCTAssertEqual(PrayerBatch.dayCount(changes), 3)
        XCTAssertEqual(heard.times, 1, "one batch is told once")
        XCTAssertEqual(model.lastBatch, changes)
        XCTAssertEqual(model.prayedCount(on: day(2026, 12, 7)), 5)
        XCTAssertEqual(model.prayedCount(on: day(2026, 12, 8)), 2)
        XCTAssertEqual(model.completion(for: .asr, on: day(2026, 12, 8)), .unmarked)
        XCTAssertNotNil(model.summary)

        // It is the Prayer page's own record that changed.
        let keys = chosen.map { key($0) }
        var stored = try await tracker.prayerLog(dayKeys: keys)
        XCTAssertEqual(stored.count, 12)
        XCTAssertTrue(stored.allSatisfy { $0.completion == .jamaat })

        // The same again changes nothing, tells nobody, and the undo still stands.
        let again = await model.applyBatch(days: chosen, prayers: five, mark: .jamaat)
        XCTAssertEqual(again, [])
        XCTAssertEqual(heard.times, 1)
        XCTAssertEqual(model.lastBatch, changes)

        // Undone: every prayer has the mark it had before.
        let undone = await model.undoLastBatch()
        XCTAssertTrue(undone)
        XCTAssertEqual(heard.times, 2)
        XCTAssertTrue(model.lastBatch.isEmpty)
        XCTAssertEqual(model.completion(for: .fajr, on: day(2026, 12, 6)), .prayed)
        XCTAssertEqual(model.prayedCount(on: day(2026, 12, 6)), 1)
        XCTAssertEqual(model.prayedCount(on: day(2026, 12, 7)), 0)
        XCTAssertEqual(model.prayedCount(on: day(2026, 12, 8)), 0)
        stored = try await tracker.prayerLog(dayKeys: keys)
        XCTAssertEqual(stored.filter { $0.completion != .unmarked }.map(\.id), ["2026-12-06|fajr"])
        XCTAssertEqual(stored.first { $0.id == "2026-12-06|fajr" }?.completion, .prayed)
        XCTAssertFalse(model.saveFailed)
    }

    func testABatchReadsADayItHasNotShownBeforeChangingIt() async throws {
        let database = try await AppDatabase.inMemory()
        let tracker = TrackerRepository(database: database)
        try await tracker.savePrayerLog(
            PrayerLogEntry(dayKey: "2026-03-10", prayer: .fajr, completion: .qaza, updatedAt: day(2026, 3, 11))
        )
        let model = makeModel(tracker, schedule: today)
        XCTAssertFalse(model.isLoaded(day(2026, 3, 10)))

        // Qaza on a day already marked qaza: nothing to change, nothing to undo.
        let same = await model.applyBatch(days: [day(2026, 3, 10)], prayers: [.fajr], mark: .qaza)
        XCTAssertEqual(same, [])
        XCTAssertTrue(model.isLoaded(day(2026, 3, 10)))
        XCTAssertTrue(model.lastBatch.isEmpty)

        // Prayed over it: the undo knows the mark it had.
        let made = await model.applyBatch(days: [day(2026, 3, 10)], prayers: [.fajr, .dhuhr], mark: .prayed)
        XCTAssertEqual(made, [
            change("2026-03-10", .fajr, .qaza, .prayed),
            change("2026-03-10", .dhuhr, .unmarked, .prayed),
        ])
        let undone = await model.undoLastBatch()
        XCTAssertTrue(undone)
        XCTAssertEqual(model.completion(for: .fajr, on: day(2026, 3, 10)), .qaza)
        XCTAssertEqual(model.completion(for: .dhuhr, on: day(2026, 3, 10)), .unmarked)
    }

    func testAnUndoLeavesAloneAPrayerMarkedAgainSince() async throws {
        let database = try await AppDatabase.inMemory()
        let tracker = TrackerRepository(database: database)
        let model = makeModel(tracker, schedule: today)
        let yesterday = day(2026, 12, 7)
        await model.load(days: [yesterday])

        let made = await model.applyBatch(days: [yesterday], prayers: [.fajr, .dhuhr], mark: .prayed)
        XCTAssertEqual(made?.count, 2)
        // One tap on Dhuhr since: prayed becomes in congregation.
        await model.cycle(.dhuhr, on: yesterday)
        XCTAssertEqual(model.completion(for: .dhuhr, on: yesterday), .jamaat)

        let undone = await model.undoLastBatch()
        XCTAssertTrue(undone)
        XCTAssertEqual(model.completion(for: .fajr, on: yesterday), .unmarked)
        XCTAssertEqual(model.completion(for: .dhuhr, on: yesterday), .jamaat, "the later mark is the person's")

        // Let go of, a batch is no longer offered for undoing.
        _ = await model.applyBatch(days: [yesterday], prayers: [.isha], mark: .qaza)
        XCTAssertEqual(model.lastBatch.count, 1)
        model.forgetLastBatch()
        XCTAssertTrue(model.lastBatch.isEmpty)
        let nothing = await model.undoLastBatch()
        XCTAssertTrue(nothing)
        XCTAssertEqual(model.completion(for: .isha, on: yesterday), .qaza)
    }

    func testATapIsRefusedBeforeItsTimeAndOnADayToCome() async throws {
        let database = try await AppDatabase.inMemory()
        let tracker = TrackerRepository(database: database)
        let model = makeModel(tracker, schedule: today)
        let todayStart = day(2026, 12, 8)
        let yesterday = day(2026, 12, 7)
        let tomorrow = day(2026, 12, 9)
        await model.load(days: [yesterday, todayStart, tomorrow])

        let heard = Heard()
        heard.listen()
        defer { heard.stop() }

        XCTAssertFalse(model.canMark(.asr, on: todayStart))
        XCTAssertTrue(model.canMark(.dhuhr, on: todayStart))
        XCTAssertTrue(model.canMark(.asr, on: yesterday))
        XCTAssertFalse(model.canMark(.fajr, on: tomorrow))

        // Asr has not begun, and tomorrow has not come: nothing is written.
        await model.cycle(.asr, on: todayStart)
        await model.cycle(.fajr, on: tomorrow)
        XCTAssertEqual(model.completion(for: .asr, on: todayStart), .unmarked)
        XCTAssertEqual(model.completion(for: .fajr, on: tomorrow), .unmarked)
        XCTAssertEqual(heard.times, 0)
        var stored = try await tracker.prayerLog(dayKeys: ["2026-12-07", "2026-12-08", "2026-12-09"])
        XCTAssertTrue(stored.isEmpty)

        // Dhuhr has begun: each tap moves it one mark on, and is told.
        await model.cycle(.dhuhr, on: todayStart)
        XCTAssertEqual(model.completion(for: .dhuhr, on: todayStart), .prayed)
        await model.cycle(.dhuhr, on: todayStart)
        XCTAssertEqual(model.completion(for: .dhuhr, on: todayStart), .jamaat)
        XCTAssertEqual(heard.times, 2)
        // A day gone by is wholly open.
        await model.cycle(.isha, on: yesterday)
        XCTAssertEqual(model.completion(for: .isha, on: yesterday), .prayed)
        stored = try await tracker.prayerLog(dayKeys: ["2026-12-07", "2026-12-08", "2026-12-09"])
        XCTAssertEqual(stored.map(\.id).sorted(), ["2026-12-07|isha", "2026-12-08|dhuhr"])

        // A day whose stored marks were not read yet is not written over.
        await model.cycle(.fajr, on: day(2026, 11, 1))
        XCTAssertEqual(model.completion(for: .fajr, on: day(2026, 11, 1)), .unmarked)
        XCTAssertEqual(heard.times, 3)
    }

    func testTodaysTimesAreThoseOfThePhonesOwnDay() async throws {
        let asked = Asked()
        let database = try await AppDatabase.inMemory()
        let model = makeModel(TrackerRepository(database: database), schedule: nil, asked: asked)
        // Asked for at noon of the day the marks are kept under, which names
        // the same date wherever the person's place is.
        XCTAssertTrue(model.canMark(.isha, on: day(2026, 12, 8)))
        XCTAssertEqual(asked.days, [day(2026, 12, 8, hour: 12)])
        // Another day needs no times at all.
        XCTAssertTrue(model.canMark(.isha, on: day(2026, 12, 7)))
        XCTAssertEqual(asked.days.count, 1)
    }

    func testAMarkMadeElsewhereShowsAfterAReload() async throws {
        let database = try await AppDatabase.inMemory()
        let tracker = TrackerRepository(database: database)
        let model = makeModel(tracker, schedule: today)
        await model.load(days: model.recentDays(7))
        XCTAssertEqual(model.prayedCount(on: day(2026, 12, 8)), 0)

        // The Prayer page, or a notice's button, marks Fajr.
        try await tracker.savePrayerLog(
            PrayerLogEntry(dayKey: "2026-12-08", prayer: .fajr, completion: .jamaat, updatedAt: now)
        )
        await model.reload()
        XCTAssertEqual(model.completion(for: .fajr, on: day(2026, 12, 8)), .jamaat)
        XCTAssertEqual(model.prayedCount(on: day(2026, 12, 8)), 1)
    }

    // MARK: - The tracker's rows

    func testSeveralMarksAreSavedTogether() async throws {
        let database = try await AppDatabase.inMemory()
        let tracker = TrackerRepository(database: database)
        try await tracker.savePrayerLogs([])
        try await tracker.savePrayerLogs([
            PrayerLogEntry(dayKey: "2026-12-06", prayer: .fajr, completion: .prayed, updatedAt: now),
            PrayerLogEntry(dayKey: "2026-12-06", prayer: .isha, completion: .jamaat, updatedAt: now),
            PrayerLogEntry(dayKey: "2026-12-07", prayer: .fajr, completion: .qaza, updatedAt: now),
        ])
        // A later write of the same prayer of the same day replaces its mark.
        try await tracker.savePrayerLogs([
            PrayerLogEntry(dayKey: "2026-12-06", prayer: .fajr, completion: .jamaat, updatedAt: now),
            PrayerLogEntry(dayKey: "2026-12-07", prayer: .fajr, completion: .unmarked, updatedAt: now),
        ])
        let stored = try await tracker.prayerLog(dayKeys: ["2026-12-06", "2026-12-07"])
        var byID: [String: PrayerCompletion] = [:]
        for entry in stored {
            byID[entry.id] = entry.completion
        }
        XCTAssertEqual(byID, [
            "2026-12-06|fajr": .jamaat,
            "2026-12-06|isha": .jamaat,
            "2026-12-07|fajr": .unmarked,
        ])
    }

    // MARK: - The fasting day

    func testTheFastingDaysBarRunsFromSuhoorsEndToIftar() {
        let suhoorEnds = day(2026, 12, 8, hour: 5, minute: 30)
        let iftar = day(2026, 12, 8, hour: 17, minute: 30)
        XCTAssertEqual(FastingDay.share(at: day(2026, 12, 8, hour: 4), suhoorEnds: suhoorEnds, iftar: iftar), 0)
        XCTAssertEqual(FastingDay.share(at: suhoorEnds, suhoorEnds: suhoorEnds, iftar: iftar), 0)
        XCTAssertEqual(FastingDay.share(at: day(2026, 12, 8, hour: 11, minute: 30), suhoorEnds: suhoorEnds, iftar: iftar), 0.5, accuracy: 0.0001)
        XCTAssertEqual(FastingDay.share(at: iftar, suhoorEnds: suhoorEnds, iftar: iftar), 1)
        XCTAssertEqual(FastingDay.share(at: day(2026, 12, 8, hour: 22), suhoorEnds: suhoorEnds, iftar: iftar), 1)
        // Times that make no day give an empty bar, never a broken one.
        XCTAssertEqual(FastingDay.share(at: suhoorEnds, suhoorEnds: iftar, iftar: suhoorEnds), 0)
    }
}
