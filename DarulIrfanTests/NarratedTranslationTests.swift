import XCTest
@testable import DarulIrfan

/// The reader's Listen plays the translation on screen. Owner, 8 December 2026:
/// the Asrar-at-Tanzil tab played Akram-ut-Tarajum's narration under Asrar's
/// own translation.
final class NarratedTranslationTests: XCTestCase {
    /// The live manifest's shape on 8 December 2026: both Akram-ut-Tarajum
    /// translations narrated, Asrar-at-Tanzil English as tafsir only.
    private let live = NarrationManifest(
        version: 12949, revision: "r",
        voices: ["en": .init(name: "English"), "ur": .init(name: "Urdu")],
        editions: [
            "akram-ut-tarajum-en": ["translation": ["001001"]],
            "akram-ut-tarajum-ur": ["translation": ["001001"]],
            "asrar-at-tanzil-en": ["tafsir": ["001001"]],
        ])

    /// A display that shows the translation, as the Asrar tab's text is seen.
    private func playable(_ mode: QuranContentMode, _ chosen: String?, _ language: String,
                          in manifest: NarrationManifest?) -> String? {
        NarratedTranslation.playable(mode: mode, showsTranslation: true, chosen: chosen,
                                     readingLanguage: language, in: manifest)
    }

    func testAsrarTabNeverPlaysAkramUtTarajum() {
        XCTAssertNil(playable(.asrarTanzil, "akram-ut-tarajum-en", "en", in: live))
        XCTAssertNil(playable(.asrarTanzil, "akram-ut-tarajum-ur", "ur", in: live))
    }

    func testAsrarTabPlaysAsrarsOwnNarrationOncePublished() {
        var manifest = live
        manifest.editions["asrar-at-tanzil-en"]?["translation"] = ["001001"]
        XCTAssertEqual(playable(.asrarTanzil, "akram-ut-tarajum-en", "en", in: manifest), "asrar-at-tanzil-en")
        // The Urdu reader's Asrar tab: no Urdu narration of Asrar, so still none.
        XCTAssertNil(playable(.asrarTanzil, "akram-ut-tarajum-ur", "ur", in: manifest))
    }

    func testOtherTabsPlayTheChosenTranslation() {
        for mode in [QuranContentMode.tarajum, .akramTafaseer] {
            XCTAssertEqual(playable(mode, "akram-ut-tarajum-en", "en", in: live), "akram-ut-tarajum-en")
            XCTAssertEqual(playable(mode, "akram-ut-tarajum-ur", "ur", in: live), "akram-ut-tarajum-ur")
        }
    }

    /// The Arabic-only display shows no translation and hides the tabs: the
    /// translation chosen plays, whichever tab was open before.
    func testArabicOnlyPlaysTheChosenTranslation() {
        XCTAssertEqual(NarratedTranslation.playable(mode: .asrarTanzil, showsTranslation: false,
                                                    chosen: "akram-ut-tarajum-ur", readingLanguage: "ur",
                                                    in: live), "akram-ut-tarajum-ur")
    }

    func testNothingPlaysWithoutAListedNarration() {
        XCTAssertNil(playable(.tarajum, "akram-ut-tarajum-en", "en", in: nil))
        XCTAssertNil(playable(.tarajum, nil, "en", in: live))
        XCTAssertFalse(NarratedTranslation.isListed("asrar-at-tanzil-en", in: live))
        XCTAssertTrue(NarratedTranslation.isListed("akram-ut-tarajum-en", in: live))
    }
}
