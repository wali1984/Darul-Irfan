import Foundation
import XCTest
@testable import DarulIrfan

/// The days My Day's trackers can be changed by hand and the one week every
/// calendar of My Day draws (owner, 8 December 2026: "we should have an
/// option to modify all Self accountability and other trackers for past 90
/// days manually"; "Setup one rule whatever is better"): today and the 89
/// days before it, never a day to come; weeks from Saturday to Friday,
/// closing on Jumu'ah, whatever the phone's own calendar says. Android
/// MyDayReachTest.
final class MyDayReachTests: XCTestCase {

    // MARK: - Fixtures

    private let utc = MyDayCalendar.calendar(locale: Locale(identifier: "en_US_POSIX"), timeZone: TestDates.utc)

    private func day(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0, minute: Int = 0) -> Date {
        TestDates.make(year: year, month: month, day: day, hour: hour, minute: minute, timeZone: TestDates.utc)
    }

    /// Tuesday 8 December 2026, one in the afternoon.
    private var now: Date { day(2026, 12, 8, hour: 13) }

    // MARK: - Ninety days

    func testTodayAndTheEightyNineDaysBeforeItCanBeChanged() {
        XCTAssertEqual(MyDayReach.editableDays, 90)
        // 89 days before Tuesday 8 December 2026 is Thursday 10 September.
        XCTAssertEqual(MyDayReach.firstEditableDay(today: now, calendar: utc), day(2026, 9, 10))
        XCTAssertTrue(MyDayReach.isEditable(now, today: now, calendar: utc))
        XCTAssertTrue(MyDayReach.isEditable(day(2026, 12, 8, hour: 23, minute: 59), today: now, calendar: utc))
        XCTAssertTrue(MyDayReach.isEditable(day(2026, 12, 7), today: now, calendar: utc))
        XCTAssertTrue(MyDayReach.isEditable(day(2026, 9, 10), today: now, calendar: utc))
        XCTAssertTrue(MyDayReach.isEditable(day(2026, 9, 10, hour: 23), today: now, calendar: utc))
        XCTAssertFalse(
            MyDayReach.isEditable(day(2026, 9, 9, hour: 23, minute: 59), today: now, calendar: utc),
            "The 91st day back is shown, not changed"
        )
        XCTAssertFalse(MyDayReach.isEditable(day(2026, 3, 1), today: now, calendar: utc))
        XCTAssertFalse(MyDayReach.isEditable(day(2026, 12, 9), today: now, calendar: utc), "A day to come is never open")
        XCTAssertFalse(MyDayReach.isEditable(day(2027, 1, 1), today: now, calendar: utc))
    }

    func testTheStripHoldsTheNinetyDaysTodayLast() {
        let days = MyDayReach.days(today: now, calendar: utc)
        XCTAssertEqual(days.count, 90)
        XCTAssertEqual(days.first, day(2026, 9, 10))
        XCTAssertEqual(days.last, day(2026, 12, 8))
        for (earlier, later) in zip(days, days.dropFirst()) {
            XCTAssertEqual(utc.dateComponents([.day], from: earlier, to: later).day, 1)
        }
        XCTAssertTrue(days.allSatisfy { MyDayReach.isEditable($0, today: now, calendar: utc) })
    }

    func testAChosenDayIsHeldWithinTheReach() {
        XCTAssertEqual(MyDayReach.clamped(day(2026, 12, 20), today: now, calendar: utc), day(2026, 12, 8))
        XCTAssertEqual(MyDayReach.clamped(day(2026, 1, 1), today: now, calendar: utc), day(2026, 9, 10))
        XCTAssertEqual(MyDayReach.clamped(day(2026, 11, 3, hour: 17), today: now, calendar: utc), day(2026, 11, 3))
        XCTAssertEqual(MyDayReach.clamped(now, today: now, calendar: utc), day(2026, 12, 8))
    }

    func testTheNinetyDaysCrossAChangeOfClock() {
        // New York leaves summer time on 1 November 2026: still 90 days, each
        // its own date.
        let york = TestDates.newYork
        let calendar = MyDayCalendar.calendar(locale: Locale(identifier: "en_US_POSIX"), timeZone: york)
        let today = TestDates.make(year: 2026, month: 12, day: 8, hour: 9, timeZone: york)
        let days = MyDayReach.days(today: today, calendar: calendar)
        let keys = days.map { DayKey.make(from: $0, timeZone: york) }
        XCTAssertEqual(days.count, 90)
        XCTAssertEqual(Set(keys).count, 90)
        XCTAssertEqual(keys.first, "2026-09-10")
        XCTAssertEqual(keys.last, "2026-12-08")
        XCTAssertTrue(keys.contains("2026-11-01"))
    }

    // MARK: - Saturday to Friday

    func testEveryCalendarOfMyDayBeginsOnSaturday() {
        for identifier in ["en_US", "en_GB", "ur_PK", "ar_SA", "fr_FR"] {
            let calendar = MyDayCalendar.calendar(locale: Locale(identifier: identifier), timeZone: TestDates.utc)
            XCTAssertEqual(calendar.identifier, .gregorian, identifier)
            XCTAssertEqual(calendar.firstWeekday, 7, identifier)
        }
        XCTAssertEqual(MyDayCalendar.firstWeekday, PrayerTrackerCalendar.firstWeekday, "The Prayer page's own week")
    }

    func testAWeekRunsSaturdayToFridayClosingOnJumuah() {
        // Every day from Saturday 5 to Friday 11 December 2026 lies in one week.
        for offset in 0..<7 {
            let week = MyDayCalendar.week(containing: day(2026, 12, 5 + offset, hour: 10), calendar: utc)
            XCTAssertEqual(week.count, 7)
            XCTAssertEqual(week.first, day(2026, 12, 5))
            XCTAssertEqual(week.last, day(2026, 12, 11))
            XCTAssertEqual(utc.component(.weekday, from: week[0]), 7, "Saturday first")
            XCTAssertEqual(utc.component(.weekday, from: week[6]), 6, "Jumu'ah last")
        }
        // Saturday 12 December begins the next.
        XCTAssertEqual(MyDayCalendar.week(containing: day(2026, 12, 12), calendar: utc).first, day(2026, 12, 12))
        XCTAssertTrue(MyDayCalendar.isJumuah(day(2026, 12, 11), calendar: utc))
        XCTAssertFalse(MyDayCalendar.isJumuah(day(2026, 12, 12), calendar: utc))
        XCTAssertFalse(MyDayCalendar.isJumuah(now, calendar: utc))
    }

    func testThePhonesOwnWeekIsNotFollowed() {
        // A calendar that keeps Sunday, or Monday, first.
        for phoneFirst in [1, 2] {
            var phone = Calendar(identifier: .gregorian)
            phone.timeZone = TestDates.utc
            phone.locale = Locale(identifier: "en_US_POSIX")
            phone.firstWeekday = phoneFirst
            XCTAssertEqual(MyDayCalendar.week(containing: now, calendar: phone).first, day(2026, 12, 5))
            XCTAssertEqual(MyDayCalendar.weekStart(containing: now, calendar: phone), day(2026, 12, 5))
            XCTAssertEqual(MyDayCalendar.weekdaySymbols(calendar: phone), ["Sat", "Sun", "Mon", "Tue", "Wed", "Thu", "Fri"])
            // December 2026 opens on a Tuesday: three blanks, Saturday to Monday.
            let cells = MyDayCalendar.cells(inMonth: day(2026, 12, 1), calendar: phone)
            XCTAssertEqual(cells.count, 34)
            XCTAssertEqual(cells.prefix(3).compactMap { $0 }.count, 0)
            XCTAssertEqual(cells[3], day(2026, 12, 1))
            XCTAssertEqual(cells.last ?? nil, day(2026, 12, 31))
        }
    }

    func testAMonthGridStartsOnSaturdayFromAnyDayOfTheMonth() {
        let fromFirst = MyDayCalendar.cells(inMonth: day(2026, 12, 1), calendar: utc)
        let fromMiddle = MyDayCalendar.cells(inMonth: day(2026, 12, 17, hour: 15), calendar: utc)
        XCTAssertEqual(fromFirst, fromMiddle)
        XCTAssertEqual(MyDayCalendar.monthStart(of: day(2026, 12, 17, hour: 15), calendar: utc), day(2026, 12, 1))
        // August 2026 opens on a Saturday: no blank at all.
        let august = MyDayCalendar.cells(inMonth: day(2026, 8, 1), calendar: utc)
        XCTAssertEqual(august.first ?? nil, day(2026, 8, 1))
        XCTAssertEqual(august.count, 31)
        // The grid's columns and its weekday names agree.
        for case let cell? in fromFirst {
            let column = fromFirst.firstIndex(of: cell).map { $0 % 7 } ?? -1
            XCTAssertEqual(column, (utc.component(.weekday, from: cell) - 7 + 7) % 7)
        }
    }

    // MARK: - How much of a day is marked

    func testADayIsItsPrayersAndPracticesNeverItsFast() {
        XCTAssertEqual(MyDayProgress.total(practices: 7), 12)
        XCTAssertEqual(MyDayProgress.total(practices: 0), 5)
        XCTAssertEqual(MyDayProgress.done(prayed: 3, practicesDone: 4), 7)
        XCTAssertEqual(MyDayProgress.share(prayed: 5, practicesDone: 7, practices: 7), 1)
        XCTAssertEqual(MyDayProgress.share(prayed: 0, practicesDone: 0, practices: 7), 0)
        XCTAssertEqual(MyDayProgress.share(prayed: 3, practicesDone: 3, practices: 7), 0.5, accuracy: 0.0001)
        // A practice taken off the list keeps its marks: the share stays whole.
        XCTAssertEqual(MyDayProgress.share(prayed: 5, practicesDone: 9, practices: 7), 1)
        XCTAssertEqual(MyDayProgress.done(prayed: -1, practicesDone: -2), 0)
    }

    // MARK: - The record keeps to the reach

    @MainActor
    func testTheRecordIsChangedByHandOnlyWithinTheNinetyDays() throws {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: folder) }
        let store = MyDayStore(fileURL: folder.appendingPathComponent("my_day.json"))
        let calendar = Calendar.current
        // Noon, far from either midnight.
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: Date()) ?? Date()
        let oldest = try XCTUnwrap(calendar.date(byAdding: .day, value: -89, to: noon))
        let tooOld = try XCTUnwrap(calendar.date(byAdding: .day, value: -90, to: noon))
        let tomorrow = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: noon))

        XCTAssertTrue(store.toggleMark("tahajjud", on: oldest))
        XCTAssertTrue(store.isMarked("tahajjud", on: oldest))
        XCTAssertTrue(store.setFast(.qada, on: oldest))
        XCTAssertEqual(store.fast(on: oldest), .qada)
        XCTAssertTrue(store.toggleMark("tahajjud", on: noon))
        XCTAssertTrue(store.setFast(.voluntary, on: noon))

        let before = store.document
        XCTAssertFalse(store.toggleMark("tahajjud", on: tooOld))
        XCTAssertFalse(store.setFast(.qada, on: tooOld))
        XCTAssertFalse(store.setFast(nil, on: tooOld))
        XCTAssertFalse(store.toggleMark("durood", on: tomorrow))
        XCTAssertFalse(store.setFast(.voluntary, on: tomorrow))
        XCTAssertEqual(store.document, before, "Nothing is written for a day outside the reach")

        // The oldest day can still be put back as it was.
        XCTAssertTrue(store.toggleMark("tahajjud", on: oldest))
        XCTAssertFalse(store.isMarked("tahajjud", on: oldest))
        XCTAssertTrue(store.setFast(nil, on: oldest))
        XCTAssertNil(store.fast(on: oldest))
    }
}
