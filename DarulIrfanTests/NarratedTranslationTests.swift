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

    func testAsrarTabNeverPlaysAkramUtTarajum() {
        XCTAssertNil(NarratedTranslation.playable(mode: .asrarTanzil, chosen: "akram-ut-tarajum-en",
                                                  readingLanguage: "en", in: live))
        XCTAssertNil(NarratedTranslation.playable(mode: .asrarTanzil, chosen: "akram-ut-tarajum-ur",
                                                  readingLanguage: "ur", in: live))
    }

    func testAsrarTabPlaysAsrarsOwnNarrationOncePublished() {
        var manifest = live
        manifest.editions["asrar-at-tanzil-en"]?["translation"] = ["001001"]
        XCTAssertEqual(NarratedTranslation.playable(mode: .asrarTanzil, chosen: "akram-ut-tarajum-en",
                                                    readingLanguage: "en", in: manifest), "asrar-at-tanzil-en")
        // The Urdu reader's Asrar tab: no Urdu narration of Asrar, so still none.
        XCTAssertNil(NarratedTranslation.playable(mode: .asrarTanzil, chosen: "akram-ut-tarajum-ur",
                                                  readingLanguage: "ur", in: manifest))
    }

    func testOtherTabsPlayTheChosenTranslation() {
        for mode in [QuranContentMode.tarajum, .akramTafaseer] {
            XCTAssertEqual(NarratedTranslation.playable(mode: mode, chosen: "akram-ut-tarajum-en",
                                                        readingLanguage: "en", in: live), "akram-ut-tarajum-en")
            XCTAssertEqual(NarratedTranslation.playable(mode: mode, chosen: "akram-ut-tarajum-ur",
                                                        readingLanguage: "ur", in: live), "akram-ut-tarajum-ur")
        }
    }

    func testNothingPlaysWithoutAListedNarration() {
        XCTAssertNil(NarratedTranslation.playable(mode: .tarajum, chosen: "akram-ut-tarajum-en",
                                                  readingLanguage: "en", in: nil))
        XCTAssertNil(NarratedTranslation.playable(mode: .tarajum, chosen: nil, readingLanguage: "en", in: live))
        XCTAssertFalse(NarratedTranslation.isListed("asrar-at-tanzil-en", in: live))
        XCTAssertTrue(NarratedTranslation.isListed("akram-ut-tarajum-en", in: live))
    }
}
