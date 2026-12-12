import XCTest
@testable import DarulIrfan

/// The small player bar shows the time played and the whole length (owner,
/// 12 December 2026), as the full player does under its slider.
final class MiniPlayerTimeTests: XCTestCase {
    func testTheBarShowsTimePlayedOfTheWholeLength() {
        XCTAssertEqual(MediaTimeFormat.elapsedOfTotal(1822, 2774), "30:22 / 46:14")
        XCTAssertEqual(MediaTimeFormat.elapsedOfTotal(5, 3725), "0:05 / 1:02:05")
    }

    func testUntilTheLengthIsKnownOnlyTheTimePlayed() {
        XCTAssertEqual(MediaTimeFormat.elapsedOfTotal(164.7, 0), "2:45")
        XCTAssertEqual(MediaTimeFormat.elapsedOfTotal(12, .nan), "0:12")
    }

    func testTheTimePlayedNeverRunsPastTheLength() {
        XCTAssertEqual(MediaTimeFormat.elapsedOfTotal(3000, 2774), "46:14 / 46:14")
        XCTAssertEqual(MediaTimeFormat.elapsedOfTotal(-3, 2774), "0:00 / 46:14")
    }
}
