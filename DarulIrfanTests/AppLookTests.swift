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

    func testTheMarkazCardIsTheDefault() throws {
        XCTAssertEqual(AppLookStore(defaults: try defaults()).look, .markazCard)
        XCTAssertEqual(AppLook.allCases.first, .markazCard)
    }

    func testAKeptThemeIsReadAndAnUnknownOneIsTheDefault() throws {
        let kept = try defaults()
        kept.set("emerald", forKey: AppLookStore.key)
        XCTAssertEqual(AppLookStore(defaults: kept).look, .emerald)
        kept.set("gone", forKey: AppLookStore.key)
        XCTAssertEqual(AppLookStore(defaults: kept).look, .markazCard)
    }

    func testOnlyTheFullPictureKeepsItsEmeraldNight() {
        XCTAssertEqual(AppLook.allCases.filter { !$0.blackNight }, [.fullPicture])
        XCTAssertEqual(AppLook.allCases.filter(\.hasCard), [.markazCard, .plainCard])
    }
}
