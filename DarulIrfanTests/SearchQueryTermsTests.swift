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
    /// found by its full title, among all the others. The search returns
    /// every match here: each word is a prefix, so a title can match many
    /// rows ("Al-Murshid TV Program (Episode - 1)" matches the 106 episodes
    /// whose number begins with 1), and where it ranks among them is not
    /// what this checks.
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
}
