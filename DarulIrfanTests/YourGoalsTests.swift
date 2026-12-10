import Foundation
import XCTest
@testable import DarulIrfan

/// Your Goals (owner's list of 9 December 2026, item 21): the suggested goals
/// and what each rests on, how an added one repeats, its name in the language
/// in use, its way straight to the Qur'an reader, and the reader ticking a
/// goal of reciting a passage. Every reference is looked up in what the app
/// carries; no text of the Qur'an, a narration or a book is written here.
@MainActor
final class YourGoalsTests: XCTestCase {

    // MARK: - Fixtures

    private let posix = Locale(identifier: "en_US_POSIX")

    /// My Day's calendar in UTC.
    private var utc: Calendar { MyDayCalendar.calendar(locale: posix, timeZone: TestDates.utc) }

    /// A day of December 2026 in UTC, at noon unless told.
    private func december(_ day: Int, hour: Int = 12, minute: Int = 0) -> Date {
        TestDates.make(year: 2026, month: 12, day: day, hour: hour, minute: minute, timeZone: TestDates.utc)
    }

    private func suggestion(_ id: String) throws -> GoalSuggestion {
        try XCTUnwrap(GoalSuggestions.suggestion(id: id), "No suggestion \(id)")
    }

    /// The app's strings in one language; without them the test is left out.
    private func strings(_ code: String) throws -> Bundle {
        let path = Bundle.main.path(forResource: code, ofType: "lproj")
        try XCTSkipIf(path == nil, "The \(code) strings are not visible to this test host")
        return try XCTUnwrap(path.flatMap { Bundle(path: $0) })
    }

    /// English is the catalogue's key: a bundle without the key gives it back.
    private var english: Bundle {
        Bundle.main.path(forResource: "en", ofType: "lproj").flatMap { Bundle(path: $0) }
            ?? Bundle(for: YourGoalsTests.self)
    }

    /// A My Day file of its own, removed after the test.
    private func withStore(_ body: (MyDayStore, URL) throws -> Void) throws {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: folder) }
        let file = folder.appendingPathComponent("my_day.json")
        let store = MyDayStore(fileURL: file)
        store.loadIfNeeded()
        try body(store, file)
    }

    /// Defaults of their own for the reading meter, removed after the test.
    private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
        let name = "YourGoalsTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        try body(defaults)
    }

    /// Noon today on this machine: far from either midnight.
    private var noon: Date {
        Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date()) ?? Date()
    }

    /// How often the reader's ticks were told.
    private final class Heard {
        var times = 0
    }

    /// The goal of that id as the store holds it now.
    private func held(_ id: UUID, in store: MyDayStore) -> DayTask? {
        store.document.tasks.first { $0.id == id }
    }

    /// "2:255" or "18:1-110".
    private func written(_ passage: QuranPassage) -> String {
        passage.first == passage.last
            ? "\(passage.surah):\(passage.first)"
            : "\(passage.surah):\(passage.first)-\(passage.last)"
    }

    // MARK: - The list

    func testTheSuggestionsAreTheOwnersInTheirOrder() throws {
        XCTAssertEqual(GoalSuggestions.all.map(\.id), [
            "give-sadaqah",
            "nafl-prayer",
            "al-kahf-on-friday",
            "al-mulk-before-sleeping",
            "ayat-al-kursi-before-sleeping",
            "last-two-ayat-of-al-baqarah",
            "good-to-parents",
            "ties-with-relatives",
            "silsila-books",
        ])
        XCTAssertEqual(GoalSuggestions.all.map(\.title), [
            "Give Sadaqah",
            "Offer Nafl prayer",
            "Recite Surah Al-Kahf on Friday",
            "Recite Surah Al-Mulk before sleeping",
            "Recite Ayat al-Kursi before sleeping",
            "Recite the last two ayat of Surah Al-Baqarah at night",
            "Be good to your parents",
            "Keep ties with your relatives",
            "Read the Silsila's books",
        ])
        // Sadaqah and Nafl prayer once a week (owner, 9 December 2026).
        XCTAssertEqual(
            GoalSuggestions.all.map(\.frequency),
            [.weekly, .weekly, .fridays, .daily, .daily, .daily, .daily, .weekly, .weekly]
        )
        XCTAssertEqual(try suggestion("give-sadaqah").frequency.title, "Every week")
        XCTAssertEqual(try suggestion("nafl-prayer").frequency.title, "Every week")

        // What each rests on: passages of the Qur'an, then narrations by
        // the number their collection prints, then a book's page.
        let expected: [String: (quran: [String], hadith: [String])] = [
            "give-sadaqah": (["2:261"], ["muslim 2588"]),
            "nafl-prayer": ([], ["bukhari 6502"]),
            "al-kahf-on-friday": (["18:1-110"], []),
            "al-mulk-before-sleeping": (["67:1-30"], ["tirmidhi 2892", "tirmidhi 2891"]),
            "ayat-al-kursi-before-sleeping": (["2:255"], ["bukhari 2311"]),
            "last-two-ayat-of-al-baqarah": (["2:285-286"], ["bukhari 5009"]),
            "good-to-parents": (["17:23-24"], []),
            "ties-with-relatives": ([], ["bukhari 5986"]),
            "silsila-books": ([], []),
        ]
        for suggestion in GoalSuggestions.all {
            let wanted = try XCTUnwrap(expected[suggestion.id], suggestion.id)
            XCTAssertEqual(suggestion.quran.map(written), wanted.quran, suggestion.id)
            XCTAssertEqual(suggestion.hadith.map { "\($0.bookID) \($0.number)" }, wanted.hadith, suggestion.id)
            XCTAssertFalse(suggestion.references.isEmpty, "\(suggestion.id) rests on nothing")

            // The Qur'an first, then the narrations, then the book.
            let ranks = suggestion.references.map { reference -> Int in
                switch reference {
                case .quran: return 0
                case .hadith: return 1
                case .book: return 2
                }
            }
            XCTAssertEqual(ranks, ranks.sorted(), suggestion.id)
        }
        XCTAssertEqual(try suggestion("silsila-books").book, BookPageReference(bookID: "book-ocr-laiha-e-amal", page: 18))
        XCTAssertEqual(GoalSuggestions.all.compactMap(\.book).count, 1)

        // Never this narration (owner's list).
        XCTAssertFalse(GoalSuggestions.all.flatMap(\.hadith).contains { $0.canonicalID == "bukhari|6464|6488" })
        XCTAssertEqual(Set(GoalSuggestions.all.map(\.id)).count, GoalSuggestions.all.count)

        // Reading is the goal only for the four of reciting a passage.
        XCTAssertEqual(GoalSuggestions.all.filter(\.recites).map(\.id), [
            "al-kahf-on-friday",
            "al-mulk-before-sleeping",
            "ayat-al-kursi-before-sleeping",
            "last-two-ayat-of-al-baqarah",
        ])
        XCTAssertNil(try suggestion("give-sadaqah").recitation)
        XCTAssertNil(try suggestion("good-to-parents").recitation)
        XCTAssertEqual(try suggestion("al-mulk-before-sleeping").recitation, QuranPassage(surah: 67, first: 1, last: 30))
    }

    func testEveryPassageIsInTheQuranTheAppCarries() throws {
        try XCTSkipIf(SeedBundle.manifest() == nil, "SeedData resources are not visible to this test host")
        let surahs = Dictionary(SeedBundle.quranSurahs().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        XCTAssertEqual(surahs.count, 114)
        for suggestion in GoalSuggestions.all {
            for passage in suggestion.quran {
                let surah = try XCTUnwrap(surahs[passage.surah], "\(suggestion.id): no surah \(passage.surah)")
                XCTAssertGreaterThanOrEqual(passage.first, 1, suggestion.id)
                XCTAssertLessThanOrEqual(passage.first, passage.last, suggestion.id)
                XCTAssertLessThanOrEqual(passage.last, surah.ayahCount, suggestion.id)
            }
        }
        // The whole surahs run to their last ayah.
        XCTAssertEqual(surahs[18]?.ayahCount, 110)
        XCTAssertEqual(surahs[67]?.ayahCount, 30)
        XCTAssertEqual(surahs[2]?.ayahCount, 286)
        XCTAssertEqual(GoalSuggestions.surahs.count, 114)

        let ayahs = SeedBundle.quranAyahs()
        try XCTSkipIf(ayahs.isEmpty, "Arabic text pack not bundled in this configuration")
        var hasText: [String: Bool] = [:]
        for ayah in ayahs {
            hasText[ayah.id] = !ayah.textArabic.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        for suggestion in GoalSuggestions.all {
            for passage in suggestion.quran {
                for number in passage.first...passage.last {
                    let id = "\(passage.surah):\(number)"
                    XCTAssertEqual(hasText[id], true, "\(suggestion.id): ayah \(id) is not in the app")
                }
            }
        }
    }

    func testEveryNarrationIsInItsBundledCollection() throws {
        try XCTSkipIf(SeedBundle.manifest() == nil, "SeedData resources are not visible to this test host")
        let catalog = try XCTUnwrap(SeedBundle.hadithCatalog())
        let books = Dictionary(catalog.books.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var collections: [String: [String: HadithEntry]] = [:]
        for reference in GoalSuggestions.all.flatMap(\.hadith) {
            let book = try XCTUnwrap(books[reference.bookID], "No collection for \(reference.canonicalID)")
            if collections[reference.bookID] == nil {
                collections[reference.bookID] = Dictionary(
                    SeedBundle.hadithEntries(bookID: reference.bookID).map { ($0.canonicalID, $0) },
                    uniquingKeysWith: { first, _ in first }
                )
            }
            let entry = try XCTUnwrap(
                collections[reference.bookID]?[reference.canonicalID],
                "\(reference.canonicalID) is not in the bundled \(reference.bookID)"
            )
            XCTAssertEqual(entry.bookID, reference.bookID)
            XCTAssertEqual(entry.displayNumber, reference.number, reference.canonicalID)
            let texts = [entry.textArabic, entry.textEnglish, entry.textUrdu]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            XCTAssertTrue(texts.contains { !$0.isEmpty }, "\(reference.canonicalID) has no text")

            // Named as the hadith reader names a narration.
            XCTAssertEqual(reference.reference(in: book, urdu: false), book.titleEnglish + " " + reference.number)
            XCTAssertEqual(reference.reference(in: book, urdu: true), book.titleUrdu + " " + reference.number)
        }
        XCTAssertEqual(
            HadithReference(canonicalID: "muslim|6592|6593", number: "2588").reference(in: books["muslim"], urdu: false),
            "Sahih Muslim 2588"
        )
        XCTAssertNil(HadithReference(canonicalID: "muslim|6592|6593", number: "2588").reference(in: nil, urdu: false))
    }

    func testTheSilsilaBookPageIsThereAndNotEmpty() throws {
        try XCTSkipIf(SeedBundle.manifest() == nil, "SeedData resources are not visible to this test host")
        let reference = try XCTUnwrap(try suggestion("silsila-books").book)
        let item = try XCTUnwrap(SeedBundle.libraryItems().first { $0.id == reference.bookID }, "No book \(reference.bookID)")
        let page = try XCTUnwrap(
            SeedBundle.bookPages().first { $0.bookID == reference.bookID && $0.page == reference.page },
            "No page \(reference.page) in \(reference.bookID)"
        )
        XCTAssertFalse(page.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

        // Named by the book's name and the page, in either language.
        XCTAssertEqual(
            reference.reference(in: item, urdu: false, inUse: english),
            WorkTitle(item, urduInterface: false).text + ", p. 18"
        )
        let urdu = try strings("ur")
        let inUrdu = try XCTUnwrap(reference.reference(in: item, urdu: true, inUse: urdu))
        XCTAssertTrue(inUrdu.contains(WorkTitle(item, urduInterface: true).text))
        XCTAssertTrue(inUrdu.contains("18"))
        XCTAssertNil(reference.reference(in: nil, urdu: false))
    }

    func testAQuranReferenceReadsInWesternDigits() throws {
        XCTAssertEqual(QuranPassage(surah: 2, first: 261, last: 261).reference(inUse: english), "Qur'an 2:261")
        XCTAssertEqual(QuranPassage(surah: 2, first: 285, last: 286).reference(inUse: english), "Qur'an 2:285-286")
        let urdu = try strings("ur")
        let inUrdu = QuranPassage(surah: 18, first: 1, last: 110).reference(inUse: urdu)
        XCTAssertNotEqual(inUrdu, "Qur'an 18:1-110")
        XCTAssertTrue(inUrdu.contains("18:1-110"))
    }

    // MARK: - How an added suggestion repeats

    func testTheKahfGoalFallsOnFridaysFromTheComingOne() throws {
        let kahf = try suggestion("al-kahf-on-friday")
        let calendar = utc

        // Added on Wednesday 9 December 2026: first due Friday the 11th.
        let wednesday = december(9, hour: 15)
        let goal = GoalSuggestions.goal(from: kahf, now: wednesday, calendar: calendar)
        XCTAssertEqual(goal.repeatRule, .weekly)
        XCTAssertEqual(goal.startDay, december(11, hour: 0))
        XCTAssertEqual(goal.suggestion, kahf.id)
        XCTAssertEqual(goal.title, kahf.title)
        XCTAssertEqual(goal.createdAt, wednesday)
        for day in [11, 18, 25] {
            XCTAssertTrue(goal.occurs(on: december(day), calendar: calendar), "\(day)")
        }
        for day in [9, 10, 12, 13, 14, 15, 16, 17, 19, 24, 26] {
            XCTAssertFalse(goal.occurs(on: december(day), calendar: calendar), "\(day)")
        }
        // Over two months: every Friday from the 11th, and no other day.
        for offset in 0..<60 {
            let date = try XCTUnwrap(calendar.date(byAdding: .day, value: offset, to: december(1)))
            let isFriday = calendar.component(.weekday, from: date) == 6
            XCTAssertEqual(goal.occurs(on: date, calendar: calendar), isFriday && date >= december(11), "\(date)")
        }

        // Added on a Friday, late: that day. On Thursday or Saturday: the coming Friday.
        XCTAssertEqual(GoalSuggestions.goal(from: kahf, now: december(11, hour: 23, minute: 30), calendar: calendar).startDay, december(11, hour: 0))
        XCTAssertEqual(GoalSuggestions.goal(from: kahf, now: december(11, hour: 0), calendar: calendar).startDay, december(11, hour: 0))
        XCTAssertEqual(GoalSuggestions.goal(from: kahf, now: december(10, hour: 23), calendar: calendar).startDay, december(11, hour: 0))
        XCTAssertEqual(GoalSuggestions.goal(from: kahf, now: december(12, hour: 0), calendar: calendar).startDay, december(18, hour: 0))

        // The day is My Day's own, in the phone's time zone: 02:00 on
        // Saturday in UTC is still Friday evening in New York.
        let instant = december(12, hour: 2)
        let newYork = MyDayCalendar.calendar(locale: posix, timeZone: TestDates.newYork)
        let there = GoalSuggestions.goal(from: kahf, now: instant, calendar: newYork)
        XCTAssertEqual(there.startDay, TestDates.make(year: 2026, month: 12, day: 11, hour: 0, timeZone: TestDates.newYork))
        XCTAssertTrue(there.occurs(on: instant, calendar: newYork))
        XCTAssertEqual(GoalSuggestions.goal(from: kahf, now: instant, calendar: calendar).startDay, december(18, hour: 0))
    }

    func testTheDailyAndWeeklySuggestionsRepeatFromTheDayAdded() throws {
        let calendar = utc
        let wednesday = december(9, hour: 15)
        for id in ["al-mulk-before-sleeping", "ayat-al-kursi-before-sleeping", "last-two-ayat-of-al-baqarah", "good-to-parents"] {
            let goal = GoalSuggestions.goal(from: try suggestion(id), now: wednesday, calendar: calendar)
            XCTAssertEqual(goal.repeatRule, .daily, id)
            XCTAssertEqual(goal.startDay, december(9, hour: 0), id)
            XCTAssertEqual(goal.suggestion, id)
            for day in 9...20 {
                XCTAssertTrue(goal.occurs(on: december(day), calendar: calendar), "\(id) \(day)")
            }
            XCTAssertFalse(goal.occurs(on: december(8), calendar: calendar), id)
        }
        // Sadaqah and Nafl prayer (owner, 9 December 2026), the relatives and
        // the books: every week from the day added.
        for id in ["give-sadaqah", "nafl-prayer", "ties-with-relatives", "silsila-books"] {
            let goal = GoalSuggestions.goal(from: try suggestion(id), now: wednesday, calendar: calendar)
            XCTAssertEqual(goal.repeatRule, .weekly, id)
            XCTAssertEqual(goal.startDay, december(9, hour: 0), id)
            XCTAssertEqual(goal.suggestion, id)
            for day in [9, 16, 23, 30] {
                XCTAssertTrue(goal.occurs(on: december(day), calendar: calendar), "\(id) \(day)")
            }
            for day in [2, 10, 11, 12, 13, 14, 15, 17] {
                XCTAssertFalse(goal.occurs(on: december(day), calendar: calendar), "\(id) \(day)")
            }
        }
        // A goal is not timed and not reminded until the person says so.
        let goal = GoalSuggestions.goal(from: try suggestion("give-sadaqah"), now: wednesday, calendar: calendar)
        XCTAssertEqual(goal.timing, .anytime)
        XCTAssertFalse(goal.remind)
        XCTAssertTrue(goal.completedDays.isEmpty)
        XCTAssertTrue(goal.handClearedDays.isEmpty)
    }

    func testUpcomingListsEachGoalOnceOnItsFirstDayAhead() throws {
        let calendar = utc
        let wednesday = december(9, hour: 15)
        let daily = DayTask(title: "Every day", startDay: december(9, hour: 0), repeatRule: .daily)
        let weekly = DayTask(title: "Every Wednesday", startDay: december(9, hour: 0), repeatRule: .weekly)
        let saturday = DayTask(title: "Saturday", startDay: december(12, hour: 0))
        let today = DayTask(title: "Today", startDay: december(9, hour: 0))
        let farOff = DayTask(title: "Eight days on", startDay: december(17, hour: 0))
        let kahf = GoalSuggestions.goal(from: try suggestion("al-kahf-on-friday"), now: wednesday, calendar: calendar)

        let ahead = MyDayPlanner.upcoming([daily, weekly, saturday, today, farOff, kahf], after: wednesday, calendar: calendar)
        XCTAssertEqual(ahead.map(\.day), [december(10, hour: 0), december(11, hour: 0), december(12, hour: 0), december(16, hour: 0)])
        XCTAssertEqual(ahead.map { $0.tasks.map(\.id) }, [[daily.id], [kahf.id], [saturday.id], [weekly.id]])
        XCTAssertTrue(MyDayPlanner.upcoming([today, farOff], after: wednesday, calendar: calendar).isEmpty)
        XCTAssertTrue(MyDayPlanner.upcoming([], after: wednesday, calendar: calendar).isEmpty)
    }

    // MARK: - Offering and adding

    func testTheSheetOffersAtMostFiveNotYetAddedInTheListsOrder() throws {
        XCTAssertEqual(GoalSuggestions.offeredAtOnce, 5)
        let all = GoalSuggestions.all
        XCTAssertEqual(GoalSuggestions.offered(in: MyDayDocument()).map(\.id), all.prefix(5).map(\.id))

        // Every set of added suggestions: never one of them, never more than
        // five, the rest in the list's order.
        let goals = all.map { GoalSuggestions.goal(from: $0) }
        for mask in 0..<(1 << all.count) {
            var document = MyDayDocument()
            document.tasks = goals.indices.filter { mask & (1 << $0) != 0 }.map { goals[$0] }
            let added = Set(document.tasks.compactMap(\.suggestion))
            let offered = GoalSuggestions.offered(in: document).map(\.id)
            XCTAssertLessThanOrEqual(offered.count, 5)
            XCTAssertTrue(added.isDisjoint(with: offered), "\(mask)")
            XCTAssertEqual(offered, Array(all.map(\.id).filter { !added.contains($0) }.prefix(5)), "\(mask)")
        }

        // A goal of the person's own under a suggestion's name does not take it away.
        var document = MyDayDocument()
        document.tasks = [DayTask(title: "Offer Nafl prayer", startDay: Date())]
        XCTAssertTrue(GoalSuggestions.offered(in: document).contains { $0.id == "nafl-prayer" })
    }

    func testAnAddedSuggestionIsAGoalLikeAnyOtherAndComesBackWhenDeleted() throws {
        try withStore { store, file in
            let today = noon
            let mulk = GoalSuggestions.goal(from: try suggestion("al-mulk-before-sleeping"), now: today)
            XCTAssertTrue(store.upsert(mulk))
            XCTAssertFalse(GoalSuggestions.offered(in: store.document).contains { $0.id == "al-mulk-before-sleeping" })
            // Due today, so on the Daily list.
            XCTAssertEqual(store.tasks(on: today).map(\.id), [mulk.id])

            // No cap on goals of the person's own. (Whole seconds, as the
            // file keeps them, so the copy read back compares equal.)
            for number in 1...30 {
                XCTAssertTrue(store.upsert(DayTask(title: "Own goal \(number)", startDay: today, createdAt: today)))
            }
            XCTAssertEqual(store.document.tasks.count, 31)

            // Kept in the file with where it came from.
            let reopened = MyDayStore(fileURL: file)
            reopened.loadIfNeeded()
            XCTAssertEqual(reopened.document, store.document)
            XCTAssertEqual(reopened.document.tasks.first?.suggestion, "al-mulk-before-sleeping")

            // Deleted, it is offered again.
            XCTAssertTrue(store.delete(taskID: mulk.id))
            XCTAssertTrue(GoalSuggestions.offered(in: store.document).contains { $0.id == "al-mulk-before-sleeping" })
        }
    }

    // MARK: - The goal's name

    func testAGoalsNameFollowsTheLanguageUntilThePersonRenamesIt() throws {
        let urdu = try strings("ur")
        let english = self.english
        for suggestion in GoalSuggestions.all {
            let inUrdu = urdu.localizedString(forKey: suggestion.title, value: nil, table: nil)
            XCTAssertNotEqual(inUrdu, suggestion.title, "No Urdu for \(suggestion.title)")
            XCTAssertTrue(GoalSuggestions.ownNames(of: suggestion).isSuperset(of: [suggestion.title, inUrdu]))

            // Kept under the suggestion's key, shown and reminded in the language in use.
            let goal = GoalSuggestions.goal(from: suggestion)
            XCTAssertEqual(goal.title, suggestion.title)
            XCTAssertEqual(GoalSuggestions.naming(goal)?.id, suggestion.id)
            XCTAssertEqual(GoalSuggestions.shownTitle(of: goal, inUse: urdu), inUrdu)
            XCTAssertEqual(GoalSuggestions.shownTitle(of: goal, inUse: english), suggestion.title)
            XCTAssertEqual(MyDayReminders.reminderTitle(of: goal, inUse: urdu), inUrdu)
            XCTAssertEqual(MyDayReminders.reminderTitle(of: goal, inUse: english), suggestion.title)

            // The editor saved with the name it showed: the key is kept.
            XCTAssertEqual(GoalSuggestions.titleToKeep(inUrdu, for: goal), suggestion.title)
            XCTAssertEqual(GoalSuggestions.titleToKeep(suggestion.title, for: goal), suggestion.title)
            var earlier = goal
            earlier.title = inUrdu
            XCTAssertEqual(GoalSuggestions.shownTitle(of: earlier, inUse: english), suggestion.title)

            // A name the person types stays theirs, in every language.
            let typed = "After Isha: " + suggestion.title
            XCTAssertEqual(GoalSuggestions.titleToKeep(typed, for: goal), typed)
            var renamed = goal
            renamed.title = typed
            XCTAssertNil(GoalSuggestions.naming(renamed))
            XCTAssertEqual(GoalSuggestions.shownTitle(of: renamed, inUse: urdu), typed)
            XCTAssertEqual(GoalSuggestions.shownTitle(of: renamed, inUse: english), typed)
            XCTAssertEqual(MyDayReminders.reminderTitle(of: renamed, inUse: urdu), typed)
            // Its way to the Qur'an stays with it.
            XCTAssertEqual(GoalSuggestions.passage(of: renamed), suggestion.quran.first)
        }

        // A goal of the person's own that carries a suggestion's name is shown as it is.
        let sadaqah = try suggestion("give-sadaqah")
        let sadaqahInUrdu = urdu.localizedString(forKey: sadaqah.title, value: nil, table: nil)
        let own = DayTask(title: sadaqah.title, startDay: Date())
        XCTAssertNil(GoalSuggestions.naming(own))
        XCTAssertEqual(GoalSuggestions.shownTitle(of: own, inUse: urdu), sadaqah.title)
        XCTAssertEqual(GoalSuggestions.titleToKeep(sadaqahInUrdu, for: own), sadaqahInUrdu)
        XCTAssertEqual(GoalSuggestions.titleToKeep(sadaqahInUrdu, for: nil), sadaqahInUrdu)
        // One made from a suggestion this build does not know is shown as kept.
        var unknown = DayTask(title: "From a newer build", startDay: Date())
        unknown.suggestion = "from-a-newer-build"
        XCTAssertEqual(GoalSuggestions.shownTitle(of: unknown, inUse: urdu), "From a newer build")
        XCTAssertNil(GoalSuggestions.passage(of: unknown))

        // The language in use is the app's own choice, read when the name is shown.
        let mulk = GoalSuggestions.goal(from: try suggestion("al-mulk-before-sleeping"))
        let mulkInUrdu = urdu.localizedString(forKey: mulk.title, value: nil, table: nil)
        let before = LanguageManager.current
        defer { LanguageManager.apply(before) }
        LanguageManager.apply(.urdu)
        XCTAssertEqual(GoalSuggestions.shownTitle(of: mulk), mulkInUrdu)
        XCTAssertEqual(MyDayReminders.reminderTitle(of: mulk), mulkInUrdu)
        LanguageManager.apply(.english)
        XCTAssertEqual(GoalSuggestions.shownTitle(of: mulk), mulk.title)
        XCTAssertEqual(MyDayReminders.reminderTitle(of: mulk), mulk.title)
    }

    func testEveryNewWordHasItsUrdu() throws {
        let urdu = try strings("ur")
        let keys = [
            "Your Goals", "Add a goal", "Your own goal", "Suggested goals", "New goal", "Edit goal",
            "Daily", "Upcoming", "Every day", "Every week", "Every Friday",
            "Nothing planned for today. Tap + to add a goal.", "Every suggested goal is on your list.",
            "Open Surah %@", "Open Surah %@, Ayah %lld", "Open Surah %@, Ayat %lld-%lld",
        ] + GoalSuggestions.all.map(\.title) + [GoalFrequency.daily, .fridays, .weekly].map(\.title)
        let fullStop: UInt32 = 0x06D4
        for key in keys {
            let value = urdu.localizedString(forKey: key, value: nil, table: nil)
            XCTAssertNotEqual(value, key, "No Urdu for \(key)")
            // A sentence ends with the Urdu full stop; a title or a button with none.
            XCTAssertEqual(value.unicodeScalars.last?.value == fullStop, key.hasSuffix("."), key)
            XCTAssertFalse(value.hasSuffix("."), key)
            // Western digits only.
            XCTAssertFalse(
                value.unicodeScalars.contains { (0x0660...0x0669).contains($0.value) || (0x06F0...0x06F9).contains($0.value) },
                key
            )
            // "Tap" is دبائیں in the app's Urdu (pw/tools/urdu_ui/STYLE.md).
            for word in ["ٹیپ", "تھپتھپائیں", "چھوئیں"] {
                XCTAssertFalse(value.contains(word), "\(key): \(value)")
            }
        }
    }

    /// An empty day asks, in Urdu, to press +: "+ دبائیں".
    func testAnEmptyDayAsksToPressPlusInUrdu() throws {
        let urdu = try strings("ur")
        let value = urdu.localizedString(forKey: "Nothing planned for today. Tap + to add a goal.", value: nil, table: nil)
        XCTAssertTrue(value.contains("+ دبائیں"), value)
        XCTAssertFalse(value.contains("ٹیپ"), value)
    }

    // MARK: - The way to the Qur'an

    func testAGoalsQuranControlOpensItsPassageInTheReader() throws {
        let mulk = GoalSuggestions.goal(from: try suggestion("al-mulk-before-sleeping"))
        let passage = try XCTUnwrap(GoalSuggestions.passage(of: mulk))
        XCTAssertEqual(passage, QuranPassage(surah: 67, first: 1, last: 30))
        let router = DeepLinkRouter()
        GoalSuggestions.open(passage, router: router)
        XCTAssertEqual(router.pending, AppRoute.quran(surah: 67, ayah: 1))
        XCTAssertEqual(router.requestCount, 1)

        // Every goal made from a suggestion with a passage opens its first
        // ayah in the reader; the others have no such control.
        for suggestion in GoalSuggestions.all {
            let goal = GoalSuggestions.goal(from: suggestion)
            guard let first = suggestion.quran.first else {
                XCTAssertNil(GoalSuggestions.passage(of: goal), suggestion.id)
                continue
            }
            let shown = try XCTUnwrap(GoalSuggestions.passage(of: goal), suggestion.id)
            XCTAssertEqual(shown, first, suggestion.id)
            let router = DeepLinkRouter()
            GoalSuggestions.open(shown, router: router)
            XCTAssertEqual(router.pending, AppRoute.quran(surah: first.surah, ayah: first.first), suggestion.id)
            XCTAssertEqual(router.pending?.isRead, true, suggestion.id)
        }
        // Al-Kahf opens at its first ayah.
        let kahf = try XCTUnwrap(GoalSuggestions.passage(of: GoalSuggestions.goal(from: try suggestion("al-kahf-on-friday"))))
        let kahfRouter = DeepLinkRouter()
        GoalSuggestions.open(kahf, router: kahfRouter)
        XCTAssertEqual(kahfRouter.pending, AppRoute.quran(surah: 18, ayah: 1))
        // A goal of the person's own has none.
        XCTAssertNil(GoalSuggestions.passage(of: DayTask(title: "Walk", startDay: Date())))
    }

    func testTheQuranControlIsNamedWithTheSurahForVoiceOver() throws {
        try XCTSkipIf(SeedBundle.manifest() == nil, "SeedData resources are not visible to this test host")
        let english = self.english
        XCTAssertEqual(GoalSuggestions.openLabel(for: QuranPassage(surah: 67, first: 1, last: 30), urdu: false, inUse: english), "Open Surah Al-Mulk")
        XCTAssertEqual(GoalSuggestions.openLabel(for: QuranPassage(surah: 18, first: 1, last: 110), urdu: false, inUse: english), "Open Surah Al-Kahf")
        XCTAssertEqual(GoalSuggestions.openLabel(for: QuranPassage(surah: 2, first: 255, last: 255), urdu: false, inUse: english), "Open Surah Al-Baqara, Ayah 255")
        XCTAssertEqual(GoalSuggestions.openLabel(for: QuranPassage(surah: 2, first: 285, last: 286), urdu: false, inUse: english), "Open Surah Al-Baqara, Ayat 285-286")

        // In Urdu: the surah's name as the reader shows it, the numbers in Western digits.
        let urdu = try strings("ur")
        let baqara = try XCTUnwrap(GoalSuggestions.surahs[2])
        let lastTwo = GoalSuggestions.openLabel(for: QuranPassage(surah: 2, first: 285, last: 286), urdu: true, inUse: urdu)
        XCTAssertTrue(lastTwo.contains(baqara.nameArabic))
        XCTAssertTrue(lastTwo.contains("285"))
        XCTAssertTrue(lastTwo.contains("286"))
        let kursi = GoalSuggestions.openLabel(for: QuranPassage(surah: 2, first: 255, last: 255), urdu: true, inUse: urdu)
        XCTAssertTrue(kursi.contains(baqara.nameArabic))
        XCTAssertTrue(kursi.contains("255"))
        let mulkSurah = try XCTUnwrap(GoalSuggestions.surahs[67])
        let mulk = GoalSuggestions.openLabel(for: QuranPassage(surah: 67, first: 1, last: 30), urdu: true, inUse: urdu)
        XCTAssertTrue(mulk.contains(mulkSurah.nameArabic))
        for label in [lastTwo, kursi, mulk] {
            XCTAssertFalse(label.contains("Open"), label)
            XCTAssertFalse(label.contains("%"), label)
        }
    }

    // MARK: - Ticked by the reader

    func testThePassageRules() {
        let kursi = QuranPassage(surah: 2, first: 255, last: 255)
        let lastTwo = QuranPassage(surah: 2, first: 285, last: 286)
        let mulk = QuranPassage(surah: 67, first: 1, last: 30)
        // For 2:255, that ayah reached.
        XCTAssertTrue(GoalTicks.placeReaches(kursi, surah: 2, ayah: 255))
        XCTAssertFalse(GoalTicks.placeReaches(kursi, surah: 2, ayah: 254))
        XCTAssertFalse(GoalTicks.placeReaches(kursi, surah: 3, ayah: 255))
        XCTAssertFalse(GoalTicks.surahEndReaches(kursi, surah: 2, ayahCount: 286))
        // A passage closing its surah: its last ayah kept, or the surah's end shown.
        XCTAssertFalse(GoalTicks.placeReaches(lastTwo, surah: 2, ayah: 285))
        XCTAssertTrue(GoalTicks.placeReaches(lastTwo, surah: 2, ayah: 286))
        XCTAssertTrue(GoalTicks.surahEndReaches(lastTwo, surah: 2, ayahCount: 286))
        XCTAssertTrue(GoalTicks.placeReaches(mulk, surah: 67, ayah: 30))
        XCTAssertTrue(GoalTicks.surahEndReaches(mulk, surah: 67, ayahCount: 30))
        XCTAssertFalse(GoalTicks.surahEndReaches(mulk, surah: 66, ayahCount: 12))
        XCTAssertFalse(GoalTicks.placeReaches(mulk, surah: 67, ayah: 1))
    }

    func testTheReaderTicksOnlyOnADayTheGoalFallsAndOnce() throws {
        let calendar = utc
        let kahf = GoalSuggestions.goal(from: try suggestion("al-kahf-on-friday"), now: december(9, hour: 15), calendar: calendar)
        var own = DayTask(title: "Read Al-Kahf", startDay: december(9, hour: 0))
        own.repeatRule = .daily
        var document = MyDayDocument()
        document.tasks = [kahf, own]
        let endOfKahf: (QuranPassage) -> Bool = { GoalTicks.surahEndReaches($0, surah: 18, ayahCount: 110) }

        // Not due on Wednesday or Thursday.
        XCTAssertNil(GoalTicks.ticking(document, at: december(9), calendar: calendar, reached: endOfKahf))
        XCTAssertNil(GoalTicks.ticking(document, at: december(10), calendar: calendar, reached: endOfKahf))
        // Friday: ticked, the person's own goal left to their hand.
        let friday = try XCTUnwrap(GoalTicks.ticking(document, at: december(11), calendar: calendar, reached: endOfKahf))
        XCTAssertEqual(friday.tasks[0].completedDays, ["2026-12-11"])
        XCTAssertTrue(friday.tasks[1].completedDays.isEmpty)
        // Once: read again that day, nothing changes.
        XCTAssertNil(GoalTicks.ticking(friday, at: december(11, hour: 20), calendar: calendar, reached: endOfKahf))
        // Not read to its end: nothing.
        XCTAssertNil(GoalTicks.ticking(document, at: december(11), calendar: calendar, reached: { _ in false }))
        // The next Friday is its own.
        let next = try XCTUnwrap(GoalTicks.ticking(friday, at: december(18), calendar: calendar, reached: endOfKahf))
        XCTAssertEqual(next.tasks[0].completedDays, ["2026-12-11", "2026-12-18"])

        // A goal the passages only rest on is never ticked by reading.
        var resting = MyDayDocument()
        resting.tasks = ["give-sadaqah", "good-to-parents", "nafl-prayer", "ties-with-relatives", "silsila-books"].compactMap { id in
            GoalSuggestions.suggestion(id: id).map { GoalSuggestions.goal(from: $0, now: december(9), calendar: calendar) }
        }
        XCTAssertEqual(resting.tasks.count, 5)
        XCTAssertNil(GoalTicks.ticking(resting, at: december(9), calendar: calendar, reached: { _ in true }))
        XCTAssertEqual(
            GoalSuggestions.all.filter { GoalSuggestions.recitation(of: GoalSuggestions.goal(from: $0)) != nil }.map(\.id),
            ["al-kahf-on-friday", "al-mulk-before-sleeping", "ayat-al-kursi-before-sleeping", "last-two-ayat-of-al-baqarah"]
        )

        // A tick taken off by hand is remembered for the goals the reader
        // ticks, and only for them.
        let key = "2026-12-11"
        let unticked = GoalTicks.toggledByHand(friday.tasks[0], dayKey: key)
        XCTAssertFalse(unticked.completedDays.contains(key))
        XCTAssertEqual(unticked.handClearedDays, [key])
        var cleared = friday
        cleared.tasks[0] = unticked
        XCTAssertNil(GoalTicks.ticking(cleared, at: december(11, hour: 21), calendar: calendar, reached: endOfKahf))
        let retaken = GoalTicks.toggledByHand(unticked, dayKey: key)
        XCTAssertEqual(retaken.completedDays, [key])
        XCTAssertTrue(retaken.handClearedDays.isEmpty)
        var ownDone = own
        ownDone.completedDays = [key]
        XCTAssertTrue(GoalTicks.toggledByHand(ownDone, dayKey: key).handClearedDays.isEmpty)
    }

    func testReadingAPassageToItsEndTicksItsGoalOnceForTheDay() throws {
        try withStore { store, _ in
            try withDefaults { defaults in
                let heard = Heard()
                let observer = NotificationCenter.default.addObserver(
                    forName: .myDayGoalsTickedByApp, object: nil, queue: nil
                ) { _ in heard.times += 1 }
                defer { NotificationCenter.default.removeObserver(observer) }

                let marker = PracticeAutoMarker(store: store, defaults: defaults)
                let today = noon
                let calendar = MyDayCalendar.calendar()
                let mulk = GoalSuggestions.goal(from: try suggestion("al-mulk-before-sleeping"), now: today, calendar: calendar)
                let kursi = GoalSuggestions.goal(from: try suggestion("ayat-al-kursi-before-sleeping"), now: today, calendar: calendar)
                let lastTwo = GoalSuggestions.goal(from: try suggestion("last-two-ayat-of-al-baqarah"), now: today, calendar: calendar)
                let sadaqah = GoalSuggestions.goal(from: try suggestion("give-sadaqah"), now: today, calendar: calendar)
                let parents = GoalSuggestions.goal(from: try suggestion("good-to-parents"), now: today, calendar: calendar)
                let own = DayTask(title: "Read Al-Mulk", startDay: calendar.startOfDay(for: today), repeatRule: .daily)
                for goal in [mulk, kursi, lastTwo, sadaqah, parents, own] {
                    XCTAssertTrue(store.upsert(goal))
                }

                // Al-Mulk: the reader showed the surah's end.
                marker.readingReachedEnd(ofSurah: 67, ayahCount: 30, at: today)
                XCTAssertEqual(held(mulk.id, in: store)?.isDone(on: today), true)
                XCTAssertEqual(heard.times, 1)
                // Once: read again that day, nothing more is written or told.
                marker.readingReachedEnd(ofSurah: 67, ayahCount: 30, at: today.addingTimeInterval(60))
                marker.readingMoved(at: today.addingTimeInterval(120), surah: 67, ayah: 30)
                XCTAssertEqual(heard.times, 1)
                XCTAssertEqual(held(mulk.id, in: store)?.completedDays, [DayKey.make(from: today)])
                // The person's own goal of the same reading is theirs to tick.
                XCTAssertEqual(held(own.id, in: store)?.isDone(on: today), false)

                // Ayat al-Kursi: that ayah reached as the reader's place.
                marker.readingMoved(at: today.addingTimeInterval(180), surah: 2, ayah: 254)
                XCTAssertEqual(held(kursi.id, in: store)?.isDone(on: today), false)
                marker.readingMoved(at: today.addingTimeInterval(240), surah: 2, ayah: 255)
                XCTAssertEqual(held(kursi.id, in: store)?.isDone(on: today), true)
                XCTAssertEqual(heard.times, 2)

                // The last two ayat of Al-Baqarah: not at the first of them; at the surah's end.
                marker.readingMoved(at: today.addingTimeInterval(300), surah: 2, ayah: 285)
                XCTAssertEqual(held(lastTwo.id, in: store)?.isDone(on: today), false)
                marker.readingReachedEnd(ofSurah: 2, ayahCount: 286, at: today.addingTimeInterval(360))
                XCTAssertEqual(held(lastTwo.id, in: store)?.isDone(on: today), true)
                XCTAssertEqual(heard.times, 3)

                // The passages Sadaqah and the parents rest on are not the goal.
                marker.readingMoved(at: today.addingTimeInterval(420), surah: 2, ayah: 261)
                marker.readingMoved(at: today.addingTimeInterval(480), surah: 17, ayah: 24)
                marker.readingReachedEnd(ofSurah: 17, ayahCount: 111, at: today.addingTimeInterval(540))
                XCTAssertEqual(held(sadaqah.id, in: store)?.isDone(on: today), false)
                XCTAssertEqual(held(parents.id, in: store)?.isDone(on: today), false)
                XCTAssertEqual(heard.times, 3)
            }
        }
    }

    func testAHandUntickStaysOffThatDay() throws {
        try withStore { store, file in
            try withDefaults { defaults in
                let marker = PracticeAutoMarker(store: store, defaults: defaults)
                let today = noon
                let key = DayKey.make(from: today)
                let goal = GoalSuggestions.goal(from: try suggestion("ayat-al-kursi-before-sleeping"), now: today, calendar: MyDayCalendar.calendar())
                XCTAssertTrue(store.upsert(goal))

                marker.readingMoved(at: today, surah: 2, ayah: 255)
                XCTAssertEqual(held(goal.id, in: store)?.isDone(on: today), true)

                // Taken off by hand: the reader does not put it back that day.
                XCTAssertTrue(store.toggleDone(taskID: goal.id, on: today))
                XCTAssertEqual(held(goal.id, in: store)?.isDone(on: today), false)
                XCTAssertEqual(held(goal.id, in: store)?.handClearedDays, [key])
                marker.readingMoved(at: today.addingTimeInterval(120), surah: 2, ayah: 255)
                XCTAssertEqual(held(goal.id, in: store)?.isDone(on: today), false)
                XCTAssertFalse(store.tickGoalsByApp(at: today.addingTimeInterval(180)) { _ in true })
                XCTAssertEqual(held(goal.id, in: store)?.isDone(on: today), false)

                // Ticked again by hand, the tick is the person's own.
                XCTAssertTrue(store.toggleDone(taskID: goal.id, on: today))
                XCTAssertEqual(held(goal.id, in: store)?.isDone(on: today), true)
                XCTAssertEqual(held(goal.id, in: store)?.handClearedDays, [])

                // Another day is its own.
                let tomorrow = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: today))
                marker.readingMoved(at: tomorrow, surah: 2, ayah: 255)
                XCTAssertEqual(held(goal.id, in: store)?.isDone(on: tomorrow), true)

                // All of it is in the file.
                let reopened = MyDayStore(fileURL: file)
                reopened.loadIfNeeded()
                XCTAssertEqual(reopened.document, store.document)
            }
        }
    }

    // MARK: - Not Self-accountability

    func testNoSuggestionIsOrLeadsToAPractice() {
        let practices = SelfAccountability.builtIn
        let practiceIDs = Set(practices.map(\.id))
        let practiceTitles = Set(practices.map { $0.title.lowercased() })
        for suggestion in GoalSuggestions.all {
            XCTAssertFalse(practiceIDs.contains(suggestion.id), suggestion.id)
            XCTAssertNil(PracticePlace.of(suggestion.id), suggestion.id)
            XCTAssertFalse(practiceTitles.contains(suggestion.title.lowercased()), suggestion.title)
            // Not one of the practices under another name (owner: "they must be different").
            for word in ["zikr", "tahajjud", "durood", "astaghfar", "istighfar", "farz", "obligatory", "tilawat", "recite qur'an"] {
                XCTAssertFalse(suggestion.title.lowercased().contains(word), "\(suggestion.title) repeats a practice")
            }
            // Its goal is a goal: marking it marks no practice.
            var document = MyDayDocument()
            document.tasks = [GoalSuggestions.goal(from: suggestion)]
            XCTAssertTrue(document.practiceMarks.isEmpty)
            XCTAssertTrue(document.ownPractices.isEmpty)
        }
    }

    // MARK: - The file

    func testAnOlderFileWithoutTheNewFieldsStillOpens() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        // Written before Your Goals: no task has either new field.
        let older = Data(#"""
        {"version":1,
         "tasks":[{"id":"6F1C1C55-2C85-4B4E-9C8C-2B1B8E5B3D11","title":"Walk","startDay":"2026-12-01T00:00:00Z",
                   "repeatRule":"daily","completedDays":["2026-12-02"],"createdAt":"2026-12-01T08:00:00Z"}],
         "practiceMarks":{"2026-12-07":["tilawat"]}}
        """#.utf8)
        let opened = try decoder.decode(MyDayDocument.self, from: older)
        let walk = try XCTUnwrap(opened.tasks.first)
        XCTAssertEqual(opened.tasks.count, 1)
        XCTAssertEqual(walk.title, "Walk")
        XCTAssertEqual(walk.repeatRule, .daily)
        XCTAssertEqual(walk.completedDays, ["2026-12-02"])
        XCTAssertNil(walk.suggestion)
        XCTAssertTrue(walk.handClearedDays.isEmpty)
        XCTAssertNil(GoalSuggestions.passage(of: walk))
        XCTAssertEqual(GoalSuggestions.shownTitle(of: walk), "Walk")
        XCTAssertEqual(opened.practiceMarks["2026-12-07"], ["tilawat"])

        // A damaged new field costs only itself.
        let damaged = Data(#"{"tasks":[{"title":"Walk","startDay":"2026-12-09T00:00:00Z","suggestion":42,"handClearedDays":"x"}]}"#.utf8)
        let kept = try decoder.decode(MyDayDocument.self, from: damaged)
        XCTAssertEqual(kept.tasks.map(\.title), ["Walk"])
        XCTAssertNil(kept.tasks.first?.suggestion)
        XCTAssertEqual(kept.tasks.first?.handClearedDays, [])

        // Written and read back, the new fields are kept.
        var goal = GoalSuggestions.goal(from: try suggestion("al-mulk-before-sleeping"), now: december(9, hour: 15), calendar: utc)
        goal.completedDays = ["2026-12-09"]
        goal.handClearedDays = ["2026-12-10"]
        var document = MyDayDocument()
        document.tasks = [goal]
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let back = try decoder.decode(MyDayDocument.self, from: encoder.encode(document))
        XCTAssertEqual(back, document)
        XCTAssertEqual(back.tasks.first?.suggestion, "al-mulk-before-sleeping")
        XCTAssertEqual(back.tasks.first?.handClearedDays, ["2026-12-10"])
    }
}
