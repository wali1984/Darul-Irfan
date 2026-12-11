import SwiftUI
import XCTest
@testable import DarulIrfan

/// The whole app follows the prayer (owner, 10 and 11 December 2026): the
/// Auto appearance is dark at Fajr, Maghrib and Isha and light from sunrise
/// through Dhuhr and Asr, from the app's own times for the place; the Today
/// and More painting is the same period's. Light, Dark and System are as
/// chosen. Without prayer times Auto keeps the solar rule.
final class PrayerThemeTests: XCTestCase {
    private let rawalpindi = PlaceCoordinate(latitude: 33.5651, longitude: 73.0169, name: "Rawalpindi", timeZoneIdentifier: "Asia/Karachi")
    private let calculator = PrayerCalculationService()
    private let preferences = PrayerCalculationPreferences()

    private func times(on day: Int) throws -> [Prayer: Date] {
        let schedule = try XCTUnwrap(calculator.schedule(
            for: DateComponents(year: 2026, month: 12, day: day),
            at: rawalpindi,
            preferences: preferences
        ))
        return schedule.times
    }

    private func period(_ date: Date) -> PrayerTheme.Period? {
        PrayerTheme.period(at: date, place: rawalpindi, preferences: preferences, calculator: calculator)
    }

    private func auto(_ date: Date) -> ColorScheme? {
        PrayerTheme.scheme(for: .automatic, at: date, place: rawalpindi, preferences: preferences, calculator: calculator)
    }

    func testEachPrayerPeriodHasItsToneAndPainting() throws {
        let t = try times(on: 10)
        let minute: TimeInterval = 60
        let expected: [(Date, PrayerTheme.Period, ColorScheme)] = [
            (try XCTUnwrap(t[.fajr]).addingTimeInterval(minute), .fajr, .dark),
            (try XCTUnwrap(t[.dhuhr]).addingTimeInterval(minute), .dhuhr, .light),
            (try XCTUnwrap(t[.asr]).addingTimeInterval(minute), .asr, .light),
            (try XCTUnwrap(t[.maghrib]).addingTimeInterval(minute), .maghrib, .dark),
            (try XCTUnwrap(t[.isha]).addingTimeInterval(minute), .isha, .dark),
        ]
        for (date, want, scheme) in expected {
            XCTAssertEqual(period(date), want, "\(date)")
            XCTAssertEqual(auto(date), scheme, "\(want)")
        }
        XCTAssertEqual(PrayerTheme.Period.fajr.paintingName, "MarkazFajr")
        XCTAssertEqual(PrayerTheme.Period.isha.paintingName, "MarkazIsha")
    }

    /// Owner, 11 December 2026: from sunrise to Dhuhr it is light, with the
    /// Morning painting; Fajr itself, up to sunrise, stays dark; Dhuhr has
    /// its own painting again from its start.
    func testSunriseToDhuhrIsLightWithTheMorningPainting() throws {
        let t = try times(on: 10)
        let sunrise = try XCTUnwrap(t[.sunrise])
        let dhuhr = try XCTUnwrap(t[.dhuhr])
        XCTAssertEqual(period(sunrise.addingTimeInterval(-60)), .fajr)
        XCTAssertEqual(auto(sunrise.addingTimeInterval(-60)), .dark)
        for date in [sunrise.addingTimeInterval(60), dhuhr.addingTimeInterval(-60)] {
            XCTAssertEqual(period(date), .morning)
            XCTAssertEqual(auto(date), .light)
        }
        XCTAssertFalse(PrayerTheme.Period.morning.isNight)
        XCTAssertEqual(PrayerTheme.Period.morning.paintingName, "MarkazMorning")
        XCTAssertEqual(period(dhuhr.addingTimeInterval(60)), .dhuhr)
    }

    /// After midnight, before Fajr, it is still yesterday's Isha.
    func testAfterMidnightBeforeFajrIsIsha() throws {
        let fajr = try XCTUnwrap(try times(on: 11)[.fajr])
        let afterMidnight = TestDates.make(year: 2026, month: 12, day: 11, hour: 0, minute: 30, timeZone: TestDates.karachi)
        XCTAssertLessThan(afterMidnight, fajr)
        XCTAssertEqual(period(afterMidnight), .isha)
        XCTAssertEqual(auto(afterMidnight), .dark)
    }

    /// A choice made in Appearance holds whatever the prayer.
    func testExplicitLightDarkAndSystemHold() throws {
        let isha = try XCTUnwrap(try times(on: 10)[.isha]).addingTimeInterval(60)
        let dhuhr = try XCTUnwrap(try times(on: 10)[.dhuhr]).addingTimeInterval(60)
        for date in [isha, dhuhr] {
            XCTAssertEqual(PrayerTheme.scheme(for: .light, at: date, place: rawalpindi, preferences: preferences), .light)
            XCTAssertEqual(PrayerTheme.scheme(for: .dark, at: date, place: rawalpindi, preferences: preferences), .dark)
            XCTAssertNil(PrayerTheme.scheme(for: .system, at: date, place: rawalpindi, preferences: preferences))
        }
        XCTAssertEqual(AppSettings().theme, .automatic, "Following the prayer is the default")
    }

    /// No place: the phone's own. A place without prayer times keeps the
    /// solar rule the Auto appearance had before.
    func testFallbacks() throws {
        XCTAssertNil(PrayerTheme.automaticScheme(at: Date(), place: nil, preferences: preferences))
        let noTimes = EmptyCalculator()
        let parser = ISO8601DateFormatter()
        let newYork = PlaceCoordinate(latitude: 40.7128, longitude: -74.006, name: "New York", timeZoneIdentifier: "America/New_York")
        let noon = try XCTUnwrap(parser.date(from: "2026-11-01T17:00:00Z"))
        let night = try XCTUnwrap(parser.date(from: "2026-11-01T06:00:00Z"))
        XCTAssertNil(PrayerTheme.period(at: noon, place: newYork, preferences: preferences, calculator: noTimes))
        XCTAssertEqual(PrayerTheme.automaticScheme(at: noon, place: newYork, preferences: preferences, calculator: noTimes), .light)
        XCTAssertEqual(PrayerTheme.automaticScheme(at: night, place: newYork, preferences: preferences, calculator: noTimes), .dark)
        XCTAssertEqual(PrayerTheme.Period.fallback(dark: true), .isha)
        XCTAssertEqual(PrayerTheme.Period.fallback(dark: false), .dhuhr)
    }
}

/// A calculator that finds no times, as at the poles in summer.
private struct EmptyCalculator: PrayerCalculationServicing {
    func schedule(for date: DateComponents, at place: PlaceCoordinate, preferences: PrayerCalculationPreferences) -> PrayerDaySchedule? { nil }
    func schedules(forDaysStarting start: Date, days: Int, at place: PlaceCoordinate, preferences: PrayerCalculationPreferences) -> [PrayerDaySchedule] { [] }
    func nextPrayer(after reference: Date, at place: PlaceCoordinate, preferences: PrayerCalculationPreferences) -> NextPrayerInfo? { nil }
}
