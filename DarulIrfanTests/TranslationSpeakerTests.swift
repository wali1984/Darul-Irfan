import XCTest
@testable import DarulIrfan

/// The narrated translation carries on to the next ayah that has a
/// narration, past those that have none, and stops after the surah's last
/// ayah (`TranslationSpeaker.nextNarrated`), as the Listen bar and Android
/// play on. It stopped at the first ayah without one.
@MainActor
final class TranslationSpeakerTests: XCTestCase {

    func testItCarriesOnToTheNextNarratedAyah() {
        let narrated: Set<Int> = [3, 5]
        let has: (Int) -> Bool = { narrated.contains($0) }
        XCTAssertEqual(TranslationSpeaker.nextNarrated(after: 1, through: 7, has: has), 3)
        XCTAssertEqual(TranslationSpeaker.nextNarrated(after: 3, through: 7, has: has), 5)
        XCTAssertNil(TranslationSpeaker.nextNarrated(after: 5, through: 7, has: has))
        XCTAssertNil(TranslationSpeaker.nextNarrated(after: 7, through: 7, has: has))
        XCTAssertNil(TranslationSpeaker.nextNarrated(after: 9, through: 7, has: has))
    }

    /// Every ayah narrated: the very next one, to the last.
    func testWithEveryAyahNarratedItPlaysTheNextOne() {
        XCTAssertEqual(TranslationSpeaker.nextNarrated(after: 1, through: 7, has: { _ in true }), 2)
        XCTAssertEqual(TranslationSpeaker.nextNarrated(after: 6, through: 7, has: { _ in true }), 7)
        XCTAssertNil(TranslationSpeaker.nextNarrated(after: 1, through: 7, has: { _ in false }))
    }
}
