import Foundation
import XCTest
@testable import DarulIrfan

/// The pools the Markaz keeps on the platform (`GET /v1/content/pools`): an
/// answer read leniently, the last whole answer kept as one file beside the
/// copy the build bundles, which of the two is in use, the revision the feed
/// is asked from, and the day's item.
///
/// No network is touched: the feed is `PoolsFeedStub`, which answers by the
/// revision asked from. A revision it has no answer for is a failed request.
/// The held copy is a file in a folder of the test's own.
final class ContentPoolsTests: XCTestCase {

    private var folder: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("content-pools-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        if let folder {
            try? FileManager.default.removeItem(at: folder)
        }
        folder = nil
        try super.tearDownWithError()
    }

    // MARK: - Reading an answer

    /// The answer exactly as the platform writes it: an ayah and a narration
    /// as references, a saying with its words, in the pool's order.
    func testAnAnswerReadsAsThePlatformWritesIt() throws {
        let json = #"""
        { "revision": 487301,
          "pools": [
            { "id": "zikr", "title": "Zikr", "titleUrdu": "ذکر",
              "items": [
                { "id": "pi-0123456789abcdef", "kind": "ayah", "surah": 13, "from": 28, "to": 28 },
                { "id": "pi-0123456789abcdee", "kind": "hadith", "ref": "muslim|6847|6848" },
                { "id": "pi-0123456789abcded", "kind": "saying", "urdu": "قول", "english": "A saying",
                  "attributionUrdu": "حوالہ", "attributionEnglish": "Where it was said", "link": "https://example.org/a" }
              ] } ] }
        """#
        let document = try whole(json)
        XCTAssertEqual(document.revision, 487_301)
        XCTAssertEqual(document.pools.map(\.id), ["zikr"])
        let pool = try XCTUnwrap(document.pool("zikr"))
        XCTAssertEqual(pool.title, "Zikr")
        XCTAssertEqual(pool.titleUrdu, "ذکر")
        XCTAssertEqual(pool.items, [
            ContentPoolItem(id: "pi-0123456789abcdef", content: .ayah(surah: 13, from: 28, to: 28)),
            ContentPoolItem(id: "pi-0123456789abcdee", content: .hadith(ref: "muslim|6847|6848")),
            ContentPoolItem(id: "pi-0123456789abcded", content: .saying(ContentPoolSaying(
                urdu: "قول", english: "A saying",
                attributionUrdu: "حوالہ", attributionEnglish: "Where it was said", link: "https://example.org/a"
            ))),
        ])
        XCTAssertEqual(pool.items.map(\.kind), [.ayah, .hadith, .saying])
        XCTAssertEqual(pool.items(of: .hadith).map(\.id), ["pi-0123456789abcdee"])
        XCTAssertNil(document.pool("other"))
    }

    /// `urdu`, `english`, the attributions and `link` are each absent when
    /// empty: a saying in one language reads with the other absent.
    func testASayingReadsWithWhatItHas() throws {
        let document = try whole(#"""
        {"revision": 3, "pools": [{"id": "zikr", "title": "Zikr", "items": [
            {"id": "a", "kind": "saying", "english": "Only in English"},
            {"id": "b", "kind": "saying", "urdu": "صرف اردو", "attributionUrdu": "حوالہ"}
        ]}]}
        """#)
        let pool = try XCTUnwrap(document.pool("zikr"))
        XCTAssertNil(pool.titleUrdu)
        XCTAssertEqual(pool.items, [
            ContentPoolItem(id: "a", content: .saying(ContentPoolSaying(english: "Only in English"))),
            ContentPoolItem(id: "b", content: .saying(ContentPoolSaying(urdu: "صرف اردو", attributionUrdu: "حوالہ"))),
        ])
    }

    /// An item of a kind this build does not know is skipped, so a later
    /// kind does not break an earlier app; the items around it stand.
    func testAnItemOfAnUnknownKindIsSkipped() throws {
        let document = try whole(#"""
        {"revision": 9, "pools": [{"id": "zikr", "title": "Zikr", "items": [
            {"id": "a", "kind": "ayah", "surah": 2, "from": 152, "to": 152},
            {"id": "b", "kind": "dua", "ref": "rabbana-1"},
            {"id": "c", "kind": "hadith", "ref": "bukhari|6407|6431"},
            {"id": "d", "ref": "no kind at all"}
        ]}]}
        """#)
        XCTAssertEqual(document.pool("zikr")?.items.map(\.id), ["a", "c"])
    }

    /// A bad item is dropped by itself; the rest of its pool stands. An ayah
    /// needs 1 <= surah <= 114 and 1 <= from <= to <= from + 9; a narration
    /// its `ref`; a saying `urdu` or `english`.
    func testABadItemIsDroppedByItself() throws {
        let document = try whole(#"""
        {"revision": 9, "pools": [{"id": "zikr", "title": "Zikr", "items": [
            {"id": "surah-0", "kind": "ayah", "surah": 0, "from": 1, "to": 1},
            {"id": "surah-115", "kind": "ayah", "surah": 115, "from": 1, "to": 1},
            {"id": "from-0", "kind": "ayah", "surah": 2, "from": 0, "to": 1},
            {"id": "reversed", "kind": "ayah", "surah": 2, "from": 5, "to": 4},
            {"id": "eleven", "kind": "ayah", "surah": 2, "from": 1, "to": 11},
            {"id": "no-to", "kind": "ayah", "surah": 2, "from": 1},
            {"id": "half", "kind": "ayah", "surah": 2, "from": 1.5, "to": 2},
            {"id": "words", "kind": "ayah", "surah": "2", "from": "1", "to": "1"},
            {"id": "no-ref", "kind": "hadith"},
            {"id": "blank-ref", "kind": "hadith", "ref": "   "},
            {"id": "no-words", "kind": "saying", "attributionEnglish": "Somewhere", "link": "https://example.org"},
            {"id": "blank-words", "kind": "saying", "urdu": "", "english": "  "},
            "not an item",
            42,
            {"id": "ten", "kind": "ayah", "surah": 2, "from": 1, "to": 10},
            {"id": "last", "kind": "ayah", "surah": 114, "from": 1, "to": 6},
            {"id": "narration", "kind": "hadith", "ref": "muslim|6847|6848"},
            {"id": "saying", "kind": "saying", "urdu": "قول"}
        ]}]}
        """#)
        XCTAssertEqual(document.pool("zikr")?.items.map(\.id), ["ten", "last", "narration", "saying"])
    }

    /// A pool that cannot be read is dropped by itself; a pool without items
    /// is an empty pool.
    func testAPoolThatCannotBeReadIsDroppedByItself() throws {
        let document = try whole(#"""
        {"revision": 9, "pools": [
            {"title": "No id"},
            "not a pool",
            {"id": "empty", "title": "Empty"},
            {"id": "zikr", "title": "Zikr", "items": [{"id": "a", "kind": "hadith", "ref": "muslim|1|1"}]}
        ]}
        """#)
        XCTAssertEqual(document.pools.map(\.id), ["empty", "zikr"])
        XCTAssertEqual(document.pool("empty")?.items, [])
        XCTAssertEqual(document.pool("zikr")?.items.count, 1)
    }

    /// An answer is taken only when it parses and its revision is a whole
    /// number above 0.
    func testAnAnswerIsTakenOnlyWithAWholeRevisionAboveZero() {
        XCTAssertNotNil(ContentPoolsAnswer.read(Data(#"{"revision": 1, "pools": []}"#.utf8)))
        for json in [
            #"{"revision": 0, "pools": []}"#,
            #"{"revision": -4, "pools": []}"#,
            #"{"revision": 12.5, "pools": []}"#,
            #"{"revision": "12", "pools": []}"#,
            #"{"pools": []}"#,
            #"{"revision": 12}"#,
            #"{"revision": 12, "pools": "none"}"#,
            #"[1, 2, 3]"#,
            #"{"revision": 12, "pools": ["#,
            "",
        ] {
            XCTAssertNil(ContentPoolsAnswer.read(Data(json.utf8)), json)
        }
    }

    /// When `since` equals the platform's revision the answer says so and
    /// carries no pools.
    func testAnUnchangedAnswerIsReadAsUnchanged() {
        XCTAssertEqual(ContentPoolsAnswer.read(Data(#"{"revision": 487301, "unchanged": true}"#.utf8)), .unchanged)
        XCTAssertEqual(
            ContentPoolsAnswer.read(Data(#"{"revision": 5, "unchanged": false, "pools": []}"#.utf8)),
            .whole(ContentPoolsDocument(revision: 5, pools: []))
        )
    }

    func testTheFeedIsAskedAtThePlatformsAddress() throws {
        let base = try XCTUnwrap(URL(string: "https://example.org"))
        XCTAssertEqual(
            ContentPoolsFeed.address(since: 0, baseURL: base)?.absoluteString,
            "https://example.org/v1/content/pools?since=0"
        )
        XCTAssertEqual(
            ContentPoolsFeed.address(since: 487_301, baseURL: base)?.absoluteString,
            "https://example.org/v1/content/pools?since=487301"
        )
    }

    // MARK: - The copy in use

    /// The held copy when there is one and its revision is not lower than
    /// the bundled copy's; otherwise the bundled one.
    func testTheCopyInUseIsTheHeldOneUnlessTheBundledIsNewer() {
        let bundled = ContentPoolsDocument(revision: 10, pools: [pool("bundled")])
        let older = ContentPoolsDocument(revision: 9, pools: [pool("held")])
        let same = ContentPoolsDocument(revision: 10, pools: [pool("held")])
        let newer = ContentPoolsDocument(revision: 11, pools: [pool("held")])

        XCTAssertEqual(ContentPoolsStore.inUse(held: nil, bundled: bundled), bundled)
        XCTAssertEqual(ContentPoolsStore.inUse(held: older, bundled: bundled), bundled)
        XCTAssertEqual(ContentPoolsStore.inUse(held: same, bundled: bundled), same)
        XCTAssertEqual(ContentPoolsStore.inUse(held: newer, bundled: bundled), newer)
        XCTAssertEqual(ContentPoolsStore.inUse(held: nil, bundled: .empty), .empty)
        XCTAssertEqual(ContentPoolsStore.inUse(held: older, bundled: .empty), older)
    }

    /// A build without the bundled file is a build with an empty one, and
    /// so is a bundled file that cannot be read.
    func testAMissingBundledFileIsAnEmptyOne() {
        let none = makeStore(bundled: nil)
        XCTAssertEqual(none.bundledDocument(), .empty)
        XCTAssertNil(none.heldDocument())
        XCTAssertEqual(none.inUse(), .empty)
        XCTAssertEqual(none.inUse().revision, 0)

        let damaged = makeStore(bundled: "{ not json")
        XCTAssertEqual(damaged.bundledDocument(), .empty)
        XCTAssertEqual(damaged.inUse(), .empty)
    }

    /// The last whole answer is kept as it came, and read back whole.
    func testAKeptAnswerIsTheHeldCopy() throws {
        let store = makeStore(bundled: answer(revision: 4, pool: "bundled"))
        XCTAssertEqual(store.inUse().pools.map(\.id), ["bundled"])

        let kept = Data(answer(revision: 6, pool: "held").utf8)
        try store.keep(kept)
        XCTAssertEqual(try Data(contentsOf: store.fileURL), kept)
        XCTAssertEqual(store.heldDocument()?.revision, 6)
        XCTAssertEqual(store.inUse().pools.map(\.id), ["held"])

        // A second store over the same file: what was kept outlasts the one
        // that kept it.
        XCTAssertEqual(makeStore(bundled: nil).inUse().revision, 6)
    }

    // MARK: - Asking

    /// The feed is asked from the revision of the copy in use: 0 with none,
    /// then the revision of the answer kept.
    func testTheFeedIsAskedFromTheRevisionInUse() async {
        let store = makeStore(bundled: nil)
        let feed = PoolsFeedStub()
        let service = makeService(store: store, feed: feed)

        await feed.answer(0, with: answer(revision: 7, pool: "zikr"))
        let first = await service.check()
        XCTAssertEqual(first, .kept)
        XCTAssertEqual(store.inUse().revision, 7)

        await feed.answer(7, with: #"{"revision": 7, "unchanged": true}"#)
        let second = await service.check()
        XCTAssertEqual(second, .unchanged)
        let asked = await feed.questions
        XCTAssertEqual(asked, [0, 7])
        XCTAssertEqual(store.inUse().pools.map(\.id), ["zikr"], "Unchanged keeps what is held")
    }

    /// With a bundled copy and nothing held, the bundled revision is the one
    /// in use; a held copy that is older than the bundled one is not.
    func testTheBundledRevisionIsAskedFromWhileItIsTheCopyInUse() async throws {
        let store = makeStore(bundled: answer(revision: 20, pool: "bundled"))
        let feed = PoolsFeedStub()
        let service = makeService(store: store, feed: feed)

        _ = await service.check()
        var asked = await feed.questions
        XCTAssertEqual(asked, [20])

        try store.keep(Data(answer(revision: 12, pool: "held").utf8))
        _ = await service.check()
        asked = await feed.questions
        XCTAssertEqual(asked, [20, 20], "The held copy is older than the bundled one: the bundled one is in use")
    }

    /// A failed request, an answer that does not parse and one without a
    /// revision above 0 all keep what is held.
    func testAFailureKeepsWhatIsHeld() async throws {
        let store = makeStore(bundled: nil)
        try store.keep(Data(answer(revision: 5, pool: "held").utf8))
        let feed = PoolsFeedStub()
        let service = makeService(store: store, feed: feed)

        let unanswered = await service.check()
        XCTAssertEqual(unanswered, .failed)

        await feed.answer(5, with: "<html>Bad gateway</html>")
        let unreadable = await service.check()
        XCTAssertEqual(unreadable, .failed)

        await feed.answer(5, with: #"{"revision": 0, "pools": []}"#)
        let noRevision = await service.check()
        XCTAssertEqual(noRevision, .failed)

        XCTAssertEqual(store.heldDocument()?.revision, 5)
        XCTAssertEqual(store.inUse().pools.map(\.id), ["held"])
        let asked = await feed.questions
        XCTAssertEqual(asked, [5, 5, 5], "Each check asks again from the revision held")
    }

    /// A whole answer replaces the held copy even when its revision is lower
    /// (the platform's records were restored); the next check asks from it.
    func testAWholeAnswerWithALowerRevisionReplacesTheHeldCopy() async throws {
        let store = makeStore(bundled: nil)
        try store.keep(Data(answer(revision: 50, pool: "before").utf8))
        let feed = PoolsFeedStub()
        let service = makeService(store: store, feed: feed)

        await feed.answer(50, with: answer(revision: 30, pool: "restored"))
        let outcome = await service.check()
        XCTAssertEqual(outcome, .kept)
        XCTAssertEqual(store.heldDocument()?.revision, 30)
        XCTAssertEqual(store.inUse().pools.map(\.id), ["restored"])

        await feed.answer(30, with: #"{"revision": 30, "unchanged": true}"#)
        _ = await service.check()
        let asked = await feed.questions
        XCTAssertEqual(asked, [50, 30])
    }

    /// What shows a pool is told of the copy in use after a whole answer was
    /// kept, and not otherwise.
    func testWhatShowsAPoolIsToldWhenAnAnswerIsKept() async {
        let store = makeStore(bundled: nil)
        let feed = PoolsFeedStub()
        let told = Told()
        let service = ContentPoolsService(
            store: store,
            fetch: { since in await feed.data(since: since) },
            changed: { document in await told.add(document) }
        )

        _ = await service.check()
        var revisions = await told.revisions
        XCTAssertEqual(revisions, [], "A failed request tells nothing")

        await feed.answer(0, with: answer(revision: 8, pool: "zikr"))
        _ = await service.check()
        revisions = await told.revisions
        XCTAssertEqual(revisions, [8])

        await feed.answer(8, with: #"{"revision": 8, "unchanged": true}"#)
        _ = await service.check()
        revisions = await told.revisions
        XCTAssertEqual(revisions, [8], "Unchanged tells nothing")
    }

    /// The copy the screens read follows the copy in use.
    @MainActor
    func testTheLibraryHoldsTheCopyInUse() throws {
        let store = makeStore(bundled: answer(revision: 4, pool: "bundled"))
        let library = ContentPoolsLibrary(store: store)
        XCTAssertEqual(library.document.pools.map(\.id), ["bundled"])

        try store.keep(Data(answer(revision: 6, pool: "held").utf8))
        library.use(store.inUse())
        XCTAssertEqual(library.document.revision, 6)
        XCTAssertEqual(library.document.pools.map(\.id), ["held"])
    }

    // MARK: - The day's item

    /// N is the number of whole days from 2026-01-01 to the phone's own
    /// calendar date.
    func testTheDayIsCountedFromTheFirstOfJanuary2026() {
        let karachi = TestDates.karachi
        XCTAssertEqual(ContentPoolDay.number(for: TestDates.make(year: 2026, month: 1, day: 1, timeZone: karachi), timeZone: karachi), 0)
        XCTAssertEqual(ContentPoolDay.number(for: TestDates.make(year: 2026, month: 1, day: 2, timeZone: karachi), timeZone: karachi), 1)
        XCTAssertEqual(ContentPoolDay.number(for: TestDates.make(year: 2026, month: 12, day: 5, timeZone: karachi), timeZone: karachi), 338)
        XCTAssertEqual(ContentPoolDay.number(for: TestDates.make(year: 2027, month: 1, day: 1, timeZone: karachi), timeZone: karachi), 365)
        XCTAssertEqual(ContentPoolDay.number(for: TestDates.make(year: 2025, month: 12, day: 31, timeZone: karachi), timeZone: karachi), -1)
    }

    /// The date is the one where the phone is: the same instant is one day
    /// in New York and the next in Karachi, and the day changes at local
    /// midnight, not with the clock elsewhere.
    func testTheDayIsThePhonesOwnCalendarDate() {
        let instant = TestDates.make(year: 2026, month: 12, day: 4, hour: 23, minute: 30, timeZone: TestDates.newYork)
        XCTAssertEqual(ContentPoolDay.number(for: instant, timeZone: TestDates.newYork), 337)
        XCTAssertEqual(ContentPoolDay.number(for: instant, timeZone: TestDates.karachi), 338)

        let beforeMidnight = TestDates.make(year: 2026, month: 12, day: 4, hour: 23, minute: 59, second: 59, timeZone: TestDates.newYork)
        let afterMidnight = TestDates.make(year: 2026, month: 12, day: 5, hour: 0, minute: 0, second: 1, timeZone: TestDates.newYork)
        XCTAssertEqual(ContentPoolDay.number(for: beforeMidnight, timeZone: TestDates.newYork), 337)
        XCTAssertEqual(ContentPoolDay.number(for: afterMidnight, timeZone: TestDates.newYork), 338)
    }

    /// The count is on the calendar date, not on the clock: a day of 23 or
    /// 25 hours is one day like any other.
    func testADayOfTwentyThreeOrTwentyFiveHoursIsOneDay() {
        let newYork = TestDates.newYork
        // 8 March 2026 has 23 hours in New York, 1 November 2026 has 25.
        let days: [(month: Int, day: Int, number: Int)] = [
            (3, 7, 65), (3, 8, 66), (3, 9, 67),
            (10, 31, 303), (11, 1, 304), (11, 2, 305),
        ]
        for entry in days {
            let early = TestDates.make(year: 2026, month: entry.month, day: entry.day, hour: 0, minute: 30, timeZone: newYork)
            let late = TestDates.make(year: 2026, month: entry.month, day: entry.day, hour: 23, minute: 30, timeZone: newYork)
            XCTAssertEqual(ContentPoolDay.number(for: early, timeZone: newYork), entry.number, "\(entry.month)/\(entry.day) early")
            XCTAssertEqual(ContentPoolDay.number(for: late, timeZone: newYork), entry.number, "\(entry.month)/\(entry.day) late")
        }
    }

    /// The day's item is tried from `N mod count`, going forward and
    /// wrapping.
    func testTheDaysOrderStartsAtTheDaysItemAndWraps() {
        let items = ["a", "b", "c", "d", "e"]
        XCTAssertEqual(ContentPoolDay.order(items, day: 0), ["a", "b", "c", "d", "e"])
        XCTAssertEqual(ContentPoolDay.order(items, day: 7), ["c", "d", "e", "a", "b"])
        XCTAssertEqual(ContentPoolDay.order(items, day: 338), ["d", "e", "a", "b", "c"])
        XCTAssertEqual(ContentPoolDay.order(items, day: 4), ["e", "a", "b", "c", "d"])
        XCTAssertEqual(ContentPoolDay.order(items, day: -1), ["e", "a", "b", "c", "d"])
        XCTAssertEqual(ContentPoolDay.order([String](), day: 3), [])
        XCTAssertEqual(ContentPoolDay.start(count: 43, day: 338), 37)
        XCTAssertEqual(ContentPoolDay.start(count: 0, day: 338), 0)
    }

    /// The first item, from the day's own, that can be shown to this reader
    /// is the day's item; nil when none can.
    func testTheDaysItemIsTheFirstThatCanBeShown() {
        let items = ["a", "b", "c", "d", "e"]
        let all = ContentPoolDay.item(of: items, day: 7) { $0.uppercased() }
        XCTAssertEqual(all, "C")

        // "c", "d" and "e" cannot be shown: it goes on, wrapping, to "a".
        let wrapped = ContentPoolDay.item(of: items, day: 7) { item -> String? in
            ["a", "b"].contains(item) ? item.uppercased() : nil
        }
        XCTAssertEqual(wrapped, "A")

        let none = ContentPoolDay.item(of: items, day: 7) { _ -> String? in nil }
        XCTAssertNil(none)
        let empty = ContentPoolDay.item(of: [String](), day: 7) { $0 }
        XCTAssertNil(empty)
    }

    // MARK: - Helpers

    /// A whole answer read from `json`; the test fails when it is not one.
    private func whole(_ json: String, file: StaticString = #filePath, line: UInt = #line) throws -> ContentPoolsDocument {
        let answer = try XCTUnwrap(ContentPoolsAnswer.read(Data(json.utf8)), file: file, line: line)
        guard case .whole(let document) = answer else {
            XCTFail("Not a whole answer", file: file, line: line)
            return .empty
        }
        return document
    }

    private func pool(_ id: String) -> ContentPool {
        ContentPool(id: id, title: id, items: [ContentPoolItem(id: "pi-\(id)", content: .hadith(ref: "muslim|1|1"))])
    }

    /// An answer of the feed with one pool of one item.
    private func answer(revision: Int, pool id: String) -> String {
        #"{"revision": \#(revision), "pools": [{"id": "\#(id)", "title": "\#(id)", "items": [{"id": "pi-1", "kind": "hadith", "ref": "muslim|1|1"}]}]}"#
    }

    private func makeStore(bundled: String?) -> ContentPoolsStore {
        let data = bundled.map { Data($0.utf8) }
        return ContentPoolsStore(fileURL: folder.appendingPathComponent("pools.json"), bundled: { data })
    }

    private func makeService(store: ContentPoolsStore, feed: PoolsFeedStub) -> ContentPoolsService {
        ContentPoolsService(store: store, fetch: { since in await feed.data(since: since) })
    }
}

// MARK: - Doubles

/// Stands in for the platform's feed. It answers by the revision asked from
/// and remembers every question; one it has no answer for is a request that
/// failed.
private actor PoolsFeedStub {
    private var answers: [Int: Data] = [:]
    private(set) var questions: [Int] = []

    func answer(_ since: Int, with json: String) {
        answers[since] = Data(json.utf8)
    }

    func data(since: Int) -> Data? {
        questions.append(since)
        return answers[since]
    }
}

/// Remembers the copies a check told of.
private actor Told {
    private(set) var revisions: [Int] = []

    func add(_ document: ContentPoolsDocument) {
        revisions.append(document.revision)
    }
}
