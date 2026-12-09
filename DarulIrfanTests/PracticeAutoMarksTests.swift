import Foundation
import XCTest
@testable import DarulIrfan

/// What Self-accountability marks by itself, and when (owner, 8 December
/// 2026: "if someone did zikr it auto marks, same with tilawat etc and prayer
/// trackers etc"; later the same day: "Prayer read and congressional both
/// fill the requirement"): thirty minutes of Your Daily Personal Zikr, ten
/// minutes on Our Sheikh's live stage, five minutes of reading the Qur'an,
/// all five prayers prayed (alone or in congregation), and Istighfar's or
/// Durood Sharif's Tasbih counter reaching its number. The app only adds a
/// mark, on the day of the deed; the person's hand has the last word.
/// Android PracticeAutoMarksTest.
@MainActor
final class PracticeAutoMarksTests: XCTestCase {

    // MARK: - Fixtures

    /// A My Day file of its own, removed after the test.
    private func withStore(_ body: (MyDayStore, URL) throws -> Void) throws {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: folder) }
        let file = folder.appendingPathComponent("my_day.json")
        let store = MyDayStore(fileURL: file)
        store.loadIfNeeded()
        try body(store, file)
    }

    /// Defaults of their own for the presence meters, removed after the test.
    private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
        let name = "PracticeAutoMarksTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        try body(defaults)
    }

    /// Noon today on this machine: far from either midnight.
    private var noon: Date {
        Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date()) ?? Date()
    }

    private let live = HalqaStageUpdate.Live(title: nil, videoID: nil, startedAt: nil)

    private func mark(_ practiceID: String, _ dayKey: String) -> PracticeDayMark {
        PracticeDayMark(practiceID: practiceID, dayKey: dayKey)
    }

    /// How often the listeners were told of a written mark.
    private final class Heard {
        var times = 0
    }

    /// Our Sheikh's stage answering while the Zikr is live, so many seconds
    /// after `base`.
    private func poll(_ marker: PracticeAutoMarker, _ second: Int, from base: Date) {
        marker.stagePolled(groupID: HalqahStage.ourSheikhID, live: live, at: base.addingTimeInterval(Double(second)))
    }

    // MARK: - Personal Zikr

    func testPersonalZikrIsMarkedWhenTheDaysSessionsComeToThirtyMinutes() {
        func session(_ id: String, day: Int, hour: Int, minutes: Double) -> PersonalZikrEntry {
            let end = TestDates.make(year: 2026, month: 12, day: day, hour: hour, timeZone: TestDates.utc)
            return PersonalZikrEntry(id: id, startedAt: end.addingTimeInterval(-minutes * 60), endedAt: end, duration: minutes * 60)
        }
        let history = [
            session("a", day: 5, hour: 6, minutes: 30),      // the measure in one sitting
            session("b", day: 6, hour: 6, minutes: 18),      // two sittings that come to it
            session("c", day: 6, hour: 20, minutes: 12),
            session("d", day: 7, hour: 6, minutes: 29),      // a minute short
            session("e", day: 8, hour: 6, minutes: 10),
        ]
        XCTAssertEqual(PracticeAutoMarks.personalZikrDays(history, timeZone: TestDates.utc), ["2026-12-05", "2026-12-06"])
        XCTAssertEqual(PracticeAutoMarks.personalZikrDays([], timeZone: TestDates.utc), [])
    }

    func testASessionCountsOnTheDayItEnded() {
        // Begun at 23:50 on the 7th, ended at 00:25 on the 8th.
        let end = TestDates.make(year: 2026, month: 12, day: 8, hour: 0, minute: 25, timeZone: TestDates.utc)
        let entry = PersonalZikrEntry(id: "night", startedAt: end.addingTimeInterval(-35 * 60), endedAt: end, duration: 35 * 60)
        XCTAssertEqual(PracticeAutoMarks.personalZikrDays([entry], timeZone: TestDates.utc), ["2026-12-08"])
        // The day is the person's own: in Karachi that instant is the 8th too, in New York still the 7th.
        XCTAssertEqual(PracticeAutoMarks.personalZikrDays([entry], timeZone: TestDates.newYork), ["2026-12-07"])
    }

    // MARK: - Presence

    func testPresenceCountsOnlyWhileItKeepsComing() {
        var meter = PresenceMeter()
        let start = TestDates.make(year: 2026, month: 12, day: 8, hour: 9, timeZone: TestDates.utc)
        XCTAssertEqual(meter.sign(at: start, dayKey: "2026-12-08", gap: 30), 0)
        XCTAssertEqual(meter.sign(at: start.addingTimeInterval(2), dayKey: "2026-12-08", gap: 30), 2)
        XCTAssertEqual(meter.sign(at: start.addingTimeInterval(32), dayKey: "2026-12-08", gap: 30), 32)
        // Away longer than the gap: that time is not counted.
        XCTAssertEqual(meter.sign(at: start.addingTimeInterval(63), dayKey: "2026-12-08", gap: 30), 32)
        XCTAssertEqual(meter.sign(at: start.addingTimeInterval(65), dayKey: "2026-12-08", gap: 30), 34)
        // A clock set back adds nothing.
        XCTAssertEqual(meter.sign(at: start.addingTimeInterval(60), dayKey: "2026-12-08", gap: 30), 34)
        // A new day begins at nothing.
        XCTAssertEqual(meter.sign(at: start.addingTimeInterval(62), dayKey: "2026-12-09", gap: 30), 0)
        XCTAssertEqual(meter.dayKey, "2026-12-09")
    }

    // MARK: - Online Zikr

    func testTenMinutesOnOurSheikhsLiveStageMarkOnlineZikr() throws {
        try withStore { store, _ in
            try withDefaults { defaults in
                let marker = PracticeAutoMarker(store: store, defaults: defaults)
                let start = noon
                // A glance of one minute, the stage answering every two seconds.
                for second in stride(from: 0, through: 60, by: 2) { poll(marker, second, from: start) }
                XCTAssertFalse(store.isMarked("online-zikr", on: start))
                // Five minutes away are not counted; 598 seconds in all is not yet ten minutes.
                let back = start.addingTimeInterval(360)
                for second in stride(from: 0, through: 538, by: 2) { poll(marker, second, from: back) }
                XCTAssertFalse(store.isMarked("online-zikr", on: start))
                poll(marker, 540, from: back)
                XCTAssertTrue(store.isMarked("online-zikr", on: start))
                XCTAssertTrue(store.isMarkedByApp("online-zikr", on: start))
                XCTAssertEqual(store.markedCount(on: start), 1)
            }
        }
    }

    func testOnlyOurSheikhsStageWhileTheZikrIsLiveCounts() throws {
        try withStore { store, _ in
            try withDefaults { defaults in
                let marker = PracticeAutoMarker(store: store, defaults: defaults)
                let start = noon
                let test = HalqaStageUpdate.Live(title: nil, videoID: nil, startedAt: nil, isTest: true)
                for second in stride(from: 0, through: 1_200, by: 2) {
                    let now = start.addingTimeInterval(Double(second))
                    marker.stagePolled(groupID: "another-halqah", live: live, at: now)   // another Halqah's stage
                    marker.stagePolled(groupID: HalqahStage.ourSheikhID, live: nil, at: now)   // nothing live
                    marker.stagePolled(groupID: HalqahStage.ourSheikhID, live: test, at: now)  // an admin's test
                }
                XCTAssertFalse(store.isMarked("online-zikr", on: start))
            }
        }
    }

    // MARK: - Tilawat

    func testFiveMinutesOfReadingMarkTilawatAndSurviveARestart() throws {
        try withStore { store, _ in
            try withDefaults { defaults in
                let start = noon
                let before = PracticeAutoMarker(store: store, defaults: defaults)
                // A new place saved each minute: two minutes of reading.
                for offset in [0.0, 60, 120] { before.readingMoved(at: start.addingTimeInterval(offset)) }
                // A pause longer than three minutes is not reading.
                before.readingMoved(at: start.addingTimeInterval(120 + 181))
                XCTAssertFalse(store.isMarked("tilawat", on: start))

                // The app closed and opened again: the two minutes are kept.
                let after = PracticeAutoMarker(store: store, defaults: defaults)
                let later = start.addingTimeInterval(1_000)
                for offset in [0.0, 60, 120] { after.readingMoved(at: later.addingTimeInterval(offset)) }
                XCTAssertFalse(store.isMarked("tilawat", on: start), "four minutes are not five")
                after.readingMoved(at: later.addingTimeInterval(180))
                XCTAssertTrue(store.isMarked("tilawat", on: start))
                XCTAssertTrue(store.isMarkedByApp("tilawat", on: start))
            }
        }
    }

    // MARK: - The hand has the last word

    func testAMarkTakenOffByHandStaysOffThatDay() throws {
        try withStore { store, _ in
            let today = noon
            let key = DayKey.make(from: today)
            let tomorrowKey = DayKey.make(from: today.addingTimeInterval(86_400))

            XCTAssertTrue(store.markByApp("tilawat", dayKey: key))
            XCTAssertTrue(store.isMarkedByApp("tilawat", on: today))
            // The app marks once: asked again, it writes nothing.
            XCTAssertFalse(store.markByApp("tilawat", dayKey: key))

            // The person takes the mark off: the app does not put it back that day.
            XCTAssertTrue(store.toggleMark("tilawat", on: today))
            XCTAssertFalse(store.isMarked("tilawat", on: today))
            XCTAssertFalse(store.markByApp("tilawat", dayKey: key))
            XCTAssertFalse(store.isMarked("tilawat", on: today))
            // Another day is its own.
            XCTAssertTrue(store.markByApp("tilawat", dayKey: tomorrowKey))

            // Marked again by hand, the mark is the person's own.
            XCTAssertTrue(store.toggleMark("tilawat", on: today))
            XCTAssertTrue(store.isMarked("tilawat", on: today))
            XCTAssertFalse(store.isMarkedByApp("tilawat", on: today))
            // The app never takes a hand's mark off.
            XCTAssertFalse(store.applyAppMarks(adding: [], withdrawing: [mark("tilawat", key)]))
            XCTAssertTrue(store.isMarked("tilawat", on: today))
        }
    }

    func testTheAppMarksOnlyWhatItCanSeeAndOnlyOnThePersonsList() throws {
        var document = MyDayDocument()
        let key = "2026-12-08"
        // Tahajjud and a practice of the person's own are by hand: nothing in the app records them.
        for practice in ["tahajjud", UUID().uuidString] {
            XCTAssertFalse(PracticeAutoMarks.mayMark(practice, dayKey: key, in: document), practice)
        }
        // Every other practice of the form: Istighfar and Durood Sharif by their Tasbih counters.
        XCTAssertEqual(
            Set(PracticeAutoMarks.Source.allCases.map(\.practiceID)),
            Set(SelfAccountability.builtIn.map(\.id)).subtracting(["tahajjud"])
        )
        for source in PracticeAutoMarks.Source.allCases {
            XCTAssertTrue(PracticeAutoMarks.mayMark(source.practiceID, dayKey: key, in: document), source.rawValue)
        }
        XCTAssertNil(PracticeAutoMarks.applying(adding: [mark("tahajjud", key)], to: document))

        // A practice taken off the list is not marked.
        document.hiddenPractices = ["tilawat"]
        XCTAssertFalse(PracticeAutoMarks.mayMark("tilawat", dayKey: key, in: document))
        XCTAssertNil(PracticeAutoMarks.applying(adding: [mark("tilawat", key)], to: document))

        // A mark made by hand is the person's: the app adds nothing to it and does not call it its own.
        document = PracticeAutoMarks.toggledByHand("personal-zikr", dayKey: key, in: MyDayDocument())
        XCTAssertNil(PracticeAutoMarks.applying(adding: [mark("personal-zikr", key)], to: document))
        XCTAssertFalse(PracticeAutoMarks.isByApp("personal-zikr", dayKey: key, in: document))
    }

    func testAHandMarkOverAnAppMarkMakesItThePersonsOwn() {
        let key = "2026-12-08"
        var document = MyDayDocument()
        document = PracticeAutoMarks.applying(adding: [mark("online-zikr", key)], to: document) ?? document
        XCTAssertTrue(PracticeAutoMarks.isByApp("online-zikr", dayKey: key, in: document))
        // Off by hand, then on by hand.
        document = PracticeAutoMarks.toggledByHand("online-zikr", dayKey: key, in: document)
        XCTAssertEqual(document.handCleared[key], ["online-zikr"])
        XCTAssertNil(document.practiceMarks[key])
        XCTAssertNil(document.autoMarks[key])
        document = PracticeAutoMarks.toggledByHand("online-zikr", dayKey: key, in: document)
        XCTAssertEqual(document.practiceMarks[key], ["online-zikr"])
        XCTAssertNil(document.handCleared[key])
        XCTAssertFalse(PracticeAutoMarks.isByApp("online-zikr", dayKey: key, in: document))
        // A practice the app cannot see leaves no trace of having been taken off.
        document = PracticeAutoMarks.toggledByHand("tahajjud", dayKey: key, in: document)
        document = PracticeAutoMarks.toggledByHand("tahajjud", dayKey: key, in: document)
        XCTAssertNil(document.handCleared[key])
    }

    // MARK: - The five daily prayers

    func testFivePrayersCountPrayedAloneOrInCongregation() {
        let congregation: [Prayer: PrayerCompletion] = [.fajr: .jamaat, .dhuhr: .jamaat, .asr: .jamaat, .maghrib: .jamaat, .isha: .jamaat]
        let alone: [Prayer: PrayerCompletion] = [.fajr: .prayed, .dhuhr: .prayed, .asr: .prayed, .maghrib: .prayed, .isha: .prayed]
        var mixed = congregation
        mixed[.isha] = .prayed
        mixed[.fajr] = .prayed
        var made = congregation
        made[.asr] = .qaza
        var four = alone
        four[.isha] = nil
        var unmarked = alone
        unmarked[.maghrib] = .unmarked
        // Read alone or in congregation, all five fill the practice.
        XCTAssertTrue(PracticeAutoMarks.isFivePrayersDay(congregation))
        XCTAssertTrue(PracticeAutoMarks.isFivePrayersDay(alone))
        XCTAssertTrue(PracticeAutoMarks.isFivePrayersDay(mixed))
        // A prayer marked qaza, or one not marked, leaves the day short.
        XCTAssertFalse(PracticeAutoMarks.isFivePrayersDay(made))
        XCTAssertFalse(PracticeAutoMarks.isFivePrayersDay(four))
        XCTAssertFalse(PracticeAutoMarks.isFivePrayersDay(unmarked))
        XCTAssertFalse(PracticeAutoMarks.isFivePrayersDay([:]))
    }

    func testTheFivePrayersFollowThePrayerTracker() {
        let all: [Prayer: PrayerCompletion] = [.fajr: .jamaat, .dhuhr: .prayed, .asr: .jamaat, .maghrib: .prayed, .isha: .jamaat]
        var four = all
        four[.isha] = .qaza

        let keys = ["2026-12-05", "2026-12-06", "2026-12-07", "2026-12-08"]
        var document = MyDayDocument()
        // The 5th: marked by the app earlier, and no longer all five prayed.
        document = PracticeAutoMarks.applying(adding: [mark("congregation", "2026-12-05")], to: document) ?? document
        // The 6th: marked by hand, whatever the tracker holds.
        document = PracticeAutoMarks.toggledByHand("congregation", dayKey: "2026-12-06", in: document)
        // The 7th: all five prayed, but the person took the mark off that day.
        document = PracticeAutoMarks.applying(adding: [mark("congregation", "2026-12-07")], to: document) ?? document
        document = PracticeAutoMarks.toggledByHand("congregation", dayKey: "2026-12-07", in: document)

        let changes = PracticeAutoMarks.fivePrayersChanges(
            dayKeys: keys,
            tracker: ["2026-12-05": four, "2026-12-06": four, "2026-12-07": all, "2026-12-08": all],
            document: document
        )
        XCTAssertEqual(changes.adding, [mark("congregation", "2026-12-08")])
        XCTAssertEqual(changes.withdrawing, [mark("congregation", "2026-12-05")])

        let after = PracticeAutoMarks.applying(adding: changes.adding, withdrawing: changes.withdrawing, to: document)
        XCTAssertNil(after?.practiceMarks["2026-12-05"])
        XCTAssertEqual(after?.practiceMarks["2026-12-06"], ["congregation"])
        XCTAssertNil(after?.practiceMarks["2026-12-07"])
        XCTAssertEqual(after?.practiceMarks["2026-12-08"], ["congregation"])
        // A second look finds nothing left to change.
        if let after {
            let again = PracticeAutoMarks.fivePrayersChanges(
                dayKeys: keys,
                tracker: ["2026-12-05": four, "2026-12-06": four, "2026-12-07": all, "2026-12-08": all],
                document: after
            )
            XCTAssertTrue(again.adding.isEmpty)
            XCTAssertTrue(again.withdrawing.isEmpty)
        }
    }

    func testTheFivePrayersAreMarkedFromTheRealTrackerAndLeaveWithIt() async throws {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: folder) }
        let store = MyDayStore(fileURL: folder.appendingPathComponent("my_day.json"))
        store.loadIfNeeded()
        let name = "PracticeAutoMarksTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }

        let database = try await AppDatabase.inMemory()
        let tracker = TrackerRepository(database: database)
        let marker = PracticeAutoMarker(store: store, defaults: defaults, tracker: tracker)
        let now = Date()
        let today = DayKey.make(from: now)

        // Four in congregation: not yet.
        try await tracker.savePrayerLogs(Prayer.obligatory.dropLast().map {
            PrayerLogEntry(dayKey: today, prayer: $0, completion: .jamaat, updatedAt: now)
        })
        await marker.compareFivePrayers()
        XCTAssertFalse(store.isMarked("congregation", on: now))

        // The fifth, prayed alone: the practice is marked, by the app.
        try await tracker.savePrayerLog(PrayerLogEntry(dayKey: today, prayer: .isha, completion: .prayed, updatedAt: now))
        await marker.compareFivePrayers()
        XCTAssertTrue(store.isMarked("congregation", on: now))
        XCTAssertTrue(store.isMarkedByApp("congregation", on: now))

        // Another of the five read alone instead of in congregation: still all five.
        try await tracker.savePrayerLog(PrayerLogEntry(dayKey: today, prayer: .asr, completion: .prayed, updatedAt: now))
        await marker.compareFivePrayers()
        XCTAssertTrue(store.isMarked("congregation", on: now))

        // One of the five put right as qaza: the app's own mark leaves with it.
        try await tracker.savePrayerLog(PrayerLogEntry(dayKey: today, prayer: .asr, completion: .qaza, updatedAt: now))
        await marker.compareFivePrayers()
        XCTAssertFalse(store.isMarked("congregation", on: now))

        // Marked by hand, it stays whatever the tracker holds.
        XCTAssertTrue(store.toggleMark("congregation", on: now))
        await marker.compareFivePrayers()
        XCTAssertTrue(store.isMarked("congregation", on: now))
        XCTAssertFalse(store.isMarkedByApp("congregation", on: now))
    }

    // MARK: - The file

    func testTheAppsMarksAreSavedInOneWriteAndToldOnce() throws {
        try withStore { store, file in
            let heard = Heard()
            let observer = NotificationCenter.default.addObserver(
                forName: .devotionalMarksChanged, object: nil, queue: nil
            ) { _ in heard.times += 1 }
            defer { NotificationCenter.default.removeObserver(observer) }

            let today = noon
            let key = DayKey.make(from: today)
            XCTAssertTrue(store.applyAppMarks(adding: [mark("personal-zikr", key), mark("tilawat", key)]))
            XCTAssertEqual(heard.times, 1, "two marks in one write are told once")
            XCTAssertFalse(store.applyAppMarks(adding: [mark("personal-zikr", key)]))
            XCTAssertEqual(heard.times, 1, "nothing written, nothing told")
            XCTAssertTrue(store.toggleMark("tahajjud", on: today))
            XCTAssertEqual(heard.times, 2)

            // Read back from the file: the marks and where they came from.
            let reloaded = MyDayStore(fileURL: file)
            reloaded.loadIfNeeded()
            XCTAssertEqual(reloaded.document, store.document)
            XCTAssertEqual(reloaded.markedCount(on: today), 3)
            XCTAssertTrue(reloaded.isMarkedByApp("tilawat", on: today))
            XCTAssertFalse(reloaded.isMarkedByApp("tahajjud", on: today))
        }
    }

    func testAnOlderFileOpensAndADamagedEntryCostsOnlyItself() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        // A file written before the app marked by itself: neither field is there.
        let older = Data(#"{"version":1,"practiceMarks":{"2026-12-07":["tahajjud","tilawat"]}}"#.utf8)
        let opened = try decoder.decode(MyDayDocument.self, from: older)
        XCTAssertEqual(opened.practiceMarks["2026-12-07"], ["tahajjud", "tilawat"])
        XCTAssertTrue(opened.autoMarks.isEmpty)
        XCTAssertTrue(opened.handCleared.isEmpty)
        XCTAssertFalse(PracticeAutoMarks.isByApp("tilawat", dayKey: "2026-12-07", in: opened))

        // One damaged day costs that day's note of where a mark came from, never the marks.
        let damaged = Data(#"""
        {"practiceMarks":{"2026-12-07":["tilawat"],"2026-12-08":["tilawat"]},
         "autoMarks":{"2026-12-07":5,"2026-12-08":["tilawat"]},
         "handCleared":{"2026-12-06":["online-zikr"],"2026-12-05":"x"}}
        """#.utf8)
        let kept = try decoder.decode(MyDayDocument.self, from: damaged)
        XCTAssertEqual(kept.practiceMarks.count, 2)
        XCTAssertEqual(kept.autoMarks, ["2026-12-08": ["tilawat"]])
        XCTAssertEqual(kept.handCleared, ["2026-12-06": ["online-zikr"]])
    }
}
