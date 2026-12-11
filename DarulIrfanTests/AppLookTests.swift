import XCTest
@testable import DarulIrfan

/// The themes (owner, 11 December 2026).
final class AppLookTests: XCTestCase {
    private func defaults() throws -> UserDefaults {
        let name = "AppLookTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    func testTheSimpleCardIsTheDefault() throws {
        XCTAssertEqual(AppLookStore(defaults: try defaults()).look, .plainCard)
        XCTAssertEqual(AppLook.allCases.first, .plainCard)
    }

    func testAKeptThemeIsReadAndAnUnknownOneIsTheDefault() throws {
        let kept = try defaults()
        kept.set("emerald", forKey: AppLookStore.key)
        XCTAssertEqual(AppLookStore(defaults: kept).look, .emerald)
        kept.set("gone", forKey: AppLookStore.key)
        XCTAssertEqual(AppLookStore(defaults: kept).look, .plainCard)
    }

    func testOnlyTheFullPictureKeepsItsEmeraldNight() {
        XCTAssertEqual(AppLook.allCases.filter { !$0.blackNight }, [.fullPicture])
        XCTAssertEqual(AppLook.allCases.filter(\.hasCard), [.plainCard, .markazCard])
    }

    /// The ornaments' turn is the clock's alone: even, and back where it began after one turn.
    func testOrnamentsTurnAtAnEvenPace() {
        let start = Date(timeIntervalSinceReferenceDate: 1_200)
        XCTAssertEqual(DISteadyAngle.degrees(at: start, period: 120), 0, accuracy: 0.001)
        XCTAssertEqual(DISteadyAngle.degrees(at: start.addingTimeInterval(30), period: 120), 90, accuracy: 0.001)
        XCTAssertEqual(DISteadyAngle.degrees(at: start.addingTimeInterval(120), period: 120), 0, accuracy: 0.001)
        XCTAssertEqual(DISteadyAngle.degrees(at: start, period: 0), 0)
    }
}
