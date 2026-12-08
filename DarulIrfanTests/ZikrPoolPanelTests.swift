import CoreGraphics
import Foundation
import XCTest
@testable import DarulIrfan

/// The panel at the head of the Zikr tab: the day's ayah, hadith and saying
/// of pool `zikr`, found in the app's own text. An ayah is the mushaf's Arabic
/// with Akram-ut-Tarajum in the reading language; a narration is shown to an
/// Urdu reader only when it has Urdu and to another only when it has English;
/// a saying only with words in the reading language. What cannot be shown is
/// passed over for the next item, and when the pool gives no ayah the page's
/// own, Qur'an 7:205, is the Qur'an face.
///
/// The text is a small database of the tests' own.
final class ZikrPoolPanelTests: XCTestCase {

    private var database: AppDatabase!
    private var quranRepository: QuranRepository!
    private var hadithRepository: HadithRepository!
    private var resolver: ZikrPoolResolver!

    override func setUp() async throws {
        try await super.setUp()
        database = try await AppDatabase.inMemory()
        quranRepository = QuranRepository(database: database)
        hadithRepository = HadithRepository(database: database)
        resolver = ZikrPoolResolver(quranRepository: quranRepository, hadithRepository: hadithRepository)
        try await importText()
    }

    override func tearDown() async throws {
        resolver = nil
        hadithRepository = nil
        quranRepository = nil
        database = nil
        try await super.tearDown()
    }

    // MARK: - The day's ayah

    /// The mushaf's own Arabic and Akram-ut-Tarajum in the reading language,
    /// each read from the database, with the reference as Topics writes it.
    func testTheDaysAyahIsTheMushafsArabicWithAkramUtTarajum() async throws {
        let items = [ayahItem(13, 28, 28)]

        let english = await resolver.ayah(in: items, day: 0, urdu: false)
        XCTAssertEqual(english, ZikrPoolAyah(
            surah: 13, from: 28, to: 28,
            arabic: [Fixture.arabic1328], translations: [Fixture.english1328], isUrdu: false
        ))
        XCTAssertEqual(english?.reference, AyahRef("13:28")?.reference)

        let urdu = await resolver.ayah(in: items, day: 0, urdu: true)
        XCTAssertEqual(urdu?.arabic, [Fixture.arabic1328])
        XCTAssertEqual(urdu?.translations, [Fixture.urdu1328])
        XCTAssertEqual(urdu?.isUrdu, true)
    }

    /// A correction the Markaz published is written into the same table, so
    /// the pool's ayah shows it.
    func testAPublishedCorrectionShowsInThePoolsAyah() async throws {
        try await quranRepository.upsertTranslations([
            QuranTranslation(editionID: "akram-ut-tarajum-en", surahNumber: 13, ayahNumber: 28, text: "The corrected translation."),
        ])
        let ayah = await resolver.ayah(in: [ayahItem(13, 28, 28)], day: 0, urdu: false)
        XCTAssertEqual(ayah?.translations, ["The corrected translation."])
    }

    /// A run needs every ayah of it in the reading language: 33:42 has no
    /// English here, so an English reader is shown the next item, and an
    /// Urdu reader the run.
    func testAnAyahWithoutTheReadingLanguageIsPassedOver() async throws {
        let items = [ayahItem(33, 41, 42), ayahItem(2, 152, 152)]

        let english = await resolver.ayah(in: items, day: 0, urdu: false)
        XCTAssertEqual(english?.surah, 2)
        XCTAssertEqual(english?.from, 152)

        let urdu = await resolver.ayah(in: items, day: 0, urdu: true)
        XCTAssertEqual(urdu?.surah, 33)
        XCTAssertEqual(urdu?.arabic, [Fixture.arabic3341, Fixture.arabic3342])
        XCTAssertEqual(urdu?.translations, [Fixture.urdu3341, Fixture.urdu3342])
        XCTAssertEqual(urdu?.reference, AyahRef("33:41-42")?.reference)
    }

    /// An ayah the mushaf does not have here does not resolve; the next
    /// item is taken, and with none that resolves there is no ayah.
    func testAnAyahThatDoesNotResolveIsPassedOver() async throws {
        let found = await resolver.ayah(in: [ayahItem(99, 1, 1), ayahItem(13, 28, 28)], day: 0, urdu: false)
        XCTAssertEqual(found?.surah, 13)

        let none = await resolver.ayah(in: [ayahItem(99, 1, 1), ayahItem(13, 29, 30)], day: 0, urdu: false)
        XCTAssertNil(none)
        let empty = await resolver.ayah(in: [], day: 0, urdu: false)
        XCTAssertNil(empty)
    }

    /// The day says where the items start; from there it goes forward and
    /// wraps.
    func testTheDaySaysWhichAyahIsShown() async throws {
        let items = [ayahItem(13, 28, 28), ayahItem(2, 152, 152)]
        let first = await resolver.ayah(in: items, day: 0, urdu: false)
        XCTAssertEqual(first?.surah, 13)
        let second = await resolver.ayah(in: items, day: 1, urdu: false)
        XCTAssertEqual(second?.surah, 2)
        let third = await resolver.ayah(in: items, day: 2, urdu: false)
        XCTAssertEqual(third?.surah, 13)

        // From the run (day 1) an English reader goes on, wrapping, to 13:28.
        let wrapped = await resolver.ayah(in: [ayahItem(13, 28, 28), ayahItem(33, 41, 42)], day: 1, urdu: false)
        XCTAssertEqual(wrapped?.surah, 13)
    }

    // MARK: - The day's hadith

    /// The narration from its collection, with the collection's name and
    /// the narration's number, in the reading language.
    func testTheDaysHadithIsReadFromItsCollection() async throws {
        let items = [hadithItem("muslim|1|1")]

        let inEnglish = await resolver.hadith(in: items, day: 0, urdu: false)
        let english = try XCTUnwrap(inEnglish)
        XCTAssertEqual(english.id, "muslim|1|1")
        XCTAssertEqual(english.book.id, "muslim")
        XCTAssertEqual(english.number, "1")
        XCTAssertEqual(english.translation, "The first narration in English.")
        XCTAssertEqual(english.arabic, "الحديث الأول")
        XCTAssertFalse(english.isUrdu)
        XCTAssertEqual(english.reference, "Sahih Muslim 1")

        let inUrdu = await resolver.hadith(in: items, day: 0, urdu: true)
        let urdu = try XCTUnwrap(inUrdu)
        XCTAssertEqual(urdu.translation, "پہلی حدیث اردو میں۔")
        XCTAssertTrue(urdu.isUrdu)
        XCTAssertEqual(urdu.reference, "صحیح مسلم 1")
    }

    /// An Urdu reader is shown a narration only when it has Urdu, another
    /// reader only when it has English; a narration the collection does not
    /// have is passed over.
    func testANarrationWithoutTheReadingLanguageIsPassedOver() async throws {
        // 2 has Urdu only, 3 has English only.
        let items = [hadithItem("muslim|2|2"), hadithItem("muslim|3|3"), hadithItem("muslim|404|404")]

        let english = await resolver.hadith(in: items, day: 0, urdu: false)
        XCTAssertEqual(english?.id, "muslim|3|3")
        let urdu = await resolver.hadith(in: items, day: 1, urdu: true)
        XCTAssertEqual(urdu?.id, "muslim|2|2", "From the second item an Urdu reader goes on, wrapping, to the first")

        let unknown = await resolver.hadith(in: [hadithItem("muslim|404|404"), hadithItem("bukhari|1|1")], day: 0, urdu: false)
        XCTAssertNil(unknown)
        let empty = await resolver.hadith(in: [], day: 0, urdu: false)
        XCTAssertNil(empty)
    }

    /// More narrations than are asked of the collection at a time are still
    /// gone through in the day's order.
    func testALongListOfNarrationsIsGoneThroughInOrder() async throws {
        var items = (0..<30).map { hadithItem("muslim|9\($0)|9\($0)") }
        items.append(hadithItem("muslim|1|1"))
        let found = await resolver.hadith(in: items, day: 3, urdu: false)
        XCTAssertEqual(found?.id, "muslim|1|1")
    }

    // MARK: - The day's saying

    /// The words in the reading language with that language's attribution;
    /// a saying without words in the reading language is not shown to that
    /// reader.
    func testTheDaysSayingIsInTheReadingLanguage() throws {
        let both = ContentPoolSaying(
            urdu: "قول", english: "A saying",
            attributionUrdu: "حوالہ", attributionEnglish: "Where it was said",
            link: "https://www.youtube.com/watch?v=aQBKIqs_1bQ&t=556s"
        )
        let englishOnly = ContentPoolSaying(english: "Only in English", attributionUrdu: "حوالہ")
        let items = [
            ContentPoolItem(id: "a", content: .saying(englishOnly)),
            ContentPoolItem(id: "b", content: .saying(both)),
        ]

        let english = try XCTUnwrap(ZikrPoolResolver.saying(in: items, day: 0, urdu: false))
        XCTAssertEqual(english.words, "Only in English")
        XCTAssertNil(english.attribution, "Only that language's attribution is shown")
        XCTAssertNil(english.link)
        XCTAssertFalse(english.isUrdu)

        let urdu = try XCTUnwrap(ZikrPoolResolver.saying(in: items, day: 0, urdu: true))
        XCTAssertEqual(urdu.words, "قول")
        XCTAssertEqual(urdu.attribution, "حوالہ")
        XCTAssertEqual(urdu.link?.absoluteString, "https://www.youtube.com/watch?v=aQBKIqs_1bQ&t=556s")
        XCTAssertTrue(urdu.isUrdu)

        XCTAssertNil(ZikrPoolResolver.saying(in: [items[0]], day: 0, urdu: true))
        XCTAssertNil(ZikrPoolResolver.saying(in: [], day: 0, urdu: false))
    }

    /// Only a complete web address is a link.
    func testASayingsLinkIsACompleteWebAddress() throws {
        let plain = try XCTUnwrap(ZikrPoolSaying(ContentPoolSaying(english: "A saying", link: "see the book"), urdu: false))
        XCTAssertNil(plain.link)
        let other = try XCTUnwrap(ZikrPoolSaying(ContentPoolSaying(english: "A saying", link: "ftp://example.org/a"), urdu: false))
        XCTAssertNil(other.link)
        let web = try XCTUnwrap(ZikrPoolSaying(ContentPoolSaying(english: "A saying", link: "https://example.org/a"), urdu: false))
        XCTAssertEqual(web.link?.absoluteString, "https://example.org/a")
        XCTAssertNil(ZikrPoolSaying(ContentPoolSaying(english: "   "), urdu: false))
    }

    // MARK: - The faces

    /// A kind with no item for this reader has no face; the panel opens on
    /// Qur'an when there is an ayah, otherwise on the first face there is.
    func testAKindWithNothingForThisReaderHasNoFace() async throws {
        let pool = ContentPool(id: "zikr", title: "Zikr", items: [
            ayahItem(13, 28, 28),
            hadithItem("muslim|2|2"),
            ContentPoolItem(id: "s", content: .saying(ContentPoolSaying(urdu: "قول", english: "A saying"))),
        ])

        let urdu = await resolver.faces(of: pool, day: 0, urdu: true)
        XCTAssertEqual(urdu.kinds, [.quran, .hadith, .saying])
        XCTAssertFalse(urdu.isEmpty)
        XCTAssertEqual(urdu.shown(asked: .quran), .quran)
        XCTAssertEqual(urdu.shown(asked: .saying), .saying)

        // The narration has no English: an English reader has two faces.
        let english = await resolver.faces(of: pool, day: 0, urdu: false)
        XCTAssertEqual(english.kinds, [.quran, .saying])
        XCTAssertEqual(english.shown(asked: .hadith), .quran)

        var withoutAyah = english
        withoutAyah.ayah = nil
        XCTAssertEqual(withoutAyah.kinds, [.saying])
        XCTAssertEqual(withoutAyah.shown(asked: .quran), .saying)
    }

    /// No pool, an empty pool, nothing that resolves: nothing to show.
    func testWithNothingToShowThereAreNoFaces() async throws {
        let none = await resolver.faces(of: nil, day: 0, urdu: false)
        XCTAssertTrue(none.isEmpty)
        XCTAssertNil(none.shown(asked: .quran))

        let empty = await resolver.faces(of: ContentPool(id: "zikr", title: "Zikr", items: []), day: 0, urdu: false)
        XCTAssertTrue(empty.isEmpty)

        let unresolved = await resolver.faces(
            of: ContentPool(id: "zikr", title: "Zikr", items: [ayahItem(99, 1, 1), hadithItem("muslim|404|404")]),
            day: 0, urdu: false
        )
        XCTAssertTrue(unresolved.isEmpty)
    }

    /// A swipe goes one face on or back and stops at either end.
    func testASwipeGoesToTheNextFaceAndStopsAtTheEnds() {
        var faces = ZikrPoolFaces()
        faces.ayah = ZikrPoolAyah(surah: 13, from: 28, to: 28, arabic: ["a"], translations: ["t"], isUrdu: false)
        faces.saying = ZikrPoolSaying(ContentPoolSaying(english: "A saying"), urdu: false)
        XCTAssertEqual(faces.kinds, [.quran, .saying])
        XCTAssertEqual(faces.face(from: .quran, by: 1), .saying)
        XCTAssertEqual(faces.face(from: .saying, by: -1), .quran)
        XCTAssertNil(faces.face(from: .saying, by: 1))
        XCTAssertNil(faces.face(from: .quran, by: -1))
        XCTAssertNil(faces.face(from: .hadith, by: 1), "A face that is not there leads nowhere")
    }

    /// A swipe towards the leading edge is the next face in either direction
    /// of reading; a short one, or one more up and down than across, is the
    /// page being scrolled.
    func testOnlyASwipeAcrossThePanelChangesTheFace() {
        XCTAssertEqual(ZikrPoolRules.swipeStep(CGSize(width: -90, height: 10), rightToLeft: false), 1)
        XCTAssertEqual(ZikrPoolRules.swipeStep(CGSize(width: 90, height: -10), rightToLeft: false), -1)
        XCTAssertEqual(ZikrPoolRules.swipeStep(CGSize(width: 90, height: 10), rightToLeft: true), 1)
        XCTAssertEqual(ZikrPoolRules.swipeStep(CGSize(width: -90, height: 10), rightToLeft: true), -1)
        XCTAssertNil(ZikrPoolRules.swipeStep(CGSize(width: -40, height: 0), rightToLeft: false))
        XCTAssertNil(ZikrPoolRules.swipeStep(CGSize(width: -90, height: 60), rightToLeft: false))
        XCTAssertNil(ZikrPoolRules.swipeStep(CGSize(width: 5, height: -200), rightToLeft: false))
    }

    // MARK: - What the panel cuts

    /// The Arabic is never cut inside an ayah. A run is shown whole while it
    /// is short; a longer run shows its first ayah.
    func testARunTooLongForThePanelShowsItsFirstAyah() {
        let sixty = String(repeating: "ب", count: 60)
        let long = String(repeating: "ب", count: 400)
        XCTAssertEqual(ZikrPoolRules.ayatShown(of: [long]), 1, "One ayah is shown whole, however long")
        XCTAssertEqual(ZikrPoolRules.ayatShown(of: [sixty, sixty]), 2)
        XCTAssertEqual(ZikrPoolRules.ayatShown(of: [sixty, sixty + "ب"]), 1)
        XCTAssertEqual(ZikrPoolRules.ayatShown(of: [Fixture.arabic3341, Fixture.arabic3342]), 2)
        XCTAssertEqual(ZikrPoolRules.ayatShown(of: []), 0)

        // Letters only: the marks on them, the signs and the spaces between
        // words do not make a run longer.
        XCTAssertEqual(ZikrPoolRules.letters(in: "اَلَا بِذِكْرِ"), 7)
        XCTAssertEqual(ZikrPoolRules.letters(in: " ۗ ۙ "), 0)
    }

    /// The Arabic keeps 13:28's own size while it is as short, and steps
    /// down as it grows longer.
    func testLongerArabicIsSetALittleSmaller() {
        XCTAssertEqual(ZikrPoolRules.arabicScale(letters: 22), 1.1)
        XCTAssertEqual(ZikrPoolRules.arabicScale(letters: 60), 1.1)
        XCTAssertEqual(ZikrPoolRules.arabicScale(letters: 61), 0.95)
        XCTAssertEqual(ZikrPoolRules.arabicScale(letters: 120), 0.95)
        XCTAssertEqual(ZikrPoolRules.arabicScale(letters: 121), 0.85)
        XCTAssertEqual(ZikrPoolRules.arabicScale(letters: 180), 0.85)
        XCTAssertEqual(ZikrPoolRules.arabicScale(letters: 181), 0.75)
    }

    /// A run's Arabic is joined as Today and Topics join one, and its
    /// translation carries each ayah's number; one ayah stands by itself.
    func testARunIsSetAsTodaySetsOne() {
        let run = ZikrPoolAyah(
            surah: 33, from: 41, to: 42,
            arabic: ["first", "second"], translations: ["One.", "Two."], isUrdu: false
        )
        XCTAssertEqual(ZikrPoolRules.arabic(of: run, first: 2), "first second")
        XCTAssertEqual(ZikrPoolRules.arabic(of: run, first: 1), "first")
        XCTAssertEqual(ZikrPoolRules.translation(of: run, first: 2), "One. (41) Two. (42)")
        XCTAssertEqual(ZikrPoolRules.translation(of: run, first: 1), "One.")

        let single = ZikrPoolAyah(surah: 13, from: 28, to: 28, arabic: ["only"], translations: ["Alone."], isUrdu: false)
        XCTAssertEqual(ZikrPoolRules.translation(of: single, first: 1), "Alone.")
        XCTAssertEqual(ZikrPoolRules.arabic(of: single, first: 1), "only")
    }

    /// The numbers of a reference stay together in right-to-left text.
    func testAReferencesNumbersStayTogether() {
        XCTAssertEqual(ZikrPoolRules.isolatingNumbers("Qur'an 13:28"), "Qur'an \u{2066}13:28\u{2069}")
        XCTAssertEqual(ZikrPoolRules.isolatingNumbers("Qur'an 33:41-42"), "Qur'an \u{2066}33:41-42\u{2069}")
    }

    // MARK: - The panel's state

    /// The panel shows only the seal until the day's items are found, and
    /// then shows them. An ayah the pool holds is the Qur'an face.
    @MainActor
    func testThePanelShowsTheDaysItemsOnceTheyAreFound() async throws {
        let document = ContentPoolsDocument(revision: 5, pools: [
            ContentPool(id: "zikr", title: "Zikr", items: [ayahItem(13, 28, 28), hadithItem("muslim|1|1")]),
        ])
        let model = ZikrPoolPanelModel(
            quranRepository: quranRepository, hadithRepository: hadithRepository, fullApp: true
        )
        XCTAssertEqual(model.shown, .finding)

        await model.load(document: document, urdu: false)
        guard case .faces(let faces) = model.shown else {
            return XCTFail("The day's items are shown")
        }
        XCTAssertEqual(faces.kinds, [.quran, .hadith])
        XCTAssertEqual(faces.ayah?.translations, [Fixture.english1328])

        // Another reading language: found again, in that language.
        await model.load(document: document, urdu: true)
        guard case .faces(let urdu) = model.shown else {
            return XCTFail("The day's items are shown in Urdu")
        }
        XCTAssertEqual(urdu.ayah?.translations, [Fixture.urdu1328])
    }

    /// The page's own ayah is Qur'an 7:205, a reference like any pool's.
    func testThePagesOwnAyahIsSurah7Ayah205() {
        XCTAssertEqual(ZikrPoolRules.standingAyah.content, .ayah(surah: 7, from: 205, to: 205))
    }

    /// No pool, an empty pool, a pool with no ayah, or none that can be
    /// read: the Qur'an face is the page's own ayah, 7:205, from the app's
    /// own text in the reading language, and never 13:28.
    @MainActor
    func testWithNoAyahInThePoolThePagesOwnAyahStands() async throws {
        let standing = ZikrPoolAyah(
            surah: 7, from: 205, to: 205,
            arabic: [Fixture.arabic7205], translations: [Fixture.english7205], isUrdu: false
        )

        let none = ZikrPoolPanelModel(
            quranRepository: quranRepository, hadithRepository: hadithRepository, fullApp: true
        )
        await none.load(document: .empty, urdu: false)
        XCTAssertEqual(none.shown, .faces(ZikrPoolFaces(ayah: standing)), "No pool at all")

        let other = ContentPoolsDocument(revision: 5, pools: [
            ContentPool(id: "other", title: "Other", items: [ayahItem(13, 28, 28)]),
            ContentPool(id: "zikr", title: "Zikr", items: []),
        ])
        let empty = ZikrPoolPanelModel(
            quranRepository: quranRepository, hadithRepository: hadithRepository, fullApp: true
        )
        await empty.load(document: other, urdu: false)
        XCTAssertEqual(empty.shown, .faces(ZikrPoolFaces(ayah: standing)), "Only pool zikr is shown here")

        // An ayah that cannot be read, and a narration: the page's own ayah
        // with the day's narration beside it.
        let unresolved = ContentPoolsDocument(revision: 6, pools: [
            ContentPool(id: "zikr", title: "Zikr", items: [ayahItem(99, 1, 1), hadithItem("muslim|1|1")]),
        ])
        let model = ZikrPoolPanelModel(
            quranRepository: quranRepository, hadithRepository: hadithRepository, fullApp: true
        )
        await model.load(document: unresolved, urdu: false)
        guard case .faces(let faces) = model.shown else {
            return XCTFail("The page's own ayah and the narration are shown")
        }
        XCTAssertEqual(faces.kinds, [.quran, .hadith])
        XCTAssertEqual(faces.ayah, standing)

        // An Urdu reader: Akram-ut-Tarajum in Urdu.
        await model.load(document: unresolved, urdu: true)
        guard case .faces(let urdu) = model.shown else {
            return XCTFail("The page's own ayah is shown in Urdu")
        }
        XCTAssertEqual(urdu.ayah?.surah, 7)
        XCTAssertEqual(urdu.ayah?.translations, [Fixture.urdu7205])
    }

    /// When the Markaz changes the pool, the panel follows the new copy; with
    /// the pool taken away, the page's own ayah stands.
    @MainActor
    func testThePanelFollowsANewCopyOfThePool() async throws {
        let before = ContentPoolsDocument(revision: 5, pools: [
            ContentPool(id: "zikr", title: "Zikr", items: [ayahItem(13, 28, 28)]),
        ])
        let model = ZikrPoolPanelModel(
            quranRepository: quranRepository, hadithRepository: hadithRepository, fullApp: true
        )
        await model.load(document: before, urdu: false)
        guard case .faces(let first) = model.shown else {
            return XCTFail("The day's items are shown")
        }
        XCTAssertEqual(first.ayah?.surah, 13)

        let after = ContentPoolsDocument(revision: 6, pools: [
            ContentPool(id: "zikr", title: "Zikr", items: [ayahItem(2, 152, 152)]),
        ])
        await model.load(document: after, urdu: false)
        guard case .faces(let second) = model.shown else {
            return XCTFail("The new copy's items are shown")
        }
        XCTAssertEqual(second.ayah?.surah, 2)

        await model.load(document: ContentPoolsDocument(revision: 7, pools: []), urdu: false)
        guard case .faces(let third) = model.shown else {
            return XCTFail("The page's own ayah is shown")
        }
        XCTAssertEqual(third.kinds, [.quran])
        XCTAssertEqual(third.ayah?.surah, 7, "The pool was taken away")
        XCTAssertEqual(third.ayah?.from, 205)
    }

    // MARK: - Phase 1

    /// Phase 1 shows the ayah and its translation alone (owner, 2026-12-08:
    /// "Quran, Hadith, aqwal-e-sheikh tabs on top which needs to be removed
    /// and only show ayat and translation"): the pool's narration and saying
    /// are no faces there, so the panel has no labels and nothing to swipe
    /// to. The full app shows the same pool's three faces.
    @MainActor
    func testPhaseOneShowsTheAyahAndItsTranslationAlone() async throws {
        let document = ContentPoolsDocument(revision: 5, pools: [
            ContentPool(id: "zikr", title: "Zikr", items: [
                ayahItem(7, 205, 205),
                hadithItem("muslim|1|1"),
                ContentPoolItem(id: "s", content: .saying(ContentPoolSaying(urdu: "قول", english: "A saying"))),
            ]),
        ])

        let phaseOne = ZikrPoolPanelModel(
            quranRepository: quranRepository, hadithRepository: hadithRepository, fullApp: false
        )
        await phaseOne.load(document: document, urdu: false)
        guard case .faces(let alone) = phaseOne.shown else {
            return XCTFail("The ayah is shown")
        }
        XCTAssertEqual(alone.kinds, [.quran], "One face: no labels")
        XCTAssertNil(alone.hadith)
        XCTAssertNil(alone.saying)
        XCTAssertEqual(alone.ayah?.arabic, [Fixture.arabic7205])
        XCTAssertEqual(alone.ayah?.translations, [Fixture.english7205])
        XCTAssertNil(alone.face(from: .quran, by: 1), "Nothing to swipe to")
        XCTAssertEqual(alone.shown(asked: .hadith), .quran)

        // An Urdu reader: the same ayah with Akram-ut-Tarajum in Urdu.
        await phaseOne.load(document: document, urdu: true)
        guard case .faces(let urdu) = phaseOne.shown else {
            return XCTFail("The ayah is shown in Urdu")
        }
        XCTAssertEqual(urdu.kinds, [.quran])
        XCTAssertEqual(urdu.ayah?.translations, [Fixture.urdu7205])

        let fullApp = ZikrPoolPanelModel(
            quranRepository: quranRepository, hadithRepository: hadithRepository, fullApp: true
        )
        await fullApp.load(document: document, urdu: false)
        guard case .faces(let all) = fullApp.shown else {
            return XCTFail("The day's items are shown")
        }
        XCTAssertEqual(all.kinds, [.quran, .hadith, .saying])
    }

    /// Phase 1 with no pool, or a pool that gives no ayah: the page's own
    /// ayah, 7:205, and still nothing beside it.
    @MainActor
    func testPhaseOneWithNoAyahInThePoolShowsThePagesOwnAyahAlone() async throws {
        let standing = ZikrPoolAyah(
            surah: 7, from: 205, to: 205,
            arabic: [Fixture.arabic7205], translations: [Fixture.english7205], isUrdu: false
        )

        let none = ZikrPoolPanelModel(
            quranRepository: quranRepository, hadithRepository: hadithRepository, fullApp: false
        )
        await none.load(document: .empty, urdu: false)
        XCTAssertEqual(none.shown, .faces(ZikrPoolFaces(ayah: standing)), "No pool at all")

        let narrationsOnly = ContentPoolsDocument(revision: 6, pools: [
            ContentPool(id: "zikr", title: "Zikr", items: [ayahItem(99, 1, 1), hadithItem("muslim|1|1")]),
        ])
        let model = ZikrPoolPanelModel(
            quranRepository: quranRepository, hadithRepository: hadithRepository, fullApp: false
        )
        await model.load(document: narrationsOnly, urdu: false)
        XCTAssertEqual(model.shown, .faces(ZikrPoolFaces(ayah: standing)), "The narration is no face in Phase 1")
    }

    /// Before the app's own text is in place nothing can be read: the seal
    /// stays, and the next time the page asks the ayah is looked for again.
    @MainActor
    func testWithoutTheAppsTextThePanelWaitsAndAsksAgain() async throws {
        let blank = try await AppDatabase.inMemory()
        let quran = QuranRepository(database: blank)
        let model = ZikrPoolPanelModel(
            quranRepository: quran, hadithRepository: HadithRepository(database: blank), fullApp: true
        )
        let day = Date(timeIntervalSince1970: 1_800_000_000)

        await model.load(document: .empty, urdu: false, on: day)
        XCTAssertEqual(model.shown, .finding)

        try await quran.upsertSurahs([surah(7, "الأعراف", "Al-A'raf", 206)])
        try await quran.upsertAyahs([QuranAyah(surahNumber: 7, ayahNumber: 205, textArabic: Fixture.arabic7205)])
        try await quran.upsertEditions([edition("akram-ut-tarajum-en", language: "en")])
        try await quran.upsertTranslations([
            QuranTranslation(editionID: "akram-ut-tarajum-en", surahNumber: 7, ayahNumber: 205, text: Fixture.english7205),
        ])

        // The same day, language and pool: asked again all the same.
        await model.load(document: .empty, urdu: false, on: day)
        guard case .faces(let faces) = model.shown else {
            return XCTFail("The page's own ayah is shown once it can be read")
        }
        XCTAssertEqual(faces.ayah?.translations, [Fixture.english7205])
    }

    // MARK: - Helpers

    private func ayahItem(_ surah: Int, _ from: Int, _ to: Int) -> ContentPoolItem {
        ContentPoolItem(id: "pi-\(surah)-\(from)-\(to)", content: .ayah(surah: surah, from: from, to: to))
    }

    private func hadithItem(_ ref: String) -> ContentPoolItem {
        ContentPoolItem(id: "pi-\(ref)", content: .hadith(ref: ref))
    }

    private func importText() async throws {
        try await quranRepository.upsertSurahs([
            surah(2, "البقرة", "Al-Baqarah", 286),
            surah(7, "الأعراف", "Al-A'raf", 206),
            surah(13, "الرعد", "Ar-Ra'd", 43),
            surah(33, "الأحزاب", "Al-Ahzab", 73),
        ])
        try await quranRepository.upsertAyahs([
            QuranAyah(surahNumber: 2, ayahNumber: 152, textArabic: Fixture.arabic2152),
            QuranAyah(surahNumber: 7, ayahNumber: 205, textArabic: Fixture.arabic7205),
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
            QuranTranslation(editionID: "akram-ut-tarajum-en", surahNumber: 7, ayahNumber: 205, text: Fixture.english7205),
            QuranTranslation(editionID: "akram-ut-tarajum-en", surahNumber: 13, ayahNumber: 28, text: Fixture.english1328),
            QuranTranslation(editionID: "akram-ut-tarajum-en", surahNumber: 33, ayahNumber: 41, text: Fixture.english3341),
            QuranTranslation(editionID: "akram-ut-tarajum-ur", surahNumber: 2, ayahNumber: 152, text: Fixture.urdu2152),
            QuranTranslation(editionID: "akram-ut-tarajum-ur", surahNumber: 7, ayahNumber: 205, text: Fixture.urdu7205),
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
        // 2 has Urdu only, 3 has English only.
        try await hadithRepository.upsertEntries([
            narration(1, arabic: "الحديث الأول", english: "The first narration in English.", urdu: "پہلی حدیث اردو میں۔"),
            narration(2, arabic: "الحديث الثاني", english: nil, urdu: "دوسری حدیث اردو میں۔"),
            narration(3, arabic: "الحديث الثالث", english: "The third narration in English.", urdu: nil),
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

    private func narration(_ number: Int, arabic: String, english: String?, urdu: String?) -> HadithEntry {
        HadithEntry(
            canonicalID: "muslim|\(number)|\(number)",
            bookID: "muslim",
            displayNumber: "\(number)",
            numberMajor: number,
            numberMinor: nil,
            sourceSequence: number,
            textArabic: arabic,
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
    static let arabic7205 = "الخامس"

    static let english7205 = "The translation of 7:205 in English."
    static let urdu7205 = "7:205 کا ترجمہ"

    static let english2152 = "The translation of 2:152 in English."
    static let english1328 = "The translation of 13:28 in English."
    static let english3341 = "The translation of 33:41 in English."

    static let urdu2152 = "2:152 کا ترجمہ"
    static let urdu1328 = "13:28 کا ترجمہ"
    static let urdu3341 = "33:41 کا ترجمہ"
    static let urdu3342 = "33:42 کا ترجمہ"
}
