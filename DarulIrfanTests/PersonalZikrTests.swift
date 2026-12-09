import XCTest
@testable import DarulIrfan

final class PersonalZikrTests: XCTestCase {
    @MainActor func testUnreadableHistoryPreservesOriginalAndCompletedRunUntilRetry() throws {
        let suite = "PersonalZikrTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let original = Data("{broken history".utf8)
        defaults.set(original, forKey: "personalZikr.history")
        let start = Date.now.addingTimeInterval(-120)
        let run = PersonalZikrRun(plan: [PersonalZikrStep(stage: .latifa1)], firstStartedAt: start, startedAt: start)
        defaults.set(try JSONEncoder().encode(run), forKey: "personalZikr.run")
        let store = PersonalZikrStore(defaults: defaults)
        XCTAssertTrue(store.historyReadFailed)
        XCTAssertEqual(defaults.data(forKey: "personalZikr.history"), original)
        XCTAssertEqual(store.run?.id, run.id)
        XCTAssertFalse(store.finish())
        store.settle()
        XCTAssertEqual(defaults.data(forKey: "personalZikr.history"), original)
        XCTAssertEqual(store.run?.id, run.id)
        defaults.set(try JSONEncoder().encode([PersonalZikrEntry]()), forKey: "personalZikr.history")
        store.retryHistory()
        XCTAssertFalse(store.historyReadFailed)
        XCTAssertNil(store.run)
        XCTAssertEqual(store.history.map(\.id), [run.id])
        store.retryHistory()
        XCTAssertEqual(store.history.map(\.id), [run.id])
    }

    @MainActor func testWrongTypeHistoryIsNotAnEmptyHistory() throws {
        let suite = "PersonalZikrTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("unexpected storage type", forKey: "personalZikr.history")
        let store = PersonalZikrStore(defaults: defaults)
        XCTAssertTrue(store.historyReadFailed)
        store.start()
        XCTAssertNil(store.run)
        XCTAssertEqual(defaults.string(forKey: "personalZikr.history"), "unexpected storage type")
        defaults.removeObject(forKey: "personalZikr.history")
        store.retryHistory()
        XCTAssertFalse(store.historyReadFailed)
        XCTAssertTrue(store.history.isEmpty)
    }

    private let plan = [PersonalZikrStep(stage: .latifa1), PersonalZikrStep(stage: .latifa2, minutes: 2), PersonalZikrStep(stage: .aqrabiyyat)]

    func testStageChangesAtExactBoundaryAndFinishesAfterLast() {
        XCTAssertEqual(PersonalZikrMath.position(plan, elapsed: 59.999)?.step.stage, .latifa1)
        XCTAssertEqual(PersonalZikrMath.position(plan, elapsed: 60)?.step.stage, .latifa2)
        XCTAssertEqual(PersonalZikrMath.position(plan, elapsed: 60)?.remaining, 120)
        XCTAssertNil(PersonalZikrMath.position(plan, elapsed: 240))
    }
    func testCustomMuraqabasFollowBuiltinsWithoutSharingTheirIdentity() {
        let custom = PersonalZikrStep(stage: .aqrabiyyat, minutes: 60, customID: "own", customTitle: "My Muraqaba")
        XCTAssertTrue(PersonalZikrMath.valid(plan + [custom]))
        XCTAssertFalse(PersonalZikrMath.valid([custom] + plan))
        XCTAssertFalse(PersonalZikrMath.valid(plan + [custom, custom]))
        XCTAssertEqual(PersonalZikrMath.position(plan + [custom], elapsed: 240)?.step.id, "own")
    }
    func testInvalidDurationAndReorderedStagesAreRejected() {
        XCTAssertFalse(PersonalZikrMath.valid([PersonalZikrStep(stage: .latifa1, minutes: 0)]))
        XCTAssertFalse(PersonalZikrMath.valid([PersonalZikrStep(stage: .latifa1, minutes: 61)]))
        XCTAssertFalse(PersonalZikrMath.valid(Array(plan.reversed())))
    }
    func testRestoredRunCatchesUpAndPausedTimeDoesNotCount() throws {
        let start = Date(timeIntervalSince1970: 1000)
        var run = PersonalZikrRun(plan: plan, firstStartedAt: start, startedAt: start)
        let restored = try JSONDecoder().decode(PersonalZikrRun.self, from: JSONEncoder().encode(run))
        XCTAssertEqual(restored.elapsed(at: start.addingTimeInterval(190)), 190)
        run.elapsedBeforeRun = run.elapsed(at: start.addingTimeInterval(75))
        run.startedAt = nil
        XCTAssertEqual(run.elapsed(at: start.addingTimeInterval(900)), 75)
        run.startedAt = start.addingTimeInterval(900)
        XCTAssertEqual(run.elapsed(at: start.addingTimeInterval(901)), 76)
    }
    func testHistoryRetainsExactlyThreeCalendarMonthsAndDeduplicates() {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = calendar.date(from: DateComponents(year: 2026, month: 10, day: 30, hour: 12))!
        let cutoff = calendar.date(byAdding: .month, value: -3, to: now)!
        let kept = PersonalZikrEntry(id: "kept", startedAt: cutoff.addingTimeInterval(-60), endedAt: cutoff, duration: 60)
        let old = PersonalZikrEntry(id: "old", startedAt: cutoff.addingTimeInterval(-120), endedAt: cutoff.addingTimeInterval(-1), duration: 60)
        XCTAssertEqual(PersonalZikrHistory.retained([old, kept, kept], now: now, calendar: calendar), [kept])
    }
    func testUpcomingBannerHasNoGapOrOverlapAtStart() {
        let start = Date(timeIntervalSince1970: 10000), end = start.addingTimeInterval(1800)
        XCTAssertNil(DailyZikrBanner.phase(start: start, end: end, now: start.addingTimeInterval(-1800.001)))
        XCTAssertEqual(DailyZikrBanner.phase(start: start, end: end, now: start.addingTimeInterval(-1800)), .upcoming)
        XCTAssertEqual(DailyZikrBanner.phase(start: start, end: end, now: start.addingTimeInterval(-0.001)), .upcoming)
        XCTAssertEqual(DailyZikrBanner.phase(start: start, end: end, now: start), .live)
        XCTAssertNil(DailyZikrBanner.phase(start: start, end: end, now: end))
    }
    func testEnglishHijriUsesFullMonthName() {
        let service = HijriCalendarService()
        let date = ISO8601DateFormatter().date(from: "2026-10-30T12:00:00Z")!
        let text = service.hijriDateText(for: date, offsetDays: 0, locale: Locale(identifier: "en"), timeZone: TimeZone(secondsFromGMT: 0)!)
        XCTAssertTrue(text.contains("Jumada al-Awwal"), text)
    }
    /// After the 7th Latifa the 1st comes again before Raabta (owner,
    /// 8 December 2026): a stage of its own under the 1st Latifa's name.
    func testTheFirstLatifaComesAgainAfterTheSeventh() {
        let stages = PersonalZikrStage.allCases
        XCTAssertEqual(stages.map(\.rawValue), [
            "latifa1", "latifa2", "latifa3", "latifa4", "latifa5", "latifa6", "latifa7",
            "latifa1Again", "raabta", "ahadiyat", "maiyyat", "aqrabiyyat"
        ])
        XCTAssertEqual(PersonalZikrStage.latifa1Again.title, PersonalZikrStage.latifa1.title)
        XCTAssertNotEqual(PersonalZikrStep(stage: .latifa1Again).id, PersonalZikrStep(stage: .latifa1).id)
        let whole = stages.map { PersonalZikrStep(stage: $0) }
        XCTAssertTrue(PersonalZikrMath.valid(whole))
        XCTAssertEqual(PersonalZikrMath.position(whole, elapsed: 7 * 60)?.step.id, "latifa1Again")
        XCTAssertEqual(PersonalZikrMath.position(whole, elapsed: 8 * 60)?.step.stage, .raabta)
        // Every stage and as many of one's own as can be added.
        let own = (0..<PersonalZikrMath.customLimit).map { PersonalZikrStep(stage: .aqrabiyyat, customID: "own-\($0)", customTitle: "Own \($0)") }
        XCTAssertTrue(PersonalZikrMath.valid(whole + own))
    }

    /// A sequence saved before is given the step once, right after the 7th
    /// Latifa; one without the 7th Latifa is left as it is.
    func testASequenceSavedBeforeIsGivenTheStep() {
        let saved = [PersonalZikrStep(stage: .latifa1, minutes: 3), PersonalZikrStep(stage: .latifa7, minutes: 4), PersonalZikrStep(stage: .raabta, minutes: 2)]
        let given = PersonalZikrMath.withReturnToFirstLatifa(saved, minutes: 5)
        XCTAssertEqual(given.map(\.id), ["latifa1", "latifa7", "latifa1Again", "raabta"])
        XCTAssertEqual(given.map(\.minutes), [3, 4, 5, 2])
        XCTAssertEqual(PersonalZikrMath.withReturnToFirstLatifa(given, minutes: 5), given)
        let early = [PersonalZikrStep(stage: .latifa1), PersonalZikrStep(stage: .latifa2)]
        XCTAssertEqual(PersonalZikrMath.withReturnToFirstLatifa(early, minutes: 5), early)
        XCTAssertEqual(PersonalZikrMath.withReturnToFirstLatifa([], minutes: 5), [])
    }

    /// The store gives a saved sequence the step when it is first opened,
    /// after one's own minutes for it if there are any, and before one's own
    /// stages; taken out, it stays out. A session under way keeps its own
    /// sequence, so its place in it stays right.
    @MainActor func testTheStoreGivesASavedSequenceTheStepOnce() throws {
        let suite = "PersonalZikrTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let custom = PersonalZikrStep(stage: .aqrabiyyat, minutes: 5, customID: "own", customTitle: "My Muraqaba")
        let saved = [PersonalZikrStep(stage: .latifa1, minutes: 3), PersonalZikrStep(stage: .latifa7, minutes: 4), PersonalZikrStep(stage: .raabta, minutes: 2), custom]
        defaults.set(try JSONEncoder().encode(saved), forKey: "personalZikr.plan")
        defaults.set(try JSONEncoder().encode([custom]), forKey: "personalZikr.customs")
        let start = Date.now.addingTimeInterval(-30)
        let run = PersonalZikrRun(plan: saved, firstStartedAt: start, startedAt: start)
        defaults.set(try JSONEncoder().encode(run), forKey: "personalZikr.run")
        defaults.set(try JSONEncoder().encode([PersonalZikrEntry]()), forKey: "personalZikr.history")

        let store = PersonalZikrStore(defaults: defaults)
        XCTAssertEqual(store.plan.map(\.id), ["latifa1", "latifa7", "latifa1Again", "raabta", "own"])
        XCTAssertEqual(store.plan.map(\.minutes), [3, 4, 1, 2, 5])
        XCTAssertEqual(store.run?.plan, saved)
        XCTAssertEqual(defaults.integer(forKey: PersonalZikrStore.planVersionKey), PersonalZikrStore.planVersion)

        store.discard()
        store.configure(PersonalZikrStep(stage: .latifa1Again), enabled: false)
        XCTAssertEqual(PersonalZikrStore(defaults: defaults).plan.map(\.id), ["latifa1", "latifa7", "raabta", "own"])

        // A first opening: every stage, the step among them.
        let fresh = "PersonalZikrTests.\(UUID().uuidString)"
        let empty = try XCTUnwrap(UserDefaults(suiteName: fresh))
        defer { empty.removePersistentDomain(forName: fresh) }
        XCTAssertEqual(PersonalZikrStore(defaults: empty).plan.map(\.stage), PersonalZikrStage.allCases)
    }

    /// A new person's sequence: the 1st Latifa again between the 7th Latifa
    /// and Raabta, on, under the 1st Latifa's name.
    @MainActor func testAFreshSequenceHasTheFirstLatifaAgainBetweenTheSeventhAndRaabta() throws {
        let suite = "PersonalZikrTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let plan = PersonalZikrStore(defaults: defaults).plan
        let seventh = try XCTUnwrap(plan.firstIndex { $0.customID == nil && $0.stage == .latifa7 })
        XCTAssertEqual(plan[seventh...].prefix(3).map(\.id), ["latifa7", "latifa1Again", "raabta"])
        XCTAssertEqual(plan.first { $0.stage == .latifa1Again }?.title, plan.first { $0.stage == .latifa1 }?.title)
    }

    /// A sequence an earlier build wrote again after this one gave it the
    /// step (the earlier build cannot read the step and starts the sequence
    /// afresh without it) is given the step again; one this build saved
    /// without it keeps that choice.
    @MainActor func testASequenceAnEarlierBuildWroteAgainIsGivenTheStepAgain() throws {
        let suite = "PersonalZikrTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(PersonalZikrStore(defaults: defaults).plan.map(\.stage), PersonalZikrStage.allCases)
        XCTAssertEqual(defaults.integer(forKey: PersonalZikrStore.planVersionKey), PersonalZikrStore.planVersion)

        let earlier = PersonalZikrStage.allCases.filter { $0 != .latifa1Again }.map { PersonalZikrStep(stage: $0) }
        defaults.set(try JSONEncoder().encode(earlier), forKey: "personalZikr.plan")
        let store = PersonalZikrStore(defaults: defaults)
        XCTAssertEqual(store.plan.map(\.stage), PersonalZikrStage.allCases)

        store.configure(PersonalZikrStep(stage: .latifa1Again), enabled: false)
        XCTAssertEqual(PersonalZikrStore(defaults: defaults).plan.map(\.stage), earlier.map(\.stage))
    }

    func testReminderPickerKeepsSevenAMWhenDaylightSavingEnds() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let day = ISO8601DateFormatter().date(from: "2026-11-01T12:00:00Z")!
        let reminder = PersonalZikrReminder(minuteOfDay: 420)
        XCTAssertEqual(reminder.date(on: day, calendar: calendar), day)
        XCTAssertEqual(calendar.component(.hour, from: reminder.date(on: day, calendar: calendar)), 7)
    }
}
