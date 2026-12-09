import Foundation
import XCTest
@testable import DarulIrfan

/// A title typed in full, with the marks it is written with, finds its item.
/// A word of the query with no letter or digit in it (a lone dash, bracket,
/// slash, colon, or the Urdu question mark or full stop) is left out of the
/// search, as on Android and the desktop app: the index holds no such word,
/// and as a term it made the whole search find nothing.
final class SearchQueryTermsTests: XCTestCase {

    private var database: AppDatabase!
    private var contentRepository: ContentRepository!
    private var mediaRepository: MediaRepository!
    private var service: SearchIndexService!

    override func setUp() async throws {
        database = try await AppDatabase.inMemory()
        contentRepository = ContentRepository(database: database)
        mediaRepository = MediaRepository(database: database)
        service = SearchIndexService(
            database: database,
            quranRepository: QuranRepository(database: database),
            contentRepository: contentRepository,
            mediaRepository: mediaRepository,
            eventsRepository: EventsRepository(database: database)
        )
    }

    override func tearDown() {
        service = nil
        mediaRepository = nil
        contentRepository = nil
        database = nil
    }

    /// The character with this code point.
    private static func character(_ point: UInt32) -> String {
        Unicode.Scalar(point).map { String(Character($0)) } ?? ""
    }

    /// Text made of these code points.
    private static func text(_ points: [UInt32]) -> String {
        points.map(character).joined()
    }

    private static let urduQuestionMark = SearchQueryTermsTests.character(0x061F)
    private static let urduFullStop = SearchQueryTermsTests.character(0x06D4)
    private static let emDash = SearchQueryTermsTests.character(0x2014)

    private static func words(of title: String) -> [String] {
        title.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
    }

    /// Whether a title has a word with no letter or digit in it.
    private static func hasLetterlessWord(_ title: String) -> Bool {
        words(of: title).contains { !SearchIndexService.hasLetterOrDigit($0) }
    }

    // MARK: - The query's words

    func testAWordWithNoLetterOrDigitIsLeftOut() {
        let marks = [
            "-", "(", ")", "/", ":", "&", "|", "...", Self.emDash, Self.urduQuestionMark, Self.urduFullStop,
            Self.character(0x060C), Self.text([0x2014, 0x2014])
        ]
        for mark in marks {
            XCTAssertEqual(
                SearchIndexService.searchTerms(from: "Islam \(mark) Love"), ["Islam", "Love"],
                "a lone \(mark.unicodeScalars.map { String($0.value, radix: 16) })"
            )
        }
        XCTAssertEqual(SearchIndexService.searchTerms(from: "- " + Self.urduQuestionMark), [])
        XCTAssertEqual(SearchIndexService.ftsMatchExpression(from: "- " + Self.emDash), "")
    }

    func testAWordWithALetterOrDigitStaysWithItsMarks() {
        XCTAssertEqual(SearchIndexService.searchTerms(from: "2:255 (1) Al-Murshid"), ["2:255", "(1)", "Al-Murshid"])
        // An Urdu word (kitab) and an Urdu digit, which the index holds as a
        // Western one.
        let kitab = Self.text([0x06A9, 0x062A, 0x0627, 0x0628])
        XCTAssertEqual(SearchIndexService.searchTerms(from: kitab + " " + Self.urduQuestionMark), [kitab])
        XCTAssertEqual(SearchIndexService.searchTerms(from: Self.character(0x06F5)), ["5"])
        XCTAssertTrue(SearchIndexService.hasLetterOrDigit(kitab + Self.urduQuestionMark))
        XCTAssertFalse(SearchIndexService.hasLetterOrDigit(Self.urduQuestionMark))
        XCTAssertFalse(SearchIndexService.hasLetterOrDigit(""))
    }

    // MARK: - Titles typed in full

    /// An Urdu talk whose title ends in the Urdu question mark, typed in
    /// full with the mark, is found.
    func testAnUrduTitleWithItsQuestionMarkFindsItsTalk() async throws {
        try XCTSkipIf(SeedBundle.manifest() == nil, "SeedData resources are not visible to this test host")
        let talk = try XCTUnwrap(
            SeedBundle.mediaItems().first { $0.language == "ur" && Self.words(of: $0.title).contains(Self.urduQuestionMark) },
            "no bundled Urdu talk has a title with the question mark standing alone"
        )
        try await mediaRepository.upsertItems([talk])
        try await service.reindex(domains: [.media])
        let found = try await service.search(talk.title, domains: [.media], limit: 20)
        XCTAssertTrue(found.contains { $0.itemID == talk.id }, talk.id)
    }

    /// An English article whose title has " - " in it, typed in full with the
    /// dash, is found.
    func testAnEnglishTitleWithItsDashFindsItsArticle() async throws {
        try XCTSkipIf(SeedBundle.manifest() == nil, "SeedData resources are not visible to this test host")
        let item = try XCTUnwrap(
            SeedBundle.libraryItems().first { $0.language == "en" && Self.words(of: $0.title).contains("-") },
            "no bundled English library item has a title with a dash standing alone"
        )
        try await contentRepository.upsertItems([item])
        try await service.reindex(domains: [.library])
        let found = try await service.search(item.title, domains: [.library], limit: 20)
        XCTAssertTrue(found.contains { $0.itemID == item.id }, item.id)
    }

    /// Every bundled talk and library item whose title has such a word is
    /// among the matches of its full title. The search is asked here for
    /// every match, so this says nothing of where the title ranks or whether
    /// the Search screen, with its limit a section, shows it:
    /// `testEveryStoredTitleTypedInFullIsWithinTheScreensLimit` checks that.
    func testEveryBundledTitleWithMarksIsFoundByItsFullTitle() async throws {
        try XCTSkipIf(SeedBundle.manifest() == nil, "SeedData resources are not visible to this test host")
        let talks = SeedBundle.mediaItems()
        let items = SeedBundle.libraryItems()
        try await mediaRepository.upsertItems(talks)
        try await contentRepository.upsertItems(items)
        try await service.reindex(domains: [.media, .library])
        let everyMatch = talks.count + items.count
        var checked = 0
        for talk in talks where Self.hasLetterlessWord(talk.title) {
            let found = try await service.search(talk.title, domains: [.media], limit: everyMatch)
            XCTAssertTrue(found.contains { $0.itemID == talk.id }, talk.id)
            checked += 1
        }
        for item in items where Self.hasLetterlessWord(item.title) {
            let found = try await service.search(item.title, domains: [.library], limit: everyMatch)
            XCTAssertTrue(found.contains { $0.itemID == item.id }, item.id)
            checked += 1
        }
        XCTAssertGreaterThan(checked, 0)
    }

    // MARK: - A title typed in full comes first

    /// A title's key is its runs of letters and digits, folded, in lower case
    /// and without accents, joined by one space: the same for a title and
    /// for that title typed in full in any case, with or without its marks.
    func testATitleKeyIsItsLettersAndDigitsInLowerCase() {
        XCTAssertEqual(SearchIndexService.titleKey(of: "Islam  -  Love (1)"), "islam love 1")
        XCTAssertEqual(
            SearchIndexService.titleKey(of: "Islam \(Self.emDash) Love \(Self.urduQuestionMark)"),
            SearchIndexService.titleKey(of: "Islam Love")
        )
        XCTAssertEqual(SearchIndexService.titleKey(of: "- " + Self.urduFullStop), "")
        let title = "Al-Example TV Program (Episode - 1)"
        for typed in [
            "al-example tv program (episode - 1)", "Al-example tv program (episode - 1)",
            "Al-Example TV Program Episode 1", "Al Example TV Program (Episode - 1)", "AL EXAMPLE TV PROGRAM EPISODE 1",
        ] {
            XCTAssertEqual(SearchIndexService.titleKey(of: typed), SearchIndexService.titleKey(of: title), typed)
        }
        XCTAssertNotEqual(SearchIndexService.titleKey(of: "Al-Example TV Program (Episode - 10)"), SearchIndexService.titleKey(of: title))
        // A phone keyboard's curly apostrophe and the straight one; an accent.
        XCTAssertEqual(SearchIndexService.titleKey(of: "Qur" + Self.character(0x2019) + "an"), SearchIndexService.titleKey(of: "Qur'an"))
        XCTAssertEqual(SearchIndexService.titleKey(of: "Caf" + Self.character(0x00E9)), "cafe")
    }

    /// In a section the results titled as typed come first, and the rest
    /// after them in the order they came.
    func testResultsTitledAsTypedComeFirst() {
        func result(_ id: String, _ title: String) -> SearchResult {
            SearchResult(domain: .media, itemID: id, title: title, snippet: nil, language: "en")
        }
        let results = [
            result("a", "Episode - 10"), result("b", "Episode - 11"), result("c", "Episode - 1"), result("d", "Episode 1"),
        ]
        XCTAssertEqual(
            SearchIndexService.typedTitlesFirst(results, terms: SearchIndexService.searchTerms(from: "Episode - 1")).map(\.itemID),
            ["c", "d", "a", "b"]
        )
        XCTAssertEqual(
            SearchIndexService.typedTitlesFirst(results, terms: SearchIndexService.searchTerms(from: "episode (1)")).map(\.itemID),
            ["c", "d", "a", "b"]
        )
        XCTAssertEqual(
            SearchIndexService.typedTitlesFirst(results, terms: SearchIndexService.searchTerms(from: "Episode")).map(\.itemID),
            ["a", "b", "c", "d"]
        )
    }

    /// Every title the search holds, typed in full, is on the Search screen:
    /// as it is written, in lower case, and with every mark typed as a space
    /// (`typings(of:)`). In each section searched by title (the Qur'an's ayat,
    /// the library, the lectures and the programmes) the first result is
    /// titled as typed, and an item with that very title is within the
    /// screen's limit a section (`SearchViewModel.resultLimit`). The titles
    /// are read back from the index as it holds them. The hadith are found by
    /// their text, not by the title their results are given, so they are not
    /// among these sections.
    func testEveryStoredTitleTypedInFullIsWithinTheScreensLimit() async throws {
        try XCTSkipIf(SeedBundle.manifest() == nil, "SeedData resources are not visible to this test host")
        let quran = QuranRepository(database: database)
        try await quran.upsertSurahs(SeedBundle.quranSurahs())
        try await quran.upsertAyahs(SeedBundle.quranAyahs())
        try await quran.upsertEditions(SeedBundle.quranEditions())
        try await quran.upsertTranslations(SeedBundle.quranTranslations())
        try await contentRepository.upsertItems(SeedBundle.libraryItems())
        try await mediaRepository.upsertItems(SeedBundle.mediaItems())
        try await EventsRepository(database: database).upsertEvents(SeedBundle.events())
        let sections: [SearchDomain] = [.quran, .library, .media, .events]
        try await service.reindex(domains: sections)
        let limit = SearchViewModel.resultLimit
        for domain in sections {
            let stored = try await database.connection.query(
                "SELECT DISTINCT display_title FROM search_fts WHERE domain = ?", [.text(domain.rawValue)]
            ).compactMap { $0.text("display_title") }
            XCTAssertFalse(stored.isEmpty, domain.rawValue)
            for title in stored {
                for typed in Self.typings(of: title) {
                    let label = "\(domain.rawValue): \(typed)"
                    let shown = try await service.search(typed, domains: [domain], limit: limit).prefix(limit)
                    XCTAssertEqual(
                        shown.first.map { SearchIndexService.titleKey(of: $0.title) },
                        SearchIndexService.titleKey(of: title),
                        label
                    )
                    XCTAssertTrue(shown.contains { $0.title == title }, label)
                }
            }
        }
    }

    /// A title as it is written, in lower case, and with every character that
    /// is not a letter, a digit or a mark typed as a space: ways a person
    /// types it in full.
    private static func typings(of title: String) -> [String] {
        var spaced = String.UnicodeScalarView()
        for scalar in title.unicodeScalars {
            let mark: Bool
            switch scalar.properties.generalCategory {
            case .nonspacingMark, .spacingMark, .enclosingMark: mark = true
            default: mark = false
            }
            spaced.append(SearchIndexService.isLetterOrDigit(scalar) || mark ? scalar : " ")
        }
        var seen = Set<String>()
        return [title, title.lowercased(), String(spaced)].filter { seen.insert($0).inserted }
    }

    /// Every work's Urdu name as the lists show it (with its volume's
    /// number), typed in full, finds the work within the screen's limit.
    func testEveryWorksUrduNameTypedInFullFindsIt() async throws {
        try XCTSkipIf(SeedBundle.manifest() == nil, "SeedData resources are not visible to this test host")
        let items = SeedBundle.libraryItems()
        try await contentRepository.upsertItems(items)
        try await service.reindex(domains: [.library])
        let indexed = Set(try await database.connection.query(
            "SELECT item_id FROM search_fts WHERE domain = ?", [.text(SearchDomain.library.rawValue)]
        ).compactMap { $0.text("item_id") })
        let limit = SearchViewModel.resultLimit
        var checked = 0
        for item in items where indexed.contains(item.id) {
            guard let urdu = item.urduTitle else { continue }
            let shown = try await service.search(urdu, domains: [.library], limit: limit).prefix(limit)
            XCTAssertTrue(shown.contains { $0.itemID == item.id }, "\(item.id): \(urdu)")
            checked += 1
        }
        XCTAssertGreaterThan(checked, 0)
    }

    /// The first episodes of the catalogue's largest series of numbered
    /// talks, typed in full, come first among the lectures. Typed in full, a
    /// title of the series matches every episode whose number begins with
    /// its own, all ranked alike, and the first episode came last of them.
    func testTheFirstEpisodesOfTheLargestSeriesComeFirst() async throws {
        try XCTSkipIf(SeedBundle.manifest() == nil, "SeedData resources are not visible to this test host")
        let talks = SeedBundle.mediaItems()
        try await mediaRepository.upsertItems(talks)
        try await service.reindex(domains: [.media])
        let series = Self.largestNumberedSeries(talks)
        XCTAssertGreaterThan(series.count, SearchViewModel.resultLimit)
        for number in [1, 2] {
            let talk = try XCTUnwrap(series[number], "episode \(number)")
            let found = try await service.search(talk.title, domains: [.media], limit: SearchViewModel.resultLimit)
            XCTAssertEqual(found.first?.title, talk.title)
        }
    }

    /// The talks of the largest series of titles alike but for the number
    /// they end with, by that number.
    private static func largestNumberedSeries(_ talks: [MediaItem]) -> [Int: MediaItem] {
        var series: [String: [Int: MediaItem]] = [:]
        for talk in talks {
            var words = SearchIndexService.titleKey(of: talk.title).components(separatedBy: " ")
            guard let last = words.popLast(), !last.contains(where: \.isLetter),
                  let number = Int(String(last.filter { $0.isASCII && $0.isNumber })) else { continue }
            series[words.joined(separator: " "), default: [:]][number] = talk
        }
        return series.values.max { $0.count < $1.count } ?? [:]
    }
}
