import Foundation
import SwiftUI
import XCTest
@testable import DarulIrfan

/// The owner's list of 2026-12-08 for the fifth tab, Discover and Today: the
/// practice and Silsila groups left the fifth tab, About Darul Irfan App is
/// the first row of Settings, Discover's switch is Silsila, Bayans and
/// Updates, the Topics are on Today, and Today's Light names its zikr card
/// Tasbih. Nothing that moved may be lost: each page is still found, in
/// Phase 1 and in the full app.
final class MoreDiscoverTodayTests: XCTestCase {

    private let english: (SearchAppDestination) -> [String] = { $0.nameKeys }

    // MARK: - The fifth tab

    /// The four pages of the practice group are found by name in both faces
    /// of the app, each as its own page.
    func testThePracticePagesAreFoundInBothPhases() {
        let pages: [(String, SearchAppDestination)] = [
            ("self-accountability", .selfAccountability),
            ("my day", .myDay),
            ("private notes", .notes),
            ("fasting record", .fasting),
        ]
        for fullApp in [false, true] {
            for (query, page) in pages {
                XCTAssertEqual(
                    SearchAppDestination.matches(for: query, fullApp: fullApp, names: english), [page],
                    "\(query), full app: \(fullApp)"
                )
            }
        }
    }

    /// The Silsila's pages are found by name too, and none of its rows was
    /// dropped on the way to Discover.
    func testTheSilsilasPagesAreAllStillThere() {
        for fullApp in [false, true] {
            XCTAssertEqual(SearchAppDestination.matches(for: "method of zikr", fullApp: fullApp, names: english), [.methodOfZikr])
            XCTAssertEqual(SearchAppDestination.matches(for: "shajra", fullApp: fullApp, names: english), [.shajra])
        }
        XCTAssertEqual(SilsilaEntry.about.map(\.title), [
            "About the Silsila",
            "Hazrat Ameer Abdul Qadeer Awan (MZA)",
            "Hazrat Ameer Muhammad Akram Awan (RA)",
            "Shajra",
        ])
        XCTAssertEqual(SilsilaEntry.teachings.count, 5)
    }

    // MARK: - Settings

    /// About Darul Irfan App is the first row of Settings. Search finds it
    /// by its new name and by "About", and says it is in Settings.
    func testAboutDarulIrfanAppIsTheFirstRowOfSettings() {
        XCTAssertEqual(SettingsEntry.allCases.first, .about)
        XCTAssertEqual(SettingsEntry.about.title, "About Darul Irfan App")
        XCTAssertEqual(SettingsEntry.allCases.filter { $0.title.hasPrefix("About") }, [.about])
        XCTAssertEqual(SearchAppDestination.about.nameKeys.first, "About Darul Irfan App")
        for fullApp in [false, true] {
            XCTAssertEqual(
                SearchAppDestination.matches(for: "about darul irfan app", fullApp: fullApp, names: english), [.about]
            )
            XCTAssertEqual(SearchAppDestination.matches(for: "about", fullApp: fullApp, names: english), [.about])
            XCTAssertEqual(SearchAppDestination.about.areaKey(fullApp: fullApp), "Settings")
        }
    }

    // MARK: - Discover

    /// Silsila, Bayans, Updates: Silsila first, where Discover opens.
    func testDiscoverIsSilsilaThenBayansThenUpdates() {
        XCTAssertEqual(DiscoverSection.allCases, [.silsila, .bayans, .updates])
        XCTAssertEqual(DiscoverSection.allCases.map(\.titleKey), ["Silsila", "Bayans", "Updates"])
        XCTAssertEqual(DiscoverSection.remembered(nil), DiscoverSection.allCases.first)
    }

    /// A link to the events, or to one of them, opens Silsila; a link to the
    /// bayans still opens Bayans; a link to the topics is Today's.
    func testLinksLeadWhereTheSectionsWent() {
        XCTAssertEqual(AppRoute(path: "events").flatMap { DiscoverSection(route: $0) }, .silsila)
        XCTAssertEqual(AppRoute(path: "event/ijtema").flatMap { DiscoverSection(route: $0) }, .silsila)
        XCTAssertEqual(AppRoute(path: "media").flatMap { DiscoverSection(route: $0) }, .bayans)
        XCTAssertEqual(AppRoute(path: "updates").flatMap { DiscoverSection(route: $0) }, .updates)

        XCTAssertTrue(TodayTopics.opens(AppRoute(path: "topics")))
        XCTAssertTrue(TodayTopics.opens(AppRoute(path: "darulirfan://topics")))
        XCTAssertNil(AppRoute(path: "topics").flatMap { DiscoverSection(route: $0) })
        let others: [AppRoute] = [.today, .events(eventID: nil), .media, .library, .updates(itemID: nil)]
        for other in others {
            XCTAssertFalse(TodayTopics.opens(other), "\(other)")
        }
        XCTAssertFalse(TodayTopics.opens(nil))
    }

    // MARK: - Today

    /// The Topics on Today: six themes, then the rest one tap away.
    func testTodayListsSixThemesBeforeTheRest() throws {
        XCTAssertEqual(TodayTopics.previewCount, 6)
        try XCTSkipIf(SeedBundle.manifest() == nil, "SeedData resources are not visible to this test host")
        XCTAssertGreaterThan(
            SeedBundle.topics().count, TodayTopics.previewCount,
            "Today must have themes left for its All themes button"
        )
    }

    /// Today's Light names its fifth card Tasbih; the other five keep theirs.
    func testTodaysLightNamesItsZikrCardTasbih() {
        XCTAssertEqual(
            TodayLightKind.allCases.map(\.segmentTitle),
            ["Ayah", "Hadith", "Saying", "Dua", "Tasbih", "Name"]
        )
    }

    /// The two new names are in the catalogue, with their Urdu.
    func testTheNewNamesHaveTheirUrdu() throws {
        let path = Bundle.main.path(forResource: "ur", ofType: "lproj")
        try XCTSkipIf(path == nil, "The Urdu strings are not visible to this test host")
        let urdu = try XCTUnwrap(path.flatMap { Bundle(path: $0) })
        for key in ["Tasbih of the Day", "About Darul Irfan App"] {
            let value = urdu.localizedString(forKey: key, value: nil, table: nil)
            XCTAssertFalse(value.isEmpty, key)
            XCTAssertNotEqual(value, key, "No Urdu for \(key)")
        }
    }
}
