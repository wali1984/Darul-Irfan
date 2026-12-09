import Foundation
import UserNotifications
import XCTest
@testable import DarulIrfan

/// The check-ins and words of appreciation: when a prayer and the day's Zikr
/// are asked about, which days earn a word of appreciation, and what a notice
/// is written with and answered by. The rules are kept apart from the clock,
/// the marks and the notification centre (`EncouragementNotices.swift`), so
/// every time here is a fixed one on Karachi's clock, `now` is always given,
/// and so is the phone's own time zone: the simulator's makes no difference.
final class EncouragementNoticesTests: XCTestCase {

    // MARK: - Fixtures

    private static let day = "2026-01-15"

    /// One day's times on Karachi's clock.
    private static let fixtureTimes: [(prayer: Prayer, hour: Int, minute: Int)] = [
        (.fajr, 5, 0),
        (.sunrise, 6, 30),
        (.dhuhr, 12, 30),
        (.asr, 16, 0),
        (.maghrib, 18, 0),
        (.isha, 19, 30),
    ]

    /// A time on 2026-01-`day` in Karachi.
    private func karachi(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        TestDates.make(year: 2026, month: 1, day: day, hour: hour, minute: minute, timeZone: TestDates.karachi)
    }

    /// The schedule of 2026-01-`day` in Karachi. `changed` moves a prayer,
    /// and a prayer in `without` has no time that day.
    private func schedule(
        _ day: Int = 15,
        changed: [Prayer: (hour: Int, minute: Int)] = [:],
        without: Set<Prayer> = []
    ) -> PrayerDaySchedule {
        var times: [Prayer: Date] = [:]
        for entry in Self.fixtureTimes where !without.contains(entry.prayer) {
            let at: (hour: Int, minute: Int) = changed[entry.prayer] ?? (hour: entry.hour, minute: entry.minute)
            times[entry.prayer] = karachi(day, at.hour, at.minute)
        }
        return PrayerDaySchedule(
            date: DateComponents(year: 2026, month: 1, day: day),
            location: TestPlaces.karachi,
            times: times
        )
    }

    private let quote = EncouragementQuote(
        text: "The words of the ayah.", reference: "Qur'an 2:238", path: "quran/2/238"
    )

    // MARK: - When a prayer is asked about

    /// While there is still time to pray it: three quarters of an hour
    /// before its time ends.
    func testAPrayerIsAskedAboutBeforeItsTimeEnds() {
        let day = schedule()
        XCTAssertEqual(EncouragementPlan.checkInTime(for: .fajr, in: day), karachi(15, 5, 45))
        XCTAssertEqual(EncouragementPlan.checkInTime(for: .dhuhr, in: day), karachi(15, 15, 15))
        XCTAssertEqual(EncouragementPlan.checkInTime(for: .asr, in: day), karachi(15, 17, 15))
        XCTAssertEqual(EncouragementPlan.checkInTime(for: .maghrib, in: day), karachi(15, 18, 45))
        XCTAssertNil(EncouragementPlan.checkInTime(for: .sunrise, in: day), "Sunrise is not one of the five prayers")
    }

    /// A time shorter than an hour and a half is asked about halfway
    /// through it, so the question never comes before the time has begun.
    func testAShortTimeIsAskedAboutHalfwayThrough() {
        let shortMaghrib = schedule(changed: [.isha: (hour: 19, minute: 0)])
        XCTAssertEqual(EncouragementPlan.checkInTime(for: .maghrib, in: shortMaghrib), karachi(15, 18, 30))
        let shortFajr = schedule(changed: [.sunrise: (hour: 5, minute: 40)])
        XCTAssertEqual(EncouragementPlan.checkInTime(for: .fajr, in: shortFajr), karachi(15, 5, 20))
    }

    /// Isha's time runs through the night: it is asked about at ten in the
    /// evening, or three quarters of an hour after it begins when that is
    /// later.
    func testIshaIsAskedAboutInTheEvening() {
        XCTAssertEqual(EncouragementPlan.checkInTime(for: .isha, in: schedule()), karachi(15, 22, 0))
        let lateIsha = schedule(changed: [.isha: (hour: 21, minute: 40)])
        XCTAssertEqual(EncouragementPlan.checkInTime(for: .isha, in: lateIsha), karachi(15, 22, 25))
    }

    /// Without its own time, without the time that ends it, or with an end
    /// that does not come after it, a prayer is not asked about that day.
    func testAPrayerWithoutAnEndIsNotAskedAbout() {
        XCTAssertNil(EncouragementPlan.checkInTime(for: .dhuhr, in: schedule(without: [.asr])))
        XCTAssertNil(EncouragementPlan.checkInTime(for: .dhuhr, in: schedule(without: [.dhuhr])))
        XCTAssertNil(EncouragementPlan.checkInTime(for: .isha, in: schedule(without: [.isha])))
        // A wrapped time, as high latitudes can give: Asr set before Dhuhr.
        let wrapped = schedule(changed: [.asr: (hour: 12, minute: 0)])
        XCTAssertNil(EncouragementPlan.checkInTime(for: .dhuhr, in: wrapped))
    }

    /// A prayer's time ends when the next begins, and Fajr's at sunrise.
    func testAPrayersTimeEndsWhenTheNextBegins() {
        let day = schedule()
        XCTAssertEqual(EncouragementPlan.end(of: .fajr, in: day), karachi(15, 6, 30))
        XCTAssertEqual(EncouragementPlan.end(of: .dhuhr, in: day), karachi(15, 16, 0))
        XCTAssertEqual(EncouragementPlan.end(of: .asr, in: day), karachi(15, 18, 0))
        XCTAssertEqual(EncouragementPlan.end(of: .maghrib, in: day), karachi(15, 19, 30))
        XCTAssertNil(EncouragementPlan.end(of: .isha, in: day))
        XCTAssertNil(EncouragementPlan.end(of: .sunrise, in: day))
    }

    /// A prayer's mark is kept under the day on the phone's own clock, as
    /// the tracker keeps it: Fajr in Karachi is the evening before on a
    /// phone whose clock is New York's.
    func testAPrayersDayIsTheDayOnThePhonesClock() {
        let day = schedule()
        XCTAssertEqual(EncouragementPlan.dayKey(of: .fajr, in: day, keyZone: TestDates.karachi), "2026-01-15")
        XCTAssertEqual(EncouragementPlan.dayKey(of: .fajr, in: day, keyZone: TestDates.newYork), "2026-01-14")
        XCTAssertEqual(EncouragementPlan.dayKey(of: .dhuhr, in: day, keyZone: TestDates.newYork), "2026-01-15")
        XCTAssertNil(EncouragementPlan.dayKey(of: .asr, in: schedule(without: [.asr]), keyZone: TestDates.karachi))
    }

    // MARK: - The prayer check-ins of a day

    /// One for each of the five prayers, in the order they come.
    func testEveryUnmarkedPrayerStillAheadIsAskedAbout() {
        let planned = EncouragementPlan.prayerCheckIns(
            schedules: [schedule()], marks: [:], days: [Self.day],
            now: karachi(15, 0), keyZone: TestDates.karachi
        )
        XCTAssertEqual(planned.map(\.identifier), [
            "nudge|prayer|2026-01-15|fajr",
            "nudge|prayer|2026-01-15|dhuhr",
            "nudge|prayer|2026-01-15|asr",
            "nudge|prayer|2026-01-15|maghrib",
            "nudge|prayer|2026-01-15|isha",
        ])
        XCTAssertEqual(planned.map(\.fireDate), [
            karachi(15, 5, 45), karachi(15, 15, 15), karachi(15, 17, 15), karachi(15, 18, 45), karachi(15, 22, 0),
        ])
        // Each names when its time ends; Isha, asked about in the evening,
        // names none.
        XCTAssertEqual(planned.map(\.until), [
            karachi(15, 6, 30), karachi(15, 16, 0), karachi(15, 18, 0), karachi(15, 19, 30), nil,
        ])
        // Before eight in the morning a check-in comes without a sound.
        XCTAssertEqual(planned.map(\.quiet), [true, false, false, false, false])
        // Each starts at its own item of the pool: the day's own (15 January
        // is day 14), and one further on for each prayer.
        XCTAssertEqual(planned.map(\.turn), [14, 15, 16, 17, 18])
    }

    /// A prayer that carries any mark (prayed, in congregation, Qaza) is
    /// not asked about.
    func testAMarkedPrayerIsNotAskedAbout() {
        let marks: [String: [Prayer: PrayerCompletion]] = [
            Self.day: [.fajr: .prayed, .dhuhr: .jamaat, .asr: .qaza, .maghrib: .unmarked],
        ]
        let planned = EncouragementPlan.prayerCheckIns(
            schedules: [schedule()], marks: marks, days: [Self.day],
            now: karachi(15, 0), keyZone: TestDates.karachi
        )
        XCTAssertEqual(planned.map(\.identifier), [
            "nudge|prayer|2026-01-15|maghrib",
            "nudge|prayer|2026-01-15|isha",
        ])
    }

    /// Only a time still ahead is planned.
    func testATimeAlreadyPastIsNotPlanned() {
        let atTheMinute = EncouragementPlan.prayerCheckIns(
            schedules: [schedule()], marks: [:], days: [Self.day],
            now: karachi(15, 15, 15), keyZone: TestDates.karachi
        )
        XCTAssertEqual(atTheMinute.map(\.identifier), [
            "nudge|prayer|2026-01-15|asr",
            "nudge|prayer|2026-01-15|maghrib",
            "nudge|prayer|2026-01-15|isha",
        ])
        let aMinuteBefore = EncouragementPlan.prayerCheckIns(
            schedules: [schedule()], marks: [:], days: [Self.day],
            now: karachi(15, 15, 14), keyZone: TestDates.karachi
        )
        XCTAssertEqual(aMinuteBefore.first?.identifier, "nudge|prayer|2026-01-15|dhuhr")
        let afterAll = EncouragementPlan.prayerCheckIns(
            schedules: [schedule()], marks: [:], days: [Self.day],
            now: karachi(15, 23, 0), keyZone: TestDates.karachi
        )
        XCTAssertTrue(afterAll.isEmpty)
    }

    /// Only the days asked for are planned, and a prayer is asked about
    /// once however many schedules hold its day.
    func testOnlyTheDaysAskedForArePlannedAndEachPrayerOnce() {
        let planned = EncouragementPlan.prayerCheckIns(
            schedules: [schedule(15), schedule(16), schedule(16)], marks: [:], days: ["2026-01-16"],
            now: karachi(15, 0), keyZone: TestDates.karachi
        )
        XCTAssertEqual(planned.count, 5)
        XCTAssertTrue(planned.allSatisfy { $0.identifier.hasPrefix("nudge|prayer|2026-01-16|") })
        XCTAssertEqual(Set(planned.map(\.identifier)).count, 5)

        let none = EncouragementPlan.prayerCheckIns(
            schedules: [schedule(15)], marks: [:], days: [],
            now: karachi(15, 0), keyZone: TestDates.karachi
        )
        XCTAssertTrue(none.isEmpty)
    }

    /// A city elsewhere is chosen: prayer times are Karachi's, the phone's
    /// clock is New York's. The day a prayer falls on is the phone's (its
    /// 15 January holds Karachi's Dhuhr to Isha of the 15th and its Fajr of
    /// the 16th), and so are the hours a check-in is silent in, because the
    /// person is where the phone is.
    func testWithACityElsewhereTheDayAndTheQuietHoursAreThePhones() {
        let planned = EncouragementPlan.prayerCheckIns(
            schedules: [schedule(15), schedule(16)], marks: [:], days: [Self.day],
            now: karachi(15, 0), keyZone: TestDates.newYork
        )
        XCTAssertEqual(planned.map(\.identifier), [
            "nudge|prayer|2026-01-15|dhuhr",
            "nudge|prayer|2026-01-15|asr",
            "nudge|prayer|2026-01-15|maghrib",
            "nudge|prayer|2026-01-15|isha",
            "nudge|prayer|2026-01-15|fajr",
        ])
        XCTAssertEqual(planned.map(\.fireDate), [
            karachi(15, 15, 15), karachi(15, 17, 15), karachi(15, 18, 45), karachi(15, 22, 0), karachi(16, 5, 45),
        ])
        // In New York those are 5:15 and 7:15 in the morning, 8:45, noon,
        // and 7:45 in the evening.
        XCTAssertEqual(planned.map(\.quiet), [true, true, false, false, false])
    }

    /// Silent before eight in the morning and after half past ten at night.
    func testACheckInIsSilentEarlyAndLate() {
        func quiet(_ hour: Int, _ minute: Int) -> Bool {
            EncouragementRules.isQuiet(karachi(15, hour, minute), timeZone: TestDates.karachi)
        }
        XCTAssertTrue(quiet(0, 0))
        XCTAssertTrue(quiet(7, 59))
        XCTAssertFalse(quiet(8, 0))
        XCTAssertFalse(quiet(13, 0))
        XCTAssertFalse(quiet(22, 30))
        XCTAssertTrue(quiet(22, 31))
        XCTAssertTrue(quiet(23, 15))

        // One instant on two clocks: 8:31 in the morning in Karachi is
        // 22:31 the evening before in New York.
        XCTAssertFalse(EncouragementRules.isQuiet(karachi(15, 8, 31), timeZone: TestDates.karachi))
        XCTAssertTrue(EncouragementRules.isQuiet(karachi(15, 8, 31), timeZone: TestDates.newYork))
    }

    // MARK: - The Zikr check-in

    /// At nine in the evening; half an hour after that evening's Daily Zikr
    /// ends when that is later; never after half past ten.
    func testTheZikrCheckInComesInTheEvening() {
        let noon = karachi(15, 12)
        func time(_ dailyZikrEnds: [Date]) -> Date? {
            EncouragementPlan.zikrCheckInTime(on: noon, dailyZikrEnds: dailyZikrEnds, timeZone: TestDates.karachi)
        }
        XCTAssertEqual(time([]), karachi(15, 21, 0))
        XCTAssertEqual(time([karachi(15, 20, 50)]), karachi(15, 21, 20))
        XCTAssertEqual(time([karachi(15, 20, 10)]), karachi(15, 21, 0), "Half an hour after it is still before nine")
        XCTAssertEqual(time([karachi(15, 22, 20)]), karachi(15, 22, 30))
        // A Zikr that ended in the afternoon, or on another day, is not
        // this evening's.
        XCTAssertEqual(time([karachi(15, 16, 30)]), karachi(15, 21, 0))
        XCTAssertEqual(time([karachi(14, 21, 45), karachi(16, 21, 45)]), karachi(15, 21, 0))
        // The latest of several.
        XCTAssertEqual(time([karachi(15, 20, 40), karachi(15, 20, 55)]), karachi(15, 21, 25))
    }

    /// One for each day that has a Zikr practice on the list and none
    /// marked.
    func testTheZikrCheckInIsPlannedWhileNoZikrIsMarked() {
        let listed: Set<String> = ["online-zikr", "tilawat", "personal-zikr"]
        let days = [karachi(15, 12), karachi(16, 12)]

        let planned = EncouragementPlan.zikrCheckIns(
            days: days, listed: listed, practiceMarks: [:], dailyZikrEnds: [],
            timeZone: TestDates.karachi, now: karachi(15, 12)
        )
        XCTAssertEqual(planned.map(\.kind), [
            .zikrCheckIn(dayKey: "2026-01-15", online: true, personal: true),
            .zikrCheckIn(dayKey: "2026-01-16", online: true, personal: true),
        ])
        XCTAssertEqual(planned.map(\.identifier), ["nudge|zikr|2026-01-15", "nudge|zikr|2026-01-16"])
        XCTAssertEqual(planned.map(\.fireDate), [karachi(15, 21), karachi(16, 21)])
        XCTAssertEqual(planned.map(\.turn), [14, 15])
        XCTAssertEqual(planned.map(\.quiet), [false, false])

        // A day with a Zikr marked is not asked about; a mark of another
        // practice is no Zikr.
        let marked = EncouragementPlan.zikrCheckIns(
            days: days, listed: listed,
            practiceMarks: ["2026-01-15": ["personal-zikr"], "2026-01-16": ["tilawat"]],
            dailyZikrEnds: [], timeZone: TestDates.karachi, now: karachi(15, 12)
        )
        XCTAssertEqual(marked.map(\.identifier), ["nudge|zikr|2026-01-16"])

        // At nine in the evening today's is no longer ahead.
        let atNine = EncouragementPlan.zikrCheckIns(
            days: days, listed: listed, practiceMarks: [:], dailyZikrEnds: [],
            timeZone: TestDates.karachi, now: karachi(15, 21)
        )
        XCTAssertEqual(atNine.map(\.identifier), ["nudge|zikr|2026-01-16"])
    }

    /// The check-in offers a mark for each Zikr practice on the person's
    /// list, and is not planned for a list without one.
    func testTheZikrCheckInOffersTheZikrPracticesOnTheList() {
        func kinds(_ listed: Set<String>) -> [EncouragementNoticeKind] {
            EncouragementPlan.zikrCheckIns(
                days: [karachi(15, 12)], listed: listed, practiceMarks: [:], dailyZikrEnds: [],
                timeZone: TestDates.karachi, now: karachi(15, 12)
            ).map(\.kind)
        }
        XCTAssertEqual(kinds(["online-zikr"]), [.zikrCheckIn(dayKey: Self.day, online: true, personal: false)])
        XCTAssertEqual(
            kinds(["personal-zikr", "tilawat"]), [.zikrCheckIn(dayKey: Self.day, online: false, personal: true)]
        )
        XCTAssertEqual(kinds(["tilawat", "durood"]), [])
        XCTAssertEqual(kinds([]), [])
    }

    /// The two Zikr practices the rules name are the form's own.
    func testTheZikrPracticesAreTheOnesOfSelfAccountability() {
        let form = Set(SelfAccountability.builtIn.map(\.id))
        XCTAssertTrue(form.contains(EncouragementRules.onlineZikr))
        XCTAssertTrue(form.contains(EncouragementRules.personalZikr))
        XCTAssertEqual(EncouragementRules.zikrPractices, [EncouragementRules.onlineZikr, EncouragementRules.personalZikr])
    }

    /// Check-ins come while a record is being kept: a mark within the days
    /// looked at, or the check-ins first switched on within them.
    func testCheckInsComeOnlyWhileARecordIsKept() {
        let window = ["2026-01-15", "2026-01-14", "2026-01-13"]
        XCTAssertFalse(EncouragementPlan.recordKept(window: window, since: nil) { _ in false })
        XCTAssertTrue(EncouragementPlan.recordKept(window: window, since: nil) { $0 == "2026-01-13" })
        XCTAssertFalse(EncouragementPlan.recordKept(window: window, since: nil) { $0 == "2026-01-12" })
        // The first days after they are switched on, before anything is
        // marked.
        XCTAssertTrue(EncouragementPlan.recordKept(window: window, since: "2026-01-14") { _ in false })
        XCTAssertFalse(EncouragementPlan.recordKept(window: window, since: "2026-01-10") { _ in false })
    }

    // MARK: - Words of appreciation

    /// A prayer counts as answered with any mark; a day's prayers are done
    /// when all five are prayed, alone or in congregation.
    func testADaysPrayersAreDoneWhenAllFiveArePrayed() {
        XCTAssertFalse(EncouragementRules.isAnswered(nil))
        XCTAssertFalse(EncouragementRules.isAnswered(.unmarked))
        XCTAssertTrue(EncouragementRules.isAnswered(.prayed))
        XCTAssertTrue(EncouragementRules.isAnswered(.jamaat))
        XCTAssertTrue(EncouragementRules.isAnswered(.qaza))

        var marks: [Prayer: PrayerCompletion] = [
            .fajr: .prayed, .dhuhr: .jamaat, .asr: .prayed, .maghrib: .jamaat, .isha: .prayed,
        ]
        XCTAssertTrue(EncouragementRules.isComplete(marks))
        marks[.asr] = .qaza
        XCTAssertFalse(EncouragementRules.isComplete(marks), "A prayer to make up is answered, and not yet prayed")
        marks[.asr] = nil
        XCTAssertFalse(EncouragementRules.isComplete(marks))
        XCTAssertFalse(EncouragementRules.isComplete(nil))
    }

    /// A Zikr practice marked is the day's Zikr; every practice of a list
    /// of two or more is "every practice".
    func testWhenADaysZikrAndPracticesAreDone() {
        XCTAssertFalse(EncouragementPlan.zikrDone(marks: nil))
        XCTAssertFalse(EncouragementPlan.zikrDone(marks: ["tilawat"]))
        XCTAssertTrue(EncouragementPlan.zikrDone(marks: ["online-zikr"]))
        XCTAssertTrue(EncouragementPlan.zikrDone(marks: ["tilawat", "personal-zikr"]))

        XCTAssertTrue(EncouragementPlan.practicesDone(listed: ["tilawat", "durood"], marks: ["tilawat", "durood"]))
        XCTAssertTrue(EncouragementPlan.practicesDone(listed: ["tilawat", "durood"], marks: ["durood", "gone", "tilawat"]))
        XCTAssertFalse(EncouragementPlan.practicesDone(listed: ["tilawat", "durood"], marks: ["tilawat"]))
        XCTAssertFalse(EncouragementPlan.practicesDone(listed: ["tilawat", "durood"], marks: nil))
        XCTAssertFalse(
            EncouragementPlan.practicesDone(listed: ["tilawat"], marks: ["tilawat"]),
            "One practice alone is not every practice"
        )
        XCTAssertFalse(EncouragementPlan.practicesDone(listed: [], marks: []))
    }

    /// A run is the days in a row that are marked, counted back from the
    /// newest.
    func testARunIsCountedBackFromTheNewestDay() {
        let days = ["2026-01-15", "2026-01-14", "2026-01-13", "2026-01-12"]
        let marked: Set<String> = ["2026-01-15", "2026-01-14", "2026-01-12"]
        XCTAssertEqual(EncouragementRules.run(over: days) { marked.contains($0) }, 2)
        XCTAssertEqual(EncouragementRules.run(over: days) { $0 != "2026-01-15" }, 0)
        XCTAssertEqual(EncouragementRules.run(over: days) { _ in true }, 4)
        XCTAssertEqual(EncouragementRules.run(over: []) { _ in true }, 0)
    }

    /// The runs that are marked. A run longer than the days counted is
    /// beyond counting and marks no day, so a word is never repeated daily.
    func testTheRunsOfDaysThatAreMarked() {
        let marked = (1...460).filter { EncouragementRules.isMilestone($0) }
        XCTAssertEqual(marked, [3, 7, 14, 21, 30, 40, 50, 60, 75, 100, 150, 200, 250, 300, 350, 400])
        XCTAssertFalse(EncouragementRules.isMilestone(0))
        XCTAssertFalse(EncouragementRules.isMilestone(EncouragementRules.longestRun + 1))
    }

    /// A word on a run's first day, one when it reaches a mark, none on the
    /// days between: not every day, so it stays a word worth reading.
    func testAWordIsEarnedOnTheFirstDayAndAtEachMark() {
        XCTAssertNil(EncouragementPlan.appreciation(for: .prayers, run: 0, dayKey: Self.day))
        XCTAssertEqual(
            EncouragementPlan.appreciation(for: .prayers, run: 1, dayKey: Self.day), .done(.prayers, dayKey: Self.day)
        )
        XCTAssertNil(EncouragementPlan.appreciation(for: .prayers, run: 2, dayKey: Self.day))
        XCTAssertEqual(
            EncouragementPlan.appreciation(for: .zikr, run: 3, dayKey: Self.day), .run(.zikr, days: 3, dayKey: Self.day)
        )
        XCTAssertNil(EncouragementPlan.appreciation(for: .zikr, run: 4, dayKey: Self.day))
        XCTAssertEqual(
            EncouragementPlan.appreciation(for: .practices, run: 100, dayKey: Self.day),
            .run(.practices, days: 100, dayKey: Self.day)
        )
    }

    /// Of the words that fall due together the first in rank is said: a run
    /// before a day, and the wider practice before the narrower.
    func testTheWordsOfADayStandInRank() {
        XCTAssertEqual(
            EncouragementPlan.appreciation(dayKey: Self.day, runs: [.prayers: 1, .zikr: 7, .practices: 1]),
            [.run(.zikr, days: 7, dayKey: Self.day), .done(.practices, dayKey: Self.day), .done(.prayers, dayKey: Self.day)]
        )
        XCTAssertEqual(
            EncouragementPlan.appreciation(dayKey: Self.day, runs: [.prayers: 3, .zikr: 1, .practices: 3]),
            [.run(.practices, days: 3, dayKey: Self.day), .run(.prayers, days: 3, dayKey: Self.day), .done(.zikr, dayKey: Self.day)]
        )
        XCTAssertEqual(EncouragementPlan.appreciation(dayKey: Self.day, runs: [.prayers: 2, .zikr: 0]), [])
        XCTAssertEqual(EncouragementPlan.appreciation(dayKey: Self.day, runs: [:]), [])
    }

    /// A refresh no mark caused notes a word without saying it; a mark soon
    /// after still says it (the two may have crossed), a later one does not.
    func testAWordNotedJustBeforeAMarkIsStillSaid() {
        let now = Date(timeIntervalSince1970: 1_768_500_000)
        let t = now.timeIntervalSince1970
        let day = EncouragementNoticeKind.done(.prayers, dayKey: Self.day)
        let run = EncouragementNoticeKind.run(.zikr, days: 7, dayKey: Self.day)

        // Never said: due with a mark or without one, in rank.
        XCTAssertEqual(EncouragementRules.fresh([run, day], said: [:], noted: [:], marked: false, now: now), [run, day])
        XCTAssertEqual(EncouragementRules.fresh([run, day], said: [:], noted: [:], marked: true, now: now), [run, day])

        // Noted a minute ago: a mark says it, a refresh without one does not.
        let said = [day.identifier: t - 60]
        let noted = [day.identifier: t - 60]
        XCTAssertEqual(EncouragementRules.fresh([run, day], said: said, noted: noted, marked: true, now: now), [run, day])
        XCTAssertEqual(EncouragementRules.fresh([run, day], said: said, noted: noted, marked: false, now: now), [run])

        // Noted too long ago, or said by a mark: not again.
        let long = [day.identifier: t - EncouragementRules.notedGrace - 1]
        XCTAssertEqual(EncouragementRules.fresh([day], said: long, noted: long, marked: true, now: now), [])
        XCTAssertEqual(EncouragementRules.fresh([day], said: said, noted: [:], marked: true, now: now), [])
    }

    // MARK: - The next morning

    /// The reminder about a day comes at nine the morning after, on the
    /// phone's clock, with a sound.
    func testTheNextDaysReminderComesAtNineTheMorningAfter() {
        let zone = TestDates.karachi
        XCTAssertEqual(EncouragementPlan.makeUpTime(after: "2026-01-15", timeZone: zone), karachi(16, 9))
        XCTAssertEqual(
            EncouragementPlan.makeUpTime(after: "2026-01-31", timeZone: zone),
            TestDates.make(year: 2026, month: 2, day: 1, hour: 9, minute: 0, timeZone: zone)
        )
        XCTAssertNil(EncouragementPlan.makeUpTime(after: "yesterday", timeZone: zone))
        XCTAssertFalse(EncouragementRules.isQuiet(karachi(16, 9), timeZone: zone))
    }

    /// It names the day's prayers that were not prayed, in the order of the
    /// day: those marked Qaza, and those with no mark.
    func testTheNextDaysReminderNamesThePrayersNotPrayed() throws {
        let marks: [Prayer: PrayerCompletion] = [.fajr: .prayed, .dhuhr: .jamaat, .asr: .qaza, .maghrib: .unmarked]
        let notice = try XCTUnwrap(EncouragementPlan.prayersToMakeUp(
            dayKey: Self.day, marks: marks, dayBefore: nil, timeZone: TestDates.karachi, now: karachi(15, 23)
        ))
        XCTAssertEqual(
            notice.kind,
            .prayersToMakeUp(dayKey: Self.day, prayers: [.asr, .maghrib, .isha], unmarked: [.maghrib, .isha])
        )
        XCTAssertEqual(notice.identifier, "nudge|makeup-prayers|2026-01-15")
        XCTAssertEqual(notice.fireDate, karachi(16, 9))
        XCTAssertEqual(notice.until, karachi(17, 0), "After its own day, \"yesterday\" would name the wrong day")
        XCTAssertFalse(notice.quiet)
        XCTAssertEqual(notice.turn, ContentPoolDay.number(for: karachi(16, 9), timeZone: TestDates.karachi) + 3)
    }

    /// None when all five were prayed, when no prayer was marked that day
    /// or the day before, or once its morning has passed. A mark the day
    /// before is enough, and then a whole day with no mark is named.
    func testTheNextDaysReminderComesOnlyWhileARecordIsKept() throws {
        let zone = TestDates.karachi
        let allPrayed = Dictionary(uniqueKeysWithValues: Prayer.obligatory.map { ($0, PrayerCompletion.prayed) })
        XCTAssertNil(EncouragementPlan.prayersToMakeUp(
            dayKey: Self.day, marks: allPrayed, dayBefore: nil, timeZone: zone, now: karachi(15, 23)
        ))
        XCTAssertNil(EncouragementPlan.prayersToMakeUp(
            dayKey: Self.day, marks: nil, dayBefore: nil, timeZone: zone, now: karachi(15, 23)
        ))
        XCTAssertNil(
            EncouragementPlan.prayersToMakeUp(
                dayKey: Self.day, marks: [.fajr: .unmarked], dayBefore: [.isha: .unmarked], timeZone: zone, now: karachi(15, 23)
            ),
            "A mark taken off is no mark"
        )
        let qaza: [Prayer: PrayerCompletion] = [.asr: .qaza]
        XCTAssertNil(EncouragementPlan.prayersToMakeUp(
            dayKey: Self.day, marks: qaza, dayBefore: nil, timeZone: zone, now: karachi(16, 9)
        ))
        XCTAssertNotNil(EncouragementPlan.prayersToMakeUp(
            dayKey: Self.day, marks: qaza, dayBefore: nil, timeZone: zone, now: karachi(16, 8, 59)
        ))

        let wholeDay = try XCTUnwrap(EncouragementPlan.prayersToMakeUp(
            dayKey: Self.day, marks: nil, dayBefore: [.isha: .qaza], timeZone: zone, now: karachi(15, 10)
        ))
        XCTAssertEqual(
            wholeDay.kind,
            .prayersToMakeUp(dayKey: Self.day, prayers: Prayer.obligatory, unmarked: Prayer.obligatory)
        )
    }

    /// The Zikr: a Zikr practice on the list, none marked that day, and one
    /// marked within the week up to it.
    func testTheNextDaysReminderAboutTheZikr() throws {
        let zone = TestDates.karachi
        let week = DayKey.trailing(EncouragementRules.zikrKeptDays, endingAt: karachi(15, 12), timeZone: zone)
        let listed: Set<String> = ["online-zikr", "tilawat"]
        let kept: [String: Set<String>] = ["2026-01-10": ["online-zikr"], "2026-01-15": ["tilawat"]]
        let notice = try XCTUnwrap(EncouragementPlan.zikrToMakeUp(
            dayKey: Self.day, week: week, listed: listed, practiceMarks: kept, timeZone: zone, now: karachi(15, 22)
        ))
        XCTAssertEqual(notice.kind, .zikrToMakeUp(dayKey: Self.day, online: true, personal: false))
        XCTAssertEqual(notice.identifier, "nudge|makeup-zikr|2026-01-15")
        XCTAssertEqual(notice.fireDate, karachi(16, 9))
        XCTAssertEqual(notice.turn, ContentPoolDay.number(for: karachi(16, 9), timeZone: zone) + 2)

        var done = kept
        done["2026-01-15"] = ["personal-zikr"]
        XCTAssertNil(
            EncouragementPlan.zikrToMakeUp(
                dayKey: Self.day, week: week, listed: listed, practiceMarks: done, timeZone: zone, now: karachi(15, 22)
            ),
            "The day's Zikr is marked"
        )
        XCTAssertNil(
            EncouragementPlan.zikrToMakeUp(
                dayKey: Self.day, week: week, listed: listed, practiceMarks: ["2026-01-08": ["online-zikr"]],
                timeZone: zone, now: karachi(15, 22)
            ),
            "No Zikr was marked within the week"
        )
        XCTAssertNil(
            EncouragementPlan.zikrToMakeUp(
                dayKey: Self.day, week: week, listed: ["tilawat"], practiceMarks: kept, timeZone: zone, now: karachi(15, 22)
            ),
            "No Zikr practice is on the list"
        )
        XCTAssertNil(
            EncouragementPlan.zikrToMakeUp(
                dayKey: Self.day, week: week, listed: listed, practiceMarks: kept, timeZone: zone, now: karachi(16, 9)
            ),
            "Its morning has passed"
        )
    }

    /// What the reminder is about, and that the day ahead is the time to
    /// make it up: "if" while a prayer has no mark, since it may have been
    /// prayed.
    func testTheNextDaysReminderAsItReads() {
        XCTAssertEqual(EncouragementWording.list([]), "")
        XCTAssertEqual(EncouragementWording.list(["Asr"]), "Asr")
        let three = EncouragementWording.list(["Dhuhr", "Asr", "Isha"])
        let dhuhr = three.range(of: "Dhuhr")
        let asr = three.range(of: "Asr")
        let isha = three.range(of: "Isha")
        XCTAssertNotNil(dhuhr)
        XCTAssertNotNil(asr)
        XCTAssertNotNil(isha)
        if let dhuhr, let asr, let isha {
            XCTAssertTrue(dhuhr.upperBound <= asr.lowerBound && asr.upperBound <= isha.lowerBound, three)
        }

        let two = EncouragementWording.title(for: .prayersToMakeUp(dayKey: Self.day, prayers: [.asr, .isha], unmarked: []))
        XCTAssertTrue(two.contains(EncouragementWording.name(of: .asr)), two)
        XCTAssertTrue(two.contains(EncouragementWording.name(of: .isha)), two)
        let five = EncouragementWording.title(
            for: .prayersToMakeUp(dayKey: Self.day, prayers: Prayer.obligatory, unmarked: Prayer.obligatory)
        )
        XCTAssertFalse(five.contains(EncouragementWording.name(of: .dhuhr)), "All five are \"prayers\": \(five)")
        let zikr = EncouragementWording.title(for: .zikrToMakeUp(dayKey: Self.day, online: true, personal: true))
        for title in [two, five, zikr] {
            XCTAssertFalse(title.isEmpty)
            XCTAssertLessThanOrEqual(title.count, 40, title)
        }

        let lines = [
            EncouragementWording.makeUpLine(for: .prayersToMakeUp(dayKey: Self.day, prayers: [.asr], unmarked: [])),
            EncouragementWording.makeUpLine(for: .prayersToMakeUp(dayKey: Self.day, prayers: [.asr, .isha], unmarked: [])),
            EncouragementWording.makeUpLine(for: .prayersToMakeUp(dayKey: Self.day, prayers: [.asr], unmarked: [.asr])),
            EncouragementWording.makeUpLine(
                for: .prayersToMakeUp(dayKey: Self.day, prayers: [.asr, .isha], unmarked: [.isha])
            ),
            EncouragementWording.makeUpLine(for: .zikrToMakeUp(dayKey: Self.day, online: true, personal: false)),
        ].compactMap { $0 }
        XCTAssertEqual(lines.count, 5)
        XCTAssertEqual(Set(lines).count, 5, "Each has its own words")
        XCTAssertNil(EncouragementWording.makeUpLine(for: .prayerCheckIn(prayer: .asr, dayKey: Self.day)))
        XCTAssertNil(EncouragementWording.occasion(for: .zikrToMakeUp(dayKey: Self.day, online: true, personal: true)))
    }

    /// As the system takes it: its buttons mark the prayers with no mark,
    /// which the notice carries; prayers all marked Qaza have none.
    func testTheNextDaysReminderAsTheSystemTakesIt() {
        let kind = EncouragementNoticeKind.prayersToMakeUp(
            dayKey: Self.day, prayers: [.asr, .maghrib, .isha], unmarked: [.maghrib, .isha]
        )
        let notice = EncouragementNotice(kind: kind, fireDate: karachi(16, 9), turn: 20)
        let posting = EncouragementWriter.posting(for: notice, quote: quote, stamp: "stamp", untilText: nil)
        XCTAssertEqual(posting.identifier, "nudge|makeup-prayers|2026-01-15")
        XCTAssertEqual(posting.title, EncouragementWording.title(for: kind))
        XCTAssertEqual(posting.subtitle, EncouragementWording.makeUpLine(for: kind))
        XCTAssertEqual(posting.body, EncouragementQuotes.body(quote))
        XCTAssertEqual(posting.category, EncouragementPost.Category.makeUp)
        XCTAssertEqual(posting.info, [
            "encouragement": "makeup",
            "day": "2026-01-15",
            "prayers": "maghrib,isha",
            "ayah": "quran/2/238",
            "stamp": "stamp",
            "path": "today",
        ])
        XCTAssertTrue(posting.sound)

        let qazaOnly = EncouragementNotice(
            kind: .prayersToMakeUp(dayKey: Self.day, prayers: [.asr], unmarked: []), fireDate: karachi(16, 9), turn: 20
        )
        let quiet = EncouragementWriter.posting(for: qazaOnly, quote: quote, stamp: "stamp", untilText: nil)
        XCTAssertNil(quiet.category)
        XCTAssertNil(quiet.info["prayers"])

        // The Zikr's reminder has the Zikr check-in's buttons, for its day.
        let zikr = EncouragementNotice(
            kind: .zikrToMakeUp(dayKey: Self.day, online: false, personal: true), fireDate: karachi(16, 9), turn: 20
        )
        let zikrPosting = EncouragementWriter.posting(for: zikr, quote: nil, stamp: "stamp", untilText: nil)
        XCTAssertEqual(zikrPosting.identifier, "nudge|makeup-zikr|2026-01-15")
        XCTAssertEqual(zikrPosting.category, EncouragementPost.Category.zikrPersonal)
        XCTAssertEqual(zikrPosting.info, ["encouragement": "zikr", "day": "2026-01-15", "stamp": "stamp", "path": "zikr"])
        let answer = EncouragementAnswer(action: EncouragementPost.Action.zikrPersonal, userInfo: zikrPosting.info)
        XCTAssertEqual(answer?.dayKey, "2026-01-15")
    }

    /// Written again when the prayers it names change.
    func testTheNextDaysReminderIsWrittenAgainWhenItsPrayersChange() {
        let before = EncouragementNotice(
            kind: .prayersToMakeUp(dayKey: Self.day, prayers: [.asr, .isha], unmarked: [.isha]),
            fireDate: karachi(16, 9), turn: 20
        )
        var after = before
        after.kind = .prayersToMakeUp(dayKey: Self.day, prayers: [.asr, .isha], unmarked: [])
        var fewer = before
        fewer.kind = .prayersToMakeUp(dayKey: Self.day, prayers: [.asr], unmarked: [])
        let stamps = [before, after, fewer].map { EncouragementWriter.stamp($0, language: "en", revision: 1) }
        XCTAssertEqual(Set(stamps).count, 3)
    }

    /// Its buttons mark only a prayer still with no mark: one given since
    /// is the person's own.
    func testTheNextDaysReminderMarksOnlyPrayersWithNoMark() {
        typealias Action = EncouragementPost.Action
        XCTAssertEqual(EncouragementAnswer.completion(for: Action.makeUpPrayed, existing: nil), .prayed)
        XCTAssertEqual(EncouragementAnswer.completion(for: Action.makeUpPrayed, existing: .unmarked), .prayed)
        XCTAssertNil(EncouragementAnswer.completion(for: Action.makeUpPrayed, existing: .qaza))
        XCTAssertNil(EncouragementAnswer.completion(for: Action.makeUpPrayed, existing: .jamaat))
        XCTAssertEqual(EncouragementAnswer.completion(for: Action.makeUpQaza, existing: nil), .qaza)
        XCTAssertNil(EncouragementAnswer.completion(for: Action.makeUpQaza, existing: .prayed))

        let answer = EncouragementAnswer(
            action: Action.makeUpQaza,
            userInfo: ["encouragement": "makeup", "day": "2026-01-15", "prayers": "maghrib,sunrise,isha,odd"]
        )
        XCTAssertEqual(answer?.prayers, [.maghrib, .isha])
        XCTAssertEqual(answer?.dayKey, "2026-01-15")
        XCTAssertNil(answer?.prayer)
    }

    // MARK: - A notice's name, pool and turn

    func testEachNoticeHasOneNameForItsDay() {
        XCTAssertEqual(
            EncouragementNoticeKind.prayerCheckIn(prayer: .maghrib, dayKey: Self.day).identifier,
            "nudge|prayer|2026-01-15|maghrib"
        )
        XCTAssertEqual(
            EncouragementNoticeKind.zikrCheckIn(dayKey: Self.day, online: true, personal: false).identifier,
            "nudge|zikr|2026-01-15"
        )
        XCTAssertEqual(EncouragementNoticeKind.done(.practices, dayKey: Self.day).identifier, "praise|practices|2026-01-15")
        XCTAssertEqual(
            EncouragementNoticeKind.run(.zikr, days: 40, dayKey: Self.day).identifier, "praise|zikr-run|40|2026-01-15"
        )
    }

    func testANoticeIsKnownByItsName() {
        let prayer = "nudge|prayer|2026-01-15|fajr"
        let zikr = "nudge|zikr|2026-01-15"
        let day = "praise|prayers|2026-01-15"
        let run = "praise|practices-run|7|2026-01-15"

        XCTAssertTrue(EncouragementRules.isCheckIn(prayer))
        XCTAssertTrue(EncouragementRules.isCheckIn(zikr))
        XCTAssertFalse(EncouragementRules.isCheckIn(day))
        XCTAssertTrue(EncouragementRules.isPrayerCheckIn(prayer))
        XCTAssertFalse(EncouragementRules.isPrayerCheckIn(zikr))
        XCTAssertTrue(EncouragementRules.isZikrCheckIn(zikr))
        XCTAssertFalse(EncouragementRules.isZikrCheckIn(prayer))
        XCTAssertTrue(EncouragementRules.isAppreciation(day))
        XCTAssertTrue(EncouragementRules.isAppreciation(run))
        XCTAssertFalse(EncouragementRules.isAppreciation(zikr))

        XCTAssertTrue(EncouragementRules.isAppreciation(day, of: .prayers))
        XCTAssertTrue(EncouragementRules.isAppreciation("praise|prayers-run|7|2026-01-15", of: .prayers))
        XCTAssertFalse(EncouragementRules.isAppreciation(run, of: .prayers), "Practices are not prayers")
        XCTAssertTrue(EncouragementRules.isAppreciation(run, of: .practices))
        XCTAssertFalse(EncouragementRules.isAppreciation(day, of: .zikr))
    }

    /// The check-ins and the prayer alerts never take each other's notices
    /// away: each knows only its own names.
    func testTheNoticesAndThePrayerAlertsKeepToTheirOwnNames() {
        let planned = [
            "nudge|prayer|2026-01-15|fajr", "nudge|zikr|2026-01-15", "praise|prayers|2026-01-15",
            "nudge|makeup-prayers|2026-01-15", "nudge|makeup-zikr|2026-01-15",
        ]
        for ours in planned {
            XCTAssertTrue(EncouragementPost.isPlanned(ours))
            XCTAssertFalse(PrayerNotificationPlan.isPrayerIdentifier(ours), ours)
        }
        XCTAssertTrue(EncouragementRules.isPrayersToMakeUp("nudge|makeup-prayers|2026-01-15"))
        XCTAssertTrue(EncouragementRules.isZikrToMakeUp("nudge|makeup-zikr|2026-01-15"))
        XCTAssertFalse(EncouragementRules.isZikrCheckIn("nudge|makeup-zikr|2026-01-15"))
        XCTAssertFalse(EncouragementRules.isPrayerCheckIn("nudge|makeup-prayers|2026-01-15"))
        let others = [
            "prayer|2026-01-15|fajr", "prayer-pre|2026-01-15|fajr", "prayer-iqamah|2026-01-15|fajr",
            "prayer-refresh", "reminder|focus-session", "personal-zikr.daily.0",
            EncouragementPost.sampleIdentifier,
        ]
        for other in others {
            XCTAssertFalse(EncouragementPost.isPlanned(other), other)
        }
    }

    /// Each kind of notice quotes from its own pool.
    func testEachKindOfNoticeHasItsPool() {
        XCTAssertEqual(EncouragementNoticeKind.prayerCheckIn(prayer: .asr, dayKey: Self.day).pool, "notice-salah")
        XCTAssertEqual(
            EncouragementNoticeKind.zikrCheckIn(dayKey: Self.day, online: true, personal: true).pool, "notice-zikr"
        )
        XCTAssertEqual(EncouragementNoticeKind.done(.zikr, dayKey: Self.day).pool, "notice-zikr")
        XCTAssertEqual(EncouragementNoticeKind.done(.prayers, dayKey: Self.day).pool, "notice-praise")
        XCTAssertEqual(EncouragementNoticeKind.done(.practices, dayKey: Self.day).pool, "notice-praise")
        for practice in EncouragementPractice.allCases {
            XCTAssertEqual(EncouragementNoticeKind.run(practice, days: 7, dayKey: Self.day).pool, "notice-steadfast")
        }
        XCTAssertEqual(
            EncouragementRules.Pool.all, ["notice-salah", "notice-zikr", "notice-praise", "notice-steadfast"]
        )
    }

    /// Two notices of one day start at different items of their pool.
    func testNoticesOfOneDayStartAtDifferentItems() {
        let prayers = Prayer.obligatory.map { EncouragementNoticeKind.prayerCheckIn(prayer: $0, dayKey: Self.day).turnOffset }
        XCTAssertEqual(prayers, [0, 1, 2, 3, 4])
        XCTAssertEqual(EncouragementNoticeKind.done(.prayers, dayKey: Self.day).turnOffset, 0)
        XCTAssertEqual(EncouragementNoticeKind.done(.zikr, dayKey: Self.day).turnOffset, 1)
        XCTAssertEqual(EncouragementNoticeKind.run(.practices, days: 3, dayKey: Self.day).turnOffset, 2)
    }

    // MARK: - The wording

    /// The system shows a notice's first line on one line and cuts what
    /// does not fit, so it is a short question, or "MashaAllah".
    func testANoticesFirstLineIsShort() {
        let questions = Prayer.obligatory.map { EncouragementWording.question(for: $0) }
        XCTAssertEqual(Set(questions).count, 5, "Each prayer has its own question")
        XCTAssertEqual(EncouragementWording.question(for: .sunrise), "")

        var kinds: [EncouragementNoticeKind] = Prayer.obligatory.map { .prayerCheckIn(prayer: $0, dayKey: Self.day) }
        kinds.append(.zikrCheckIn(dayKey: Self.day, online: true, personal: true))
        for practice in EncouragementPractice.allCases {
            kinds.append(.done(practice, dayKey: Self.day))
            kinds.append(.run(practice, days: 21, dayKey: Self.day))
        }
        for kind in kinds {
            let title = EncouragementWording.title(for: kind)
            XCTAssertFalse(title.isEmpty, "\(kind)")
            XCTAssertLessThanOrEqual(title.count, 40, title)
        }
        XCTAssertEqual(
            EncouragementWording.title(for: .done(.prayers, dayKey: Self.day)),
            EncouragementWording.title(for: .run(.zikr, days: 7, dayKey: Self.day)),
            "Every word of appreciation opens alike"
        )
    }

    /// Under a prayer's question: when its time ends, as a plain fact.
    func testTheLineUnderAPrayersQuestionSaysWhenItsTimeEnds() {
        for prayer in [Prayer.fajr, .dhuhr, .asr, .maghrib] {
            let line = EncouragementWording.untilLine(for: prayer, time: "4:05 PM")
            XCTAssertTrue(line.contains("4:05 PM"), "\(prayer): \(line)")
            XCTAssertNotEqual(line, "4:05 PM", "\(prayer)")
        }
        XCTAssertEqual(EncouragementWording.untilLine(for: .isha, time: "4:05 PM"), "")
        XCTAssertEqual(EncouragementWording.untilLine(for: .sunrise, time: "4:05 PM"), "")
    }

    /// Under "MashaAllah": what the word is for, with a run's days in
    /// Western digits.
    func testAWordOfAppreciationSaysWhatItIsFor() throws {
        XCTAssertNil(EncouragementWording.occasion(for: .prayerCheckIn(prayer: .asr, dayKey: Self.day)))
        XCTAssertNil(EncouragementWording.occasion(for: .zikrCheckIn(dayKey: Self.day, online: true, personal: true)))

        var seen: Set<String> = []
        for practice in EncouragementPractice.allCases {
            let done = try XCTUnwrap(EncouragementWording.occasion(for: .done(practice, dayKey: Self.day)))
            let run = try XCTUnwrap(EncouragementWording.occasion(for: .run(practice, days: 21, dayKey: Self.day)))
            XCTAssertFalse(done.isEmpty)
            XCTAssertTrue(run.contains("21"), run)
            seen.insert(done)
            seen.insert(run)
        }
        XCTAssertEqual(seen.count, 6, "Each has its own words")
    }

    /// A mark is made from the notice itself; only the two buttons that
    /// lead somewhere open the app.
    func testTheButtonsOfEachKindOfNotice() {
        typealias Action = EncouragementPost.Action
        typealias ButtonSet = EncouragementPost.Category
        let sets = EncouragementWording.buttons()
        func identifiers(_ category: String) -> [String]? {
            sets.first { $0.category == category }?.buttons.map(\.identifier)
        }
        let names: Set<String> = [
            ButtonSet.prayer, ButtonSet.zikrBoth, ButtonSet.zikrOnline, ButtonSet.zikrPersonal, ButtonSet.ayah,
            ButtonSet.makeUp,
        ]
        XCTAssertEqual(Set(sets.map(\.category)), names)
        XCTAssertEqual(sets.count, 6)
        XCTAssertEqual(identifiers(ButtonSet.prayer), [Action.prayed, Action.jamaat, Action.qaza, Action.pause])
        XCTAssertEqual(identifiers(ButtonSet.zikrBoth), [Action.zikrOnline, Action.zikrPersonal, Action.zikrStart])
        XCTAssertEqual(identifiers(ButtonSet.zikrOnline), [Action.zikrOnline, Action.zikrStart])
        XCTAssertEqual(identifiers(ButtonSet.zikrPersonal), [Action.zikrPersonal, Action.zikrStart])
        XCTAssertEqual(identifiers(ButtonSet.ayah), [Action.openAyah])
        XCTAssertEqual(identifiers(ButtonSet.makeUp), [Action.makeUpPrayed, Action.makeUpQaza])

        let leadSomewhere: Set<String> = [Action.zikrStart, Action.openAyah]
        for set in sets {
            XCTAssertLessThanOrEqual(set.buttons.count, 4, "The system shows four buttons at most")
            for button in set.buttons {
                XCTAssertFalse(button.title.isEmpty, button.identifier)
                XCTAssertTrue(Action.all.contains(button.identifier), button.identifier)
                XCTAssertEqual(button.opensApp, leadSomewhere.contains(button.identifier), button.identifier)
            }
        }
    }

    // MARK: - Writing a notice

    func testAPrayerCheckInAsTheSystemTakesIt() {
        let notice = EncouragementNotice(
            kind: .prayerCheckIn(prayer: .dhuhr, dayKey: Self.day),
            fireDate: karachi(15, 15, 15), turn: 15, until: karachi(15, 16, 0)
        )
        let posting = EncouragementWriter.posting(for: notice, quote: quote, stamp: "stamp", untilText: "4:00 PM")

        XCTAssertEqual(posting.identifier, "nudge|prayer|2026-01-15|dhuhr")
        XCTAssertEqual(posting.title, EncouragementWording.question(for: .dhuhr))
        XCTAssertEqual(posting.subtitle, EncouragementWording.untilLine(for: .dhuhr, time: "4:00 PM"))
        XCTAssertEqual(posting.body, EncouragementQuotes.body(quote))
        XCTAssertEqual(posting.category, EncouragementPost.Category.prayer)
        XCTAssertEqual(posting.info, [
            "encouragement": "prayer",
            "prayer": "dhuhr",
            "day": "2026-01-15",
            "ayah": "quran/2/238",
            "stamp": "stamp",
            "path": "today",
        ])
        XCTAssertTrue(posting.sound)
        XCTAssertEqual(posting.fireDate, karachi(15, 15, 15))
    }

    /// A silent check-in makes no sound; Isha names no end; without a quote
    /// the question and its buttons still come.
    func testACheckInWithoutSoundEndOrQuote() {
        let notice = EncouragementNotice(
            kind: .prayerCheckIn(prayer: .isha, dayKey: Self.day),
            fireDate: karachi(15, 22, 45), turn: 18, quiet: true
        )
        let posting = EncouragementWriter.posting(for: notice, quote: nil, stamp: "stamp", untilText: nil)
        XCTAssertFalse(posting.sound)
        XCTAssertEqual(posting.subtitle, "")
        XCTAssertEqual(posting.body, "")
        XCTAssertNil(posting.info["ayah"])
        XCTAssertEqual(posting.title, EncouragementWording.question(for: .isha))
        XCTAssertEqual(posting.category, EncouragementPost.Category.prayer)
    }

    func testAZikrCheckInAsTheSystemTakesIt() {
        let notice = EncouragementNotice(
            kind: .zikrCheckIn(dayKey: Self.day, online: true, personal: false),
            fireDate: karachi(15, 21), turn: 14
        )
        let posting = EncouragementWriter.posting(for: notice, quote: quote, stamp: "stamp", untilText: nil)
        XCTAssertEqual(posting.identifier, "nudge|zikr|2026-01-15")
        XCTAssertEqual(posting.category, EncouragementPost.Category.zikrOnline)
        XCTAssertEqual(posting.subtitle, "")
        XCTAssertEqual(posting.info, [
            "encouragement": "zikr",
            "day": "2026-01-15",
            "ayah": "quran/2/238",
            "stamp": "stamp",
            "path": "zikr",
        ])

        XCTAssertEqual(
            EncouragementWriter.category(for: .zikrCheckIn(dayKey: Self.day, online: true, personal: true), quote: nil),
            EncouragementPost.Category.zikrBoth
        )
        XCTAssertEqual(
            EncouragementWriter.category(for: .zikrCheckIn(dayKey: Self.day, online: false, personal: true), quote: nil),
            EncouragementPost.Category.zikrPersonal
        )
    }

    func testAWordOfAppreciationAsTheSystemTakesIt() {
        let kind = EncouragementNoticeKind.run(.prayers, days: 7, dayKey: Self.day)
        let notice = EncouragementNotice(kind: kind, fireDate: karachi(15, 20, 0), turn: 14)
        let posting = EncouragementWriter.posting(for: notice, quote: quote, stamp: "stamp", untilText: nil)

        XCTAssertEqual(posting.identifier, "praise|prayers-run|7|2026-01-15")
        XCTAssertEqual(posting.title, EncouragementWording.title(for: kind))
        XCTAssertEqual(posting.subtitle, EncouragementWording.occasion(for: kind))
        XCTAssertFalse(posting.subtitle.isEmpty)
        XCTAssertEqual(posting.body, EncouragementQuotes.body(quote))
        XCTAssertEqual(posting.category, EncouragementPost.Category.ayah)
        XCTAssertEqual(posting.info, [
            "encouragement": "word",
            "day": "2026-01-15",
            "ayah": "quran/2/238",
            "stamp": "stamp",
            "path": "today",
        ])
        XCTAssertTrue(posting.sound)

        // A narration cannot be opened at an ayah, so it has no button.
        let narration = EncouragementQuote(text: "The words of the narration.", reference: "Sahih Muslim 1", path: nil)
        XCTAssertNil(EncouragementWriter.posting(for: notice, quote: narration, stamp: "stamp", untilText: nil).category)
        XCTAssertNil(EncouragementWriter.posting(for: notice, quote: nil, stamp: "stamp", untilText: nil).category)

        // The one Settings sends on request goes under a name of its own.
        let sample = EncouragementWriter.posting(
            for: notice, identifier: EncouragementPost.sampleIdentifier, quote: quote, stamp: "stamp", untilText: nil
        )
        XCTAssertEqual(sample.identifier, "encouragement-sample")
        XCTAssertEqual(sample.info, posting.info)
    }

    /// A plain tap on a notice leads to the page it is about, and each path
    /// is one the app knows.
    func testAPlainTapLeadsToThePageTheNoticeIsAbout() {
        let today: [EncouragementNoticeKind] = [
            .prayerCheckIn(prayer: .fajr, dayKey: Self.day),
            .done(.prayers, dayKey: Self.day),
            .run(.prayers, days: 3, dayKey: Self.day),
            .done(.practices, dayKey: Self.day),
            .run(.practices, days: 3, dayKey: Self.day),
        ]
        for kind in today {
            XCTAssertEqual(EncouragementWriter.path(for: kind), "today", "\(kind)")
        }
        let zikr: [EncouragementNoticeKind] = [
            .zikrCheckIn(dayKey: Self.day, online: true, personal: true),
            .done(.zikr, dayKey: Self.day),
            .run(.zikr, days: 3, dayKey: Self.day),
        ]
        for kind in zikr {
            XCTAssertEqual(EncouragementWriter.path(for: kind), "zikr", "\(kind)")
        }
        XCTAssertEqual(AppRoute(path: "today"), AppRoute.today)
        XCTAssertEqual(AppRoute(path: "zikr"), AppRoute.zikr(session: nil))
        XCTAssertEqual(AppRoute(path: "quran/2/238"), AppRoute.quran(surah: 2, ayah: 238))
    }

    /// A pending notice is written again when what it was written from
    /// changes: its minute, the language, the pools, its buttons.
    func testAPendingNoticeIsWrittenAgainWhenWhatItWasWrittenFromChanges() {
        let notice = EncouragementNotice(
            kind: .zikrCheckIn(dayKey: Self.day, online: true, personal: true),
            fireDate: karachi(15, 21, 0), turn: 14
        )
        let stamp = EncouragementWriter.stamp(notice, language: "en", revision: 4)

        var sameMinute = notice
        sameMinute.fireDate = karachi(15, 21, 0).addingTimeInterval(30)
        XCTAssertEqual(EncouragementWriter.stamp(sameMinute, language: "en", revision: 4), stamp)

        var later = notice
        later.fireDate = karachi(15, 21, 20)
        XCTAssertNotEqual(EncouragementWriter.stamp(later, language: "en", revision: 4), stamp)
        XCTAssertNotEqual(EncouragementWriter.stamp(notice, language: "ur", revision: 4), stamp)
        XCTAssertNotEqual(EncouragementWriter.stamp(notice, language: "en", revision: 5), stamp)

        var fewerButtons = notice
        fewerButtons.kind = .zikrCheckIn(dayKey: Self.day, online: true, personal: false)
        XCTAssertNotEqual(EncouragementWriter.stamp(fewerButtons, language: "en", revision: 4), stamp)
    }

    /// A check-in already answered leaves Notification Centre, and so does
    /// one of a day before yesterday. A word of appreciation stays until
    /// the person clears it.
    func testAnAnsweredCheckInLeavesNotificationCentre() {
        let delivered = [
            "nudge|prayer|2026-01-13|fajr",
            "nudge|prayer|2026-01-14|dhuhr",
            "nudge|prayer|2026-01-15|asr",
            "nudge|prayer|2026-01-15|maghrib",
            "nudge|zikr|2026-01-15",
            "nudge|zikr|2026-01-14",
            "nudge|zikr|2026-01-12",
            "praise|prayers|2026-01-13",
            "encouragement-sample",
            "nudge|odd",
        ]
        let gone = EncouragementWriter.answered(
            delivered: delivered,
            yesterdayKey: "2026-01-14",
            prayerMarks: ["2026-01-15": [.asr: .jamaat, .maghrib: .unmarked]],
            practiceMarks: ["2026-01-15": ["personal-zikr"], "2026-01-14": ["tilawat"]]
        )
        XCTAssertEqual(gone, [
            "nudge|prayer|2026-01-13|fajr",
            "nudge|prayer|2026-01-15|asr",
            "nudge|zikr|2026-01-15",
            "nudge|zikr|2026-01-12",
        ])
    }

    /// The next morning's reminder leaves Notification Centre once all five
    /// prayers of its day are prayed, or its Zikr is marked: a prayer marked
    /// Qaza is still to be made up.
    func testAnAnsweredNextDaysReminderLeavesNotificationCentre() {
        let delivered = [
            "nudge|makeup-prayers|2026-01-14",
            "nudge|makeup-prayers|2026-01-13",
            "nudge|makeup-zikr|2026-01-14",
        ]
        var marks = Dictionary(uniqueKeysWithValues: Prayer.obligatory.map { ($0, PrayerCompletion.prayed) })
        marks[.asr] = .qaza
        let withQaza = EncouragementWriter.answered(
            delivered: delivered,
            yesterdayKey: "2026-01-14",
            prayerMarks: ["2026-01-14": marks],
            practiceMarks: ["2026-01-14": ["online-zikr"]]
        )
        XCTAssertEqual(withQaza, ["nudge|makeup-prayers|2026-01-13", "nudge|makeup-zikr|2026-01-14"])

        marks[.asr] = .jamaat
        let prayed = EncouragementWriter.answered(
            delivered: delivered, yesterdayKey: "2026-01-14", prayerMarks: ["2026-01-14": marks], practiceMarks: [:]
        )
        XCTAssertEqual(prayed, ["nudge|makeup-prayers|2026-01-14", "nudge|makeup-prayers|2026-01-13"])
    }

    // MARK: - A button's answer

    /// "I prayed" never takes a congregation mark down.
    func testTheMarkAPrayerButtonGives() {
        typealias Action = EncouragementPost.Action
        XCTAssertEqual(EncouragementAnswer.completion(for: Action.prayed, existing: nil), .prayed)
        XCTAssertEqual(EncouragementAnswer.completion(for: Action.prayed, existing: .unmarked), .prayed)
        XCTAssertEqual(EncouragementAnswer.completion(for: Action.prayed, existing: .qaza), .prayed)
        XCTAssertEqual(EncouragementAnswer.completion(for: Action.prayed, existing: .jamaat), .jamaat)
        XCTAssertEqual(EncouragementAnswer.completion(for: Action.jamaat, existing: .prayed), .jamaat)
        XCTAssertEqual(EncouragementAnswer.completion(for: Action.qaza, existing: nil), .qaza)
        XCTAssertNil(EncouragementAnswer.completion(for: Action.pause, existing: nil))
        XCTAssertNil(EncouragementAnswer.completion(for: Action.zikrOnline, existing: nil))
    }

    /// A button's answer is read from the notice it was on. A plain tap on
    /// the notice is no button, and a button of another notice is not ours.
    func testAButtonsAnswerIsReadFromTheNoticeItWasOn() {
        let notice = EncouragementNotice(
            kind: .prayerCheckIn(prayer: .asr, dayKey: Self.day), fireDate: karachi(15, 17, 15), turn: 16
        )
        let info = EncouragementWriter.posting(for: notice, quote: quote, stamp: "stamp", untilText: nil).info

        let answer = EncouragementAnswer(action: EncouragementPost.Action.jamaat, userInfo: info)
        XCTAssertEqual(answer?.action, EncouragementPost.Action.jamaat)
        XCTAssertEqual(answer?.prayer, Prayer.asr)
        XCTAssertEqual(answer?.dayKey, "2026-01-15")
        XCTAssertEqual(answer?.ayahPath, "quran/2/238")

        XCTAssertNil(EncouragementAnswer(action: UNNotificationDefaultActionIdentifier, userInfo: info))
        XCTAssertNil(EncouragementAnswer(action: UNNotificationDismissActionIdentifier, userInfo: info))
        XCTAssertNil(EncouragementAnswer(action: EncouragementPost.Action.prayed, userInfo: ["path": "today"]))

        // A Zikr check-in names its day and no prayer.
        let zikr = EncouragementNotice(
            kind: .zikrCheckIn(dayKey: Self.day, online: true, personal: true), fireDate: karachi(15, 21), turn: 14
        )
        let zikrInfo = EncouragementWriter.posting(for: zikr, quote: nil, stamp: "stamp", untilText: nil).info
        let personal = EncouragementAnswer(action: EncouragementPost.Action.zikrPersonal, userInfo: zikrInfo)
        XCTAssertEqual(personal?.dayKey, "2026-01-15")
        XCTAssertNil(personal?.prayer)
        XCTAssertNil(personal?.ayahPath)
    }

    /// A day's key names a time safely inside that day on the phone's
    /// clock, which a Zikr mark made from a notice is kept under.
    @MainActor
    func testADayKeyNamesNoonOfItsDay() async throws {
        let noon = try XCTUnwrap(EncouragementCenter.day(forKey: "2026-01-15", timeZone: TestDates.karachi))
        XCTAssertEqual(noon, karachi(15, 12))
        XCTAssertEqual(DayKey.make(from: noon, timeZone: TestDates.karachi), "2026-01-15")
        XCTAssertNil(EncouragementCenter.day(forKey: "yesterday", timeZone: TestDates.karachi))
        XCTAssertNil(EncouragementCenter.day(forKey: "2026-01", timeZone: TestDates.karachi))
    }

    /// The time a prayer's time ends at is set on the place's own clock in
    /// the reader's language, with Western digits; in Urdu it is a
    /// left-to-right run of its own, so it does not turn round in the line.
    @MainActor
    func testTheClockIsThePlacesOwnAndStandsAloneInUrdu() async throws {
        var settings = AppSettings()
        settings.locationMode = .manual
        settings.manualPlace = TestPlaces.karachi
        settings.language = .english
        let four = karachi(15, 16, 5)

        let english = EncouragementCenter.clock(four, settings: settings)
        XCTAssertTrue(english.contains("4:05"), english)
        XCTAssertFalse(english.contains(BookTextDrawing.isolateStart))

        settings.language = .urdu
        let urdu = EncouragementCenter.clock(four, settings: settings)
        XCTAssertTrue(urdu.contains("4:05"), urdu)
        XCTAssertTrue(urdu.hasPrefix(BookTextDrawing.isolateStart))
        XCTAssertTrue(urdu.hasSuffix(BookTextDrawing.isolateEnd))
    }

    // MARK: - The person's choices

    /// Each choice is on until switched off, and a choice a later build
    /// adds never resets these.
    func testEachChoiceIsOnUntilSwitchedOff() throws {
        let none = try JSONDecoder().decode(EncouragementPreferences.self, from: Data("{}".utf8))
        XCTAssertEqual(none, EncouragementPreferences())
        XCTAssertTrue(none.prayerCheckIns)
        XCTAssertTrue(none.zikrCheckIn)
        XCTAssertTrue(none.appreciation)
        XCTAssertTrue(none.makeUp)

        let one = try JSONDecoder().decode(
            EncouragementPreferences.self, from: Data(#"{"appreciation": false, "later": 3}"#.utf8)
        )
        XCTAssertFalse(one.appreciation)
        XCTAssertTrue(one.prayerCheckIns)
        XCTAssertTrue(one.zikrCheckIn)
        XCTAssertTrue(one.makeUp, "Settings saved before the next-day reminders existed read with them on")
    }

    /// Settings saved before the choices existed read with every choice on,
    /// and the choices are saved with the settings.
    func testTheChoicesAreSavedWithTheSettings() throws {
        var saved = AppSettings()
        saved.hasCompletedOnboarding = true
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(saved)) as? [String: Any]
        )
        let removed = object.removeValue(forKey: "encouragement")
        XCTAssertNotNil(removed, "The choices are saved under their own name")
        let older = try JSONDecoder().decode(AppSettings.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(older.encouragement, EncouragementPreferences())
        XCTAssertTrue(older.hasCompletedOnboarding)

        saved.encouragement.zikrCheckIn = false
        let read = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(saved))
        XCTAssertFalse(read.encouragement.zikrCheckIn)
        XCTAssertTrue(read.encouragement.prayerCheckIns)
        XCTAssertTrue(read.encouragement.appreciation)
    }

    /// Prayer times are worked out for the chosen city, else for the last
    /// place the phone found.
    func testThePlaceInUseIsTheChosenCityElseTheLastFound() {
        var settings = AppSettings()
        XCTAssertNil(settings.placeInUse)
        settings.lastKnownPlace = TestPlaces.newYork
        XCTAssertEqual(settings.placeInUse, TestPlaces.newYork)
        settings.manualPlace = TestPlaces.karachi
        XCTAssertEqual(settings.placeInUse, TestPlaces.newYork, "A city is in use only while it is the chosen way")
        settings.locationMode = .manual
        XCTAssertEqual(settings.placeInUse, TestPlaces.karachi)
        settings.manualPlace = nil
        XCTAssertEqual(settings.placeInUse, TestPlaces.newYork)
    }
}
