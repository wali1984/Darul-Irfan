import Foundation
import XCTest
@testable import DarulIrfan

/// The articles the Markaz publishes on the platform
/// (`GET /v1/content/articles`): an answer read leniently, the last whole
/// answer kept as one file, the revision the feed is asked from, what stands
/// under a title in a list, and where the articles stand among the official
/// updates.
///
/// No network is touched: the feed is `ArticlesFeedStub`, which answers by
/// the revision asked from. A revision it has no answer for is a failed
/// request. The held copy is a file in a folder of the test's own. The words
/// are plain sentences of the tests' own.
final class MarkazArticlesTests: XCTestCase {

    private var folder: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("markaz-articles-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        if let folder {
            try? FileManager.default.removeItem(at: folder)
        }
        folder = nil
        try super.tearDownWithError()
    }

    // MARK: - Reading an answer

    func testAnUnchangedAnswerIsRead() {
        let answer = MarkazArticlesAnswer.read(Data(#"{"revision": 7, "unchanged": true}"#.utf8))
        XCTAssertEqual(answer, .unchanged)
    }

    /// Before the first article is published the platform answers revision 0
    /// with an empty list: that is no list to keep.
    func testAnAnswerBeforeTheFirstArticleIsNothingYet() {
        let answer = MarkazArticlesAnswer.read(Data(#"{"revision": 0, "articles": []}"#.utf8))
        XCTAssertEqual(answer, .nothingYet)
    }

    func testAWholeArticleIsReadWithEveryField() throws {
        let json = #"""
        {"revision": 492810, "articles": [
          {"id": "ar-0123456789abcdef",
           "publishedAt": "2026-12-09T10:15:00Z",
           "updatedAt": "2026-12-11T08:02:41Z",
           "title": {"en": " An English title ", "ur": "Urdu title"},
           "excerpt": {"en": "A summary line."},
           "byline": {"en": "A writer", "ur": "Urdu writer"},
           "body": {
             "en": [{"kind": "heading", "text": "A heading"},
                    {"kind": "paragraph", "text": "A paragraph."},
                    {"kind": "quote", "text": "Line one\nLine two"}],
             "ur": [{"kind": "paragraph", "text": "Urdu paragraph."}]},
           "picture": {"url": "https://example.org/v1/content/pictures/0123456789abcdef0123456789abcdef.jpg",
                       "width": 1600, "height": 1067},
           "source": "https://example.org/an-article"}
        ]}
        """#
        guard case .whole(let document) = MarkazArticlesAnswer.read(Data(json.utf8)) else {
            return XCTFail("A whole answer is taken")
        }
        XCTAssertEqual(document.revision, 492_810)
        XCTAssertTrue(document.standsIn)
        let article = try XCTUnwrap(document.articles.first)
        XCTAssertEqual(document.articles.count, 1)
        XCTAssertEqual(article.id, "ar-0123456789abcdef")
        XCTAssertEqual(article.publishedAt, TestDates.make(year: 2026, month: 12, day: 9, hour: 10, minute: 15, timeZone: TestDates.utc))
        XCTAssertEqual(
            article.updatedAt,
            TestDates.make(year: 2026, month: 12, day: 11, hour: 8, minute: 2, second: 41, timeZone: TestDates.utc)
        )
        XCTAssertEqual(article.english, MarkazArticleText(
            title: "An English title",
            excerpt: "A summary line.",
            byline: "A writer",
            blocks: [
                MarkazArticleBlock(kind: .heading, text: "A heading"),
                MarkazArticleBlock(kind: .paragraph, text: "A paragraph."),
                MarkazArticleBlock(kind: .quote, text: "Line one\nLine two")
            ]
        ))
        XCTAssertEqual(article.urdu, MarkazArticleText(
            title: "Urdu title",
            excerpt: nil,
            byline: "Urdu writer",
            blocks: [MarkazArticleBlock(kind: .paragraph, text: "Urdu paragraph.")]
        ))
        let pictureURL = try XCTUnwrap(
            URL(string: "https://example.org/v1/content/pictures/0123456789abcdef0123456789abcdef.jpg")
        )
        XCTAssertEqual(article.picture, MarkazArticlePicture(url: pictureURL, width: 1600, height: 1067))
        XCTAssertEqual(article.source, URL(string: "https://example.org/an-article"))
    }

    func testAnAnswerThatCannotBeTakenIsNil() {
        XCTAssertNil(MarkazArticlesAnswer.read(Data("<html>Bad gateway</html>".utf8)))
        XCTAssertNil(MarkazArticlesAnswer.read(Data(#"{"articles": []}"#.utf8)), "No revision")
        XCTAssertNil(MarkazArticlesAnswer.read(Data(#"{"revision": 5}"#.utf8)), "No articles")
        XCTAssertNil(MarkazArticlesAnswer.read(Data(#"{"revision": -1, "articles": []}"#.utf8)))
        XCTAssertNil(MarkazArticlesAnswer.read(Data(#"{"revision": "5", "articles": []}"#.utf8)))
    }

    /// A list with nothing in it is still a whole answer once the revision
    /// is above 0: every article was taken out of the apps.
    func testAnEmptyListWithARevisionIsWhole() {
        let answer = MarkazArticlesAnswer.read(Data(#"{"revision": 12, "articles": []}"#.utf8))
        XCTAssertEqual(answer, .whole(MarkazArticlesDocument(revision: 12, articles: [])))
    }

    /// An article that lacks what an article needs is dropped by itself.
    func testAnArticleThatCannotBeReadIsDroppedAndTheRestStands() {
        let json = #"""
        {"revision": 3, "articles": [
          {"publishedAt": "2026-12-09T10:15:00Z", "title": {"en": "No id"},
           "body": {"en": [{"kind": "paragraph", "text": "Words."}]}},
          {"id": "ar-no-date", "title": {"en": "No date"},
           "body": {"en": [{"kind": "paragraph", "text": "Words."}]}},
          {"id": "ar-bad-date", "publishedAt": "the ninth", "title": {"en": "Bad date"},
           "body": {"en": [{"kind": "paragraph", "text": "Words."}]}},
          {"id": "ar-no-words", "publishedAt": "2026-12-09T10:15:00Z", "title": {"en": "A title alone"}},
          "not an article",
          {"id": "ar-good", "publishedAt": "2026-12-08T09:00:00Z", "title": {"en": "Good"},
           "body": {"en": [{"kind": "paragraph", "text": "Words."}]}, "later": {"field": true}}
        ]}
        """#
        XCTAssertEqual(articles(json).map(\.id), ["ar-good"])
    }

    /// A language is whole or absent: its title and its text, or neither.
    func testALanguageWithoutItsTitleOrItsTextIsNotThatLanguages() throws {
        let json = #"""
        {"revision": 3, "articles": [
          {"id": "ar-1", "publishedAt": "2026-12-09T10:15:00Z",
           "title": {"en": "English title", "ur": "Urdu title"},
           "excerpt": {"ur": "A line for a language that is not there"},
           "body": {"en": [{"kind": "paragraph", "text": "English words."}], "ur": []}},
          {"id": "ar-2", "publishedAt": "2026-12-08T10:15:00Z",
           "title": {"ur": "   "},
           "body": {"en": [{"kind": "paragraph", "text": "A text without its title."}],
                    "ur": [{"kind": "paragraph", "text": "Urdu words."}]}}
        ]}
        """#
        let read = articles(json)
        XCTAssertEqual(read.map(\.id), ["ar-1"], "The second has no whole language")
        let article = try XCTUnwrap(read.first)
        XCTAssertNotNil(article.english)
        XCTAssertNil(article.urdu)
        XCTAssertNotNil(article.text(urdu: false))
        XCTAssertNil(article.text(urdu: true))
    }

    /// A kind this build does not know is drawn as a paragraph; a part
    /// without words is dropped; a part's own line breaks are kept.
    func testThePartsOfATextAreReadLeniently() throws {
        let json = #"""
        {"revision": 3, "articles": [
          {"id": "ar-1", "publishedAt": "2026-12-09T10:15:00Z", "title": {"en": "Title"},
           "body": {"en": [
             {"kind": "table", "text": "A later kind"},
             {"kind": "paragraph", "text": "   "},
             {"kind": "paragraph"},
             {"text": "No kind"},
             7,
             {"kind": "quote", "text": "\n First line\nSecond line \n", "later": 1}
           ]}}
        ]}
        """#
        let text = try XCTUnwrap(articles(json).first?.english)
        XCTAssertEqual(text.blocks, [
            MarkazArticleBlock(kind: .paragraph, text: "A later kind"),
            MarkazArticleBlock(kind: .paragraph, text: "No kind"),
            MarkazArticleBlock(kind: .quote, text: "First line\nSecond line")
        ])
    }

    /// A picture without a secure address or its size is no picture; the
    /// article stands without it.
    func testAPictureThatCannotBeShownIsLeftOut() {
        func picture(_ fields: String) -> MarkazArticlePicture? {
            let json = #"{"revision": 3, "articles": [{"id": "ar-1", "publishedAt": "2026-12-09T10:15:00Z", "title": {"en": "T"}, "body": {"en": [{"kind": "paragraph", "text": "W"}]}, "picture": \#(fields)}]}"#
            let read = articles(json)
            XCTAssertEqual(read.count, 1, "The article stands: \(fields)")
            return read.first?.picture
        }
        XCTAssertNotNil(picture(#"{"url": "https://example.org/p.jpg", "width": 800, "height": 600}"#))
        XCTAssertNil(picture(#"{"url": "http://example.org/p.jpg", "width": 800, "height": 600}"#), "Not secure")
        XCTAssertNil(picture(#"{"url": "/v1/content/pictures/p.jpg", "width": 800, "height": 600}"#), "Not complete")
        XCTAssertNil(picture(#"{"url": "https://example.org/p.jpg", "width": 800}"#), "No height")
        XCTAssertNil(picture(#"{"url": "https://example.org/p.jpg", "width": 0, "height": 600}"#))
        XCTAssertNil(picture(#"{"width": 800, "height": 600}"#))
        XCTAssertNil(picture("null"))
        XCTAssertNil(picture(#""https://example.org/p.jpg""#))
    }

    func testASourceIsKeptOnlyWhenItIsACompleteSecureAddress() {
        func source(_ value: String) -> URL? {
            let json = #"{"revision": 3, "articles": [{"id": "ar-1", "publishedAt": "2026-12-09T10:15:00Z", "title": {"en": "T"}, "body": {"en": [{"kind": "paragraph", "text": "W"}]}, "source": \#(value)}]}"#
            return articles(json).first?.source
        }
        XCTAssertEqual(source(#""https://example.org/a""#), URL(string: "https://example.org/a"))
        XCTAssertNil(source(#""http://example.org/a""#))
        XCTAssertNil(source(#""example.org/a""#))
        XCTAssertNil(source("null"))
    }

    func testAMomentWithPartsOfASecondIsRead() throws {
        let json = #"{"revision": 3, "articles": [{"id": "ar-1", "publishedAt": "2026-12-09T10:15:00.250Z", "title": {"en": "T"}, "body": {"en": [{"kind": "paragraph", "text": "W"}]}}]}"#
        let published = try XCTUnwrap(articles(json).first?.publishedAt)
        let whole = TestDates.make(year: 2026, month: 12, day: 9, hour: 10, minute: 15, timeZone: TestDates.utc)
        XCTAssertEqual(published.timeIntervalSince(whole), 0.25, accuracy: 0.001)
    }

    // MARK: - The list in a language

    func testAnArticleIsListedInTheLanguagesItWasWrittenIn() {
        let both = article("ar-both", day: 9, english: true, urdu: true)
        let english = article("ar-en", day: 8, english: true, urdu: false)
        let urdu = article("ar-ur", day: 7, english: false, urdu: true)
        let document = MarkazArticlesDocument(revision: 4, articles: [both, english, urdu])

        XCTAssertEqual(document.articles(urdu: false).map(\.id), ["ar-both", "ar-en"])
        XCTAssertEqual(document.articles(urdu: true).map(\.id), ["ar-both", "ar-ur"])
    }

    func testTheListStandsInFromTheFirstRevisionOn() {
        XCTAssertFalse(MarkazArticlesDocument.empty.standsIn)
        XCTAssertTrue(MarkazArticlesDocument(revision: 1, articles: []).standsIn)
    }

    // MARK: - What stands under a title

    func testAnOpeningThatFitsIsWhole() {
        XCTAssertEqual(MarkazArticleWords.opening(of: "Twelve words.", limit: 40), "Twelve words.")
        XCTAssertEqual(MarkazArticleWords.opening(of: "", limit: 40), "")
        XCTAssertEqual(MarkazArticleWords.opening(of: "Exactly ten", limit: 11), "Exactly ten")
    }

    func testAnOpeningIsCutBeforeTheWordThatWouldPassTheLimit() {
        let text = "The quick brown fox jumps over the lazy dog"
        XCTAssertEqual(MarkazArticleWords.opening(of: text, limit: 12), "The quick…", "\"brown\" would pass it")
        XCTAssertEqual(MarkazArticleWords.opening(of: text, limit: 15), "The quick brown…", "It ends a word exactly")
        XCTAssertEqual(MarkazArticleWords.opening(of: text, limit: 9), "The quick…")
        XCTAssertEqual(MarkazArticleWords.opening(of: text, limit: 10), "The quick…", "The limit falls on the space")
    }

    func testAnOpeningIsOneLine() {
        XCTAssertEqual(
            MarkazArticleWords.opening(of: "First line\nsecond line\n\n  third", limit: 80),
            "First line second line third"
        )
    }

    func testAFirstWordLongerThanTheLimitIsCutInside() {
        XCTAssertEqual(MarkazArticleWords.opening(of: "Extraordinarily long", limit: 5), "Extra…")
    }

    func testTheSummaryLineStandsUnderTheTitleWhenThereIsOne() {
        let text = MarkazArticleText(
            title: "Title",
            excerpt: "The staff's own line.",
            blocks: [MarkazArticleBlock(kind: .paragraph, text: "The text begins here.")]
        )
        XCTAssertEqual(text.opening(), "The staff's own line.")
    }

    func testWithoutASummaryLineTheTextsBeginningStandsUnderTheTitle() {
        let headed = MarkazArticleText(title: "Title", blocks: [
            MarkazArticleBlock(kind: .heading, text: "A heading"),
            MarkazArticleBlock(kind: .quote, text: "A quotation."),
            MarkazArticleBlock(kind: .paragraph, text: "The first paragraph of the text.")
        ])
        XCTAssertEqual(headed.opening(), "The first paragraph of the text.")
        XCTAssertEqual(headed.opening(limit: 12), "The first…")

        let quoted = MarkazArticleText(title: "Title", blocks: [
            MarkazArticleBlock(kind: .heading, text: "A heading"),
            MarkazArticleBlock(kind: .quote, text: "A quotation.")
        ])
        XCTAssertEqual(quoted.opening(), "A quotation.")

        let headings = MarkazArticleText(title: "Title", blocks: [MarkazArticleBlock(kind: .heading, text: "A heading")])
        XCTAssertEqual(headings.opening(), "")
    }

    func testAPicturesPlaceIsKeptBetweenATallAndAWideLimit() throws {
        let url = try XCTUnwrap(URL(string: "https://example.org/p.jpg"))
        XCTAssertEqual(MarkazArticlePicture(url: url, width: 1600, height: 1000).shownAspectRatio, 1.6, accuracy: 0.0001)
        XCTAssertEqual(MarkazArticlePicture(url: url, width: 600, height: 1800).shownAspectRatio, MarkazArticlePicture.tallest)
        XCTAssertEqual(MarkazArticlePicture(url: url, width: 4000, height: 400).shownAspectRatio, MarkazArticlePicture.widest)
    }

    // MARK: - The feed

    func testTheFeedIsAskedFromTheRevisionHeld() throws {
        let base = try XCTUnwrap(URL(string: "https://example.org"))
        XCTAssertEqual(
            MarkazArticlesFeed.address(since: 12, baseURL: base)?.absoluteString,
            "https://example.org/v1/content/articles?since=12"
        )
        XCTAssertEqual(
            MarkazArticlesFeed.address(since: 0, baseURL: base)?.absoluteString,
            "https://example.org/v1/content/articles?since=0"
        )
    }

    // MARK: - Keeping an answer

    func testADeviceHoldsNothingBeforeTheFirstAnswer() {
        XCTAssertEqual(makeStore().held(), .empty)
    }

    func testAWholeAnswerIsKeptAndWhatListsTheArticlesIsTold() async {
        let store = makeStore()
        let feed = ArticlesFeedStub()
        let told = ToldOfArticles()
        let service = MarkazArticlesService(
            store: store,
            fetch: { since in await feed.data(since: since) },
            changed: { document in await told.add(document) }
        )

        await feed.answer(0, with: answer(revision: 20, id: "ar-first"))
        let first = await service.check()
        XCTAssertEqual(first, .kept)
        XCTAssertEqual(store.held().revision, 20)
        XCTAssertEqual(store.held().articles.map(\.id), ["ar-first"])

        await feed.answer(20, with: #"{"revision": 20, "unchanged": true}"#)
        let second = await service.check()
        XCTAssertEqual(second, .unchanged)

        let asked = await feed.questions
        XCTAssertEqual(asked, [0, 20], "The second check asks from the revision kept")
        let revisions = await told.revisions
        XCTAssertEqual(revisions, [20], "Told once, for the answer that was kept")
    }

    /// Nothing published yet is not a list: nothing is kept, and Updates
    /// goes on listing the website's articles.
    func testAnAnswerBeforeTheFirstArticleKeepsNothing() async {
        let store = makeStore()
        let feed = ArticlesFeedStub()
        let service = makeService(store: store, feed: feed)

        await feed.answer(0, with: #"{"revision": 0, "articles": []}"#)
        let outcome = await service.check()
        XCTAssertEqual(outcome, .unchanged)
        XCTAssertEqual(store.held(), .empty)
        XCTAssertFalse(store.held().standsIn)
    }

    /// A failed request and an answer that does not parse keep what is held.
    func testAFailureKeepsWhatIsHeld() async throws {
        let store = makeStore()
        try store.keep(Data(answer(revision: 5, id: "ar-held").utf8))
        let feed = ArticlesFeedStub()
        let service = makeService(store: store, feed: feed)

        let unanswered = await service.check()
        XCTAssertEqual(unanswered, .failed)

        await feed.answer(5, with: "<html>Not found</html>")
        let unreadable = await service.check()
        XCTAssertEqual(unreadable, .failed)

        XCTAssertEqual(store.held().revision, 5)
        XCTAssertEqual(store.held().articles.map(\.id), ["ar-held"])
        let asked = await feed.questions
        XCTAssertEqual(asked, [5, 5], "Each check asks again from the revision held")
    }

    /// A whole answer replaces the held copy even when its revision is lower
    /// (the platform's records were restored), and one that lists nothing
    /// empties the list (every article was taken out of the apps).
    func testAWholeAnswerReplacesTheHeldCopy() async throws {
        let store = makeStore()
        try store.keep(Data(answer(revision: 50, id: "ar-before").utf8))
        let feed = ArticlesFeedStub()
        let service = makeService(store: store, feed: feed)

        await feed.answer(50, with: answer(revision: 30, id: "ar-restored"))
        let restored = await service.check()
        XCTAssertEqual(restored, .kept)
        XCTAssertEqual(store.held().revision, 30)
        XCTAssertEqual(store.held().articles.map(\.id), ["ar-restored"])

        await feed.answer(30, with: #"{"revision": 31, "articles": []}"#)
        let emptied = await service.check()
        XCTAssertEqual(emptied, .kept)
        XCTAssertEqual(store.held(), MarkazArticlesDocument(revision: 31, articles: []))
        XCTAssertTrue(store.held().standsIn, "The Markaz's list still stands in, with nothing in it")
    }

    @MainActor
    func testTheHeldCopyForTheScreensIsReplacedByANewOne() async throws {
        let library = MarkazArticlesLibrary(document: .empty)
        XCTAssertFalse(library.document.standsIn)
        let document = MarkazArticlesDocument(revision: 9, articles: [article("ar-1", day: 9, english: true, urdu: false)])
        library.use(document)
        XCTAssertEqual(library.document, document)
    }

    // MARK: - Among the official updates

    /// Until the Markaz's list stands in, every filter lists what it listed
    /// before: the website's articles under "Articles".
    func testBeforeTheMarkazsListEveryFilterListsTheOfficialUpdates() {
        let feed = [
            update("video-1", .youtube, day: 9),
            update("website:a", .website, day: 8),
            update("facebook:1", .facebook, day: 7)
        ]
        func ids(_ filter: UpdatesFilter) -> [String] {
            UpdatesListing.entries(filter: filter, feed: feed, articles: .empty, urdu: false, feedHasMore: false, showsPosts: true).map(\.id)
        }
        XCTAssertEqual(ids(.all), ["update:video-1", "update:website:a", "update:facebook:1"])
        XCTAssertEqual(ids(.articles), ["update:website:a"])
        XCTAssertEqual(ids(.videos), ["update:video-1"])
        XCTAssertEqual(ids(.posts), ["update:facebook:1"])
    }

    /// From then on "Articles" is the Markaz's list in the reader's
    /// language, in the feed's order.
    func testTheMarkazsListStandsUnderArticles() {
        let feed = [update("website:a", .website, day: 8)]
        let document = MarkazArticlesDocument(revision: 4, articles: [
            article("ar-new", day: 9, english: true, urdu: true),
            article("ar-urdu", day: 6, english: false, urdu: true),
            article("ar-old", day: 2, english: true, urdu: false)
        ])
        func ids(urdu: Bool) -> [String] {
            UpdatesListing.entries(filter: .articles, feed: feed, articles: document, urdu: urdu, feedHasMore: true).map(\.id)
        }
        XCTAssertEqual(ids(urdu: false), ["article:ar-new", "article:ar-old"])
        XCTAssertEqual(ids(urdu: true), ["article:ar-new", "article:ar-urdu"])
    }

    /// Under "All" the Markaz's articles stand among the other updates by
    /// their day, in place of the website's; what the Markaz featured stays
    /// first.
    func testUnderAllTheArticlesStandAmongTheUpdatesByTheirDay() {
        let feed = [
            update("featured", .announcement, day: 1, featured: true),
            update("video-9", .youtube, day: 9),
            update("website:a", .website, day: 8),
            update("facebook:5", .facebook, day: 5),
            update("video-3", .youtube, day: 3)
        ]
        let document = MarkazArticlesDocument(revision: 4, articles: [
            article("ar-10", day: 10, english: true, urdu: false),
            article("ar-6", day: 6, english: true, urdu: false),
            article("ar-urdu", day: 4, english: false, urdu: true),
            article("ar-2", day: 2, english: true, urdu: false)
        ])
        let listed = UpdatesListing.entries(filter: .all, feed: feed, articles: document, urdu: false, feedHasMore: false, showsPosts: true)
        XCTAssertEqual(listed.map(\.id), [
            "update:featured",
            "article:ar-10",
            "update:video-9",
            "article:ar-6",
            "update:facebook:5",
            "update:video-3",
            "article:ar-2"
        ])
    }

    /// While the feed has pages still to load, an article older than every
    /// update loaded waits for its page, so that no row moves up the list.
    func testAnOlderArticleWaitsWhileTheFeedHasMorePages() {
        let feed = [update("video-9", .youtube, day: 9), update("video-5", .youtube, day: 5)]
        let document = MarkazArticlesDocument(revision: 4, articles: [
            article("ar-7", day: 7, english: true, urdu: false),
            article("ar-2", day: 2, english: true, urdu: false)
        ])
        let waiting = UpdatesListing.entries(filter: .all, feed: feed, articles: document, urdu: false, feedHasMore: true)
        XCTAssertEqual(waiting.map(\.id), ["update:video-9", "article:ar-7", "update:video-5"])

        let whole = UpdatesListing.entries(filter: .all, feed: feed, articles: document, urdu: false, feedHasMore: false)
        XCTAssertEqual(whole.map(\.id), ["update:video-9", "article:ar-7", "update:video-5", "article:ar-2"])
    }

    /// With no update to be had (no network, nothing saved) the articles
    /// held on the device are still listed.
    func testWithNoUpdatesTheArticlesAreStillListed() {
        let document = MarkazArticlesDocument(revision: 4, articles: [article("ar-1", day: 9, english: true, urdu: false)])
        let listed = UpdatesListing.entries(filter: .all, feed: [], articles: document, urdu: false, feedHasMore: false)
        XCTAssertEqual(listed.map(\.id), ["article:ar-1"])
    }

    /// Videos and posts are listed as before whether or not the Markaz's
    /// list stands in.
    func testTheOtherFiltersAreNotChangedByTheMarkazsList() {
        let feed = [update("video-9", .youtube, day: 9), update("facebook:5", .facebook, day: 5)]
        let document = MarkazArticlesDocument(revision: 4, articles: [article("ar-7", day: 7, english: true, urdu: false)])
        func ids(_ filter: UpdatesFilter) -> [String] {
            UpdatesListing.entries(filter: filter, feed: feed, articles: document, urdu: false, feedHasMore: false, showsPosts: true).map(\.id)
        }
        XCTAssertEqual(ids(.videos), ["update:video-9"])
        XCTAssertEqual(ids(.posts), ["update:facebook:5"])
    }

    // MARK: - Helpers

    private func articles(_ json: String) -> [MarkazArticle] {
        guard case .whole(let document) = MarkazArticlesAnswer.read(Data(json.utf8)) else {
            XCTFail("A whole answer is taken")
            return []
        }
        return document.articles
    }

    private func day(_ day: Int) -> Date {
        TestDates.make(year: 2026, month: 12, day: day, timeZone: TestDates.utc)
    }

    private func article(_ id: String, day: Int, english: Bool, urdu: Bool) -> MarkazArticle {
        let words = MarkazArticleText(title: id, blocks: [MarkazArticleBlock(kind: .paragraph, text: "Words of \(id).")])
        return MarkazArticle(
            id: id,
            publishedAt: self.day(day),
            english: english ? words : nil,
            urdu: urdu ? words : nil
        )
    }

    private func update(_ id: String, _ source: OfficialFeedSource, day: Int, featured: Bool = false) -> OfficialFeedItem {
        OfficialFeedItem(
            id: id,
            source: source,
            kind: source == .youtube ? .video : .post,
            title: id,
            body: nil,
            sourceURL: URL(fileURLWithPath: "/"),
            imageURL: nil,
            videoID: nil,
            publishedAt: self.day(day),
            isFeatured: featured
        )
    }

    private func answer(revision: Int, id: String) -> String {
        #"{"revision": \#(revision), "articles": [{"id": "\#(id)", "publishedAt": "2026-12-09T10:15:00Z", "title": {"en": "\#(id)"}, "body": {"en": [{"kind": "paragraph", "text": "Words."}]}}]}"#
    }

    private func makeStore() -> MarkazArticlesStore {
        MarkazArticlesStore(fileURL: folder.appendingPathComponent("articles.json"))
    }

    private func makeService(store: MarkazArticlesStore, feed: ArticlesFeedStub) -> MarkazArticlesService {
        MarkazArticlesService(store: store, fetch: { since in await feed.data(since: since) })
    }
}

// MARK: - Doubles

/// Stands in for the platform's feed. It answers by the revision asked from
/// and remembers every question; one it has no answer for is a request that
/// failed.
private actor ArticlesFeedStub {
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
private actor ToldOfArticles {
    private(set) var revisions: [Int] = []

    func add(_ document: MarkazArticlesDocument) {
        revisions.append(document.revision)
    }
}
