import Foundation
import XCTest
@testable import DarulIrfan

/// What a check-in or a word of appreciation quotes: an ayah in the
/// Silsila's Akram-ut-Tarajum, or a narration in its collection's own text,
/// read from the app's own database by reference, in the reading language,
/// and short enough for a notice. The Markaz's pool is read first and the
/// bundled one after it.
///
/// The text is a small database of the tests' own.
final class EncouragementQuotesTests: XCTestCase {

    private var database: AppDatabase!
    private var quranRepository: QuranRepository!
    private var hadithRepository: HadithRepository!
    private var resolver: EncouragementQuoteResolver!

    override func setUp() async throws {
        try await super.setUp()
        database = try await AppDatabase.inMemory()
        quranRepository = QuranRepository(database: database)
        hadithRepository = HadithRepository(database: database)
        resolver = EncouragementQuoteResolver(quranRepository: quranRepository, hadithRepository: hadithRepository)
        try await importText()
    }

    override func tearDown() async throws {
        resolver = nil
        hadithRepository = nil
        quranRepository = nil
        database = nil
        try await super.tearDown()
    }

    // MARK: - An ayah

    /// Akram-ut-Tarajum in the reading language, the reference as the app
    /// writes one, and where the reader opens it.
    func testAnAyahIsQuotedInAkramUtTarajumWithItsReference() async throws {
        let pool = makePool([ayahItem(2, 152, 152)])
        let reference = try XCTUnwrap(AyahRef("2:152")).reference

        let english = await resolver.quote(in: pool, turn: 0, urdu: false)
        XCTAssertEqual(english, EncouragementQuote(text: Fixture.english2152, reference: reference, path: "quran/2/152"))

        let urdu = await resolver.quote(in: pool, turn: 0, urdu: true)
        XCTAssertEqual(urdu, EncouragementQuote(text: Fixture.urdu2152, reference: reference, path: "quran/2/152"))
    }

    /// A correction the Markaz published is written into the same table, so
    /// a notice quotes the corrected words.
    func testAPublishedCorrectionIsWhatANoticeQuotes() async throws {
        try await quranRepository.upsertTranslations([
            QuranTranslation(editionID: "akram-ut-tarajum-en", surahNumber: 2, ayahNumber: 152, text: "The corrected translation."),
        ])
        let quote = await resolver.quote(in: makePool([ayahItem(2, 152, 152)]), turn: 0, urdu: false)
        XCTAssertEqual(quote?.text, "The corrected translation.")
    }

    /// A run is set as Today sets one, each ayah followed by its number, and
    /// opens at its first ayah. It needs every ayah in the reading language.
    func testARunIsQuotedWithEachAyahsNumber() async throws {
        let pool = makePool([ayahItem(33, 41, 42)])

        let urdu = await resolver.quote(in: pool, turn: 0, urdu: true)
        XCTAssertEqual(urdu?.text, "\(Fixture.urdu3341) (41) \(Fixture.urdu3342) (42)")
        XCTAssertEqual(urdu?.reference, AyahRef("33:41-42")?.reference)
        XCTAssertEqual(urdu?.path, "quran/33/41")

        // 33:42 has no English here.
        let english = await resolver.quote(in: pool, turn: 0, urdu: false)
        XCTAssertNil(english)
    }

    /// A notice shows a few lines: a quote longer than the limit in the
    /// reading language is passed over for the next.
    func testAQuoteTooLongForANoticeIsPassedOver() async throws {
        // 73:8 is one letter over the limit in English here, and exactly at
        // it in Urdu.
        let pool = makePool([ayahItem(73, 8, 8), ayahItem(2, 152, 152)])

        let english = await resolver.quote(in: pool, turn: 0, urdu: false)
        XCTAssertEqual(english?.path, "quran/2/152")

        let urdu = await resolver.quote(in: pool, turn: 0, urdu: true)
        XCTAssertEqual(urdu?.path, "quran/73/8")
        XCTAssertEqual(urdu?.text.count, EncouragementRules.longestQuote)

        let none = await resolver.quote(in: makePool([ayahItem(73, 8, 8)]), turn: 0, urdu: false)
        XCTAssertNil(none, "With nothing short enough there is no quote")
    }

    /// The notices quote the Qur'an and the Hadith: a saying is passed over
    /// and takes no turn. No pool, or an empty one, gives nothing.
    func testASayingIsNeverQuoted() async throws {
        let found = await resolver.quote(in: makePool([saying, ayahItem(2, 152, 152)]), turn: 0, urdu: false)
        XCTAssertEqual(found?.path, "quran/2/152")

        let onlyASaying = await resolver.quote(in: makePool([saying]), turn: 0, urdu: false)
        XCTAssertNil(onlyASaying)
        let empty = await resolver.quote(in: makePool([]), turn: 0, urdu: false)
        XCTAssertNil(empty)
        let noPool = await resolver.quote(in: nil, turn: 0, urdu: false)
        XCTAssertNil(noPool)
    }

    /// The turn says where in the pool a notice starts: from there it goes
    /// forward and wraps, and an ayah that does not resolve is passed over.
    func testTheTurnSaysWhichQuoteANoticeCarries() async throws {
        let pool = makePool([ayahItem(2, 152, 152), saying, ayahItem(2, 153, 153)])
        var paths: [String?] = []
        for turn in [0, 1, 2, 3, -1] {
            let quote = await resolver.quote(in: pool, turn: turn, urdu: false)
            paths.append(quote?.path)
        }
        XCTAssertEqual(paths, ["quran/2/152", "quran/2/153", "quran/2/152", "quran/2/153", "quran/2/153"])

        let unresolved = makePool([ayahItem(2, 152, 152), ayahItem(99, 1, 1)])
        let wrapped = await resolver.quote(in: unresolved, turn: 1, urdu: false)
        XCTAssertEqual(wrapped?.path, "quran/2/152")
    }

    // MARK: - A narration

    /// The narration's own text in the reading language, with the
    /// collection's name and the narration's number. The app has no page
    /// that opens at a narration from a notice, so it has no path.
    func testANarrationIsQuotedInTheReadingLanguage() async throws {
        let pool = makePool([hadithItem("muslim|1|1")])

        let english = await resolver.quote(in: pool, turn: 0, urdu: false)
        XCTAssertEqual(english, EncouragementQuote(
            text: "The first narration in English.", reference: "\(Fixture.collectionEnglish) 1", path: nil
        ))

        let urdu = await resolver.quote(in: pool, turn: 0, urdu: true)
        XCTAssertEqual(urdu, EncouragementQuote(
            text: Fixture.firstNarrationUrdu, reference: "\(Fixture.collectionUrdu) 1", path: nil
        ))
    }

    /// An Urdu reader is quoted a narration only when it has Urdu, another
    /// reader only when it has English; where the collection keeps the
    /// chain of narrators apart, the Urdu is the narration without it.
    func testANarrationWithoutTheReadingLanguageIsPassedOver() async throws {
        // 2 has Urdu only, with its chain kept apart; 3 has English only.
        let pool = makePool([hadithItem("muslim|2|2"), hadithItem("muslim|3|3"), hadithItem("muslim|404|404")])

        let english = await resolver.quote(in: pool, turn: 0, urdu: false)
        XCTAssertEqual(english?.text, "The third narration in English.")

        let urdu = await resolver.quote(in: pool, turn: 1, urdu: true)
        XCTAssertEqual(urdu?.text, Fixture.secondNarrationUrdu, "From the second item an Urdu reader goes on, wrapping, to the first")
        XCTAssertEqual(urdu?.reference, "\(Fixture.collectionUrdu) 2")

        let unknown = await resolver.quote(in: makePool([hadithItem("muslim|404|404")]), turn: 0, urdu: false)
        XCTAssertNil(unknown)
    }

    // MARK: - The Markaz's pool and the bundled one

    /// The Markaz's pool of the same id is read first; where it gives this
    /// reader nothing (it is not there, it holds only sayings, or nothing
    /// in it is short enough), the bundled pool still gives the quote.
    func testTheMarkazsPoolIsReadFirstAndTheBundledOneAfterIt() async throws {
        let bundled = ContentPoolsDocument(revision: 1, pools: [
            ContentPool(id: "notice-salah", title: "Bundled", items: [ayahItem(2, 152, 152)]),
            ContentPool(id: "notice-zikr", title: "Bundled", items: [ayahItem(2, 152, 152)]),
            ContentPool(id: "notice-praise", title: "Bundled", items: [ayahItem(2, 152, 152)]),
        ])
        let markaz = ContentPoolsDocument(revision: 9, pools: [
            ContentPool(id: "notice-salah", title: "Markaz", items: [ayahItem(2, 153, 153)]),
            ContentPool(id: "notice-zikr", title: "Markaz", items: [saying]),
            ContentPool(id: "notice-praise", title: "Markaz", items: [ayahItem(73, 8, 8)]),
        ])
        func path(_ id: String, markaz: ContentPoolsDocument) async -> String? {
            await resolver.quote(pool: id, turn: 0, urdu: false, markaz: markaz, bundled: bundled)?.path
        }

        let fromTheMarkaz = await path("notice-salah", markaz: markaz)
        XCTAssertEqual(fromTheMarkaz, "quran/2/153")
        let onlySayings = await path("notice-zikr", markaz: markaz)
        XCTAssertEqual(onlySayings, "quran/2/152")
        let tooLong = await path("notice-praise", markaz: markaz)
        XCTAssertEqual(tooLong, "quran/2/152")
        let noFeedYet = await path("notice-salah", markaz: .empty)
        XCTAssertEqual(noFeedYet, "quran/2/152")
        let inNeither = await path("notice-steadfast", markaz: markaz)
        XCTAssertNil(inNeither)
    }

    // MARK: - As a notice sets it

    /// The reference comes first, on a line of its own, so that a notice
    /// cut short on a locked screen still says whose words they are; its
    /// numbers stay together in right-to-left text.
    func testTheReferenceComesFirstOnALineOfItsOwn() {
        let body = EncouragementQuotes.body(
            EncouragementQuote(text: "The words.", reference: "Qur'an 2:152", path: "quran/2/152")
        )
        let lines = body.components(separatedBy: "\n")
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines.first, "Qur'an " + BookTextDrawing.isolateStart + "2:152" + BookTextDrawing.isolateEnd)
        XCTAssertEqual(lines.last, "The words.")

        XCTAssertEqual(EncouragementQuotes.body(nil), "")
    }

    // MARK: - The pools this build bundles

    /// `notices.json` reads, has the four pools, and every ayah in them can
    /// be quoted in both languages: Akram-ut-Tarajum has it, and it is
    /// short enough for a notice.
    func testTheBundledPoolsHoldAyatANoticeCanQuoteInBothLanguages() throws {
        try XCTSkipIf(
            SeedBundle.manifest() == nil,
            "SeedData resources are not visible to this test host; skipping bundle-dependent seed test"
        )
        let bundled = EncouragementQuotes.bundled
        XCTAssertGreaterThan(bundled.revision, 0, "notices.json is in the bundle and reads")

        var tarajum: [String: String] = [:]
        for row in SeedBundle.quranTranslations() where row.editionID.hasPrefix("akram-ut-tarajum-") {
            tarajum["\(row.editionID)|\(row.surahNumber)|\(row.ayahNumber)"] = row.text
        }

        for id in EncouragementRules.Pool.all {
            let pool = try XCTUnwrap(bundled.pool(id), id)
            XCTAssertGreaterThanOrEqual(pool.items.count, 3, "\(id): the notices of a day carry different words")
            for item in pool.items {
                guard case .ayah(let surah, let from, let to) = item.content else {
                    XCTFail("\(id) \(item.id): the bundled pools hold ayat")
                    continue
                }
                for edition in ["akram-ut-tarajum-en", "akram-ut-tarajum-ur"] {
                    let each = (from...to).compactMap { tarajum["\(edition)|\(surah)|\($0)"] }
                    XCTAssertEqual(each.count, to - from + 1, "\(id) \(surah):\(from)-\(to) in \(edition)")
                    let ayah = ZikrPoolAyah(
                        surah: surah, from: from, to: to, arabic: [], translations: each, isUrdu: edition.hasSuffix("ur")
                    )
                    let quote = ZikrPoolRules.translation(of: ayah, first: each.count)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    XCTAssertFalse(quote.isEmpty, "\(id) \(surah):\(from)-\(to) in \(edition)")
                    XCTAssertLessThanOrEqual(
                        quote.count, EncouragementRules.longestQuote, "\(id) \(surah):\(from)-\(to) in \(edition)"
                    )
                }
            }
        }
        // One ayah for each of a day's five prayers.
        XCTAssertGreaterThanOrEqual(bundled.pool(EncouragementRules.Pool.salah)?.items.count ?? 0, 5)
    }

    // MARK: - Helpers

    private var saying: ContentPoolItem {
        ContentPoolItem(id: "s", content: .saying(ContentPoolSaying(urdu: "قول", english: "A saying")))
    }

    private func makePool(_ items: [ContentPoolItem]) -> ContentPool {
        ContentPool(id: "notice-salah", title: "Prayer check-ins", items: items)
    }

    private func ayahItem(_ surah: Int, _ from: Int, _ to: Int) -> ContentPoolItem {
        ContentPoolItem(id: "pi-\(surah)-\(from)-\(to)", content: .ayah(surah: surah, from: from, to: to))
    }

    private func hadithItem(_ ref: String) -> ContentPoolItem {
        ContentPoolItem(id: "pi-\(ref)", content: .hadith(ref: ref))
    }

    private func importText() async throws {
        try await quranRepository.upsertSurahs([
            surah(2, "البقرة", "Al-Baqarah", 286),
            surah(33, "الأحزاب", "Al-Ahzab", 73),
            surah(73, "المزمل", "Al-Muzzammil", 20),
        ])
        try await quranRepository.upsertAyahs([
            QuranAyah(surahNumber: 2, ayahNumber: 152, textArabic: Fixture.arabic),
            QuranAyah(surahNumber: 2, ayahNumber: 153, textArabic: Fixture.arabic),
            QuranAyah(surahNumber: 33, ayahNumber: 41, textArabic: Fixture.arabic),
            QuranAyah(surahNumber: 33, ayahNumber: 42, textArabic: Fixture.arabic),
            QuranAyah(surahNumber: 73, ayahNumber: 8, textArabic: Fixture.arabic),
        ])
        try await quranRepository.upsertEditions([
            edition("akram-ut-tarajum-en", language: "en"),
            edition("akram-ut-tarajum-ur", language: "ur"),
        ])
        // 33:42 has no English here.
        try await quranRepository.upsertTranslations([
            QuranTranslation(editionID: "akram-ut-tarajum-en", surahNumber: 2, ayahNumber: 152, text: Fixture.english2152),
            QuranTranslation(editionID: "akram-ut-tarajum-en", surahNumber: 2, ayahNumber: 153, text: Fixture.english2153),
            QuranTranslation(editionID: "akram-ut-tarajum-en", surahNumber: 33, ayahNumber: 41, text: Fixture.english3341),
            QuranTranslation(editionID: "akram-ut-tarajum-en", surahNumber: 73, ayahNumber: 8, text: Fixture.overTheLimit),
            QuranTranslation(editionID: "akram-ut-tarajum-ur", surahNumber: 2, ayahNumber: 152, text: Fixture.urdu2152),
            QuranTranslation(editionID: "akram-ut-tarajum-ur", surahNumber: 2, ayahNumber: 153, text: Fixture.urdu2153),
            QuranTranslation(editionID: "akram-ut-tarajum-ur", surahNumber: 33, ayahNumber: 41, text: Fixture.urdu3341),
            QuranTranslation(editionID: "akram-ut-tarajum-ur", surahNumber: 33, ayahNumber: 42, text: Fixture.urdu3342),
            QuranTranslation(editionID: "akram-ut-tarajum-ur", surahNumber: 73, ayahNumber: 8, text: Fixture.atTheLimit),
        ])

        try await hadithRepository.upsertBooks([
            HadithBook(
                id: "muslim", titleEnglish: Fixture.collectionEnglish, titleUrdu: Fixture.collectionUrdu, hadithCount: 3,
                hasArabic: true, hasEnglish: true, hasUrdu: true, sectionCount: 0, sections: nil
            ),
        ])
        // 2 has Urdu only, with its chain of narrators kept apart; 3 has
        // English only.
        var second = narration(2, english: nil, urdu: Fixture.chainUrdu + " " + Fixture.secondNarrationUrdu)
        second.urduSanad = Fixture.chainUrdu
        second.urduText = Fixture.secondNarrationUrdu
        try await hadithRepository.upsertEntries([
            narration(1, english: "The first narration in English.", urdu: Fixture.firstNarrationUrdu),
            second,
            narration(3, english: "The third narration in English.", urdu: nil),
        ])
    }

    private func surah(_ number: Int, _ arabic: String, _ name: String, _ ayat: Int) -> QuranSurah {
        QuranSurah(
            id: number, nameArabic: arabic, nameTransliterated: name, nameEnglish: name,
            nameUrdu: nil, ayahCount: ayat, revelationPlace: .makkah
        )
    }

    private func edition(_ id: String, language: String) -> QuranEdition {
        QuranEdition(
            id: id, title: "Akram-ut-Tarajum", kind: .translation, language: language,
            author: nil, sourceUrl: nil, rightsStatus: .publicDomain, isAvailableOffline: true
        )
    }

    private func narration(_ number: Int, english: String?, urdu: String?) -> HadithEntry {
        HadithEntry(
            canonicalID: "muslim|\(number)|\(number)",
            bookID: "muslim",
            displayNumber: "\(number)",
            numberMajor: number,
            numberMinor: nil,
            sourceSequence: number,
            textArabic: Fixture.arabic,
            textEnglish: english,
            textUrdu: urdu
        )
    }
}

// MARK: - Fixtures

/// Plain sentences of the tests' own stand for the translations and the
/// narrations, and one short word of the tests' own for every Arabic text:
/// these tests are about which rows are read and how long they are, never
/// about what an ayah or a narration says.
private enum Fixture {
    static let arabic = "الأول"

    static let english2152 = "The translation of 2:152 in English."
    static let english2153 = "The translation of 2:153 in English."
    static let english3341 = "The translation of 33:41 in English."

    static let urdu2152 = "2:152 کا ترجمہ"
    static let urdu2153 = "2:153 کا ترجمہ"
    static let urdu3341 = "33:41 کا ترجمہ"
    static let urdu3342 = "33:42 کا ترجمہ"

    /// One letter longer than a notice quotes, and exactly as long as one
    /// may be.
    static let overTheLimit = String(repeating: "a", count: EncouragementRules.longestQuote + 1)
    static let atTheLimit = String(repeating: "ب", count: EncouragementRules.longestQuote)

    static let collectionEnglish = "Sahih Muslim"
    static let collectionUrdu = "صحیح مسلم"

    static let firstNarrationUrdu = "پہلی حدیث اردو میں۔"
    static let secondNarrationUrdu = "دوسری حدیث اردو میں۔"
    static let chainUrdu = "راوی نے بیان کیا:"
}
