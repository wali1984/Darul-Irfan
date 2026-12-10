import XCTest
@testable import DarulIrfan

/// The reader's own jumps are not the person's reading (`ReaderJump`): the
/// ayah the reader scrolled to by itself, reaching the top of the screen,
/// keeps no place, enters no surah and ticks no goal until the person has
/// scrolled.
final class ReaderJumpTests: XCTestCase {

    /// Opened at Ayat al-Kursi: the jump's own ayah at the top is not the
    /// person's place; any other ayah is, and so is that one once the person
    /// has scrolled (the target is forgotten then).
    func testTheJumpsOwnAyahIsNotThePersonsPlace() {
        XCTAssertFalse(ReaderJump.counts(255, target: 255))
        XCTAssertTrue(ReaderJump.counts(256, target: 255))
        XCTAssertTrue(ReaderJump.counts(254, target: 255))
        XCTAssertTrue(ReaderJump.counts(255, target: nil), "After the person's own scroll")
        XCTAssertTrue(ReaderJump.counts(1, target: nil), "A reader opened at its start jumps nowhere")
    }

    /// Where the scroll phase tells a hand on the screen (iOS 18 and later),
    /// only that ends the jump: the top moving by itself keeps it.
    func testTheScrollPhaseAloneEndsTheJumpWhereItTells() {
        XCTAssertEqual(ReaderJump.target(255, afterTopChangedTo: 254, scrollPhaseTells: true), 255)
        XCTAssertEqual(ReaderJump.target(255, afterTopChangedTo: 255, scrollPhaseTells: true), 255)
        XCTAssertNil(ReaderJump.target(nil, afterTopChangedTo: 255, scrollPhaseTells: true))
    }

    /// Before iOS 18 the top moving off the jump's ayah stands for the
    /// person's scroll: after that, the ayah counts when it comes back.
    func testTheTopMovingOffTheJumpEndsItBeforeIOS18() {
        var target: Int? = 255
        target = ReaderJump.target(target, afterTopChangedTo: 255, scrollPhaseTells: false)
        XCTAssertEqual(target, 255)
        XCTAssertFalse(ReaderJump.counts(255, target: target))
        target = ReaderJump.target(target, afterTopChangedTo: 256, scrollPhaseTells: false)
        XCTAssertNil(target)
        XCTAssertTrue(ReaderJump.counts(256, target: target))
        target = ReaderJump.target(target, afterTopChangedTo: 255, scrollPhaseTells: false)
        XCTAssertTrue(ReaderJump.counts(255, target: target), "Scrolled back by the person")
    }

    /// The test host says what this iOS can tell.
    func testTheScrollPhaseTellsFromIOS18() {
        if #available(iOS 18.0, *) {
            XCTAssertTrue(ReaderJump.scrollPhaseTells)
        } else {
            XCTAssertFalse(ReaderJump.scrollPhaseTells)
        }
    }
}
