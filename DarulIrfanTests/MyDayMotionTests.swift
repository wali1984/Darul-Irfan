import Foundation
import XCTest
@testable import DarulIrfan

/// The owner's list of 9 December 2026, item 4 ("My Day page over all is
/// static and has no effects or animations"): the rules under My Day's new
/// motion. The light behind the head's ring opens at the mark that completes
/// the day's practices and at nothing else; the chosen day's capsule slides
/// within the strip and within a week of the prayer card, and under Reduce
/// Motion never slides.
final class MyDayMotionTests: XCTestCase {

    // MARK: - The light behind the ring

    func testTheLightOpensAtTheMarkThatCompletesTheDay() {
        XCTAssertTrue(MyDayBloomRule.lights(from: 2, to: 3, total: 3, settled: true, alreadyLit: false))
        XCTAssertTrue(MyDayBloomRule.lights(from: 0, to: 1, total: 1, settled: true, alreadyLit: false))
    }

    /// Nothing lights what was not done: a mark short of the whole, a mark
    /// taken off, a day with no practices.
    func testNothingElseOpensTheLight() {
        XCTAssertFalse(MyDayBloomRule.lights(from: 1, to: 2, total: 3, settled: true, alreadyLit: false), "Not every practice is marked")
        XCTAssertFalse(MyDayBloomRule.lights(from: 3, to: 2, total: 3, settled: true, alreadyLit: false), "A mark was taken off")
        XCTAssertFalse(MyDayBloomRule.lights(from: 0, to: 0, total: 0, settled: true, alreadyLit: false), "There are no practices")
    }

    /// Marks read from the phone as the page opens, several at once, are not
    /// a mark made; and the light opens once for the day shown.
    func testTheLightOpensOnceAndNotForMarksRead() {
        XCTAssertFalse(MyDayBloomRule.lights(from: 2, to: 3, total: 3, settled: false, alreadyLit: false), "The page has not read the day yet")
        XCTAssertFalse(MyDayBloomRule.lights(from: 0, to: 3, total: 3, settled: true, alreadyLit: false), "Several marks at once were read, not made")
        XCTAssertFalse(MyDayBloomRule.lights(from: 2, to: 3, total: 3, settled: true, alreadyLit: true), "It has opened for this day already")
    }

    // MARK: - The chosen day's capsule

    private let calendar = MyDayCalendar.calendar()

    private func day(_ number: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: number, hour: 12)) ?? Date()
    }

    private func key(_ date: Date) -> String {
        DayKey.make(from: date, timeZone: calendar.timeZone)
    }

    /// As the prayer card's week names its capsule.
    private func weekID(_ date: Date, reduceMotion: Bool = false) -> String {
        MyDayPillID.week(
            dayKey: key(date),
            weekKey: key(MyDayCalendar.weekStart(containing: date, calendar: calendar)),
            reduceMotion: reduceMotion
        )
    }

    /// The strip's capsule is one, sliding from any day to any other; under
    /// Reduce Motion each day has its own, so nothing slides.
    func testTheStripsCapsuleSlidesExceptUnderReduceMotion() {
        XCTAssertEqual(
            MyDayPillID.strip(dayKey: key(day(8)), reduceMotion: false),
            MyDayPillID.strip(dayKey: key(day(10)), reduceMotion: false)
        )
        XCTAssertNotEqual(
            MyDayPillID.strip(dayKey: key(day(8)), reduceMotion: true),
            MyDayPillID.strip(dayKey: key(day(10)), reduceMotion: true)
        )
    }

    /// Saturday 5 to Friday 11 December 2026 is one week: its capsule slides
    /// within it, and a day of the next week comes in with that week.
    func testTheWeeksCapsuleSlidesWithinItsWeek() {
        XCTAssertEqual(weekID(day(5)), weekID(day(8)))
        XCTAssertEqual(weekID(day(8)), weekID(day(11)))
        XCTAssertNotEqual(weekID(day(11)), weekID(day(12)), "Saturday begins the next week")
        XCTAssertNotEqual(weekID(day(8), reduceMotion: true), weekID(day(10), reduceMotion: true))
        XCTAssertNotEqual(weekID(day(5), reduceMotion: true), weekID(day(5)))
    }
}
