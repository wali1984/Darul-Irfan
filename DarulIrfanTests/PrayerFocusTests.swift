import XCTest
@testable import DarulIrfan

/// The prayer cards' rule (`PrayerFocusRule`): the prayer whose time it is
/// for the first half of its window while it is not marked, else the next
/// prayer with the last one; the marks the app writes for the widgets and
/// the Watch; and the Live Activity that follows the same rule.
final class PrayerFocusTests: XCTestCase {
    private let karachi = TimeZone(identifier: "Asia/Karachi")!

    private func karachi(_ day: Int, _ hour: Int, _ minute: Int, month: Int = 10) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = karachi
        return calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    private func dayKey(_ day: Int, month: Int = 10) -> String {
        String(format: "2026-%02d-%02d", month, day)
    }

    private func prayer(_ key: String, _ time: Date, day: String?, obligatory: Bool = true) -> WidgetPrayerTime {
        WidgetPrayerTime(prayerKey: key, displayName: key.capitalized, time: time, isObligatory: obligatory, dayKey: day)
    }

    /// Fajr 5:01, sunrise 6:21, Dhuhr 11:57, Asr 15:54, Maghrib 17:33,
    /// Isha 18:50, from 27 to 30 October, each under its own day.
    private func times() -> [WidgetPrayerTime] {
        (27...30).flatMap { day in
            [
                prayer("fajr", karachi(day, 5, 1), day: dayKey(day)),
                prayer("sunrise", karachi(day, 6, 21), day: dayKey(day), obligatory: false),
                prayer("dhuhr", karachi(day, 11, 57), day: dayKey(day)),
                prayer("asr", karachi(day, 15, 54), day: dayKey(day)),
                prayer("maghrib", karachi(day, 17, 33), day: dayKey(day)),
                prayer("isha", karachi(day, 18, 50), day: dayKey(day))
            ]
        }
    }

    private func time(_ key: String, _ day: Int) -> WidgetPrayerTime {
        times().first { $0.prayerKey == key && $0.dayKey == dayKey(day) }!
    }

    private func snapshot(marks: [String: [String: String]]? = nil) -> PrayerWidgetSnapshot {
        PrayerWidgetSnapshot(
            generatedAt: karachi(27, 0, 0),
            placeName: "Rawalpindi",
            upcomingTimes: times(),
            hijriDateText: "15 Rabi al-Awwal 1448",
            suhoorEndsAt: nil,
            iftarAt: nil,
            devotionalMetrics: marks.map {
                WidgetDevotionalMetrics(
                    prayersCompleted: 0,
                    prayerGoal: 5,
                    prayerStreakDays: 0,
                    prayerCompletionRate: 0,
                    quranSurahNumber: nil,
                    quranAyahNumber: nil,
                    tasbihTitle: nil,
                    tasbihCount: 0,
                    tasbihTarget: nil,
                    zikrCompletionsToday: 0,
                    updatedAt: karachi(28, 0, 0),
                    prayerMarks: $0
                )
            },
            timeZoneIdentifier: "Asia/Karachi"
        )
    }

    private func shown(at date: Date, marked: Set<String> = []) -> PrayerFocus? {
        PrayerFocusRule.focus(at: date, times: times()) { time in
            marked.contains("\(time.dayKey ?? "")/\(time.prayerKey)")
        }
    }

    // MARK: - Now and next

    func testTheUnmarkedPrayerIsNowForTheFirstHalfOfItsWindow() throws {
        // Dhuhr's window runs to Asr: 11:57 to 15:54, half way at 13:55:30.
        let focus = try XCTUnwrap(shown(at: karachi(28, 12, 30)))
        XCTAssertEqual(focus.kind, .now)
        XCTAssertEqual(focus.prayer, time("dhuhr", 28))
        XCTAssertEqual(focus.windowEnd, karachi(28, 15, 54))
        XCTAssertEqual(focus.halfway, karachi(28, 13, 55).addingTimeInterval(30))
        XCTAssertNil(focus.last)
        XCTAssertEqual(focus.window, karachi(28, 11, 57)...karachi(28, 15, 54))
        XCTAssertEqual(PrayerFocusRule.focus(at: karachi(28, 11, 57), times: times()) { _ in false }?.kind, .now,
                       "Now from the prayer's first minute")
    }

    func testFromTheHalfPointTheNextPrayerShowsWithTheLastBesideIt() throws {
        let halfway = karachi(28, 13, 55).addingTimeInterval(30)
        XCTAssertEqual(shown(at: halfway.addingTimeInterval(-1))?.kind, .now)
        let focus = try XCTUnwrap(shown(at: halfway))
        XCTAssertEqual(focus.kind, .next)
        XCTAssertEqual(focus.prayer, time("asr", 28))
        XCTAssertEqual(focus.last, time("dhuhr", 28))
        XCTAssertNil(focus.windowEnd)
        XCTAssertNil(focus.halfway)
        XCTAssertNil(focus.window)
    }

    func testAMarkMovesTheCardOnAtOnce() throws {
        let focus = try XCTUnwrap(shown(at: karachi(28, 12, 30), marked: ["\(dayKey(28))/dhuhr"]))
        XCTAssertEqual(focus.kind, .next)
        XCTAssertEqual(focus.prayer, time("asr", 28))
        XCTAssertEqual(focus.last, time("dhuhr", 28))
        // The same prayer on another day's mark does not count.
        XCTAssertEqual(self.shown(at: karachi(28, 12, 30), marked: ["\(dayKey(27))/dhuhr"])?.kind, .now)
    }

    func testMarksThatCannotBeReadGoByTheTimeAlone() {
        let early = PrayerFocusRule.focus(at: karachi(28, 12, 30), times: times()) { _ in nil }
        XCTAssertEqual(early?.kind, .now)
        let late = PrayerFocusRule.focus(at: karachi(28, 14, 30), times: times()) { _ in nil }
        XCTAssertEqual(late?.kind, .next)
        XCTAssertEqual(late?.last, time("dhuhr", 28))
    }

    func testFajrsWindowEndsAtSunriseAndDhuhrFollowsWithFajrAsTheLast() throws {
        let fajr = try XCTUnwrap(shown(at: karachi(28, 5, 30)))
        XCTAssertEqual(fajr.kind, .now)
        XCTAssertEqual(fajr.prayer, time("fajr", 28))
        XCTAssertEqual(fajr.windowEnd, karachi(28, 6, 21))
        XCTAssertEqual(fajr.halfway, karachi(28, 5, 41))

        for date in [karachi(28, 5, 41), karachi(28, 6, 30), karachi(28, 11, 56)] {
            let focus = try XCTUnwrap(shown(at: date))
            XCTAssertEqual(focus.kind, .next, "between half way through Fajr and Dhuhr")
            XCTAssertEqual(focus.prayer, time("dhuhr", 28))
            XCTAssertEqual(focus.last, time("fajr", 28))
        }
    }

    func testIshasWindowRunsToTheNextDaysFajr() throws {
        // 18:50 to 5:01 the next day: half way at 23:55:30.
        let isha = try XCTUnwrap(shown(at: karachi(28, 21, 0)))
        XCTAssertEqual(isha.kind, .now)
        XCTAssertEqual(isha.windowEnd, karachi(29, 5, 1))
        XCTAssertEqual(isha.halfway, karachi(28, 23, 55).addingTimeInterval(30))

        let afterMidnight = try XCTUnwrap(shown(at: karachi(29, 0, 30)))
        XCTAssertEqual(afterMidnight.kind, .next)
        XCTAssertEqual(afterMidnight.prayer, time("fajr", 29))
        XCTAssertEqual(afterMidnight.last, time("isha", 28), "the day before's Isha")
    }

    func testAfterMidnightTheDayBeforesIshaCanStillBeNow() throws {
        // A short summer night: Isha 22:30, Fajr 3:30, half way at 1:00.
        let times = [
            prayer("isha", karachi(20, 22, 30, month: 6), day: dayKey(20, month: 6)),
            prayer("fajr", karachi(21, 3, 30, month: 6), day: dayKey(21, month: 6)),
            prayer("sunrise", karachi(21, 5, 0, month: 6), day: dayKey(21, month: 6), obligatory: false),
            prayer("dhuhr", karachi(21, 12, 10, month: 6), day: dayKey(21, month: 6))
        ]
        let now = try XCTUnwrap(PrayerFocusRule.focus(at: karachi(21, 0, 30, month: 6), times: times) { _ in false })
        XCTAssertEqual(now.kind, .now)
        XCTAssertEqual(now.prayer.dayKey, dayKey(20, month: 6), "the mark is kept on the day before")
        XCTAssertEqual(now.windowEnd, karachi(21, 3, 30, month: 6))
        XCTAssertEqual(now.halfway, karachi(21, 1, 0, month: 6))

        let marked = try XCTUnwrap(PrayerFocusRule.focus(at: karachi(21, 0, 30, month: 6), times: times) { _ in true })
        XCTAssertEqual(marked.kind, .next)
        XCTAssertEqual(marked.prayer.prayerKey, "fajr")
        XCTAssertEqual(marked.last?.prayerKey, "isha")
    }

    func testBeforeTheFirstTimeThereIsNoLastAndAfterTheLastThereIsNothing() {
        let first = shown(at: karachi(27, 3, 0))
        XCTAssertEqual(first?.kind, .next)
        XCTAssertEqual(first?.prayer, time("fajr", 27))
        XCTAssertNil(first?.last)
        XCTAssertNil(shown(at: karachi(31, 0, 0)), "no prayer ahead in the times")
    }

    func testWindowProgressRunsFromNoneToAll() throws {
        let focus = try XCTUnwrap(shown(at: karachi(28, 12, 30)))
        XCTAssertEqual(focus.windowProgress(at: karachi(28, 11, 57)), 0, accuracy: 0.0001)
        XCTAssertEqual(focus.windowProgress(at: karachi(28, 13, 55).addingTimeInterval(30)), 0.5, accuracy: 0.0001)
        XCTAssertEqual(focus.windowProgress(at: karachi(28, 17, 0)), 1, accuracy: 0.0001)
        let next = try XCTUnwrap(self.shown(at: karachi(28, 14, 0)))
        XCTAssertEqual(next.windowProgress(at: karachi(28, 14, 0)), 0)
    }

    /// The line under the next prayer's countdown runs from the last prayer
    /// beside it, as the widgets' rings do: from Fajr between sunrise and
    /// Dhuhr, from the day before's Isha after midnight.
    func testTheWaitRunsFromTheLastPrayerToTheNext() throws {
        let morning = try XCTUnwrap(shown(at: karachi(28, 11, 15)))
        XCTAssertEqual(morning.last, time("fajr", 28))
        XCTAssertEqual(morning.waitProgress(at: karachi(28, 11, 15)), 374.0 / 416.0, accuracy: 0.0001)
        let night = try XCTUnwrap(shown(at: karachi(29, 1, 30)))
        XCTAssertEqual(night.prayer, time("fajr", 29))
        XCTAssertEqual(night.last, time("isha", 28))
        XCTAssertEqual(night.waitProgress(at: karachi(29, 1, 30)), 400.0 / 611.0, accuracy: 0.0001)
        XCTAssertEqual(night.waitProgress(at: karachi(29, 5, 1)), 1, accuracy: 0.0001)
        XCTAssertEqual(snapshot().countdownInterval(for: night, at: karachi(29, 1, 30)), karachi(28, 18, 50)...karachi(29, 5, 1))
        XCTAssertEqual(try XCTUnwrap(shown(at: karachi(27, 3, 0))).waitProgress(at: karachi(27, 3, 0)), 0, "no last prayer")
        XCTAssertEqual(try XCTUnwrap(shown(at: karachi(28, 12, 30))).waitProgress(at: karachi(28, 12, 30)), 0, "now has no wait")
    }

    func testHalfPointsOfEveryWindowWithAnEnd() {
        let day = times().filter { $0.dayKey == dayKey(28) } + [time("fajr", 29)]
        XCTAssertEqual(PrayerFocusRule.halfPoints(in: day), [
            karachi(28, 5, 41),
            karachi(28, 13, 55).addingTimeInterval(30),
            karachi(28, 16, 43).addingTimeInterval(30),
            karachi(28, 18, 11).addingTimeInterval(30),
            karachi(28, 23, 55).addingTimeInterval(30)
        ], "the last Fajr has no end among the times")
    }

    func testWithoutSunriseFajrRunsToTheNextPrayer() {
        let times = [prayer("fajr", karachi(28, 5, 1), day: nil), prayer("dhuhr", karachi(28, 11, 57), day: nil)]
        XCTAssertEqual(PrayerFocusRule.windowEnd(of: times[0], in: times), karachi(28, 11, 57))
    }

    // MARK: - The marks the app writes

    func testTheSnapshotReadsEachPrayersMarkUnderItsDay() {
        let snapshot = snapshot(marks: [dayKey(28): ["dhuhr": "jamaat", "fajr": "qaza"], dayKey(27): [:]])
        XCTAssertEqual(snapshot.mark(of: time("dhuhr", 28)), .jamaat)
        XCTAssertEqual(snapshot.mark(of: time("fajr", 28)), .qaza)
        XCTAssertEqual(snapshot.mark(of: time("asr", 28)), .unmarked)
        XCTAssertEqual(snapshot.mark(of: time("isha", 27)), .unmarked)
        XCTAssertNil(snapshot.mark(of: time("dhuhr", 29)), "a day the app wrote no marks for")
        var untagged = time("dhuhr", 28)
        untagged.dayKey = nil
        XCTAssertNil(snapshot.mark(of: untagged), "a snapshot from an earlier build")
        XCTAssertNil(self.snapshot().mark(of: time("dhuhr", 28)), "no marks written at all")
    }

    func testTheWidgetsFollowTheMarksAndTheTimeWhereThereAreNone() throws {
        let snapshot = snapshot(marks: [dayKey(28): ["dhuhr": "prayed"]])
        let marked = try XCTUnwrap(snapshot.focus(at: karachi(28, 12, 30)))
        XCTAssertEqual(marked.kind, .next)
        XCTAssertEqual(marked.prayer, time("asr", 28))
        XCTAssertEqual(marked.last, time("dhuhr", 28))
        XCTAssertEqual(snapshot.focus(at: karachi(28, 16, 0))?.kind, .now, "Asr is not marked")
        XCTAssertEqual(snapshot.focus(at: karachi(29, 12, 30))?.kind, .now, "no marks for the 29th: the time alone")
    }

    func testTheCountdownRunsOverTheWindowWhileNowAndTowardsTheNextPrayerAfter() throws {
        let snapshot = snapshot()
        let now = try XCTUnwrap(snapshot.focus(at: karachi(28, 12, 30)))
        XCTAssertEqual(snapshot.countdownInterval(for: now, at: karachi(28, 12, 30)), karachi(28, 11, 57)...karachi(28, 15, 54))
        let next = try XCTUnwrap(snapshot.focus(at: karachi(28, 14, 0)))
        XCTAssertEqual(snapshot.countdownInterval(for: next, at: karachi(28, 14, 0)), karachi(28, 11, 57)...karachi(28, 15, 54))
        let afterFajr = try XCTUnwrap(snapshot.focus(at: karachi(28, 7, 0)))
        XCTAssertEqual(snapshot.countdownInterval(for: afterFajr, at: karachi(28, 7, 0)), karachi(28, 5, 1)...karachi(28, 11, 57))
    }

    func testMarkWordsAndSymbolsFollowTheTrackersMarks() {
        XCTAssertEqual(Set(WidgetPrayerMark.allCases.map(\.rawValue)), Set(PrayerCompletion.allCases.map(\.rawValue)))
        XCTAssertFalse(WidgetPrayerMark.unmarked.isMarked)
        XCTAssertTrue([WidgetPrayerMark.prayed, .jamaat, .qaza].allSatisfy(\.isMarked))
        XCTAssertNil(WidgetPrayerMark.unmarked.symbolName)
        XCTAssertEqual(WidgetPrayerMark.jamaat.word, "In congregation")
    }

    func testMarksAndDayKeysRoundTripAndOldSnapshotsStillDecode() throws {
        let snapshot = snapshot(marks: [dayKey(28): ["dhuhr": "jamaat"]])
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        XCTAssertEqual(try decoder.decode(PrayerWidgetSnapshot.self, from: encoder.encode(snapshot)), snapshot)

        let legacyTime = #"{"prayerKey":"fajr","displayName":"Fajr","time":"2026-10-28T00:01:00Z","isObligatory":true}"#
        XCTAssertNil(try decoder.decode(WidgetPrayerTime.self, from: Data(legacyTime.utf8)).dayKey)
        let legacyState = #"{"prayerName":"Asr","prayerTime":0}"#
        let state = try JSONDecoder().decode(PrayerActivityAttributes.ContentState.self, from: Data(legacyState.utf8))
        XCTAssertNil(state.currentPrayerName)
        XCTAssertNil(state.lastPrayerMark)
    }

    /// The Live Activity speaks the app's language with Western digits, as
    /// the widgets do; one an earlier build started recorded none and keeps
    /// the phone's.
    func testTheLiveActivitySpeaksTheAppsLanguage() throws {
        let urdu = PrayerActivityAttributes(placeName: "Rawalpindi", timeZoneIdentifier: "Asia/Karachi", languageCode: "ur")
        XCTAssertEqual(urdu.displayLocale?.language.languageCode?.identifier, "ur")
        XCTAssertEqual(urdu.displayLocale?.numberingSystem.identifier, "latn")
        XCTAssertEqual(urdu.readsRightToLeft, true)
        XCTAssertEqual(PrayerActivityAttributes(placeName: "Rawalpindi", languageCode: "en").readsRightToLeft, false)

        let legacy = #"{"placeName":"Rawalpindi","timeZoneIdentifier":"Asia/Karachi"}"#
        let earlier = try JSONDecoder().decode(PrayerActivityAttributes.self, from: Data(legacy.utf8))
        XCTAssertNil(earlier.languageCode)
        XCTAssertNil(earlier.displayLocale)
        XCTAssertNil(earlier.readsRightToLeft)
    }

    @MainActor
    func testTheMarksWrittenForTheCardsCoverEveryDayAskedFor() {
        let rows = [
            PrayerLogEntry(dayKey: dayKey(28), prayer: .dhuhr, completion: .jamaat, updatedAt: Date()),
            PrayerLogEntry(dayKey: dayKey(28), prayer: .asr, completion: .unmarked, updatedAt: Date()),
            PrayerLogEntry(dayKey: dayKey(27), prayer: .isha, completion: .qaza, updatedAt: Date()),
            PrayerLogEntry(dayKey: dayKey(20), prayer: .fajr, completion: .prayed, updatedAt: Date())
        ]
        XCTAssertEqual(
            DevotionalMetricsSyncService.prayerMarks(rows, days: [dayKey(27), dayKey(28)]),
            [dayKey(27): ["isha": "qaza"], dayKey(28): ["dhuhr": "jamaat"]]
        )
        XCTAssertEqual(DevotionalMetricsSyncService.prayerMarks([], days: [dayKey(28)]), [dayKey(28): [:]])
    }

    // MARK: - Today's card's times

    @MainActor
    func testTodaysCardKeepsEachScheduleUnderItsOwnDay() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = karachi
        let place = PlaceCoordinate(latitude: 33.5651, longitude: 73.0169, name: "Rawalpindi", timeZoneIdentifier: "Asia/Karachi")
        func schedule(_ day: Int) -> PrayerDaySchedule {
            PrayerDaySchedule(
                date: DateComponents(year: 2026, month: 10, day: day),
                location: place,
                times: [
                    .fajr: karachi(day, 5, 1), .sunrise: karachi(day, 6, 21), .dhuhr: karachi(day, 11, 57),
                    .asr: karachi(day, 15, 54), .maghrib: karachi(day, 17, 33), .isha: karachi(day, 18, 50)
                ]
            )
        }
        let now = karachi(28, 0, 30)
        let times = PrayerViewModel.focusTimes(
            yesterday: schedule(27), today: schedule(28), tomorrow: schedule(29), now: now, calendar: calendar
        )
        XCTAssertEqual(times.count, 18)
        XCTAssertEqual(times.map(\.time), times.map(\.time).sorted())
        XCTAssertEqual(times.first?.dayKey, dayKey(27))
        XCTAssertEqual(times.last?.dayKey, dayKey(29))
        XCTAssertEqual(times.filter { !$0.isObligatory }.map(\.prayerKey), ["sunrise", "sunrise", "sunrise"])
        let focus = try XCTUnwrap(PrayerFocusRule.focus(at: now, times: times) { _ in false })
        XCTAssertEqual(focus.kind, .next)
        XCTAssertEqual(focus.prayer.dayKey, dayKey(28))
        XCTAssertEqual(focus.last?.prayerKey, "isha")
        XCTAssertEqual(focus.last?.dayKey, dayKey(27))
        XCTAssertNil(PrayerViewModel.focusTimes(yesterday: nil, today: nil, tomorrow: nil, now: now, calendar: calendar).first)
    }

    // MARK: - Live Activity

    @MainActor
    func testTheLiveActivityShowsTheCardsPrayerAndGoesStaleWhereItChanges() throws {
        let snapshot = snapshot()
        let now = try XCTUnwrap(PrayerLiveActivityCoordinator.content(for: snapshot, at: karachi(28, 12, 30)))
        XCTAssertEqual(now.state.currentPrayerName, "Dhuhr")
        XCTAssertEqual(now.state.currentPrayerTime, karachi(28, 11, 57))
        XCTAssertEqual(now.state.currentPrayerEnds, karachi(28, 15, 54))
        XCTAssertEqual(now.state.prayerName, "Asr")
        XCTAssertEqual(now.state.lastPrayerName, "Dhuhr", "shown as the last once the half point passes")
        XCTAssertEqual(now.state.lastPrayerMark, WidgetPrayerMark.unmarked.rawValue)
        XCTAssertEqual(now.staleDate, karachi(28, 13, 55).addingTimeInterval(30))

        let next = try XCTUnwrap(PrayerLiveActivityCoordinator.content(for: snapshot, at: karachi(28, 14, 0)))
        XCTAssertNil(next.state.currentPrayerName)
        XCTAssertEqual(next.state.prayerName, "Asr")
        XCTAssertEqual(next.state.prayerTime, karachi(28, 15, 54))
        XCTAssertEqual(next.state.followingPrayerName, "Maghrib")
        XCTAssertEqual(next.state.lastPrayerName, "Dhuhr")
        XCTAssertNil(next.state.lastPrayerMark, "no marks written for the day")
        XCTAssertEqual(next.staleDate, karachi(28, 15, 54))

        let marked = self.snapshot(marks: [dayKey(28): ["dhuhr": "prayed"]])
        let afterMark = try XCTUnwrap(PrayerLiveActivityCoordinator.content(for: marked, at: karachi(28, 12, 30)))
        XCTAssertNil(afterMark.state.currentPrayerName, "a marked prayer gives way at once")
        XCTAssertEqual(afterMark.state.lastPrayerMark, WidgetPrayerMark.prayed.rawValue)
    }
}
