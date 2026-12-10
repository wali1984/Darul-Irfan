import Foundation
import XCTest
@testable import DarulIrfan

/// The owner's list of 9 December 2026: Today's Theme of the day in Today's
/// own look, with a quiet count of what the theme gathers (item 7), and the
/// Zikr tab's Self-accountability (Muhasba) card (item 5).
final class TodayThemeCardTests: XCTestCase {

    private func topic(_ id: String, ayat: [String] = [], hadith: [String]? = nil) -> Topic {
        Topic(id: id, nameEnglish: id, nameUrdu: nil, systemIcon: "sparkles", searchTerms: [id], ayahRefs: ayat, hadithRefs: hadith)
    }

    // MARK: - The count

    /// The card counts what the theme's page lists: each reference to ayat
    /// it can show (a range as one) and each narration.
    func testTheCountIsWhatTheThemesPageLists() {
        let theme = topic("sabr", ayat: ["2:153", "2:155-157", "3:200", "0:1", "2:257-255"], hadith: ["bukhari|1|1", "muslim|2|2"])
        XCTAssertEqual(TodayThemeCounts.parts(for: theme), [.ayat(3), .hadith(2)])
        XCTAssertEqual(TodayThemeCounts.parts(for: topic("older", ayat: ["13:28"])), [.ayat(1)], "An older themes file has no narrations")
    }

    /// One of either is in the singular; a kind with none is left out, and
    /// with neither there is no line at all.
    func testAKindWithNoneIsLeftOut() {
        XCTAssertEqual(TodayThemeCounts.parts(ayat: 6, hadith: 3), [.ayat(6), .hadith(3)])
        XCTAssertEqual(TodayThemeCounts.parts(ayat: 1, hadith: 0), [.ayat(1)])
        XCTAssertEqual(TodayThemeCounts.parts(ayat: 0, hadith: 1), [.hadith(1)])
        XCTAssertTrue(TodayThemeCounts.parts(ayat: 0, hadith: 0).isEmpty)
        XCTAssertNil(TodayThemeCounts.line(for: topic("empty")))
        XCTAssertNil(TodayThemeCounts.line(for: topic("unreadable", ayat: ["0:1"], hadith: [])))
    }

    /// In English: "1 ayah", "6 ayahs", "1 hadith", "3 hadith", joined by a
    /// middle dot.
    func testTheCountReadsInEnglish() throws {
        try XCTSkipUnless(String(localized: "Theme of the day") == "Theme of the day", "The test host is not in English")
        XCTAssertEqual(TodayThemeCounts.line(for: topic("one", ayat: ["13:28"], hadith: ["bukhari|1|1"])), "1 ayah · 1 hadith")
        let six = (1...6).map { "2:\($0)" }
        XCTAssertEqual(TodayThemeCounts.line(for: topic("many", ayat: six, hadith: ["a|1|1", "a|1|2", "a|1|3"])), "6 ayahs · 3 hadith")
        XCTAssertEqual(TodayThemeCounts.line(for: topic("narrations", hadith: ["a|1|1", "a|1|2"])), "2 hadith")
    }

    // MARK: - The day

    /// The day is counted in the Gregorian calendar in the phone's time
    /// zone, whatever calendar the phone shows, as on Android and the
    /// desktop app.
    func testTheThemeOfTheDayCountsGregorianDays() {
        XCTAssertEqual(ThemeOfTheDay.gregorian.identifier, .gregorian)
        XCTAssertEqual(ThemeOfTheDay.gregorian.timeZone.identifier, TimeZone.current.identifier)
        let topics = (1...7).map { topic("theme-\($0)") }
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = .current
        let noon = gregorian.date(bySettingHour: 12, minute: 0, second: 0, of: Date()) ?? Date()
        XCTAssertEqual(ThemeOfTheDay.topic(from: topics, on: noon), ThemeOfTheDay.topic(from: topics, on: noon, calendar: gregorian))
    }

    // MARK: - Words

    /// The new words have their Urdu: the counts and the Zikr tab's
    /// Self-accountability (Muhasba) card.
    func testTheNewWordsHaveTheirUrdu() throws {
        let path = Bundle.main.path(forResource: "ur", ofType: "lproj")
        try XCTSkipIf(path == nil, "The Urdu strings are not visible to this test host")
        let urdu = try XCTUnwrap(path.flatMap { Bundle(path: $0) })
        for key in [
            "1 ayah", "%lld ayahs", "1 hadith", "%lld hadith", "Theme of the day", "Open",
            "Self-accountability (Muhasba)", "Your practices · Your goals · Your day",
        ] {
            let value = urdu.localizedString(forKey: key, value: nil, table: nil)
            XCTAssertFalse(value.isEmpty, key)
            XCTAssertNotEqual(value, key, "No Urdu for \(key)")
        }
    }
}
