import Foundation
import XCTest
@testable import DarulIrfan

/// Today's Ayah of the Day, Hadith of the Day and Aqwal-e-Sheikh draw from
/// pool `today` (owner, 2026-12-05): the day's item of each kind by the
/// pools' day rule, in the reading language, and for each kind the bundled
/// list by Today's own rule when the pool gives nothing that reader can be
/// shown. The widgets' days ahead are the same answer for each day.
///
/// The text is a small database of the tests' own. Days are counted in
/// Karachi from 1 January 2026, which is day 0 of a pool's list.
final class TodayDailyItemsTests: XCTestCase {

    private var database: AppDatabase!
    private var quranRepository: QuranRepository!
    private var hadithRepository: HadithRepository!

    private var quran: any QuranRepositoryProtocol { quranRepository }
    private var hadith: any HadithRepositoryProtocol { hadithRepository }
    private let karachi = TestDates.karachi

    override func setUp() async throws {
        try await super.setUp()
        database = try await AppDatabase.inMemory()
        quranRepository = QuranRepository(database: database)
        hadithRepository = HadithRepository(database: database)
        try await importText()
    }

    override func tearDown() async throws {
        hadithRepository = nil
        quranRepository = nil
        database = nil
        try await super.tearDown()
    }

    // MARK: - The day's ayah

    /// The pool's ayah for the day, as Today's card takes one: the mushaf's
    /// Arabic, Akram-ut-Tarajum in the reading language, and the reference
    /// and id written as the bundled list writes them.
    func testTheDaysAyahIsPoolTodaysWhenItHasOne() async throws {
        let pools = document(today: [ayahItem(13, 28, 28), ayahItem(2, 152, 152)])
        let bundled = bundledAyat

        let first = await TodayDailyItems.ayah(
            on: day(0), urdu: false, pools: pools, repository: quran, timeZone: karachi, bundled: { bundled }
        )
        XCTAssertEqual(first, DailyAyah(
            id: "13:28", surah: 13, ayahStart: 28, ayahEnd: 28, reference: "Qur'an 13:28",
            arabic: Fixture.arabic1328, english: Fixture.english1328, urdu: nil, theme: nil
        ))

        let second = await TodayDailyItems.ayah(
            on: day(1), urdu: false, pools: pools, repository: quran, timeZone: karachi, bundled: { bundled }
        )
        XCTAssertEqual(second?.id, "2:152")
        XCTAssertEqual(second?.english, Fixture.english2152)

        let third = await TodayDailyItems.ayah(
            on: day(2), urdu: false, pools: pools, repository: quran, timeZone: karachi, bundled: { bundled }
        )
        XCTAssertEqual(third?.id, "13:28", "Past the end of the list it starts again")

        let urdu = await TodayDailyItems.ayah(
            on: day(0), urdu: true, pools: pools, repository: quran, timeZone: karachi, bundled: { bundled }
        )
        XCTAssertEqual(urdu?.id, "13:28")
        XCTAssertEqual(urdu?.urdu, Fixture.urdu1328)
        XCTAssertNil(urdu?.english, "Only the reading language is carried")
        XCTAssertEqual(urdu?.translation(for: .urdu), Fixture.urdu1328)
    }

    /// A run of ayat is carried as the card shows a run: the Arabic joined,
    /// each ayah's translation followed by its number.
    func testARunOfAyatIsCarriedAsTheCardShowsOne() async throws {
        let pools = document(today: [ayahItem(33, 41, 42)])
        let bundled = bundledAyat
        let run = await TodayDailyItems.ayah(
            on: day(0), urdu: true, pools: pools, repository: quran, timeZone: karachi, bundled: { bundled }
        )
        XCTAssertEqual(run, DailyAyah(
            id: "33:41-42", surah: 33, ayahStart: 41, ayahEnd: 42, reference: "Qur'an 33:41-42",
            arabic: "\(Fixture.arabic3341) \(Fixture.arabic3342)",
            english: nil,
            urdu: "\(Fixture.urdu3341) (41) \(Fixture.urdu3342) (42)",
            theme: nil
        ))
    }

    /// An ayah of the pool that cannot be shown to this reader is passed
    /// over for the next of the pool, before any bundled list is used.
    func testAPoolAyahThatCannotBeShownIsPassedOverForTheNext() async throws {
        // 33:42 has no English here.
        let pools = document(today: [ayahItem(33, 41, 42), ayahItem(2, 152, 152)])
        let bundled = bundledAyat
        let english = await TodayDailyItems.ayah(
            on: day(0), urdu: false, pools: pools, repository: quran, timeZone: karachi, bundled: { bundled }
        )
        XCTAssertEqual(english?.id, "2:152")
        let urdu = await TodayDailyItems.ayah(
            on: day(0), urdu: true, pools: pools, repository: quran, timeZone: karachi, bundled: { bundled }
        )
        XCTAssertEqual(urdu?.id, "33:41-42")
    }

    /// When the pool gives no ayah (no pool `today`, none of that kind, none
    /// that can be shown to this reader) the card shows what it showed
    /// before: the bundled list's ayah, by Today's own rule.
    func testWhenThePoolGivesNoAyahTheBundledListIsUsedAsBefore() async throws {
        let bundled = bundledAyat
        let date = day(3)
        let asBefore = try XCTUnwrap(DailySelector.pick(bundled, for: date, stream: .ayah, timeZone: karachi))

        // Pool `zikr` is the Zikr page's, never Today's.
        let onlyZikr = ContentPoolsDocument(revision: 5, pools: [
            ContentPool(id: "zikr", title: "Zikr", items: [ayahItem(13, 28, 28)]),
        ])
        let noSuchKind = document(today: [hadithItem("muslim|1|1")])
        let unresolved = document(today: [ayahItem(99, 1, 1)])
        let notInEnglish = document(today: [ayahItem(33, 41, 42)])
        for pools in [ContentPoolsDocument.empty, onlyZikr, noSuchKind, unresolved, notInEnglish] {
            let chosen = await TodayDailyItems.ayah(
                on: date, urdu: false, pools: pools, repository: quran, timeZone: karachi, bundled: { bundled }
            )
            XCTAssertEqual(chosen, asBefore)
        }

        // What an English reader cannot be shown, an Urdu reader can.
        let inUrdu = await TodayDailyItems.ayah(
            on: date, urdu: true, pools: notInEnglish, repository: quran, timeZone: karachi, bundled: { bundled }
        )
        XCTAssertEqual(inUrdu?.id, "33:41-42")

        // Without the database nothing of the pool resolves.
        let withoutDatabase = await TodayDailyItems.ayah(
            on: date, urdu: false, pools: document(today: [ayahItem(13, 28, 28)]),
            repository: nil, timeZone: karachi, bundled: { bundled }
        )
        XCTAssertEqual(withoutDatabase, asBefore)

        let nothing = await TodayDailyItems.ayah(
            on: date, urdu: false, pools: .empty, repository: quran, timeZone: karachi, bundled: { [] }
        )
        XCTAssertNil(nothing)
    }

    // MARK: - The widgets' days ahead

    /// The widgets' days ahead are day N+1, N+2 and on of the same list,
    /// each the answer Today's card gives on that day.
    func testTheDaysAheadFollowTheSameList() async throws {
        let pools = document(today: [ayahItem(13, 28, 28), ayahItem(2, 152, 152), ayahItem(33, 41, 42)])
        let bundled = bundledAyat
        let morning = TestDates.make(year: 2026, month: 1, day: 1, hour: 8, minute: 0, timeZone: karachi)

        let urdu = await TodayDailyItems.ayat(
            from: morning, days: 5, urdu: true, pools: pools, repository: quran, timeZone: karachi, bundled: { bundled }
        )
        XCTAssertEqual(urdu.map { $0.ayah.id }, ["13:28", "2:152", "33:41-42", "13:28", "2:152"])
        XCTAssertEqual(urdu.map { $0.noon }, (0..<5).map { day($0) }, "Each is for the noon of its own day")
        XCTAssertEqual(
            urdu.map { PrayerWidgetSnapshot.dayKey(for: $0.noon, in: karachi) },
            ["2026-01-01", "2026-01-02", "2026-01-03", "2026-01-04", "2026-01-05"]
        )
        for entry in urdu {
            let onThatDay = await TodayDailyItems.ayah(
                on: entry.noon, urdu: true, pools: pools, repository: quran, timeZone: karachi, bundled: { bundled }
            )
            XCTAssertEqual(entry.ayah, onThatDay)
        }

        // The third day's run has no English: that day goes forward to the
        // next that can be shown, as Today's card does.
        let english = await TodayDailyItems.ayat(
            from: morning, days: 5, urdu: false, pools: pools, repository: quran, timeZone: karachi, bundled: { bundled }
        )
        XCTAssertEqual(english.map { $0.ayah.id }, ["13:28", "2:152", "13:28", "13:28", "2:152"])

        let none = await TodayDailyItems.ayat(
            from: morning, days: 0, urdu: true, pools: pools, repository: quran, timeZone: karachi, bundled: { bundled }
        )
        XCTAssertTrue(none.isEmpty)
    }

    /// Without a pool the days ahead are the bundled list's, each chosen as
    /// before.
    func testWithoutThePoolTheDaysAheadAreTheBundledLists() async throws {
        let bundled = bundledAyat
        let morning = TestDates.make(year: 2026, month: 1, day: 1, hour: 8, minute: 0, timeZone: karachi)
        let ahead = await TodayDailyItems.ayat(
            from: morning, days: 4, urdu: false, pools: .empty, repository: quran, timeZone: karachi, bundled: { bundled }
        )
        let asBefore = (0..<4).compactMap {
            DailySelector.pick(bundled, for: day($0), stream: .ayah, timeZone: karachi)
        }
        XCTAssertEqual(ahead.map { $0.ayah }, asBefore)
        XCTAssertEqual(ahead.count, 4)
    }

    /// A day the widgets already hold is kept only while it holds the ayah
    /// that day is to show, in the language asked for: another ayah (the
    /// pool changed) or another language is read again.
    func testAWrittenDayIsKeptOnlyWithTheAyahItIsToShow() {
        let written = WidgetDailyAyah(
            surah: 33, ayahStart: 41, ayahEnd: 42, arabic: "a", translation: "t", reference: "r", languageCode: "ur"
        )
        let same = DailyAyah(
            id: "33:41-42", surah: 33, ayahStart: 41, ayahEnd: 42, reference: "Qur'an 33:41-42",
            arabic: "a", english: nil, urdu: "t", theme: nil
        )
        var shorter = same
        shorter.ayahEnd = 41
        var other = same
        other.surah = 2

        XCTAssertTrue(WidgetAyahSync.keeps(written, for: same, language: "ur"))
        XCTAssertFalse(WidgetAyahSync.keeps(written, for: same, language: "en"))
        XCTAssertFalse(WidgetAyahSync.keeps(written, for: shorter, language: "ur"))
        XCTAssertFalse(WidgetAyahSync.keeps(written, for: other, language: "ur"))
    }

    // MARK: - The day's narration

    /// The pool's narration for the day, for an Urdu reader only one with
    /// Urdu and for another reader only one with English.
    func testTheDaysNarrationIsPoolTodays() async throws {
        // 1 has both languages, 3 has English only.
        let pools = document(today: [hadithItem("muslim|1|1"), hadithItem("muslim|3|3")])

        let first = await TodayDailyItems.pooledHadith(
            on: day(0), urdu: false, pools: pools, repository: hadith, timeZone: karachi
        )
        XCTAssertEqual(first?.id, "muslim|1|1")
        XCTAssertEqual(first?.translation, "The first narration in English.")
        XCTAssertEqual(first?.book.id, "muslim")
        XCTAssertEqual(first?.number, "1")

        let second = await TodayDailyItems.pooledHadith(
            on: day(1), urdu: false, pools: pools, repository: hadith, timeZone: karachi
        )
        XCTAssertEqual(second?.id, "muslim|3|3")

        let urdu = await TodayDailyItems.pooledHadith(
            on: day(1), urdu: true, pools: pools, repository: hadith, timeZone: karachi
        )
        XCTAssertEqual(urdu?.id, "muslim|1|1", "The day's own has no Urdu: it goes on, wrapping, to the first")
        XCTAssertEqual(urdu?.translation, "پہلی حدیث اردو میں۔")
        XCTAssertEqual(urdu?.isUrdu, true)
    }

    /// When the pool gives no narration the card chooses as it did: there
    /// is nothing of the pool to show.
    func testWhenThePoolGivesNoNarrationThereIsNoneOfThePools() async throws {
        let onlyZikr = ContentPoolsDocument(revision: 5, pools: [
            ContentPool(id: "zikr", title: "Zikr", items: [hadithItem("muslim|1|1")]),
        ])
        let noSuchKind = document(today: [ayahItem(13, 28, 28)])
        let unknown = document(today: [hadithItem("muslim|404|404")])
        for pools in [ContentPoolsDocument.empty, onlyZikr, noSuchKind, unknown] {
            let pooled = await TodayDailyItems.pooledHadith(
                on: day(0), urdu: false, pools: pools, repository: hadith, timeZone: karachi
            )
            XCTAssertNil(pooled)
        }

        // 3 has English only: nothing for an Urdu reader.
        let englishOnly = document(today: [hadithItem("muslim|3|3")])
        let forUrdu = await TodayDailyItems.pooledHadith(
            on: day(0), urdu: true, pools: englishOnly, repository: hadith, timeZone: karachi
        )
        XCTAssertNil(forUrdu)

        let withoutDatabase = await TodayDailyItems.pooledHadith(
            on: day(0), urdu: false, pools: document(today: [hadithItem("muslim|1|1")]),
            repository: nil, timeZone: karachi
        )
        XCTAssertNil(withoutDatabase)
    }

    // MARK: - The day's saying

    /// The pool's saying for the day in the reading language, with that
    /// language's attribution, as the Aqwal-e-Sheikh card takes one.
    func testTheDaysSayingIsPoolTodaysInTheReadingLanguage() {
        let pools = document(today: [
            sayingItem("s-a", ContentPoolSaying(english: "Only in English", attributionEnglish: "Where A was said")),
            sayingItem("s-b", ContentPoolSaying(
                urdu: "قول", english: "A saying",
                attributionUrdu: "حوالہ", attributionEnglish: "Where B was said", link: "https://example.org/b"
            )),
        ])

        let english = TodayDailyItems.saying(
            on: day(0), urdu: false, pools: pools, timeZone: karachi, bundled: { _ in [] }
        )
        XCTAssertEqual(english, DailyInspiration(
            id: "s-a", kind: .aqwalESheikh, text: "Only in English",
            attribution: "Where A was said", sourceUrl: nil, rightsStatus: nil
        ))

        let next = TodayDailyItems.saying(
            on: day(1), urdu: false, pools: pools, timeZone: karachi, bundled: { _ in [] }
        )
        XCTAssertEqual(next?.id, "s-b")
        XCTAssertEqual(next?.text, "A saying")
        XCTAssertEqual(next?.sourceUrl, "https://example.org/b")

        // The day's own has no Urdu: an Urdu reader is shown the next.
        let urdu = TodayDailyItems.saying(
            on: day(0), urdu: true, pools: pools, timeZone: karachi, bundled: { _ in [] }
        )
        XCTAssertEqual(urdu, DailyInspiration(
            id: "s-b", kind: .aqwalESheikh, text: "قول",
            attribution: "حوالہ", sourceUrl: "https://example.org/b", rightsStatus: nil
        ))
    }

    /// A saying without an attribution in the reading language is shown
    /// with none: the other language's is not borrowed.
    func testASayingKeepsOnlyItsOwnLanguagesAttribution() {
        let pools = document(today: [
            sayingItem("s-a", ContentPoolSaying(urdu: "قول", english: "A saying", attributionUrdu: "حوالہ")),
        ])
        let english = TodayDailyItems.saying(
            on: day(0), urdu: false, pools: pools, timeZone: karachi, bundled: { _ in [] }
        )
        XCTAssertEqual(english?.text, "A saying")
        XCTAssertEqual(english?.attribution, "")
    }

    /// When the pool gives no saying in the reading language the card shows
    /// the bundled Aqwal of that language, chosen as before.
    func testWhenThePoolGivesNoSayingTheBundledAqwalIsUsedAsBefore() throws {
        let englishList = [bundledSaying("e1", "First"), bundledSaying("e2", "Second"), bundledSaying("e3", "Third")]
        let urduList = [bundledSaying("u1", "پہلا"), bundledSaying("u2", "دوسرا")]
        let date = day(4)
        let englishAsBefore = try XCTUnwrap(DailySelector.pick(englishList, for: date, stream: .aqwal, timeZone: karachi))
        let urduAsBefore = try XCTUnwrap(DailySelector.pick(urduList, for: date, stream: .aqwal, timeZone: karachi))

        let onlyZikr = ContentPoolsDocument(revision: 5, pools: [
            ContentPool(id: "zikr", title: "Zikr", items: [sayingItem("z", ContentPoolSaying(english: "On Zikr"))]),
        ])
        let noSuchKind = document(today: [ayahItem(13, 28, 28)])
        let onlyInUrdu = document(today: [sayingItem("s", ContentPoolSaying(urdu: "قول"))])
        for pools in [ContentPoolsDocument.empty, onlyZikr, noSuchKind, onlyInUrdu] {
            let chosen = TodayDailyItems.saying(
                on: date, urdu: false, pools: pools, timeZone: karachi, bundled: { $0 ? urduList : englishList }
            )
            XCTAssertEqual(chosen, englishAsBefore)
        }

        // The bundled list is the reading language's own.
        let urdu = TodayDailyItems.saying(
            on: date, urdu: true, pools: .empty, timeZone: karachi, bundled: { $0 ? urduList : englishList }
        )
        XCTAssertEqual(urdu, urduAsBefore)

        // What an English reader cannot be shown, an Urdu reader is.
        let pooled = TodayDailyItems.saying(
            on: date, urdu: true, pools: onlyInUrdu, timeZone: karachi, bundled: { $0 ? urduList : englishList }
        )
        XCTAssertEqual(pooled?.id, "s")
    }

    // MARK: - Helpers

    /// Noon in Karachi, `offset` days after 1 January 2026: day `offset` of
    /// a pool's list.
    private func day(_ offset: Int) -> Date {
        TestDates.make(year: 2026, month: 1, day: 1 + offset, hour: 12, minute: 0, timeZone: karachi)
    }

    private func document(today items: [ContentPoolItem]) -> ContentPoolsDocument {
        ContentPoolsDocument(revision: 5, pools: [
            // The Zikr page's pool, which Today never reads.
            ContentPool(id: "zikr", title: "Zikr", items: [ayahItem(2, 152, 152)]),
            ContentPool(id: "today", title: "Today", items: items),
        ])
    }

    private func ayahItem(_ surah: Int, _ from: Int, _ to: Int) -> ContentPoolItem {
        ContentPoolItem(id: "pi-\(surah)-\(from)-\(to)", content: .ayah(surah: surah, from: from, to: to))
    }

    private func hadithItem(_ ref: String) -> ContentPoolItem {
        ContentPoolItem(id: "pi-\(ref)", content: .hadith(ref: ref))
    }

    private func sayingItem(_ id: String, _ saying: ContentPoolSaying) -> ContentPoolItem {
        ContentPoolItem(id: id, content: .saying(saying))
    }

    /// A bundled list of the tests' own, none of it in the pool.
    private var bundledAyat: [DailyAyah] {
        (1...5).map { number in
            DailyAyah(
                id: "1:\(number)", surah: 1, ayahStart: number, ayahEnd: number, reference: "Qur'an 1:\(number)",
                arabic: "bundled \(number)", english: "Bundled \(number)", urdu: "بنڈل \(number)", theme: nil
            )
        }
    }

    private func bundledSaying(_ id: String, _ text: String) -> DailyInspiration {
        DailyInspiration(id: id, kind: .aqwalESheikh, text: text, attribution: "Bundled", sourceUrl: nil, rightsStatus: nil)
    }

    private func importText() async throws {
        try await quranRepository.upsertSurahs([
            surah(2, "البقرة", "Al-Baqarah", 286),
            surah(13, "الرعد", "Ar-Ra'd", 43),
            surah(33, "الأحزاب", "Al-Ahzab", 73),
        ])
        try await quranRepository.upsertAyahs([
            QuranAyah(surahNumber: 2, ayahNumber: 152, textArabic: Fixture.arabic2152),
            QuranAyah(surahNumber: 13, ayahNumber: 28, textArabic: Fixture.arabic1328),
            QuranAyah(surahNumber: 33, ayahNumber: 41, textArabic: Fixture.arabic3341),
            QuranAyah(surahNumber: 33, ayahNumber: 42, textArabic: Fixture.arabic3342),
        ])
        try await quranRepository.upsertEditions([
            edition("akram-ut-tarajum-en", language: "en"),
            edition("akram-ut-tarajum-ur", language: "ur"),
        ])
        // 33:42 has no English here.
        try await quranRepository.upsertTranslations([
            QuranTranslation(editionID: "akram-ut-tarajum-en", surahNumber: 2, ayahNumber: 152, text: Fixture.english2152),
            QuranTranslation(editionID: "akram-ut-tarajum-en", surahNumber: 13, ayahNumber: 28, text: Fixture.english1328),
            QuranTranslation(editionID: "akram-ut-tarajum-en", surahNumber: 33, ayahNumber: 41, text: Fixture.english3341),
            QuranTranslation(editionID: "akram-ut-tarajum-ur", surahNumber: 2, ayahNumber: 152, text: Fixture.urdu2152),
            QuranTranslation(editionID: "akram-ut-tarajum-ur", surahNumber: 13, ayahNumber: 28, text: Fixture.urdu1328),
            QuranTranslation(editionID: "akram-ut-tarajum-ur", surahNumber: 33, ayahNumber: 41, text: Fixture.urdu3341),
            QuranTranslation(editionID: "akram-ut-tarajum-ur", surahNumber: 33, ayahNumber: 42, text: Fixture.urdu3342),
        ])

        try await hadithRepository.upsertBooks([
            HadithBook(
                id: "muslim", titleEnglish: "Sahih Muslim", titleUrdu: "صحیح مسلم", hadithCount: 3,
                hasArabic: true, hasEnglish: true, hasUrdu: true, sectionCount: 0, sections: nil
            ),
        ])
        // 1 has both languages, 3 has English only.
        try await hadithRepository.upsertEntries([
            narration(1, english: "The first narration in English.", urdu: "پہلی حدیث اردو میں۔"),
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
            textArabic: nil,
            textEnglish: english,
            textUrdu: urdu
        )
    }
}

// MARK: - Fixtures

/// Plain sentences of the tests' own stand for the translations. The Arabic
/// is short words of the tests' own as well, not the mushaf's text: these
/// tests are about which rows are read, never about what an ayah says.
private enum Fixture {
    static let arabic2152 = "الأول"
    static let arabic1328 = "الثاني"
    static let arabic3341 = "الثالث"
    static let arabic3342 = "الرابع"

    static let english2152 = "The translation of 2:152 in English."
    static let english1328 = "The translation of 13:28 in English."
    static let english3341 = "The translation of 33:41 in English."

    static let urdu2152 = "2:152 کا ترجمہ"
    static let urdu1328 = "13:28 کا ترجمہ"
    static let urdu3341 = "33:41 کا ترجمہ"
    static let urdu3342 = "33:42 کا ترجمہ"
}
