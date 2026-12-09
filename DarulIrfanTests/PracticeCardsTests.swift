import Foundation
import XCTest
@testable import DarulIrfan

/// Self-accountability's cards and summary (owner, 8 December 2026: "I
/// shouold be able to see the last 7 days and 30 days summary of Self
/// Accountability (including if i add any manual tasks)"; "All items in Self
/// accountability to be similar to current your personal Daily Zikr card with
/// an option to either open or redirect to corrent places"; "Istagfhar and
/// Durood Sharif shouold open Tasbih counter with option to set counter and
/// save it for next time"). Android PracticeCardsTest.
@MainActor
final class PracticeCardsTests: XCTestCase {

    // MARK: - Fixtures

    /// A My Day file of its own, removed after the test.
    private func withStore(_ body: (MyDayStore) async throws -> Void) async throws {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: folder) }
        let store = MyDayStore(fileURL: folder.appendingPathComponent("my_day.json"))
        store.loadIfNeeded()
        try await body(store)
    }

    /// Defaults of their own, removed after the test.
    private func withDefaults(_ body: (UserDefaults) async throws -> Void) async throws {
        let name = "PracticeCardsTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        try await body(defaults)
    }

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TestDates.utc
        return calendar
    }

    // MARK: - The summary

    func testTheSummaryCountsTheLastDaysWithTodayAndThePersonsOwnPractices() {
        var document = MyDayDocument()
        let own = OwnPractice(title: "Sadaqah")
        document.ownPractices = [own]
        document.hiddenPractices = ["durood"]
        let today = TestDates.make(year: 2026, month: 12, day: 8, hour: 12, timeZone: TestDates.utc)
        document.practiceMarks = [
            "2026-12-08": ["tilawat", own.id.uuidString],          // today counts
            "2026-12-05": ["tilawat", "tahajjud", "durood"],       // Durood is off the list: not counted
            "2026-12-02": ["tilawat", own.id.uuidString],          // the first of the seven days
            "2026-12-01": ["tilawat", "tahajjud"],                 // the eighth day back: only in the thirty
            "2026-11-09": ["tilawat"],                             // the thirtieth day back
            "2026-11-08": ["tilawat", own.id.uuidString],          // the thirty-first: in neither
        ]

        let week = SelfAccountability.summary(in: document, days: 7, endingAt: today, timeZone: TestDates.utc)
        XCTAssertEqual(week.span, 7)
        XCTAssertEqual(week.dayKeys.first, "2026-12-02")
        XCTAssertEqual(week.dayKeys.last, "2026-12-08", "today is the last day counted")
        // The person's list: the form's practices they kept, then their own.
        XCTAssertEqual(week.lines.map(\.id), SelfAccountability.list(in: document).map(\.id))
        XCTAssertFalse(week.lines.contains { $0.id == "durood" })
        XCTAssertEqual(week.lines.last?.practice.isBuiltIn, false)
        func count(_ summary: PracticeSummary, _ id: String) -> Int? {
            summary.lines.first { $0.id == id }?.count
        }
        XCTAssertEqual(count(week, "tilawat"), 3)
        XCTAssertEqual(count(week, "tahajjud"), 1)
        XCTAssertEqual(count(week, own.id.uuidString), 2, "the person's own practice is counted like any other")
        XCTAssertEqual(count(week, "online-zikr"), 0)
        // Each line's days, the oldest first: Tilawat on the 2nd, 5th and 8th.
        XCTAssertEqual(week.lines.first { $0.id == "tilawat" }?.days, [true, false, false, true, false, false, true])
        XCTAssertEqual(week.total, 6)
        XCTAssertEqual(week.possible, 7 * week.lines.count)

        let month = SelfAccountability.summary(in: document, days: 30, endingAt: today, timeZone: TestDates.utc)
        XCTAssertEqual(month.span, 30)
        XCTAssertEqual(month.dayKeys.first, "2026-11-09")
        XCTAssertEqual(count(month, "tilawat"), 5)
        XCTAssertEqual(count(month, "tahajjud"), 2)
        XCTAssertEqual(count(month, own.id.uuidString), 2)
        XCTAssertEqual(month.total, 9)
        XCTAssertEqual(month.share, Double(9) / Double(30 * month.lines.count), accuracy: 0.0001)

        // An empty list counts nothing and divides by nothing.
        var empty = MyDayDocument()
        empty.hiddenPractices = Set(SelfAccountability.builtIn.map(\.id))
        let none = SelfAccountability.summary(in: empty, days: 7, endingAt: today, timeZone: TestDates.utc)
        XCTAssertTrue(none.lines.isEmpty)
        XCTAssertEqual(none.possible, 0)
        XCTAssertEqual(none.share, 0)
    }

    // MARK: - Where each card leads

    func testEachPracticeLeadsToItsPlace() {
        XCTAssertEqual(PracticePlace.of("istighfar"), .counter)
        XCTAssertEqual(PracticePlace.of("durood"), .counter)
        XCTAssertEqual(PracticePlace.of("congregation"), .prayerTracker)
        XCTAssertEqual(PracticePlace.of("personal-zikr"), .personalZikr)
        XCTAssertEqual(PracticePlace.of("online-zikr"), .tab(.zikr(session: nil)))
        XCTAssertEqual(PracticePlace.of("tilawat"), .tab(.quran(surah: nil, ayah: nil)))
        // Nothing in the app records Tahajjud or a practice of the person's own: their cards only mark.
        XCTAssertNil(PracticePlace.of("tahajjud"))
        XCTAssertNil(PracticePlace.of(UUID().uuidString))
        // Every practice of the form is named here.
        XCTAssertEqual(
            Set(SelfAccountability.builtIn.map(\.id).filter { PracticePlace.of($0) != nil }),
            Set(SelfAccountability.builtIn.map(\.id)).subtracting(["tahajjud"])
        )
        // The practice that leads to the prayer tracker counts a prayer read alone or in congregation.
        let five = SelfAccountability.builtIn.first { $0.id == "congregation" }
        XCTAssertEqual(five?.title, "Five daily prayers")
        XCTAssertEqual(five?.detail, "Alone or in congregation")
    }

    // MARK: - The practice's counter

    func testACounterBeginsAfreshOnANewDayAndKeepsItsNumber() {
        let yesterday = TestDates.make(year: 2026, month: 12, day: 7, hour: 21, timeZone: TestDates.utc)
        let today = TestDates.make(year: 2026, month: 12, day: 8, hour: 6, timeZone: TestDates.utc)
        let counter = TasbihCounter(id: UUID(), title: "Istighfar", target: 100, count: 60, lifetimeCount: 500, updatedAt: yesterday)
        let fresh = PracticeCounters.startingDay(counter, now: today, calendar: utc)
        XCTAssertEqual(fresh?.count, 0)
        XCTAssertEqual(fresh?.lifetimeCount, 560, "the count before goes to the lifetime total")
        XCTAssertEqual(fresh?.target, 100, "the number set is kept for next time")
        XCTAssertEqual(fresh?.id, counter.id)
        XCTAssertFalse(PracticeCounters.countsToday(counter, now: today, calendar: utc))

        // Counted today, or nothing counted: nothing to begin afresh.
        var todays = counter
        todays.updatedAt = today.addingTimeInterval(-60)
        XCTAssertNil(PracticeCounters.startingDay(todays, now: today, calendar: utc))
        XCTAssertTrue(PracticeCounters.countsToday(todays, now: today, calendar: utc))
        var empty = counter
        empty.count = 0
        XCTAssertNil(PracticeCounters.startingDay(empty, now: today, calendar: utc))
    }

    func testThePracticesCounterIsMadeOnceAndKeptForNextTime() async throws {
        try await withDefaults { defaults in
            let database = try await AppDatabase.inMemory()
            let repository = TrackerRepository(database: database)
            let first = TestDates.make(year: 2026, month: 12, day: 8, hour: 6, timeZone: TestDates.utc)

            // The first time: a counter named after the practice, with no number yet.
            let made = try await PracticeCounters.counter(for: "istighfar", title: "Istighfar", repository: repository, defaults: defaults, now: first, calendar: utc)
            XCTAssertEqual(made.title, "Istighfar")
            XCTAssertNil(made.target)
            XCTAssertEqual(made.count, 0)
            XCTAssertEqual(PracticeCounters.counterID(for: "istighfar", defaults: defaults), made.id)
            XCTAssertEqual(PracticeCounters.practiceID(forCounter: made.id, defaults: defaults), "istighfar")
            var saved = try await repository.tasbihCounters()
            XCTAssertEqual(saved.map(\.id), [made.id], "it is in the Tasbih list like any other counter")

            // The person sets the number and counts; the same counter is opened again the same day.
            var counted = made
            counted.target = 100
            counted.count = 40
            counted.updatedAt = first.addingTimeInterval(600)
            try await repository.saveTasbihCounter(counted)
            let again = try await PracticeCounters.counter(for: "istighfar", title: "Istighfar", repository: repository, defaults: defaults, now: first.addingTimeInterval(3_600), calendar: utc)
            XCTAssertEqual(again.id, made.id)
            XCTAssertEqual(again.target, 100)
            XCTAssertEqual(again.count, 40, "the same day carries on where it was")

            // The next day: the same counter and its number, the count begun afresh.
            let nextDay = first.addingTimeInterval(86_400)
            let tomorrow = try await PracticeCounters.counter(for: "istighfar", title: "Istighfar", repository: repository, defaults: defaults, now: nextDay, calendar: utc)
            XCTAssertEqual(tomorrow.id, made.id)
            XCTAssertEqual(tomorrow.target, 100)
            XCTAssertEqual(tomorrow.count, 0)
            XCTAssertEqual(tomorrow.lifetimeCount, 40)
            saved = try await repository.tasbihCounters()
            XCTAssertEqual(saved.count, 1)
            XCTAssertEqual(saved.first?.count, 0, "the fresh day is saved")

            // Durood Sharif has a counter of its own.
            let durood = try await PracticeCounters.counter(for: "durood", title: "Durood Sharif", repository: repository, defaults: defaults, now: nextDay, calendar: utc)
            XCTAssertNotEqual(durood.id, made.id)
            let kept = await PracticeCounters.kept(repository: repository, defaults: defaults)
            XCTAssertEqual(kept["istighfar"]?.id, made.id)
            XCTAssertEqual(kept["durood"]?.id, durood.id)

            // Deleted from the Tasbih list: the next card makes a new one.
            try await repository.deleteTasbihCounter(id: made.id)
            let remade = try await PracticeCounters.counter(for: "istighfar", title: "Istighfar", repository: repository, defaults: defaults, now: nextDay, calendar: utc)
            XCTAssertNotEqual(remade.id, made.id)
            XCTAssertEqual(PracticeCounters.counterID(for: "istighfar", defaults: defaults), remade.id)
            XCTAssertNil(PracticeCounters.practiceID(forCounter: made.id, defaults: defaults))

            // Only Istighfar and Durood Sharif keep a counter.
            PracticeCounters.link("tahajjud", to: UUID(), defaults: defaults)
            XCTAssertNil(PracticeCounters.counterID(for: "tahajjud", defaults: defaults))
        }
    }

    // MARK: - Reaching the number

    func testReachingTheNumberMarksThePracticeOnceAndNeverOverTheHand() async throws {
        try await withStore { store in
            try await withDefaults { defaults in
                let marker = PracticeAutoMarker(store: store, defaults: defaults)
                let counterID = UUID()
                let now = Date()
                PracticeCounters.link("durood", to: counterID, defaults: defaults)

                // Another counter reaching its number marks nothing.
                marker.tasbihTargetReached(counterID: UUID(), at: now)
                XCTAssertEqual(store.markedCount(on: now), 0)

                // Durood Sharif's counter: the practice is marked for the day, by the app.
                marker.tasbihTargetReached(counterID: counterID, at: now)
                XCTAssertTrue(store.isMarked("durood", on: now))
                XCTAssertTrue(store.isMarkedByApp("durood", on: now))

                // The person takes the mark off: reaching the number again that day does not put it back.
                XCTAssertTrue(store.toggleMark("durood", on: now))
                marker.tasbihTargetReached(counterID: counterID, at: now)
                XCTAssertFalse(store.isMarked("durood", on: now))
            }
        }
    }

    func testTheCounterTellsWhenItReachesItsNumber() async throws {
        let database = try await AppDatabase.inMemory()
        let repository = TrackerRepository(database: database)
        let counter = TasbihCounter(id: UUID(), title: "Istighfar", target: 3, count: 0, lifetimeCount: 0, updatedAt: Date())
        try await repository.saveTasbihCounter(counter)
        let metrics = DevotionalMetricsSyncService(
            quranRepository: QuranRepository(database: database),
            trackerRepository: repository,
            watchSync: WatchSyncService()
        )
        let model = TasbihCounterViewModel(counter: counter, trackerRepository: repository, devotionalMetrics: metrics)

        let told = Told()
        let observer = NotificationCenter.default.addObserver(forName: .tasbihTargetReached, object: nil, queue: nil) { note in
            if let id = note.userInfo?[PracticeCounters.counterIDKey] as? UUID { told.ids.append(id) }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        model.increment()
        model.increment()
        XCTAssertTrue(told.ids.isEmpty, "two of three is not yet the number")
        model.increment()
        XCTAssertEqual(told.ids, [counter.id])
        // Counting on past the number tells nothing more.
        model.increment()
        XCTAssertEqual(told.ids, [counter.id])
        await model.persistOnExit().value
    }

    /// The counters a notification named.
    private final class Told {
        var ids: [UUID] = []
    }
}
