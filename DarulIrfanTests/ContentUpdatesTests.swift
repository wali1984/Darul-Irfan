import Foundation
import XCTest
@testable import DarulIrfan

/// The text the platform publishes after a build's content was bundled
/// (`GET /v1/content/updates`): asked for to the end of the feed, kept
/// newest per unit field, written where the readers and search read it, laid
/// back over the bundled text after an import, and dropped once the bundle
/// contains it.
///
/// No network is touched: the feed is `FeedStub`, which answers by the
/// question asked. A question it has no answer for is a failed request.
final class ContentUpdatesTests: XCTestCase {

    private var database: AppDatabase!
    private var quranRepository: QuranRepository!
    private var hadithRepository: HadithRepository!
    private var contentRepository: ContentRepository!
    private var mediaRepository: MediaRepository!
    private var eventsRepository: EventsRepository!
    private var searchIndex: SearchIndexService!
    private var store: ContentUpdatesStore!
    private var feed: FeedStub!

    override func setUp() async throws {
        try await super.setUp()
        database = try await AppDatabase.inMemory()
        quranRepository = QuranRepository(database: database)
        hadithRepository = HadithRepository(database: database)
        contentRepository = ContentRepository(database: database)
        mediaRepository = MediaRepository(database: database)
        eventsRepository = EventsRepository(database: database)
        searchIndex = SearchIndexService(
            database: database,
            quranRepository: quranRepository,
            contentRepository: contentRepository,
            mediaRepository: mediaRepository,
            eventsRepository: eventsRepository
        )
        store = ContentUpdatesStore(database: database)
        feed = FeedStub()
        try await importBundled()
    }

    override func tearDown() async throws {
        feed = nil
        store = nil
        searchIndex = nil
        eventsRepository = nil
        mediaRepository = nil
        contentRepository = nil
        hadithRepository = nil
        quranRepository = nil
        database = nil
        try await super.tearDown()
    }

    // MARK: - Asking

    /// `next` is followed with `since` unchanged, and the revision of the
    /// last answer is the one held: the next check asks from it.
    func testTheFeedIsFollowedToItsEndAndItsRevisionHeld() async throws {
        await feed.answer("since=0", with: ContentUpdatesPage(
            revision: 7,
            updates: [published("book:book-a", "3", "text", "The third page, first answer.", rev: 6)],
            next: "cursor-1"
        ))
        await feed.answer("since=0&after=cursor-1", with: ContentUpdatesPage(
            revision: 7,
            updates: [published("translation:akram-ut-tarajum-ur", "1:1", "text", "The first ayah, second answer.", rev: 7)]
        ))
        let service = makeService()

        let outcome = await service.check()
        XCTAssertEqual(outcome, .upToDate)
        let questions = await feed.questions
        XCTAssertEqual(questions, ["since=0", "since=0&after=cursor-1"])
        let page = try await pageText(3)
        XCTAssertEqual(page, "The third page, first answer.")
        let translation = try await translationText(1)
        XCTAssertEqual(translation, "The first ayah, second answer.")

        await feed.forget()
        await feed.answer("since=7", with: ContentUpdatesPage(revision: 7, updates: []))
        let second = await service.check()
        XCTAssertEqual(second, .upToDate)
        let asked = await feed.questions
        XCTAssertEqual(asked, ["since=7"], "The revision of the last answer is the one held")
    }

    /// The revision held outlasts the service: it is in the store.
    func testTheRevisionHeldIsKeptInTheStore() async throws {
        await feed.answer("since=0", with: ContentUpdatesPage(revision: 4, updates: []))
        let first = await makeService().check()
        XCTAssertEqual(first, .upToDate)

        await feed.forget()
        await feed.answer("since=4", with: ContentUpdatesPage(revision: 4, updates: []))
        let second = await makeService().check()
        XCTAssertEqual(second, .upToDate)
        let asked = await feed.questions
        XCTAssertEqual(asked, ["since=4"])
    }

    func testTheFeedIsAskedAtThePlatformsAddress() throws {
        let base = try XCTUnwrap(URL(string: "https://example.org"))
        let first = ContentUpdatesFeed.address(since: 12, after: nil, baseURL: base)
        XCTAssertEqual(first?.absoluteString, "https://example.org/v1/content/updates?since=12")
        let more = ContentUpdatesFeed.address(since: 12, after: "WzEyLCJib29rOmEi_-", baseURL: base)
        XCTAssertEqual(more?.absoluteString, "https://example.org/v1/content/updates?since=12&after=WzEyLCJib29rOmEi_-")
    }

    /// The answer exactly as the platform writes it: `layout` only with a
    /// page that has one, `next` only while more remain.
    func testAnAnswerDecodesAsThePlatformWritesIt() throws {
        let json = #"{"revision":12,"updates":[{"work":"book:tafaseer-parah-1","key":"144","field":"text","text":"a","layout":"hppa","rev":12},{"work":"translation:akram-ut-tarajum-ur","key":"2:255","field":"text","text":"b","rev":11}],"next":"WzEy"}"#
        let page = try JSONDecoder().decode(ContentUpdatesPage.self, from: Data(json.utf8))
        XCTAssertEqual(page.revision, 12)
        XCTAssertEqual(page.next, "WzEy")
        XCTAssertEqual(page.updates, [
            ContentUpdate(work: "book:tafaseer-parah-1", key: "144", field: "text", text: "a", layout: "hppa", rev: 12),
            ContentUpdate(work: "translation:akram-ut-tarajum-ur", key: "2:255", field: "text", text: "b", layout: nil, rev: 11),
        ])

        let last = try JSONDecoder().decode(ContentUpdatesPage.self, from: Data(#"{"revision":12,"updates":[]}"#.utf8))
        XCTAssertNil(last.next)
        XCTAssertTrue(last.updates.isEmpty)
    }

    /// The feed is asked whenever the release is, and not otherwise.
    @MainActor
    func testTheFeedIsAskedWheneverTheReleaseIsChecked() async {
        let asked = expectation(description: "Asked alongside the release check")
        let checker = AppUpdateChecker(check: { nil })
        checker.alongside = { asked.fulfill() }
        XCTAssertTrue(checker.checkIfDue(.foreground))
        await fulfillment(of: [asked], timeout: 5)

        let counter = Counter()
        let checked = AppUpdateChecker(check: { nil })
        await checked.refresh()
        checked.alongside = { await counter.increment() }
        XCTAssertFalse(checked.checkIfDue(.foreground), "Checked a moment ago: not due")
        let count = await counter.value
        XCTAssertEqual(count, 0)
    }

    // MARK: - A failed request

    /// A request that fails, the first or a later one, changes nothing: no
    /// update kept, no text written, the revision held as it was. The next
    /// check asks again from the start.
    func testAFailedRequestChangesNothing() async throws {
        let service = makeService()
        let unanswered = await service.check()
        XCTAssertEqual(unanswered, .failed)
        try await assertNothingChanged()

        // The first answer arrives and the second request fails.
        await feed.answer("since=0", with: ContentUpdatesPage(
            revision: 3,
            updates: [published("book:book-a", "3", "text", "The third page, first answer.", rev: 2)],
            next: "cursor-1"
        ))
        let cutShort = await service.check()
        XCTAssertEqual(cutShort, .failed)
        try await assertNothingChanged()

        await feed.forget()
        await feed.answer("since=0&after=cursor-1", with: ContentUpdatesPage(
            revision: 3,
            updates: [published("book:book-a", "4", "text", "The fourth page, second answer.", rev: 3)]
        ))
        let whole = await service.check()
        XCTAssertEqual(whole, .upToDate)
        let questions = await feed.questions
        XCTAssertEqual(questions, ["since=0", "since=0&after=cursor-1"], "Asked again from the start")
        let third = try await pageText(3)
        XCTAssertEqual(third, "The third page, first answer.")
        let fourth = try await pageText(4)
        XCTAssertEqual(fourth, "The fourth page, second answer.")
    }

    // MARK: - Keeping

    /// One row per field of a unit, the newest; an older one that arrives
    /// later replaces nothing.
    func testTheNewestOfEachFieldIsKept() async throws {
        let service = makeService()
        await feed.answer("since=0", with: ContentUpdatesPage(
            revision: 5,
            updates: [published("book:book-a", "3", "text", "The third page at five.", rev: 5)]
        ))
        _ = await service.check()
        await feed.answer("since=5", with: ContentUpdatesPage(
            revision: 8,
            updates: [published("book:book-a", "3", "text", "The third page at eight.", rev: 8)]
        ))
        _ = await service.check()

        var kept = try await store.keptUpdates()
        XCTAssertEqual(kept, [published("book:book-a", "3", "text", "The third page at eight.", rev: 8)])
        var page = try await pageText(3)
        XCTAssertEqual(page, "The third page at eight.")

        let older = try await store.keep(
            [published("book:book-a", "3", "text", "The third page at six.", rev: 6)],
            revision: 8
        )
        XCTAssertEqual(older.rows, 0)
        kept = try await store.keptUpdates()
        XCTAssertEqual(kept.map(\.rev), [8])
        page = try await pageText(3)
        XCTAssertEqual(page, "The third page at eight.")
    }

    /// Within one round too: a field given twice is kept once, the newer.
    func testAFieldGivenTwiceInOneRoundIsKeptOnce() {
        let first = published("book:book-a", "3", "text", "at three", rev: 3)
        let other = published("book:book-a", "4", "text", "at one", rev: 1)
        let second = published("book:book-a", "3", "text", "at four", rev: 4)
        XCTAssertEqual(ContentUpdatesStore.newestPerUnitField([first, other, second]), [second, other])
        XCTAssertEqual(ContentUpdatesStore.newestPerUnitField([second, other, first]), [second, other])
    }

    // MARK: - Showing

    /// Every kind lands in the row and column its text is read from, and
    /// nothing an update does not name is touched.
    func testEachKindIsWrittenWhereItIsRead() async throws {
        let updates: [ContentUpdate] = [
            published("book:book-a", "3", "text", "The third page as published.", rev: 2, layout: "p"),
            published("book:book-a", "4", "text", "Heading\n\nThe fourth page as published.", rev: 2),
            published("translation:akram-ut-tarajum-ur", "1:1", "text", "The first ayah as published.", rev: 2),
            published("tafsir:akram-ut-tafaseer-ur", "1:1-3", "text", "The commentary as published.", rev: 2),
            published("hadith:mishkat", Bundled.narrationID, "text_ur", "The whole Urdu as published.", rev: 2),
            published("hadith:mishkat", Bundled.narrationID, "urduSanad", "The chain as published.", rev: 2),
            published("hadith:mishkat", Bundled.narrationID, "urduText", "The text as published.", rev: 2),
            published("hadith:mishkat", Bundled.narrationID, "chapterTitleUrdu", "The chapter as published.", rev: 2),
            published("article:library", Bundled.articleID, "title", "The title as published", rev: 2),
            published("article:library", Bundled.articleID, "titleUrdu", "The Urdu title as published", rev: 2),
            published("article:library", Bundled.articleID, "bodyPlainText", "The body as published.", rev: 2),
            published("article:library", Bundled.articleID, "bodyHtml", "<p>The body as published.</p>", rev: 2),
            published("article:library", Bundled.articleID, "excerpt", "The excerpt as published.", rev: 2),
        ]
        await feed.answer("since=0", with: ContentUpdatesPage(revision: 2, updates: updates))
        let outcome = await makeService().check()
        XCTAssertEqual(outcome, .upToDate)

        // A book page: its text, and its layout when one came with it.
        let pages = try await contentRepository.bookPages(bookID: Bundled.bookID)
        XCTAssertEqual(pages.map(\.page), [3, 4, 5])
        XCTAssertEqual(pages[0].text, "The third page as published.")
        XCTAssertEqual(pages[0].layout, "p")
        XCTAssertEqual(pages[1].text, "Heading\n\nThe fourth page as published.")
        XCTAssertEqual(pages[1].layout, "hp", "No layout came with the text: the page's own stays")
        XCTAssertEqual(pages[2], Bundled.pages[2], "A page no update names is as it was")

        // A translation, by edition and ayah.
        let translations = try await quranRepository.translations(editionID: Bundled.edition, surahNumber: 1)
        XCTAssertEqual(translations.map(\.text), ["The first ayah as published.", Bundled.translations[1].text])

        // A per-ayah tafsir passage, by its first and last ayah.
        let tafsir = try await quranRepository.tafsir(editionID: Bundled.tafsirEdition, surahNumber: 1)
        XCTAssertEqual(tafsir.map(\.text), ["The commentary as published."])

        // A narration's Urdu, each field in its own column.
        let entries = try await hadithRepository.entries(canonicalIDs: [Bundled.narrationID])
        let entry = try XCTUnwrap(entries.first)
        XCTAssertEqual(entry.textUrdu, "The whole Urdu as published.")
        XCTAssertEqual(entry.urduSanad, "The chain as published.")
        XCTAssertEqual(entry.urduText, "The text as published.")
        XCTAssertEqual(entry.chapterTitleUrdu, "The chapter as published.")
        let english = try await stored("SELECT text_en AS value FROM hadith_entries WHERE canonical_id = ?", [.text(Bundled.narrationID)])
        XCTAssertEqual(english, Bundled.narration.textEnglish)

        // A library item's text fields.
        let found = try await contentRepository.item(id: Bundled.articleID)
        let item = try XCTUnwrap(found)
        XCTAssertEqual(item.title, "The title as published")
        XCTAssertEqual(item.titleUrdu, "The Urdu title as published")
        XCTAssertEqual(item.bodyPlainText, "The body as published.")
        XCTAssertEqual(item.bodyHtml, "<p>The body as published.</p>")
        XCTAssertEqual(item.excerpt, "The excerpt as published.")
        XCTAssertEqual(item.category, Bundled.article.category)
        XCTAssertEqual(item.sourceUrl, Bundled.article.sourceUrl)

        // The Qur'an's Arabic is never an update's to change.
        let ayahs = try await quranRepository.ayahs(inSurah: 1)
        XCTAssertEqual(ayahs.map(\.textArabic), [Bundled.ayah])

        let kept = try await store.keptUpdates()
        XCTAssertEqual(kept.count, updates.count)
    }

    /// A unit this build does not have is kept and never created.
    func testAUnitTheAppDoesNotHaveIsKeptAndNeverCreated() async throws {
        let updates: [ContentUpdate] = [
            published("book:book-a", "99", "text", "A page this build has not got.", rev: 1),
            published("book:a-later-book", "1", "text", "A work this build has not got.", rev: 1, layout: "p"),
            published("translation:a-later-edition", "1:1", "text", "An edition this build has not got.", rev: 1),
            published("translation:akram-ut-tarajum-ur", "1:7", "text", "An ayah this build has not got.", rev: 1),
            published("tafsir:akram-ut-tafaseer-ur", "1:1-7", "text", "A passage cut differently here.", rev: 1),
            published("hadith:mishkat", "mishkat|2|2", "urduText", "A narration this build has not got.", rev: 1),
            published("article:library", "a-later-article", "title", "An item this build has not got", rev: 1),
        ]
        await feed.answer("since=0", with: ContentUpdatesPage(revision: 1, updates: updates))
        let outcome = await makeService().check()
        XCTAssertEqual(outcome, .upToDate)

        let kept = try await store.keptUpdates()
        XCTAssertEqual(kept.count, updates.count)
        try await assertContentIsAsBundled()
    }

    /// A work or field this build does not know is kept and nothing else is
    /// done with it. The Qur'an's Arabic is no work of the feed.
    func testUnknownKindsAndFieldsAreKeptAndIgnored() async throws {
        let updates: [ContentUpdate] = [
            published("dua:daily", "1", "text", "A kind added later.", rev: 1),
            published("book:book-a", "3", "footnotes", "A field added later.", rev: 1),
            published("hadith:mishkat", Bundled.narrationID, "text_en", "Not a field of the feed.", rev: 1),
            published("article:library", Bundled.articleID, "author", "Not a field of the feed.", rev: 1),
            published("article:magazine", Bundled.articleID, "title", "A list added later.", rev: 1),
            published("translation:akram-ut-tarajum-ur", "one:two", "text", "A key that is no ayah.", rev: 1),
            published("book:book-a", "three", "text", "A key that is no page.", rev: 1),
            published("quran:ayahs", "1:1", "text", "Never the mushaf.", rev: 1),
            published("no-kind", "1", "text", "A work without a kind.", rev: 1),
        ]
        await feed.answer("since=0", with: ContentUpdatesPage(revision: 1, updates: updates))
        let outcome = await makeService().check()
        XCTAssertEqual(outcome, .upToDate)

        let kept = try await store.keptUpdates()
        XCTAssertEqual(kept.count, updates.count)
        try await assertContentIsAsBundled()

        // The revision is held all the same: they are not asked for again.
        await feed.forget()
        await feed.answer("since=1", with: ContentUpdatesPage(revision: 1, updates: []))
        _ = await makeService().check()
        let asked = await feed.questions
        XCTAssertEqual(asked, ["since=1"])
    }

    /// Two orders of the same marks are the same text to Swift and not to a
    /// printer: an update that differs only so is still written.
    func testAnUpdateIsComparedCharacterByCharacter() async throws {
        let bundled = "\u{0628}\u{0651}\u{064E}"
        let corrected = "\u{0628}\u{064E}\u{0651}"
        XCTAssertEqual(bundled, corrected, "Swift's == sees no difference")
        try await quranRepository.upsertTranslations([
            QuranTranslation(editionID: Bundled.edition, surahNumber: 1, ayahNumber: 2, text: bundled),
        ])

        let change = try await store.keep(
            [published("translation:akram-ut-tarajum-ur", "1:2", "text", corrected, rev: 1)],
            revision: 1
        )
        XCTAssertEqual(change.rows, 1)
        let text = try await translationText(2)
        XCTAssertEqual(text?.unicodeScalars.map(\.value), corrected.unicodeScalars.map(\.value))
    }

    // MARK: - Surviving an import

    /// A stage that imports again writes the bundled text over the updates;
    /// they go back over it, and search is told.
    func testKeptUpdatesGoBackAfterTheBundledContentIsImportedAgain() async throws {
        let updates = publishedOfEveryKind(rev: 3)
        try await store.keep(updates, revision: 3)
        try await assertEveryKindIsPublished()

        await store.seedImportWillRun()
        try await importBundledAgain()
        try await assertContentIsAsBundled()
        await store.seedImportDidRun(stagesRan: true, bundledCorrections: 0)

        try await assertEveryKindIsPublished()
        let kept = try await store.keptUpdates()
        XCTAssertEqual(kept.count, updates.count)
        let note = try await stored("SELECT value FROM key_value WHERE key = ?", [.text(ContentUpdatesStore.Keys.restore)])
        XCTAssertNil(note)
        let waiting = try await store.searchWaiting()
        XCTAssertEqual(Set(waiting?.domains ?? []), [.quran, .library])
    }

    /// An import cut short after its stages wrote the bundled text: the note
    /// made before it ran has the updates laid back at the next launch,
    /// though no stage runs then. With no note and no stage, the rows are
    /// not even looked at.
    func testAnImportCutShortIsMadeGoodAtTheNextLaunch() async throws {
        try await store.keep(publishedOfEveryKind(rev: 3), revision: 3)

        // An ordinary launch: nothing imported, nothing to do.
        try await importBundledAgain()
        await store.seedImportDidRun(stagesRan: false, bundledCorrections: 0)
        try await assertContentIsAsBundled()

        // The launch after an import that was cut short.
        await store.seedImportWillRun()
        await store.seedImportDidRun(stagesRan: false, bundledCorrections: 0)
        try await assertEveryKindIsPublished()
    }

    /// The same through the seed import itself, with the bundled content: a
    /// stage whose file changed imports over a corrected row, and the row
    /// reads corrected when the import returns.
    func testTheSeedImportLaysKeptUpdatesBackOverWhatItImports() async throws {
        try XCTSkipIf(
            SeedBundle.manifest() == nil,
            "SeedData resources are not visible to this test host; skipping bundle-dependent seed test"
        )
        let database = try await AppDatabase.inMemory()
        let quran = QuranRepository(database: database)
        let content = ContentRepository(database: database)
        let media = MediaRepository(database: database)
        let events = EventsRepository(database: database)
        let index = SearchIndexService(
            database: database,
            quranRepository: quran,
            contentRepository: content,
            mediaRepository: media,
            eventsRepository: events
        )
        let sync = ContentSyncService(
            quranRepository: quran,
            hadithRepository: HadithRepository(database: database),
            contentRepository: content,
            mediaRepository: media,
            eventsRepository: events,
            database: database,
            searchIndex: index
        )
        _ = try await sync.importSeedDataIfNeeded()

        let rows = try await database.connection.query(
            "SELECT edition_id, surah_number, ayah_number FROM quran_translations ORDER BY edition_id, surah_number, ayah_number LIMIT 1"
        )
        let row = try XCTUnwrap(rows.first)
        let edition = try XCTUnwrap(row.text("edition_id"))
        let surah = try XCTUnwrap(row.int("surah_number"))
        let ayah = try XCTUnwrap(row.int("ayah_number"))
        let revision = (SeedBundle.manifest()?.corrections ?? 0) + 1
        let corrected = "The translation as published after this build was cut."
        let bundleStore = ContentUpdatesStore(database: database)
        try await bundleStore.keep(
            [ContentUpdate(work: "translation:\(edition)", key: "\(surah):\(ayah)", field: "text", text: corrected, rev: revision)],
            revision: revision
        )

        // As when a newer build brings a changed translations file.
        try await database.connection.execute(
            "UPDATE key_value SET value = 'changed' WHERE key = ?",
            [.text(ContentSyncService.Keys.stageFingerprint(.quranTranslations))]
        )
        try await database.connection.execute(
            "DELETE FROM key_value WHERE key = ?",
            [.text(ContentSyncService.Keys.seedVersion)]
        )
        let imported = try await sync.importSeedDataIfNeeded()
        XCTAssertEqual(imported, SeedBundle.quranTranslations().count, "The translations stage imported again")

        let after = try await database.connection.query(
            "SELECT text FROM quran_translations WHERE edition_id = ? AND surah_number = ? AND ayah_number = ?",
            [.text(edition), .int(surah), .int(ayah)]
        )
        XCTAssertEqual(after.first?.text("text"), corrected)
        let kept = try await bundleStore.keptUpdates()
        XCTAssertEqual(kept.count, 1)
    }

    // MARK: - Retiring

    /// What the bundled text already contains is dropped, at a check and at
    /// the seed import, and the revision asked from is never below it.
    func testUpdatesTheBundledTextContainsAreDropped() async throws {
        try await store.keep(
            [
                published("book:book-a", "3", "text", "The third page at three.", rev: 3),
                published("book:book-a", "4", "text", "The fourth page at nine.", rev: 9),
                published("dua:daily", "1", "text", "A kind added later, at five.", rev: 5),
            ],
            revision: 2
        )

        await feed.answer("since=5", with: ContentUpdatesPage(revision: 9, updates: []))
        let outcome = await makeService(bundled: 5).check()
        XCTAssertEqual(outcome, .upToDate)
        let asked = await feed.questions
        XCTAssertEqual(asked, ["since=5"], "Never asked from below the bundled revision")
        var kept = try await store.keptUpdates()
        XCTAssertEqual(kept.map(\.rev), [9])

        await store.seedImportDidRun(stagesRan: false, bundledCorrections: 9)
        kept = try await store.keptUpdates()
        XCTAssertTrue(kept.isEmpty)
        let held = try await store.heldRevision(bundledCorrections: 12)
        XCTAssertEqual(held, 12)
    }

    /// The manifest says which revision the bundled text contains; absent
    /// means none, and a value that is no number does not cost the manifest.
    func testTheManifestCarriesTheRevisionItsTextContains() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let with = try decoder.decode(
            SeedManifest.self,
            from: Data(#"{"version":62,"generatedAt":"2026-12-04T10:00:00Z","contentVersion":"1.12.0","corrections":12}"#.utf8)
        )
        XCTAssertEqual(with.version, 62)
        XCTAssertEqual(with.contentVersion, "1.12.0")
        XCTAssertNotNil(with.generatedAt)
        XCTAssertEqual(with.corrections, 12)

        let without = try decoder.decode(
            SeedManifest.self,
            from: Data(#"{"version":61,"generatedAt":"2026-11-21T21:29:46Z","contentVersion":"1.11.0","reviewState":"testFlightApproved"}"#.utf8)
        )
        XCTAssertEqual(without.version, 61)
        XCTAssertNil(without.corrections)

        let odd = try decoder.decode(SeedManifest.self, from: Data(#"{"version":62,"corrections":"twelve"}"#.utf8))
        XCTAssertEqual(odd.version, 62)
        XCTAssertNil(odd.corrections)
    }

    // MARK: - Starting again

    /// An answer with an earlier revision than the one held: the platform's
    /// records went back. The revision held returns to the bundled one and
    /// the next check asks from there; what is kept stays, and stays shown,
    /// until newer text replaces it.
    func testAnEarlierRevisionStartsAgainFromTheBundledOne() async throws {
        let service = makeService(bundled: 3)
        await feed.answer("since=3", with: ContentUpdatesPage(
            revision: 9,
            updates: [published("book:book-a", "3", "text", "The third page at nine.", rev: 9)]
        ))
        let first = await service.check()
        XCTAssertEqual(first, .upToDate)

        await feed.forget()
        await feed.answer("since=9", with: ContentUpdatesPage(revision: 5, updates: []))
        let earlier = await service.check()
        XCTAssertEqual(earlier, .startedAgain)
        var page = try await pageText(3)
        XCTAssertEqual(page, "The third page at nine.", "What is kept stays shown")
        var kept = try await store.keptUpdates()
        XCTAssertEqual(kept.map(\.rev), [9])

        // The next check asks from the bundled revision. The older text the
        // platform now gives for the third page does not replace the kept
        // one; the fourth page's is new to the device.
        await feed.answer("since=3", with: ContentUpdatesPage(
            revision: 5,
            updates: [
                published("book:book-a", "3", "text", "The third page at four.", rev: 4),
                published("book:book-a", "4", "text", "The fourth page at five.", rev: 5),
            ]
        ))
        let again = await service.check()
        XCTAssertEqual(again, .upToDate)
        let asked = await feed.questions
        XCTAssertEqual(asked, ["since=9", "since=3"])
        page = try await pageText(3)
        XCTAssertEqual(page, "The third page at nine.")
        let fourth = try await pageText(4)
        XCTAssertEqual(fourth, "The fourth page at five.")
        kept = try await store.keptUpdates()
        XCTAssertEqual(kept.map(\.rev), [5, 9])

        // Newer text replaces it.
        await feed.answer("since=5", with: ContentUpdatesPage(
            revision: 10,
            updates: [published("book:book-a", "3", "text", "The third page at ten.", rev: 10)]
        ))
        let newer = await service.check()
        XCTAssertEqual(newer, .upToDate)
        page = try await pageText(3)
        XCTAssertEqual(page, "The third page at ten.")
    }

    // MARK: - Search

    /// Search finds the corrected words and no longer the replaced ones: in
    /// a book's page, a translation, a narration and a library item. Text
    /// given again unchanged leaves every index as it is.
    func testSearchFindsTheCorrectedText() async throws {
        try await searchIndex.reindex(domains: SearchDomain.allCases)
        await LargeSearchIndexBuilder.shared.buildStaleIndexes(database: database)
        let before = try await searchIndex.search("mistaek", domains: [.library], limit: 20)
        XCTAssertEqual(before.compactMap { $0.bookPage?.page }, [3])

        let updates: [ContentUpdate] = [
            published("book:book-a", "3", "text", "Heading\n\nThe third page, its mistake mended.", rev: 4),
            published("translation:akram-ut-tarajum-ur", "1:1", "text", "The first ayah's translation, restored.", rev: 4),
            published("hadith:mishkat", Bundled.narrationID, "urduText", "The text of the narration, rectified.", rev: 4),
            published("article:library", Bundled.articleID, "bodyPlainText", "The body of the article, revised.", rev: 4),
        ]
        await feed.answer("since=0", with: ContentUpdatesPage(revision: 4, updates: updates))
        let outcome = await makeService().check()
        XCTAssertEqual(outcome, .upToDate)
        await LargeSearchIndexBuilder.shared.buildStaleIndexes(database: database)

        let library = try await searchIndex.search("mended", domains: [.library], limit: 20)
        let page = try XCTUnwrap(library.first { $0.bookPage != nil })
        XCTAssertEqual(page.bookPage?.bookID, Bundled.bookID)
        XCTAssertEqual(page.bookPage?.page, 3)
        XCTAssertTrue(page.snippet?.contains("mended") == true)
        let replaced = try await searchIndex.search("mistaek", domains: [.library], limit: 20)
        XCTAssertTrue(replaced.isEmpty, "The replaced word is found nowhere")

        let quran = try await searchIndex.search("restored", domains: [.quran], limit: 20)
        XCTAssertEqual(quran.map(\.itemID), ["1:1"])

        let narrations = try await hadithRepository.search("rectified", bookID: nil, limit: 20)
        XCTAssertEqual(narrations.map(\.canonicalID), [Bundled.narrationID])

        let articles = try await searchIndex.search("revised", domains: [.library], limit: 20)
        XCTAssertEqual(articles.map(\.itemID), [Bundled.articleID])

        // Given again unchanged: no row written, no index put out of step.
        let again = try await store.keep(updates, revision: 4)
        XCTAssertEqual(again, ContentUpdatesChange())
        let pagesReady = await SearchIndexState.isReady(.bookPages, database: database)
        XCTAssertTrue(pagesReady)
        let hadithReady = await SearchIndexState.isReady(.hadith, database: database)
        XCTAssertTrue(hadithReady)
        let waiting = try await store.searchWaiting()
        XCTAssertNil(waiting?.marker)
    }

    /// What keeps a copy of a translation (the widgets' Ayah of the Day) is
    /// told when one was replaced, and only then.
    func testATranslationReplacedIsToldOnce() async throws {
        let counter = Counter()
        let service = makeService(translationsChanged: { await counter.increment() })
        await feed.answer("since=0", with: ContentUpdatesPage(
            revision: 1,
            updates: [published("book:book-a", "3", "text", "The third page as published.", rev: 1)]
        ))
        _ = await service.check()
        var told = await counter.value
        XCTAssertEqual(told, 0)

        let translation = published("translation:akram-ut-tarajum-ur", "1:1", "text", "The first ayah as published.", rev: 2)
        await feed.answer("since=1", with: ContentUpdatesPage(revision: 2, updates: [translation]))
        _ = await service.check()
        told = await counter.value
        XCTAssertEqual(told, 1)

        await feed.answer("since=2", with: ContentUpdatesPage(revision: 3, updates: [translation]))
        _ = await service.check()
        told = await counter.value
        XCTAssertEqual(told, 1, "The same text again replaces nothing")
    }

    // MARK: - Schema

    /// Schema v12 adds the table the updates are kept in. It is no user
    /// data: every row can be fetched again.
    func testSchemaV12AddsTheTableTheUpdatesAreKeptIn() async throws {
        let version = try await database.connection.schemaVersion()
        XCTAssertEqual(version, AppDatabase.schemaVersion)
        XCTAssertGreaterThanOrEqual(AppDatabase.schemaVersion, 12)
        let columns = try await database.connection.query("SELECT name FROM pragma_table_info('content_updates')")
        XCTAssertEqual(
            columns.compactMap { $0.text("name") },
            ["work", "unit_key", "field", "text", "layout", "rev"]
        )
        XCTAssertFalse(AppDatabase.userDataTables.contains("content_updates"))
    }

    // MARK: - Helpers

    private func makeService(
        bundled: Int = 0,
        translationsChanged: (@Sendable () async -> Void)? = nil
    ) -> ContentUpdatesService {
        let stub: FeedStub = feed
        return ContentUpdatesService(
            database: database,
            searchIndex: searchIndex,
            fetch: { since, after in await stub.page(since: since, after: after) },
            bundledCorrections: { bundled },
            translationsChanged: translationsChanged
        )
    }

    private func published(
        _ work: String,
        _ key: String,
        _ field: String,
        _ text: String,
        rev: Int,
        layout: String? = nil
    ) -> ContentUpdate {
        ContentUpdate(work: work, key: key, field: field, text: text, layout: layout, rev: rev)
    }

    /// One update of every kind the apps show.
    private func publishedOfEveryKind(rev: Int) -> [ContentUpdate] {
        [
            published("book:book-a", "3", "text", "The third page as published.", rev: rev, layout: "p"),
            published("translation:akram-ut-tarajum-ur", "1:1", "text", "The first ayah as published.", rev: rev),
            published("tafsir:akram-ut-tafaseer-ur", "1:1-3", "text", "The commentary as published.", rev: rev),
            published("hadith:mishkat", Bundled.narrationID, "urduText", "The text as published.", rev: rev),
            published("article:library", Bundled.articleID, "bodyPlainText", "The body as published.", rev: rev),
        ]
    }

    private func assertEveryKindIsPublished(file: StaticString = #filePath, line: UInt = #line) async throws {
        let page = try await pageText(3)
        XCTAssertEqual(page, "The third page as published.", file: file, line: line)
        let layout = try await stored(
            "SELECT layout AS value FROM book_pages WHERE book_id = ? AND page = 3", [.text(Bundled.bookID)]
        )
        XCTAssertEqual(layout, "p", file: file, line: line)
        let translation = try await translationText(1)
        XCTAssertEqual(translation, "The first ayah as published.", file: file, line: line)
        let tafsir = try await stored("SELECT text AS value FROM quran_tafsir")
        XCTAssertEqual(tafsir, "The commentary as published.", file: file, line: line)
        let narration = try await stored("SELECT urdu_text AS value FROM hadith_entries")
        XCTAssertEqual(narration, "The text as published.", file: file, line: line)
        let body = try await stored(
            "SELECT body_plain_text AS value FROM content_items WHERE id = ?", [.text(Bundled.articleID)]
        )
        XCTAssertEqual(body, "The body as published.", file: file, line: line)
    }

    /// Every content table reads exactly as `importBundled` wrote it.
    private func assertContentIsAsBundled(file: StaticString = #filePath, line: UInt = #line) async throws {
        let pages = try await contentRepository.bookPages(bookID: Bundled.bookID)
        XCTAssertEqual(pages, Bundled.pages, file: file, line: line)
        let pageCount = try await rowCount("book_pages")
        XCTAssertEqual(pageCount, Bundled.pages.count, file: file, line: line)

        let translations = try await quranRepository.translations(editionID: Bundled.edition, surahNumber: 1)
        XCTAssertEqual(translations, Bundled.translations, file: file, line: line)
        let translationCount = try await rowCount("quran_translations")
        XCTAssertEqual(translationCount, Bundled.translations.count, file: file, line: line)

        let tafsir = try await quranRepository.tafsir(editionID: Bundled.tafsirEdition, surahNumber: 1)
        XCTAssertEqual(tafsir, Bundled.tafsir, file: file, line: line)
        let tafsirCount = try await rowCount("quran_tafsir")
        XCTAssertEqual(tafsirCount, Bundled.tafsir.count, file: file, line: line)

        let narrationCount = try await rowCount("hadith_entries")
        XCTAssertEqual(narrationCount, 1, file: file, line: line)
        let narration = try await database.connection.query(
            "SELECT text_en, text_ur, urdu_sanad, urdu_text, chapter_title_ur FROM hadith_entries WHERE canonical_id = ?",
            [.text(Bundled.narrationID)]
        )
        XCTAssertEqual(narration.first?.text("text_en"), Bundled.narration.textEnglish, file: file, line: line)
        XCTAssertEqual(narration.first?.text("text_ur"), Bundled.narration.textUrdu, file: file, line: line)
        XCTAssertEqual(narration.first?.text("urdu_sanad"), Bundled.narration.urduSanad, file: file, line: line)
        XCTAssertEqual(narration.first?.text("urdu_text"), Bundled.narration.urduText, file: file, line: line)
        XCTAssertEqual(narration.first?.text("chapter_title_ur"), Bundled.narration.chapterTitleUrdu, file: file, line: line)

        let article = try await contentRepository.item(id: Bundled.articleID)
        XCTAssertEqual(article, Bundled.article, file: file, line: line)
        let itemCount = try await rowCount("content_items")
        XCTAssertEqual(itemCount, 2, file: file, line: line)

        let ayahs = try await quranRepository.ayahs(inSurah: 1)
        XCTAssertEqual(ayahs.map(\.textArabic), [Bundled.ayah], file: file, line: line)
    }

    /// Nothing kept, nothing written, no revision recorded.
    private func assertNothingChanged(file: StaticString = #filePath, line: UInt = #line) async throws {
        let kept = try await store.keptUpdates()
        XCTAssertTrue(kept.isEmpty, file: file, line: line)
        let revision = try await stored(
            "SELECT value FROM key_value WHERE key = ?", [.text(ContentUpdatesStore.Keys.revision)]
        )
        XCTAssertNil(revision, file: file, line: line)
        try await assertContentIsAsBundled(file: file, line: line)
    }

    private func importBundled() async throws {
        try await quranRepository.upsertSurahs([
            QuranSurah(
                id: 1,
                nameArabic: "الفاتحة",
                nameTransliterated: "Al-Fatihah",
                nameEnglish: "The Opening",
                nameUrdu: nil,
                ayahCount: 7,
                revelationPlace: .makkah
            ),
        ])
        try await quranRepository.upsertAyahs([
            QuranAyah(surahNumber: 1, ayahNumber: 1, textArabic: Bundled.ayah),
        ])
        try await quranRepository.upsertEditions([
            QuranEdition(
                id: Bundled.edition, title: "Akram-ut-Tarajum", kind: .translation, language: "en",
                author: nil, sourceUrl: nil, rightsStatus: .publicDomain, isAvailableOffline: true
            ),
        ])
        try await importBundledAgain()
    }

    /// The rows a seed stage writes when it imports again, written as the
    /// stage writes them: translations, tafsir and a collection's narrations
    /// are deleted first.
    private func importBundledAgain() async throws {
        try await contentRepository.upsertItems([Bundled.book, Bundled.article])
        try await contentRepository.upsertBookPages(Bundled.pages)
        try await quranRepository.deleteTranslations(editionID: Bundled.edition)
        try await quranRepository.upsertTranslations(Bundled.translations)
        try await quranRepository.deleteTafsir(editionID: Bundled.tafsirEdition)
        try await quranRepository.upsertTafsir(Bundled.tafsir)
        try await hadithRepository.deleteEntries(bookID: Bundled.collection)
        try await hadithRepository.upsertEntries([Bundled.narration])
    }

    private func pageText(_ page: Int) async throws -> String? {
        try await stored(
            "SELECT text AS value FROM book_pages WHERE book_id = ? AND page = ?",
            [.text(Bundled.bookID), .int(page)]
        )
    }

    private func translationText(_ ayah: Int) async throws -> String? {
        try await stored(
            "SELECT text AS value FROM quran_translations WHERE edition_id = ? AND surah_number = 1 AND ayah_number = ?",
            [.text(Bundled.edition), .int(ayah)]
        )
    }

    /// The `value` column of the first row.
    private func stored(_ sql: String, _ parameters: [SQLValue] = []) async throws -> String? {
        let rows = try await database.connection.query(sql, parameters)
        return rows.first?.text("value")
    }

    private func rowCount(_ table: String) async throws -> Int {
        let rows = try await database.connection.query("SELECT COUNT(*) AS n FROM \(table)")
        return rows.first?.int("n") ?? -1
    }
}

// MARK: - Fixtures

/// The content as a build bundles it, before any update. Plain sentences of
/// the tests' own; the one ayah is the basmalah.
private enum Bundled {
    static let bookID = "book-a"
    static let edition = "akram-ut-tarajum-ur"
    static let tafsirEdition = "akram-ut-tafaseer-ur"
    static let collection = "mishkat"
    static let narrationID = "mishkat|1|1"
    static let articleID = "article-1"
    static let ayah = "بسم الله الرحمن الرحيم"

    static let pages: [BookPage] = [
        BookPage(
            bookID: bookID, page: 3, text: "Heading\n\nThe third page as bundled, with a mistaek.",
            blocks: 2, unresolvedBlocks: 0, layout: "hp"
        ),
        BookPage(
            bookID: bookID, page: 4, text: "Heading\n\nThe fourth page as bundled.",
            blocks: 2, unresolvedBlocks: 0, layout: "hp"
        ),
        BookPage(
            bookID: bookID, page: 5, text: "The fifth page as bundled, which has no layout.",
            blocks: 1, unresolvedBlocks: 0
        ),
    ]

    static let translations: [QuranTranslation] = [
        QuranTranslation(editionID: edition, surahNumber: 1, ayahNumber: 1, text: "The first ayah's translation as bundled."),
        QuranTranslation(editionID: edition, surahNumber: 1, ayahNumber: 2, text: "The second ayah's translation as bundled."),
    ]

    static let tafsir: [QuranTafsir] = [
        QuranTafsir(
            editionID: tafsirEdition, surahNumber: 1, ayahStart: 1, ayahEnd: 3,
            text: "The commentary as bundled.", sourceUrl: nil
        ),
    ]

    static let narration = HadithEntry(
        canonicalID: narrationID,
        bookID: collection,
        displayNumber: "1",
        numberMajor: 1,
        numberMinor: nil,
        sourceSequence: 1,
        textArabic: nil,
        textEnglish: "The narration in English.",
        textUrdu: "The whole Urdu as bundled.",
        urduSanad: "The chain as bundled.",
        urduText: "The text as bundled.",
        chapterTitleUrdu: "The chapter as bundled."
    )

    static let book = ContentItem(
        id: bookID,
        sourceUrl: "https://example.org/book-a",
        type: .book,
        title: "Book A",
        titleUrdu: nil,
        language: "en",
        author: nil,
        category: .books,
        bodyHtml: nil,
        bodyPlainText: nil,
        excerpt: nil,
        publishedAt: nil,
        updatedAt: nil,
        mediaUrls: [],
        downloadUrls: [],
        checksum: nil,
        rightsStatus: .publicDomain
    )

    static let article = ContentItem(
        id: articleID,
        sourceUrl: "https://example.org/article-1",
        type: .article,
        title: "The title as bundled",
        titleUrdu: "The Urdu title as bundled",
        language: "en",
        author: nil,
        category: .articles,
        bodyHtml: "<p>The body as bundled.</p>",
        bodyPlainText: "The body as bundled.",
        excerpt: "The excerpt as bundled.",
        publishedAt: nil,
        updatedAt: nil,
        mediaUrls: [],
        downloadUrls: [],
        checksum: nil,
        rightsStatus: .publicDomain
    )
}

// MARK: - Doubles

/// Stands in for the platform's feed. It answers by the question asked
/// ("since=0", "since=0&after=cursor-1") and remembers every question; one
/// it has no answer for is a request that failed.
private actor FeedStub {
    private var answers: [String: ContentUpdatesPage] = [:]
    private(set) var questions: [String] = []

    func answer(_ question: String, with page: ContentUpdatesPage) {
        answers[question] = page
    }

    func page(since: Int, after: String?) -> ContentUpdatesPage? {
        var question = "since=\(since)"
        if let after { question += "&after=\(after)" }
        questions.append(question)
        return answers[question]
    }

    func forget() {
        questions = []
    }
}

private actor Counter {
    private(set) var value = 0

    func increment() {
        value += 1
    }
}
