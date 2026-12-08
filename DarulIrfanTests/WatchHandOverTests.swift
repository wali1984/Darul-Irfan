import Foundation
import XCTest
@testable import DarulIrfan

/// The iPhone hands its prayer times to the Watch. A hand-over the Watch
/// could not take used to be dropped for good: a Watch app put on after the
/// iPhone app had its times went on saying "Open Darul Irfan". It is owed
/// now, and made when the Watch can take it.
@MainActor
final class WatchHandOverTests: XCTestCase {

    /// Stands in for the connection: takes a hand-over only while a Watch
    /// app is there, as the real one does.
    private final class Link: WatchLink {
        struct NoWatchApp: Error {}

        var watchAppIsThere = false
        private(set) var contexts: [[String: Any]] = []

        func updateApplicationContext(_ applicationContext: [String: Any]) throws {
            guard watchAppIsThere else { throw NoWatchApp() }
            contexts.append(applicationContext)
        }

        /// The snapshots handed over, in order.
        var handedOver: [PrayerWidgetSnapshot] {
            contexts.compactMap { context in
                (context[WatchHandOver.snapshotKey] as? Data)
                    .flatMap { try? JSONDecoder().decode(PrayerWidgetSnapshot.self, from: $0) }
            }
        }
    }

    private func snapshot(place: String) -> PrayerWidgetSnapshot {
        PrayerWidgetSnapshot(
            generatedAt: Date(timeIntervalSince1970: 1_800_000_000),
            placeName: place,
            upcomingTimes: [],
            hijriDateText: "15 Safar 1448",
            suhoorEndsAt: nil,
            iftarAt: nil
        )
    }

    func testTimesGoToAWatchAppThatIsThere() {
        let link = Link()
        link.watchAppIsThere = true
        let handOver = WatchHandOver(link: link, stored: { nil })

        handOver.send(snapshot(place: "New York"))

        XCTAssertEqual(link.handedOver.map(\.placeName), ["New York"])
        XCTAssertFalse(handOver.isOwed)
    }

    /// The fault of 7 December 2026: the times were sent to a Watch app that
    /// was still being put on, and never again.
    func testAWatchAppThatArrivesLaterIsHandedTheTimes() {
        let link = Link()
        let saved = snapshot(place: "New York")
        let handOver = WatchHandOver(link: link, stored: { saved })

        handOver.send(saved)
        XCTAssertTrue(link.contexts.isEmpty)
        XCTAssertTrue(handOver.isOwed)

        // Nothing changed yet: nothing to hand over to.
        handOver.connectionChanged()
        XCTAssertTrue(link.contexts.isEmpty)
        XCTAssertTrue(handOver.isOwed)

        link.watchAppIsThere = true
        handOver.connectionChanged()

        XCTAssertEqual(link.handedOver.map(\.placeName), ["New York"])
        XCTAssertFalse(handOver.isOwed)
    }

    /// Times made before the connection was up are handed over when it is,
    /// and it is the times last saved that go, not the ones first refused.
    func testWhatIsOwedIsTheTimesLastSaved() {
        let link = Link()
        var saved = snapshot(place: "New York")
        let handOver = WatchHandOver(link: link, stored: { saved })

        handOver.send(saved)
        saved = snapshot(place: "Boston")
        link.watchAppIsThere = true
        handOver.connectionChanged()

        XCTAssertEqual(link.handedOver.map(\.placeName), ["Boston"])
    }

    func testNothingIsSentAgainWhileNothingChanged() {
        let link = Link()
        link.watchAppIsThere = true
        let saved = snapshot(place: "New York")
        let handOver = WatchHandOver(link: link, stored: { saved })

        handOver.send(saved)
        handOver.connectionChanged()
        handOver.connectionChanged()

        XCTAssertEqual(link.contexts.count, 1)
    }

    /// A Watch app taken off and put on again holds nothing, though the
    /// hand-over to the one before it was made.
    func testAWatchAppPutOnAgainIsHandedTheTimesAgain() {
        let link = Link()
        link.watchAppIsThere = true
        let saved = snapshot(place: "New York")
        let handOver = WatchHandOver(link: link, stored: { saved })
        handOver.send(saved)

        link.watchAppIsThere = false
        handOver.connectionChanged()
        link.watchAppIsThere = true
        handOver.connectionChanged()

        XCTAssertEqual(link.handedOver.map(\.placeName), ["New York", "New York"])
        XCTAssertFalse(handOver.isOwed)
    }

    /// When the app starts, the Watch app found there is handed the times the
    /// app last saved: a hand-over an earlier run could not make is made.
    func testAWatchAppFoundAtTheStartIsHandedTheSavedTimes() {
        let link = Link()
        link.watchAppIsThere = true
        let saved = snapshot(place: "New York")
        let handOver = WatchHandOver(link: link, stored: { saved })

        handOver.connectionChanged()

        XCTAssertEqual(link.handedOver.map(\.placeName), ["New York"])
    }

    /// With the place taken away there are no times: nothing old is sent.
    func testNothingIsHandedOverOnceTheTimesAreGone() {
        let link = Link()
        var saved: PrayerWidgetSnapshot? = snapshot(place: "New York")
        let handOver = WatchHandOver(link: link, stored: { saved })
        handOver.send(snapshot(place: "New York"))

        saved = nil
        link.watchAppIsThere = true
        handOver.connectionChanged()

        XCTAssertTrue(link.contexts.isEmpty)
        XCTAssertTrue(handOver.isOwed)
    }

    /// The system keeps back a state equal to the last one it was given, so
    /// each hand-over carries its own moment.
    func testTheSameTimesHandedOverAgainAreANewState() throws {
        let link = Link()
        link.watchAppIsThere = true
        let saved = snapshot(place: "New York")
        var clock = Date(timeIntervalSinceReferenceDate: 1_000)
        let handOver = WatchHandOver(link: link, stored: { saved }, now: { clock })

        handOver.send(saved)
        clock = Date(timeIntervalSinceReferenceDate: 1_060)
        handOver.send(saved)

        let first = try XCTUnwrap(link.contexts.first)
        let second = try XCTUnwrap(link.contexts.last)
        XCTAssertEqual(link.contexts.count, 2)
        XCTAssertEqual(
            first[WatchHandOver.snapshotKey] as? Data,
            second[WatchHandOver.snapshotKey] as? Data
        )
        XCTAssertNotEqual(
            first[WatchHandOver.handedOverAtKey] as? TimeInterval,
            second[WatchHandOver.handedOverAtKey] as? TimeInterval
        )
    }

    /// The Watch shows no Ayah of the Day; its text stays on the iPhone.
    func testTheWatchIsNotSentTheAyahOfTheDay() {
        let link = Link()
        link.watchAppIsThere = true
        var withAyah = snapshot(place: "New York")
        withAyah.dailyAyahs = [
            "2026-12-07": WidgetDailyAyah(
                surah: 2,
                ayahStart: 153,
                ayahEnd: 153,
                arabic: "",
                translation: nil,
                reference: "2:153",
                languageCode: "en"
            )
        ]
        let handOver = WatchHandOver(link: link, stored: { withAyah })

        handOver.send(withAyah)
        handOver.connectionChanged()

        XCTAssertEqual(link.handedOver.count, 1)
        XCTAssertNil(link.handedOver.first?.dailyAyahs)
        XCTAssertEqual(link.handedOver.first?.placeName, "New York")
    }
}
