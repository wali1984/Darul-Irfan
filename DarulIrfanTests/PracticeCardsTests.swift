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
        XCTAssertEqual(five?.title, "Daily Obligatory Prayers (Five Farz Prayers)")
        XCTAssertEqual(five?.detail, "Alone or in congregation")
    }

    /// The practices' names of 9 December 2026 (owner), each under a key of
    /// its own; the ids, which every mark is kept under, are as they were,
    /// and so are the details.
    func testThePracticesCarryTheirNewNamesUnderTheSameIDs() throws {
        let practices = SelfAccountability.builtIn
        XCTAssertEqual(practices.map(\.id), [
            "online-zikr", "tilawat", "tahajjud", "congregation", "istighfar", "durood", "personal-zikr",
        ])
        XCTAssertEqual(practices.map(\.title), [
            "Daily Online Zikr with Sheikh-ul-Mukarram",
            "Recite Qur'an",
            "Nightly Prayer (Tahajjud)",
            "Daily Obligatory Prayers (Five Farz Prayers)",
            "Tasbih - Astaghfar",
            "Tasbih - Durood Sharif",
            "Your Daily Personal Zikr",
        ])
        XCTAssertEqual(practices.map(\.detail), [
            nil,
            "Akram-ut-Tarajum and Akram-ut-Tafaseer",
            nil,
            "Alone or in congregation",
            "Your prescribed or easy number",
            "Your prescribed or easy number",
            "At least 30 minutes",
        ])
        // Every name reads in Urdu; the shared "Tahajjud" key is not one of them.
        let urdu = try strings("ur")
        for practice in practices {
            XCTAssertNotEqual(urdu.localizedString(forKey: practice.title, value: nil, table: nil), practice.title, practice.title)
        }
        XCTAssertFalse(practices.map(\.title).contains("Tahajjud"))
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
            let made = try await PracticeCounters.counter(for: "istighfar", repository: repository, defaults: defaults, now: first, calendar: utc)
            XCTAssertEqual(made.title, "Tasbih - Astaghfar")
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
            let again = try await PracticeCounters.counter(for: "istighfar", repository: repository, defaults: defaults, now: first.addingTimeInterval(3_600), calendar: utc)
            XCTAssertEqual(again.id, made.id)
            XCTAssertEqual(again.target, 100)
            XCTAssertEqual(again.count, 40, "the same day carries on where it was")

            // The next day: the same counter and its number, the count begun afresh.
            let nextDay = first.addingTimeInterval(86_400)
            let tomorrow = try await PracticeCounters.counter(for: "istighfar", repository: repository, defaults: defaults, now: nextDay, calendar: utc)
            XCTAssertEqual(tomorrow.id, made.id)
            XCTAssertEqual(tomorrow.target, 100)
            XCTAssertEqual(tomorrow.count, 0)
            XCTAssertEqual(tomorrow.lifetimeCount, 40)
            saved = try await repository.tasbihCounters()
            XCTAssertEqual(saved.count, 1)
            XCTAssertEqual(saved.first?.count, 0, "the fresh day is saved")

            // Durood Sharif has a counter of its own.
            let durood = try await PracticeCounters.counter(for: "durood", repository: repository, defaults: defaults, now: nextDay, calendar: utc)
            XCTAssertNotEqual(durood.id, made.id)
            let kept = await PracticeCounters.kept(repository: repository, defaults: defaults)
            XCTAssertEqual(kept["istighfar"]?.id, made.id)
            XCTAssertEqual(kept["durood"]?.id, durood.id)

            // Deleted from the Tasbih list: the next card makes a new one.
            try await repository.deleteTasbihCounter(id: made.id)
            let remade = try await PracticeCounters.counter(for: "istighfar", repository: repository, defaults: defaults, now: nextDay, calendar: utc)
            XCTAssertNotEqual(remade.id, made.id)
            XCTAssertEqual(PracticeCounters.counterID(for: "istighfar", defaults: defaults), remade.id)
            XCTAssertNil(PracticeCounters.practiceID(forCounter: made.id, defaults: defaults))

            // Only Istighfar and Durood Sharif keep a counter.
            PracticeCounters.link("tahajjud", to: UUID(), defaults: defaults)
            XCTAssertNil(PracticeCounters.counterID(for: "tahajjud", defaults: defaults))
            XCTAssertNil(PracticeCounters.practice("tahajjud"))
            do {
                _ = try await PracticeCounters.counter(for: "tahajjud", repository: repository, defaults: defaults, now: nextDay, calendar: utc)
                XCTFail("Tahajjud keeps no counter")
            } catch {}
            let all = try await repository.tasbihCounters()
            XCTAssertEqual(all.count, 2, "no counter is made for a practice that keeps none")
        }
    }

    // MARK: - The counter's name

    /// The app's strings in one language; without them the test is left out.
    private func strings(_ code: String) throws -> Bundle {
        let path = Bundle.main.path(forResource: code, ofType: "lproj")
        try XCTSkipIf(path == nil, "The \(code) strings are not visible to this test host")
        return try XCTUnwrap(path.flatMap { Bundle(path: $0) })
    }

    /// An Urdu reader must not meet "Istighfar" in English letters because
    /// the counter happened to be made while the app was in English (9
    /// December 2026).
    func testAPracticesCounterFollowsTheLanguageUntilThePersonRenamesIt() async throws {
        let urdu = try strings("ur")
        // English is the catalogue's key: a bundle without the key gives it back.
        let english = Bundle.main.path(forResource: "en", ofType: "lproj").flatMap { Bundle(path: $0) }
            ?? Bundle(for: PracticeCardsTests.self)
        try await withDefaults { defaults in
            let database = try await AppDatabase.inMemory()
            let repository = TrackerRepository(database: database)
            let now = TestDates.make(year: 2026, month: 12, day: 9, hour: 6, timeZone: TestDates.utc)

            for practiceID in PracticeCounters.practiceIDs {
                let practice = try XCTUnwrap(PracticeCounters.practice(practiceID))
                let inUrdu = urdu.localizedString(forKey: practice.title, value: nil, table: nil)
                XCTAssertNotEqual(inUrdu, practice.title, "No Urdu for \(practice.title)")
                XCTAssertTrue(PracticeCounters.ownNames(of: practice).isSuperset(of: [practice.title, inUrdu]))

                // Made by the card: kept under the practice's key, shown in the language in use.
                let made = try await PracticeCounters.counter(for: practiceID, repository: repository, defaults: defaults, now: now, calendar: utc)
                XCTAssertEqual(made.title, practice.title)
                XCTAssertEqual(PracticeCounters.shownTitle(of: made, defaults: defaults, inUse: urdu), inUrdu)
                XCTAssertEqual(PracticeCounters.shownTitle(of: made, defaults: defaults, inUse: english), practice.title)

                // A counter made earlier, its name kept in the language then in use: not renamed either.
                var earlier = made
                earlier.title = inUrdu
                XCTAssertEqual(PracticeCounters.shownTitle(of: earlier, defaults: defaults, inUse: english), practice.title)
                XCTAssertEqual(PracticeCounters.shownTitle(of: earlier, defaults: defaults, inUse: urdu), inUrdu)

                // The editor saved with the name left as it was shown: the key is kept.
                XCTAssertEqual(PracticeCounters.titleToKeep(inUrdu, for: made, defaults: defaults), practice.title)
                XCTAssertEqual(PracticeCounters.titleToKeep(practice.title, for: earlier, defaults: defaults), practice.title)

                // A name the person types stays theirs, in every language.
                let typed = "After Fajr " + practice.title
                XCTAssertEqual(PracticeCounters.titleToKeep(typed, for: made, defaults: defaults), typed)
                var renamed = made
                renamed.title = typed
                XCTAssertNil(PracticeCounters.practiceNaming(renamed, defaults: defaults))
                XCTAssertEqual(PracticeCounters.shownTitle(of: renamed, defaults: defaults, inUse: urdu), typed)
                XCTAssertEqual(PracticeCounters.shownTitle(of: renamed, defaults: defaults, inUse: english), typed)
            }

            // A counter of the person's own that carries a practice's name is
            // not a practice's counter: it is shown and kept as it is.
            let istighfar = try XCTUnwrap(PracticeCounters.practice("istighfar"))
            let inUrdu = urdu.localizedString(forKey: istighfar.title, value: nil, table: nil)
            let own = TasbihCounter(id: UUID(), title: istighfar.title, target: 100, count: 0, lifetimeCount: 0, updatedAt: now)
            XCTAssertEqual(PracticeCounters.shownTitle(of: own, defaults: defaults, inUse: urdu), istighfar.title)
            XCTAssertEqual(PracticeCounters.titleToKeep(inUrdu, for: own, defaults: defaults), inUrdu)
            // A new counter in the editor: what is typed.
            XCTAssertEqual(PracticeCounters.titleToKeep(inUrdu, for: nil, defaults: defaults), inUrdu)

            // The language in use is the app's own choice, read when the name is shown.
            let counters = await PracticeCounters.kept(repository: repository, defaults: defaults)
            let kept = try XCTUnwrap(counters["istighfar"])
            let before = LanguageManager.current
            defer { LanguageManager.apply(before) }
            LanguageManager.apply(.urdu)
            XCTAssertEqual(PracticeCounters.shownTitle(of: kept, defaults: defaults), inUrdu)
            LanguageManager.apply(.english)
            XCTAssertEqual(PracticeCounters.shownTitle(of: kept, defaults: defaults), istighfar.title)
        }
    }

    /// Istighfar became "Tasbih - Astaghfar" and Durood Sharif "Tasbih -
    /// Durood Sharif" (owner, 9 December 2026). A counter made under the
    /// former name, in English or in Urdu, is still the practice's own: it
    /// goes on following the language, under the new name, wherever
    /// `shownTitle` names it (the Tasbih list, the widget, the Watch).
    func testACounterMadeUnderAFormerNameFollowsTheLanguageUnderTheNewOne() async throws {
        let urdu = try strings("ur")
        let english = Bundle.main.path(forResource: "en", ofType: "lproj").flatMap { Bundle(path: $0) }
            ?? Bundle(for: PracticeCardsTests.self)
        XCTAssertEqual(PracticeCounters.formerTitles["istighfar"], ["Istighfar"])
        XCTAssertEqual(PracticeCounters.formerTitles["durood"], ["Durood Sharif"])
        XCTAssertEqual(Set(PracticeCounters.formerTitles.keys), Set(PracticeCounters.practiceIDs))
        try await withDefaults { defaults in
            let now = TestDates.make(year: 2026, month: 12, day: 9, hour: 6, timeZone: TestDates.utc)
            for practiceID in PracticeCounters.practiceIDs {
                let practice = try XCTUnwrap(PracticeCounters.practice(practiceID))
                let newInUrdu = urdu.localizedString(forKey: practice.title, value: nil, table: nil)
                XCTAssertNotEqual(newInUrdu, practice.title, "No Urdu for \(practice.title)")
                for former in try XCTUnwrap(PracticeCounters.formerTitles[practiceID]) {
                    // The former key keeps its Urdu in the catalogue.
                    let formerInUrdu = urdu.localizedString(forKey: former, value: nil, table: nil)
                    XCTAssertNotEqual(formerInUrdu, former, "No Urdu for the former \(former)")
                    XCTAssertNotEqual(former, practice.title)
                    XCTAssertTrue(PracticeCounters.ownNames(of: practice).isSuperset(of: [former, formerInUrdu, practice.title, newInUrdu]))

                    for held in [former, formerInUrdu, "  " + former + " "] {
                        let counter = TasbihCounter(id: UUID(), title: held, target: 100, count: 12, lifetimeCount: 40, updatedAt: now)
                        PracticeCounters.link(practiceID, to: counter.id, defaults: defaults)
                        XCTAssertEqual(PracticeCounters.practiceNaming(counter, defaults: defaults)?.id, practiceID, held)
                        XCTAssertEqual(PracticeCounters.shownTitle(of: counter, defaults: defaults, inUse: english), practice.title, held)
                        XCTAssertEqual(PracticeCounters.shownTitle(of: counter, defaults: defaults, inUse: urdu), newInUrdu, held)
                        // Its editor saved with the name it showed, or the old one: the new key is kept.
                        XCTAssertEqual(PracticeCounters.titleToKeep(newInUrdu, for: counter, defaults: defaults), practice.title)
                        XCTAssertEqual(PracticeCounters.titleToKeep(practice.title, for: counter, defaults: defaults), practice.title)
                        XCTAssertEqual(PracticeCounters.titleToKeep(held, for: counter, defaults: defaults), practice.title)

                        // A counter of the person's own under that name is no practice's.
                        let own = TasbihCounter(id: UUID(), title: held, target: nil, count: 0, lifetimeCount: 0, updatedAt: now)
                        XCTAssertNil(PracticeCounters.practiceNaming(own, defaults: defaults))
                        XCTAssertEqual(PracticeCounters.shownTitle(of: own, defaults: defaults, inUse: urdu), held)
                    }
                }
            }
            // A former name of the other practice is not this one's.
            let durood = try XCTUnwrap(PracticeCounters.practice("durood"))
            XCTAssertFalse(PracticeCounters.ownNames(of: durood).contains("Istighfar"))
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
