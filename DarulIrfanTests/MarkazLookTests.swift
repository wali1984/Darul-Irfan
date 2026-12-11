import UIKit
import XCTest
@testable import DarulIrfan

/// The Markaz look (owner, 10 and 11 December 2026), and what it must keep:
/// no greeting on Today, the last-prayer pill of the waiting state, the
/// Zikr panel's seal while it loads, the leader's way to start the Zikr, and
/// the one Reminders menu with Daily AND Tahajjud.
@MainActor
final class MarkazLookTests: XCTestCase {
    private static var sourceRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    private func appSource(_ path: String) throws -> String {
        try String(contentsOf: Self.sourceRoot.appendingPathComponent(path), encoding: .utf8)
    }

    private func session(id: String, title: String, hour: Int, minute: Int, anchor: String? = nil) -> ZikrSession {
        ZikrSession(
            id: id,
            title: title,
            weekdays: Array(1...7),
            startHour: hour,
            startMinute: minute,
            durationMinutes: 30,
            timeZoneIdentifier: "Asia/Karachi",
            joinUrl: nil,
            instructions: nil,
            availabilityNote: nil,
            sourceUrl: nil,
            anchor: anchor,
            anchorOffsetMinutes: anchor == nil ? nil : 60
        )
    }

    // MARK: - Today

    /// No greeting on Today, in either language (owner, 11 December 2026):
    /// the city and its weather took its place.
    func testTodayHasNoGreeting() throws {
        let hero = try appSource("DarulIrfanApp/Features/Today/TodayHeroView.swift")
        XCTAssertFalse(hero.contains("greeting("), "Today's top greets no one")
        XCTAssertTrue(hero.contains("TodayWeatherView(snapshot: snapshot, city: place.name, timeZone: timeZone, pill: ink)"),
                      "The city and weather pill stands under DARUL IRFAN")
        let gradients = try appSource("DarulIrfanApp/Core/DesignSystem/DIGradients.swift")
        XCTAssertFalse(gradients.contains("Good morning"), "The greeting's words left the app's code")
    }

    /// The waiting state keeps the last prayer's pill as it was: its mark,
    /// a tap on one not marked offers the marks, and its identifier.
    func testTheWaitingStateKeepsTheLastPrayerPill() throws {
        let hero = try appSource("DarulIrfanApp/Features/Today/TodayHeroView.swift")
        for piece in [
            "lastPrayer(last)",
            #"Text("Last prayer")"#,
            "choosingMark = last",
            #".accessibilityIdentifier("today.prayer-focus.last")"#,
            #"Button("In congregation") { mark(time, .jamaat) }"#,
            #"Button("Qaza, to make up") { mark(time, .qaza) }"#,
            #".accessibilityIdentifier("today.prayer-focus.next")"#,
            #".accessibilityIdentifier("today.prayer-focus.now")"#,
            #".accessibilityIdentifier("today.prayer-focus.prayed")"#,
            #".accessibilityIdentifier("today.hijri-correction")"#,
            #".accessibilityIdentifier("today.chip.\(prayer.rawValue)")"#,
        ] {
            XCTAssertTrue(hero.contains(piece), "Today keeps \(piece)")
        }
        XCTAssertFalse(hero.contains(#"Text("Now")"#), "No Now word above the prayer")
    }

    /// Times read the same in both languages, AM or PM set small.
    func testAClockTextSplitsItsSuffix() {
        XCTAssertEqual(TodayClockText.split("6:29 PM").time, "6:29")
        XCTAssertEqual(TodayClockText.split("6:29 PM").suffix, "PM")
        XCTAssertEqual(TodayClockText.split("18:29").time, "18:29")
        XCTAssertNil(TodayClockText.split("18:29").suffix)
    }

    // MARK: - Zikr

    /// The seal left the 7:205 panel, except while the day's items are
    /// found: then it is the panel's only content.
    func testTheZikrPanelKeepsItsSealOnlyWhileLoading() throws {
        XCTAssertTrue(ZikrHeadPanel.showsSeal(for: .finding))
        let panel = try appSource("DarulIrfanApp/Features/Zikr/ZikrPoolPanel.swift")
        XCTAssertTrue(panel.contains("ZikrPanelSurface(showsSeal: Self.showsSeal(for: shown))"))
        XCTAssertTrue(panel.contains("return ZikrPanelSurface(showsSeal: false) {"), "No seal over the ayah")
        let surface = try appSource("DarulIrfanApp/Features/Zikr/ZikrAyahBlock.swift")
        XCTAssertTrue(surface.contains("if showsSeal {\n                DILivingSealMark(diameter: 56)"))
    }

    /// One who leads Our Sheikh still starts the Zikr from the card: Start,
    /// which opens Our Sheikh's Halqah, while members see Join greyed.
    func testTheLeaderStillStartsTheZikrFromTheCard() throws {
        XCTAssertEqual(DailyZikrPresentation.join(sheikhLive: false, canLead: true), .start)
        XCTAssertEqual(DailyZikrPresentation.join(sheikhLive: false, canLead: false), .unavailable)
        XCTAssertEqual(DailyZikrPresentation.join(sheikhLive: true, canLead: false), .joinLive)
        let card = try appSource("DarulIrfanApp/Features/Zikr/DailyZikrCard.swift")
        XCTAssertTrue(card.contains("case .start: openSheikh?()"), "Start opens Our Sheikh's Halqah")
        XCTAssertTrue(card.contains(#"$0.id == "our-sheikh""#), "The leader check is the Halqah's own")
        XCTAssertFalse(card.contains(#"Label("Our Sheikh", systemImage: "person.3.fill")"#), "The members' button left the card")
        let home = try appSource("DarulIrfanApp/Features/Zikr/ZikrHomeView.swift")
        XCTAssertTrue(home.contains("openSheikh: { openSheikh(joinLive: false) },"))
    }

    /// The Reminders menu holds every choice it had: the alert when live, and
    /// the reminders before Daily Online Zikr AND the Tahajjud zikr.
    func testTheRemindersMenuHoldsDailyAndTahajjud() throws {
        let card = try appSource("DarulIrfanApp/Features/Zikr/DailyZikrCard.swift")
        XCTAssertTrue(card.contains(#"Label("When it goes live", systemImage: "bell.badge")"#))
        XCTAssertTrue(card.contains(#"minutes before Daily Online Zikr", systemImage: "clock")"#))
        XCTAssertTrue(card.contains(#"minutes before Tahajjud Zikr", systemImage: "moon")"#))
        XCTAssertTrue(card.contains("reminderBeforeTahajjud: reminderBeforeTahajjud"))
    }

    /// Off air the card counts to Daily Online Zikr alone, with no line for
    /// the Tahajjud zikr, even in the night when the Tahajjud zikr is next.
    func testOffAirTheCardCountsToDailyOnlineZikrAlone() throws {
        let daily = session(id: "zikr-after-isha", title: "Daily Zikr", hour: 21, minute: 15)
        let tahajjud = session(id: "zikr-tahajjud", title: "Tahajjud Zikr", hour: 4, minute: 0, anchor: "beforeFajr")
        let lateEvening = TestDates.make(year: 2026, month: 1, day: 15, hour: 23, minute: 0, timeZone: TestDates.karachi)
        let offAir = try XCTUnwrap(OurSheikhCard.offAir(daily: daily, tahajjud: tahajjud, at: lateEvening))
        XCTAssertEqual(offAir.which, .daily)
        XCTAssertNil(offAir.other)
        let onlyTahajjud = try XCTUnwrap(OurSheikhCard.offAir(daily: nil, tahajjud: tahajjud, at: lateEvening))
        XCTAssertEqual(onlyTahajjud.which, .tahajjud)
        XCTAssertNil(OurSheikhCard.offAir(daily: nil, tahajjud: nil, at: lateEvening))
    }

    func testTheTilesCountHoursMinutesAndSeconds() {
        let now = Date(timeIntervalSince1970: 0)
        let parts = OurSheikhCard.tiles(until: now.addingTimeInterval(3 * 3600 + 25 * 60 + 9), at: now)
        XCTAssertEqual(parts.hours, 3)
        XCTAssertEqual(parts.minutes, 25)
        XCTAssertEqual(parts.seconds, 9)
        let over = OurSheikhCard.tiles(until: now, at: now.addingTimeInterval(5))
        XCTAssertEqual(over.hours + over.minutes + over.seconds, 0)
    }

    // MARK: - The scene

    /// Each prayer has its painting, and a painting of the other tone than
    /// the page keeps the page's own ground above and under it.
    func testEveryPeriodHasItsPaintingAndGround() {
        for period in PrayerTheme.Period.allCases {
            XCTAssertNotNil(UIImage(named: period.paintingName), period.paintingName)
            let pair = TodaySceneBand.colours(of: period)
            XCTAssertNotEqual(pair.top, 0)
            XCTAssertNotEqual(pair.under, 0)
        }
        XCTAssertEqual(TodaySceneBand.colours(of: .morning).top, 0xFBEBDD)
        XCTAssertEqual(TodaySceneBand.colours(of: .morning).under, 0xF7ECDA)
    }
}
