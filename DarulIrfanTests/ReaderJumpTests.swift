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

    /// Ayat al-Kursi opened from its goal and read by scrolling through the
    /// long ayah: the top never leaves it, so no change of the top counts
    /// it. The hand that ends the jump with its ayah still at the top counts
    /// it then, on every iOS.
    func testTheHandCountsTheJumpsOwnAyahStillAtTheTop() {
        for tells in [true, false] {
            var target: Int? = 255
            target = ReaderJump.target(target, afterTopChangedTo: 255, scrollPhaseTells: tells)
            XCTAssertFalse(ReaderJump.counts(255, target: target), "The jump lands: not read yet")
            XCTAssertEqual(ReaderJump.ayahToCount(whenHandEnds: target, top: 255), 255, "The hand scrolls inside it: read")
        }
    }

    /// The hand counts nothing else: there was no jump, another ayah is at
    /// the top (it counted when it came there), or nothing is at the top yet.
    func testTheHandCountsNothingElse() {
        XCTAssertNil(ReaderJump.ayahToCount(whenHandEnds: nil, top: 255), "No jump")
        XCTAssertNil(ReaderJump.ayahToCount(whenHandEnds: 255, top: 256), "Another ayah at the top")
        XCTAssertNil(ReaderJump.ayahToCount(whenHandEnds: 255, top: nil), "Nothing at the top yet")
        var target: Int? = 255
        target = ReaderJump.target(target, afterTopChangedTo: 254, scrollPhaseTells: true)
        XCTAssertTrue(ReaderJump.counts(254, target: target), "Counted when it came to the top")
        XCTAssertNil(ReaderJump.ayahToCount(whenHandEnds: target, top: 254), "Not twice")
    }

    /// On iOS 17 a drag up or down the reader is the hand scrolling it; a
    /// swipe across (back to the surah list) is not.
    func testADragUpOrDownIsTheHandScrolling() {
        XCTAssertTrue(ReaderJump.dragScrolls(CGSize(width: 0, height: -12)))
        XCTAssertTrue(ReaderJump.dragScrolls(CGSize(width: 4, height: 11)))
        XCTAssertFalse(ReaderJump.dragScrolls(CGSize(width: 30, height: 5)), "Back to the list")
        XCTAssertFalse(ReaderJump.dragScrolls(CGSize(width: -10, height: 10)))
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
