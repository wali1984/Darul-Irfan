import Foundation
import XCTest
@testable import DarulIrfan

/// The My Day report (owner's list of 9 December 2026, 2a: "add an option to
/// share Report by Month, quarter and Year"): calendar months, quarters and
/// years in the phone's time zone, the current one counted up to today, and
/// the words shared with it.
final class MyDayReportTests: XCTestCase {
    private let zone = TestDates.karachi

    private var calendar: Calendar {
        MyDayCalendar.calendar(locale: Locale(identifier: "en_US_POSIX"), timeZone: zone)
    }

    /// The tests' today: Wednesday 9 December 2026, in Karachi.
    private var today: Date {
        TestDates.make(year: 2026, month: 12, day: 9, timeZone: zone)
    }

    private func period(_ span: MyDayReportSpan, _ year: Int, _ month: Int, _ day: Int = 15) -> MyDayReportPeriod {
        MyDayReportPeriod.holding(TestDates.make(year: year, month: month, day: day, timeZone: zone), span: span, calendar: calendar)
    }

    private func make(
        _ period: MyDayReportPeriod,
        _ document: MyDayDocument,
        prayerLog: [PrayerLogEntry]? = [],
        today: Date? = nil
    ) -> MyDayReport {
        MyDayReport.make(period: period, document: document, prayerLog: prayerLog, today: today ?? self.today, calendar: calendar)
    }

    private func strings(_ code: String) throws -> Bundle {
        let path = Bundle.main.path(forResource: code, ofType: "lproj")
        try XCTSkipIf(path == nil, "The \(code) strings are not visible to this test host")
        return try XCTUnwrap(path.flatMap { Bundle(path: $0) })
    }

    /// English is the catalogue's key: a bundle without the key gives it back.
    private var english: Bundle {
        Bundle.main.path(forResource: "en", ofType: "lproj").flatMap { Bundle(path: $0) }
            ?? Bundle(for: MyDayReportTests.self)
    }

    private func englishText(_ report: MyDayReport, name: String? = nil) -> MyDayReportText {
        MyDayReportText(report: report, name: name, locale: Locale(identifier: "en"), strings: english)
    }

    private func urduText(_ report: MyDayReport, name: String? = nil) throws -> MyDayReportText {
        MyDayReportText(report: report, name: name, locale: Locale(identifier: "ur"), strings: try strings("ur"))
    }

    private func lines(_ text: MyDayReportText) -> [String] {
        text.plainText.components(separatedBy: "\n")
    }

    /// A line as it reads, without the direction mark it begins with.
    private func words(_ line: String) -> String {
        String(String.UnicodeScalarView(line.unicodeScalars.drop { $0.value == 0x200E || $0.value == 0x200F }))
    }

    private func holdsEasternDigits(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x0660...0x0669).contains($0.value) || (0x06F0...0x06F9).contains($0.value) }
    }

    // MARK: The periods

    func testAMonthHoldsEveryOneOfItsDays() {
        let december = period(.month, 2026, 12)
        XCTAssertEqual(december, MyDayReportPeriod(span: .month, year: 2026, firstMonth: 12))
        XCTAssertEqual(december.dayKeys.count, 31)
        XCTAssertEqual(december.dayKeys.first, "2026-12-01")
        XCTAssertEqual(december.dayKeys.last, "2026-12-31")
        XCTAssertEqual(period(.month, 2026, 4).dayKeys.count, 30)
        XCTAssertEqual(period(.month, 2026, 4).dayKeys.last, "2026-04-30")

        let year = period(.year, 2026, 6)
        XCTAssertEqual(year, MyDayReportPeriod(span: .year, year: 2026, firstMonth: 1))
        XCTAssertEqual(year.dayKeys, year.dayKeys.sorted())
        XCTAssertEqual(Set(year.dayKeys).count, year.dayKeys.count)
        XCTAssertEqual(year.dayKeys.first, "2026-01-01")
        XCTAssertEqual(year.dayKeys.last, "2026-12-31")
    }

    func testQuartersRunFromJanuaryAprilJulyAndOctober() {
        for (month, first) in [(1, 1), (2, 1), (3, 1), (4, 4), (5, 4), (6, 4), (7, 7), (8, 7), (9, 7), (10, 10), (11, 10), (12, 10)] {
            XCTAssertEqual(period(.quarter, 2026, month).firstMonth, first, "month \(month)")
        }
        // A quarter's first and last days are its own.
        XCTAssertEqual(period(.quarter, 2026, 3, 31).firstMonth, 1)
        XCTAssertEqual(period(.quarter, 2026, 4, 1).firstMonth, 4)
        XCTAssertEqual(period(.quarter, 2026, 6, 30).firstMonth, 4)
        XCTAssertEqual(period(.quarter, 2026, 7, 1).firstMonth, 7)
        XCTAssertEqual(period(.quarter, 2026, 9, 30).firstMonth, 7)
        XCTAssertEqual(period(.quarter, 2026, 10, 1).firstMonth, 10)

        let first = period(.quarter, 2026, 2)
        XCTAssertEqual(first.dayKeys.count, 31 + 28 + 31)
        XCTAssertEqual(first.dayKeys.first, "2026-01-01")
        XCTAssertEqual(first.dayKeys.last, "2026-03-31")
        XCTAssertEqual(period(.quarter, 2026, 5).dayKeys.count, 30 + 31 + 30)
        XCTAssertEqual(period(.quarter, 2026, 8).dayKeys.count, 31 + 31 + 30)
        let last = period(.quarter, 2026, 11)
        XCTAssertEqual(last.dayKeys.count, 31 + 30 + 31)
        XCTAssertEqual(last.dayKeys.first, "2026-10-01")
        XCTAssertEqual(last.dayKeys.last, "2026-12-31")
    }

    func testThePeriodFollowsTheDayInThePhonesTimeZone() {
        // Half past midnight on 1 January 2027 in Karachi is still 31
        // December 2026 in UTC.
        let instant = TestDates.make(year: 2027, month: 1, day: 1, hour: 0, minute: 30, timeZone: TestDates.karachi)
        let karachi = MyDayCalendar.calendar(locale: Locale(identifier: "en_US_POSIX"), timeZone: TestDates.karachi)
        let utc = MyDayCalendar.calendar(locale: Locale(identifier: "en_US_POSIX"), timeZone: TestDates.utc)
        XCTAssertEqual(MyDayReportPeriod.holding(instant, span: .quarter, calendar: karachi),
                       MyDayReportPeriod(span: .quarter, year: 2027, firstMonth: 1))
        XCTAssertEqual(MyDayReportPeriod.holding(instant, span: .quarter, calendar: utc),
                       MyDayReportPeriod(span: .quarter, year: 2026, firstMonth: 10))
        XCTAssertEqual(MyDayReportPeriod.holding(instant, span: .year, calendar: karachi).year, 2027)
        XCTAssertEqual(MyDayReportPeriod.holding(instant, span: .month, calendar: utc).firstMonth, 12)
    }

    func testLeapYearsGiveFebruaryItsTwentyNinthDay() {
        XCTAssertEqual(period(.month, 2024, 2).dayKeys.count, 29)
        XCTAssertEqual(period(.month, 2024, 2).dayKeys.last, "2024-02-29")
        XCTAssertEqual(period(.month, 2026, 2).dayKeys.count, 28)
        XCTAssertEqual(period(.month, 2026, 2).dayKeys.last, "2026-02-28")
        XCTAssertEqual(period(.month, 2028, 2).dayKeys.count, 29)
        // Centuries are leap years only every four hundred years.
        XCTAssertEqual(period(.month, 2000, 2).dayKeys.count, 29)
        XCTAssertEqual(period(.month, 2100, 2).dayKeys.count, 28)

        XCTAssertEqual(period(.quarter, 2024, 1).dayKeys.count, 31 + 29 + 31)
        XCTAssertEqual(period(.year, 2024, 1).dayKeys.count, 366)
        XCTAssertEqual(period(.year, 2026, 1).dayKeys.count, 365)
    }

    func testAStepMovesAWholeMonthQuarterOrYear() {
        let january = period(.month, 2026, 1)
        XCTAssertEqual(january.shifted(by: -1), MyDayReportPeriod(span: .month, year: 2025, firstMonth: 12))
        XCTAssertEqual(january.shifted(by: 12), MyDayReportPeriod(span: .month, year: 2027, firstMonth: 1))
        XCTAssertEqual(january.shifted(by: -13), MyDayReportPeriod(span: .month, year: 2024, firstMonth: 12))
        XCTAssertEqual(period(.quarter, 2026, 2).shifted(by: -1), MyDayReportPeriod(span: .quarter, year: 2025, firstMonth: 10))
        XCTAssertEqual(period(.quarter, 2026, 11).shifted(by: 1), MyDayReportPeriod(span: .quarter, year: 2027, firstMonth: 1))
        XCTAssertEqual(period(.quarter, 2026, 5).shifted(by: 2), MyDayReportPeriod(span: .quarter, year: 2026, firstMonth: 10))
        XCTAssertEqual(period(.year, 2026, 5).shifted(by: -2), MyDayReportPeriod(span: .year, year: 2024, firstMonth: 1))
    }

    func testAnotherSpanOpensOnThePeriodsLastDayCounted() {
        // From a past period: the one holding its last day.
        let november = period(.month, 2026, 11)
        XCTAssertEqual(november.respanned(to: .quarter, today: today, calendar: calendar),
                       MyDayReportPeriod(span: .quarter, year: 2026, firstMonth: 10))
        let lastYear = period(.year, 2025, 3)
        XCTAssertEqual(lastYear.respanned(to: .month, today: today, calendar: calendar),
                       MyDayReportPeriod(span: .month, year: 2025, firstMonth: 12))
        XCTAssertEqual(period(.quarter, 2026, 2).respanned(to: .month, today: today, calendar: calendar),
                       MyDayReportPeriod(span: .month, year: 2026, firstMonth: 3))
        // From the current period: the one holding today.
        XCTAssertEqual(period(.year, 2026, 1).respanned(to: .month, today: today, calendar: calendar),
                       MyDayReportPeriod(span: .month, year: 2026, firstMonth: 12))
        XCTAssertEqual(period(.month, 2026, 12).respanned(to: .year, today: today, calendar: calendar),
                       MyDayReportPeriod(span: .year, year: 2026, firstMonth: 1))
    }

    func testTheCurrentPeriodIsCountedUpToToday() {
        let december = period(.month, 2026, 12)
        XCTAssertTrue(december.isCurrent(today: today, calendar: calendar))
        XCTAssertEqual(december.countedDayKeys(today: today, calendar: calendar).count, 9)
        XCTAssertEqual(december.countedDayKeys(today: today, calendar: calendar).last, "2026-12-09")
        XCTAssertEqual(period(.quarter, 2026, 12).countedDayKeys(today: today, calendar: calendar).count, 31 + 30 + 9)
        XCTAssertEqual(period(.year, 2026, 12).countedDayKeys(today: today, calendar: calendar).count, 334 + 9)
        // Nothing comes after the current period.
        XCTAssertFalse(december.hasNext(today: today, calendar: calendar))
        XCTAssertFalse(period(.year, 2026, 1).hasNext(today: today, calendar: calendar))
        XCTAssertEqual(december.shifted(by: 1).countedDayKeys(today: today, calendar: calendar), [])

        // An earlier period is counted whole.
        let november = december.shifted(by: -1)
        XCTAssertFalse(november.isCurrent(today: today, calendar: calendar))
        XCTAssertTrue(november.hasNext(today: today, calendar: calendar))
        XCTAssertEqual(november.countedDayKeys(today: today, calendar: calendar).count, 30)
        XCTAssertEqual(period(.year, 2025, 3).countedDayKeys(today: today, calendar: calendar).count, 365)
        XCTAssertTrue(period(.quarter, 2026, 8).hasNext(today: today, calendar: calendar))
    }

    func testTheCurrentPeriodLeavesTheDaysAheadOut() {
        var document = MyDayDocument()
        document.practiceMarks = ["2026-12-08": ["tilawat"], "2026-12-09": ["tilawat"], "2026-12-10": ["tilawat"]]
        document.fasts = ["2026-12-09": .voluntary, "2026-12-12": .voluntary]
        let report = make(period(.month, 2026, 12), document)
        XCTAssertTrue(report.isCurrent)
        XCTAssertEqual(report.dayKeys.count, 9)
        XCTAssertEqual(report.practices.first { $0.id == "tilawat" }?.days, 2)
        XCTAssertEqual(report.fasts, [MyDayReport.FastLine(kind: .voluntary, days: 1)])
    }

    // MARK: What is counted

    func testEachPracticeOnTheListAndTheFullDaysAreCounted() {
        let every = SelfAccountability.builtIn.map(\.id)
        var document = MyDayDocument()
        document.practiceMarks = [
            "2026-11-01": Set(every),
            "2026-11-02": Set(every),
            "2026-11-03": ["tilawat", "durood"],
            // The month before is not this report's.
            "2026-10-31": Set(every),
        ]
        let report = make(period(.month, 2026, 11), document)
        XCTAssertFalse(report.isCurrent)
        XCTAssertEqual(report.dayKeys.count, 30)
        XCTAssertEqual(report.practices.map(\.id), every)
        XCTAssertEqual(report.practices.first { $0.id == "tilawat" }?.days, 3)
        XCTAssertEqual(report.practices.first { $0.id == "tahajjud" }?.days, 2)
        XCTAssertEqual(report.fullDays, 2)
    }

    func testAPracticeTakenOffTheListMidPeriodIsLeftOut() {
        let kept = SelfAccountability.builtIn.map(\.id).filter { $0 != "tahajjud" }
        var document = MyDayDocument()
        // Tahajjud was marked on the 1st and then taken off the list; the
        // 2nd has every practice still on it.
        document.practiceMarks = [
            "2026-11-01": Set(kept).union(["tahajjud"]),
            "2026-11-02": Set(kept),
        ]
        document.hiddenPractices = ["tahajjud"]
        let report = make(period(.month, 2026, 11), document)
        XCTAssertEqual(report.practices.map(\.id), kept)
        XCTAssertEqual(report.fullDays, 2)
        XCTAssertFalse(englishText(report).plainText.contains("Tahajjud"))
    }

    func testOwnPracticesAreCountedUnderTheirOwnNames() {
        let own = OwnPractice(title: "Morning walk")
        var document = MyDayDocument()
        document.ownPractices = [own]
        document.practiceMarks = [
            "2026-11-05": [own.id.uuidString, "tilawat"],
            "2026-11-06": [own.id.uuidString],
        ]
        let report = make(period(.month, 2026, 11), document)
        XCTAssertEqual(report.practices.last?.id, own.id.uuidString)
        XCTAssertEqual(report.practices.last?.days, 2)
        XCTAssertEqual(report.practices.count, SelfAccountability.builtIn.count + 1)
        XCTAssertTrue(englishText(report).plainText.contains("Morning walk: 2 of 30"))

        // Their own practice alone on the list: a day it is marked is full.
        document.hiddenPractices = Set(SelfAccountability.builtIn.map(\.id))
        let alone = make(period(.month, 2026, 11), document)
        XCTAssertEqual(alone.practices.map(\.id), [own.id.uuidString])
        XCTAssertEqual(alone.fullDays, 2)
    }

    func testPrayersAreCountedOfFiveADay() {
        let stamp = TestDates.make(year: 2026, month: 11, day: 30, timeZone: zone)
        func entry(_ day: String, _ prayer: Prayer, _ completion: PrayerCompletion, after seconds: TimeInterval = 0) -> PrayerLogEntry {
            PrayerLogEntry(dayKey: day, prayer: prayer, completion: completion, updatedAt: stamp.addingTimeInterval(seconds))
        }
        let log = [
            entry("2026-11-01", .fajr, .jamaat),
            entry("2026-11-01", .dhuhr, .prayed),
            entry("2026-11-01", .asr, .qaza),
            // Sunrise is not one of the five.
            entry("2026-11-01", .sunrise, .prayed),
            entry("2026-11-02", .maghrib, .unmarked),
            // Marked qaza, then prayed: the later mark stands.
            entry("2026-11-02", .isha, .prayed, after: 60),
            entry("2026-11-02", .isha, .qaza),
            // The month before.
            entry("2026-10-31", .fajr, .prayed),
        ]
        let report = make(period(.month, 2026, 11), MyDayDocument(), prayerLog: log)
        XCTAssertEqual(report.prayers, MyDayReport.Prayers(prayed: 3, possible: 30 * 5, inCongregation: 1, qaza: 1))

        // The current month: five a day up to today.
        let december = make(period(.month, 2026, 12), MyDayDocument(), prayerLog: [])
        XCTAssertEqual(december.prayers, MyDayReport.Prayers(prayed: 0, possible: 9 * 5, inCongregation: 0, qaza: 0))
    }

    func testPrayersThatCouldNotBeReadAreLeftOut() {
        let report = make(period(.month, 2026, 11), MyDayDocument(), prayerLog: nil)
        XCTAssertNil(report.prayers)
        XCTAssertFalse(englishText(report).sections.contains { $0.id == "prayers" })
    }

    func testFastsAreCountedByKind() {
        var document = MyDayDocument()
        document.fasts = [
            "2026-03-01": .ramadan, "2026-03-02": .ramadan, "2026-03-03": .ramadan,
            "2026-05-04": .voluntary,
            "2026-07-01": .qada,
            "2025-12-31": .qada,
        ]
        XCTAssertEqual(make(period(.quarter, 2026, 2), document).fasts, [MyDayReport.FastLine(kind: .ramadan, days: 3)])
        XCTAssertEqual(make(period(.year, 2026, 2), document).fasts, [
            MyDayReport.FastLine(kind: .ramadan, days: 3),
            MyDayReport.FastLine(kind: .qada, days: 1),
            MyDayReport.FastLine(kind: .voluntary, days: 1),
        ])
        XCTAssertEqual(make(period(.month, 2026, 4), document).fasts, [])
    }

    func testGoalsCountTheDaysTheyFellOnAndTheDaysTheyWereDone() {
        // Every day from 20 November, done on three of its days there (and
        // on 1 December, the next month).
        var daily = DayTask(title: "A private goal", startDay: TestDates.make(year: 2026, month: 11, day: 20, hour: 0, timeZone: zone))
        daily.repeatRule = .daily
        daily.completedDays = ["2026-11-20", "2026-11-21", "2026-11-30", "2026-12-01"]
        // Once, on 5 November, done.
        var once = DayTask(title: "Another private goal", startDay: TestDates.make(year: 2026, month: 11, day: 5, hour: 0, timeZone: zone))
        once.completedDays = ["2026-11-05"]
        // Every week from Friday 6 November: the 6th, 13th, 20th and 27th.
        var weekly = DayTask(title: "A weekly goal", startDay: TestDates.make(year: 2026, month: 11, day: 6, hour: 0, timeZone: zone))
        weekly.repeatRule = .weekly
        var document = MyDayDocument()
        document.tasks = [daily, once, weekly]

        let report = make(period(.month, 2026, 11), document)
        XCTAssertEqual(report.goals, MyDayReport.Goals(done: 3 + 1, planned: 11 + 1 + 4))
        XCTAssertEqual(make(period(.month, 2026, 10), document).goals, MyDayReport.Goals(done: 0, planned: 0))
    }

    // MARK: The words

    func testNotesAndTheNamesOfGoalsNeverAppear() throws {
        var goal = DayTask(title: "A private goal", startDay: TestDates.make(year: 2026, month: 11, day: 2, hour: 0, timeZone: zone))
        goal.note = "A private goal note"
        goal.completedDays = ["2026-11-02"]
        var document = MyDayDocument()
        document.tasks = [goal]
        document.notes = [DayNote(text: "A private note")]
        document.practiceMarks = ["2026-11-02": ["tilawat"]]
        let report = make(period(.month, 2026, 11), document)
        XCTAssertEqual(report.goals, MyDayReport.Goals(done: 1, planned: 1))

        let urdu = try urduText(report, name: "Amina")
        for text in [englishText(report, name: "Amina"), urdu] {
            XCTAssertFalse(text.plainText.localizedCaseInsensitiveContains("private"))
            // No score, and no placeholder left unfilled.
            XCTAssertFalse(text.plainText.contains("%"))
            XCTAssertTrue(text.plainText.contains("Amina"))
        }
    }

    func testTheReportReadsInEnglish() {
        var document = MyDayDocument()
        document.practiceMarks = ["2026-12-01": ["tilawat"]]
        document.fasts = ["2026-12-02": .voluntary]
        let log = [PrayerLogEntry(dayKey: "2026-12-01", prayer: .fajr, completion: .jamaat, updatedAt: today)]
        let text = englishText(make(period(.month, 2026, 12), document, prayerLog: log), name: "  Amina  ")

        XCTAssertFalse(text.rightToLeft)
        XCTAssertEqual(text.title, "My Day report")
        XCTAssertEqual(text.name, "Amina")
        XCTAssertEqual(text.period, "December 2026")
        XCTAssertEqual(text.days, "9 days so far")
        XCTAssertEqual(text.footer, "Darul Irfan")
        XCTAssertEqual(text.sections.map(\.id), ["practices", "prayers", "fasts", "goals"])
        XCTAssertEqual(text.sections[0].title, "Self-accountability")
        XCTAssertEqual(text.sections[0].rows.first { $0.id == "practice-tilawat" }?.value, "1 of 9")
        XCTAssertEqual(text.sections[0].rows.last?.label, "Every practice marked")
        XCTAssertEqual(text.sections[0].rows.last?.value, "0 days")
        XCTAssertEqual(text.sections[1].title, "Prayers")
        XCTAssertEqual(text.sections[1].rows.map(\.label), ["Prayed", "In congregation", "Qaza"])
        XCTAssertEqual(text.sections[1].rows.map(\.value), ["1 of 45", "1", "0"])
        XCTAssertEqual(text.sections[2].rows.map(\.label), ["Voluntary"])
        XCTAssertEqual(text.sections[2].rows.map(\.value), ["1 day"])
        XCTAssertNil(text.sections[2].note)
        XCTAssertEqual(text.sections[3].title, "Your Goals")
        XCTAssertEqual(text.sections[3].note, "Nothing planned.")

        let shared = lines(text)
        XCTAssertEqual(shared.prefix(4).map(words), ["My Day report", "Amina", "December 2026", "9 days so far"])
        XCTAssertEqual(shared.last.map(words), "Darul Irfan")
        XCTAssertTrue(shared.contains { words($0) == "Recite Qur'an: 1 of 9" })
        XCTAssertTrue(shared.contains { words($0) == "Prayed: 1 of 45" })
        // Each line holds its direction, whatever letters it starts with.
        XCTAssertTrue(shared.filter { !$0.isEmpty }.allSatisfy { $0.unicodeScalars.first?.value == 0x200E })

        // A period over, and a day alone.
        XCTAssertEqual(englishText(make(period(.month, 2026, 11), document)).days, "30 days")
        let firstDay = TestDates.make(year: 2026, month: 12, day: 1, timeZone: zone)
        XCTAssertEqual(englishText(make(period(.month, 2026, 12), document, today: firstDay)).days, "1 day so far")
        XCTAssertEqual(englishText(make(period(.month, 2026, 11), MyDayDocument(), prayerLog: nil)).sections.map(\.id),
                       ["practices", "fasts", "goals"])
        XCTAssertEqual(englishText(make(period(.month, 2026, 11), MyDayDocument())).sections[2].note, "No fast recorded")
    }

    func testTheNameHeadsTheReportOnlyWhenOneIsKept() {
        let report = make(period(.month, 2026, 11), MyDayDocument())
        XCTAssertEqual(lines(englishText(report, name: "Amina")).prefix(3).map(words), ["My Day report", "Amina", "November 2026"])
        for blank in [nil, "", "   "] as [String?] {
            let text = englishText(report, name: blank)
            XCTAssertNil(text.name)
            XCTAssertEqual(lines(text).prefix(2).map(words), ["My Day report", "November 2026"])
        }
    }

    func testThePeriodsAreNamedInTheAppsLanguageWithWesternDigits() {
        let english = Locale(identifier: "en")
        XCTAssertEqual(period(.month, 2026, 12).label(locale: english), "December 2026")
        XCTAssertEqual(period(.quarter, 2026, 11).label(locale: english), "October - December 2026")
        XCTAssertEqual(period(.quarter, 2026, 2).label(locale: english), "January - March 2026")
        XCTAssertEqual(period(.year, 2026, 11).label(locale: english), "2026")

        let urdu = Locale(identifier: "ur")
        var urduCalendar = Calendar(identifier: .gregorian)
        urduCalendar.locale = urdu
        let months = urduCalendar.standaloneMonthSymbols
        XCTAssertEqual(period(.month, 2026, 12).label(locale: urdu), months[11] + " 2026")
        XCTAssertEqual(period(.quarter, 2026, 5).label(locale: urdu), months[3] + " - " + months[5] + " 2026")
        XCTAssertEqual(period(.year, 2026, 5).label(locale: urdu), "2026")
        let label = period(.month, 2026, 12).label(locale: urdu)
        XCTAssertTrue(label.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) })
        XCTAssertFalse(holdsEasternDigits(label))
    }

    func testTheReportReadsInUrduFromRightToLeft() throws {
        let own = OwnPractice(title: "Morning walk")
        var document = MyDayDocument()
        document.ownPractices = [own]
        document.practiceMarks = ["2026-11-01": ["tilawat"], "2026-11-02": [own.id.uuidString]]
        let report = make(period(.month, 2026, 11), document, prayerLog: [])
        let text = try urduText(report, name: "Amina")

        XCTAssertTrue(text.rightToLeft)
        XCTAssertEqual(text.title, "«میرا دن» کی رپورٹ")
        XCTAssertEqual(text.days, "30 دن")
        let walkRow = text.sections.first?.rows.first { $0.id == "practice-" + own.id.uuidString }
        XCTAssertEqual(walkRow?.label, "Morning walk")
        XCTAssertEqual(walkRow?.value, "30 میں سے 1")
        XCTAssertFalse(holdsEasternDigits(text.plainText))
        // Every line begins with the right-to-left mark, so an app shows it
        // from the right even when it starts with a name in English letters.
        let shared = lines(text).filter { !$0.isEmpty }
        XCTAssertTrue(shared.allSatisfy { $0.unicodeScalars.first?.value == 0x200F })
        XCTAssertEqual(shared.dropFirst().first.map(words), "Amina")

        let current = try urduText(make(period(.month, 2026, 12), MyDayDocument()))
        XCTAssertEqual(current.days, "اب تک 9 دن")
    }

    func testEveryNewWordHasItsUrdu() throws {
        let urdu = try strings("ur")
        let keys = ["My Day report", "Share report", "Quarter", "Year", "Previous quarter", "Next quarter",
                    "Previous year", "Next year", "%lld days so far", "%lld day so far"]
            + MyDayReportSpan.allCases.flatMap { [$0.title, $0.previousLabel, $0.nextLabel] }
        for key in keys {
            XCTAssertNotEqual(urdu.localizedString(forKey: key, value: nil, table: nil), key, "No Urdu for \(key)")
        }
        // The report is never the moderation button's "Report".
        XCTAssertNotEqual(urdu.localizedString(forKey: "My Day report", value: nil, table: nil),
                          urdu.localizedString(forKey: "Report", value: nil, table: nil))
    }
}
