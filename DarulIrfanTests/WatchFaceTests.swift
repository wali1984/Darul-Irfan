import Foundation
import XCTest
@testable import DarulIrfan

/// The Watch's own dial, what the Watch says of the Zikr, the complications'
/// lines and the set-ups of Apple's faces (owner, 8 December 2026: the seal,
/// the time, the prayer and the Zikr on the Watch, with the stage showing
/// while the Zikr is on and the next session when it ends).
@MainActor
final class WatchFaceTests: XCTestCase {
    private let newYork = TimeZone(identifier: "America/New_York")!
    private let karachi = TimeZone(identifier: "Asia/Karachi")!

    /// A moment of 8 December 2026 on New York's clock.
    private func at(_ hour: Int, _ minute: Int, _ second: Int = 0, day: Int = 8) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = newYork
        return calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute, second: second))!
    }

    private func dayKey(_ day: Int) -> String { String(format: "2026-12-%02d", day) }

    private func prayer(_ key: String, _ time: Date, day: Int, obligatory: Bool = true) -> WidgetPrayerTime {
        WidgetPrayerTime(prayerKey: key, displayName: key.capitalized, time: time, isObligatory: obligatory, dayKey: dayKey(day))
    }

    /// Fajr 5:40, sunrise 7:08, Dhuhr 12:05, Asr 14:28, Maghrib 16:31 and
    /// Isha 18:01 on 7, 8 and 9 December.
    private func times() -> [WidgetPrayerTime] {
        (7...9).flatMap { day in
            [
                prayer("fajr", at(5, 40, day: day), day: day),
                prayer("sunrise", at(7, 8, day: day), day: day, obligatory: false),
                prayer("dhuhr", at(12, 5, day: day), day: day),
                prayer("asr", at(14, 28, day: day), day: day),
                prayer("maghrib", at(16, 31, day: day), day: day),
                prayer("isha", at(18, 1, day: day), day: day)
            ]
        }
    }

    /// Tahajjud Zikr 4:30 to 5:15 and Daily Zikr 23:15 to 23:59, each day.
    private func sessions() -> [WidgetZikrSession] {
        (7...9).flatMap { day in
            [
                WidgetZikrSession(id: "tahajjud-\(day)", title: "Tahajjud Zikr", startsAt: at(4, 30, day: day), endsAt: at(5, 15, day: day)),
                WidgetZikrSession(id: "daily-\(day)", title: "Daily Zikr", startsAt: at(23, 15, day: day), endsAt: at(23, 59, day: day))
            ]
        }
    }

    private func snapshot(
        live: WatchLiveZikr? = nil,
        marks: [String: [String: String]]? = nil,
        sessions: [WidgetZikrSession]? = nil,
        language: String? = "en"
    ) -> PrayerWidgetSnapshot {
        PrayerWidgetSnapshot(
            generatedAt: at(0, 0),
            placeName: "New York",
            upcomingTimes: times(),
            hijriDateText: "28 Jumada al-Thani 1448",
            suhoorEndsAt: nil,
            iftarAt: nil,
            zikrSessions: sessions ?? self.sessions(),
            devotionalMetrics: marks.map {
                WidgetDevotionalMetrics(
                    prayersCompleted: 4, prayerGoal: 5, prayerStreakDays: 0, prayerCompletionRate: 0,
                    quranSurahNumber: nil, quranAyahNumber: nil, tasbihTitle: nil, tasbihCount: 0,
                    tasbihTarget: nil, zikrCompletionsToday: 0, updatedAt: at(9, 0), prayerMarks: $0
                )
            },
            timeZoneIdentifier: newYork.identifier,
            languageCode: language,
            liveZikr: live
        )
    }

    private func liveWord(heard: Date, stage: String? = "3rd Latifa", stageID: String? = "latifa-3") -> WatchLiveZikr {
        WatchLiveZikr(isLive: true, startedAt: at(23, 15), stageTitle: stage, stageTitleUr: nil, stageID: stageID, endedAt: nil, heardAt: heard)
    }

    private func endedWord(at ended: Date, heard: Date) -> WatchLiveZikr {
        WatchLiveZikr(isLive: false, startedAt: nil, stageTitle: nil, stageTitleUr: nil, stageID: nil, endedAt: ended, heardAt: heard)
    }

    // MARK: - The dial

    func testTheHandsStandWhereTheTimeIs() {
        let hands = WatchDial.hands(at: at(10, 9, 30), in: newYork)
        XCTAssertEqual(hands.second, 180, accuracy: 0.001)
        XCTAssertEqual(hands.minute, 57, accuracy: 0.001)
        XCTAssertEqual(hands.hour, 304.75, accuracy: 0.001)
        // Afternoon hours come round the same dial.
        XCTAssertEqual(WatchDial.hands(at: at(15, 0), in: newYork).hour, 90, accuracy: 0.001)
        XCTAssertEqual(WatchDial.hands(at: at(0, 0), in: newYork).hour, 0, accuracy: 0.001)
    }

    /// The hands go by the place's clock: the same moment stands ten hours
    /// further on in Karachi.
    func testTheHandsGoByThePlacesClock() {
        let moment = at(10, 0)
        XCTAssertEqual(WatchDial.hands(at: moment, in: newYork).hour, 300, accuracy: 0.001)
        XCTAssertEqual(WatchDial.hands(at: moment, in: karachi).hour, 240, accuracy: 0.001)
    }

    func testTheGoldArcRunsFromTheHourHandToThePrayer() throws {
        let arc = try XCTUnwrap(WatchDial.arc(from: at(10, 0), to: at(12, 0), in: newYork))
        XCTAssertEqual(arc.start, 300, accuracy: 0.001)
        XCTAssertEqual(arc.sweep, 60, accuracy: 0.001)
        // The arc ends where the prayer's mark sits.
        XCTAssertEqual(WatchDial.rimDegrees(of: at(12, 0), in: newYork), 0, accuracy: 0.001)
        // Twelve hours and more is the whole rim, never more than one turn.
        XCTAssertEqual(try XCTUnwrap(WatchDial.arc(from: at(1, 0), to: at(18, 0), in: newYork)).sweep, 360, accuracy: 0.001)
        // A time that has come draws no arc.
        XCTAssertNil(WatchDial.arc(from: at(12, 0), to: at(12, 0), in: newYork))
        XCTAssertNil(WatchDial.arc(from: at(12, 1), to: at(12, 0), in: newYork))
    }

    /// The star turns once in 40 seconds, the rim's arc the other way once
    /// in 20, and the halo breathes over 5.2 seconds, as the stage on the
    /// iPhone moves.
    func testTheDialMovesAsTheStageDoes() {
        let start = WatchDialMotion.frame(.animated, elapsed: 0)
        XCTAssertEqual(start.starDegrees, 0, accuracy: 0.001)
        XCTAssertEqual(start.glow, 0.25, accuracy: 0.001)
        XCTAssertEqual(WatchDialMotion.frame(.animated, elapsed: 10).starDegrees, 90, accuracy: 0.001)
        XCTAssertEqual(WatchDialMotion.frame(.animated, elapsed: 5).arcDegrees, -90, accuracy: 0.001)
        XCTAssertEqual(WatchDialMotion.frame(.animated, elapsed: 2.6).glow, 0.60, accuracy: 0.001)
        XCTAssertEqual(WatchDialMotion.frame(.animated, elapsed: 5.2).glow, 0.25, accuracy: 0.001)
        XCTAssertEqual(WatchDialMotion.frame(.animated, elapsed: 40).starDegrees, 0, accuracy: 0.001)
    }

    /// Reduce Motion holds everything still; the wrist down holds it still,
    /// dimmed, without the halo or the travelling arc.
    func testTheDialRestsForReduceMotionAndAWristDown() {
        let still = WatchDialMotion.frame(.still, elapsed: 17)
        XCTAssertEqual(still, WatchDialMotion.frame(.still, elapsed: 0))
        XCTAssertEqual(still.starDegrees, 0)
        XCTAssertEqual(still.opacity, 1)
        let dimmed = WatchDialMotion.frame(.dimmed, elapsed: 17)
        XCTAssertEqual(dimmed, WatchDialMotion.frame(.dimmed, elapsed: 0))
        XCTAssertEqual(dimmed.glow, 0)
        XCTAssertFalse(dimmed.showsArc)
        XCTAssertLessThan(dimmed.opacity, 1)
    }

    // MARK: - The Zikr on the Watch

    /// Live is the iPhone's word, and only while it is fresh.
    func testLiveNeedsTheIPhonesFreshWord() {
        let word = liveWord(heard: at(23, 20))
        XCTAssertTrue(word.isConfirmedLive(at: at(23, 20, 30)))
        XCTAssertTrue(word.isConfirmedLive(at: at(23, 23)))
        XCTAssertFalse(word.isConfirmedLive(at: at(23, 23, 1)))
        // An iPhone whose clock runs a little ahead is still believed; one
        // far ahead is not.
        XCTAssertTrue(word.isConfirmedLive(at: at(23, 19)))
        XCTAssertFalse(word.isConfirmedLive(at: at(23, 18)))
        XCTAssertFalse(endedWord(at: at(23, 19), heard: at(23, 20)).isConfirmedLive(at: at(23, 20)))
    }

    func testTheStageShowsWhileTheZikrIsOn() {
        let state = snapshot(live: liveWord(heard: at(23, 24))).zikrState(at: at(23, 24, 30))
        guard case .live(let live, let session) = state else { return XCTFail("\(state)") }
        XCTAssertEqual(live.stage(urdu: false), "3rd Latifa")
        XCTAssertEqual(session?.id, "daily-8")
        XCTAssertTrue(state.isLive)
        XCTAssertTrue(state.isRunning)
    }

    /// A Zikr that begins a little before its time belongs to the session
    /// about to begin.
    func testAZikrBegunEarlyBelongsToTheSessionAboutToBegin() {
        let state = snapshot(live: liveWord(heard: at(23, 5))).zikrState(at: at(23, 5, 10))
        guard case .live(_, let session) = state else { return XCTFail("\(state)") }
        XCTAssertEqual(session?.id, "daily-8")
    }

    /// With no fresh word from the iPhone nothing is called live: a
    /// session's time is its time by the schedule, as before.
    func testAQuietIPhoneCallsNothingLive() {
        let stale = snapshot(live: liveWord(heard: at(23, 16))).zikrState(at: at(23, 30))
        XCTAssertEqual(stale, .scheduledNow(sessions()[3]))
        XCTAssertFalse(stale.isLive)
        XCTAssertTrue(stale.isRunning)
        XCTAssertEqual(snapshot().zikrState(at: at(23, 30)), .scheduledNow(sessions()[3]))
        XCTAssertEqual(snapshot().zikrState(at: at(10, 9)), .next(sessions()[3], endedAt: nil))
    }

    /// A face is drawn ahead of time: it goes by a word up to twenty minutes
    /// old, is drawn again every eight minutes while the Zikr is on, and has
    /// a drawing of its own for the moment the word runs out.
    func testAFaceSaysLiveOnlyWhileTheIPhoneGoesOnSayingSo() {
        let word = liveWord(heard: at(23, 20))
        let told = snapshot(live: word)
        XCTAssertTrue(told.faceZikrState(at: at(23, 39)).isLive)
        XCTAssertFalse(told.zikrState(at: at(23, 39)).isLive)
        XCTAssertFalse(told.faceZikrState(at: at(23, 40, 1)).isLive)
        XCTAssertTrue(told.faceDates(from: at(23, 20)).contains(at(23, 40, 1)))
        XCTAssertEqual(told.faceDates(from: at(23, 20)).first, at(23, 20))
        // With no word of a Zikr that is on, the faces are the widgets' own.
        XCTAssertEqual(snapshot().faceDates(from: at(23, 20)), WidgetTimelinePlan.dates(for: snapshot(), from: at(23, 20)))
        let ended = snapshot(live: endedWord(at: at(23, 50), heard: at(23, 50)))
        XCTAssertEqual(ended.faceDates(from: at(23, 50)), WidgetTimelinePlan.dates(for: ended, from: at(23, 50)))
        // Drawn again on the first word, then every eight minutes of words.
        XCTAssertTrue(word.renewsFaces(lastDrawnOn: nil))
        XCTAssertFalse(liveWord(heard: at(23, 27)).renewsFaces(lastDrawnOn: at(23, 20)))
        XCTAssertTrue(liveWord(heard: at(23, 28)).renewsFaces(lastDrawnOn: at(23, 20)))
        XCTAssertFalse(endedWord(at: at(23, 50), heard: at(23, 50)).renewsFaces(lastDrawnOn: nil))
    }

    /// Owner, 8 December 2026: the next session "as soon as the live session
    /// ends", whatever is left of the ended one's scheduled time.
    func testTheNextSessionShowsAsSoonAsTheZikrEnds() {
        let ended = snapshot(live: endedWord(at: at(23, 50), heard: at(23, 50)))
        let state = ended.zikrState(at: at(23, 52))
        XCTAssertEqual(state, .next(sessions()[4], endedAt: at(23, 50)))
        XCTAssertEqual(state.session?.id, "tahajjud-9")
        XCTAssertFalse(state.isRunning)
        // A quarter of an hour on, the end is no longer spoken of.
        XCTAssertEqual(ended.zikrState(at: at(0, 6, day: 9)), .next(sessions()[4], endedAt: nil))
        // The next day's session is not the one that ended.
        XCTAssertEqual(ended.zikrState(at: at(23, 20, day: 9)), .scheduledNow(sessions()[5]))
    }

    /// An end told of before a session began ends nothing of that session.
    func testAnEarlierEndLeavesALaterSessionAlone() {
        let state = snapshot(live: endedWord(at: at(5, 10), heard: at(5, 10))).zikrState(at: at(23, 30))
        XCTAssertEqual(state, .scheduledNow(sessions()[3]))
    }

    func testNoScheduleSaysSo() {
        XCTAssertEqual(snapshot(sessions: []).zikrState(at: at(10, 0)), .none(endedAt: nil))
        let ended = snapshot(live: endedWord(at: at(9, 55), heard: at(9, 55)), sessions: [])
        XCTAssertEqual(ended.zikrState(at: at(10, 0)), .none(endedAt: at(9, 55)))
    }

    func testTheStageIsReadInTheAppsLanguage() {
        var word = liveWord(heard: at(23, 20))
        word.stageTitleUr = "تیسرا لطیفہ"
        XCTAssertEqual(word.stage(urdu: true), "تیسرا لطیفہ")
        XCTAssertEqual(word.stage(urdu: false), "3rd Latifa")
        word.stageTitleUr = "  "
        XCTAssertEqual(word.stage(urdu: true), "3rd Latifa")
        word.stageTitle = nil
        XCTAssertNil(word.stage(urdu: false))
    }

    /// A snapshot from an earlier build has no word of the Zikr, and one
    /// with it comes back as it went.
    func testTheSnapshotCarriesTheWordAndReadsOlderOnes() throws {
        let plain = try JSONEncoder().encode(snapshot())
        XCTAssertFalse(String(decoding: plain, as: UTF8.self).contains("liveZikr"))
        XCTAssertNil(try JSONDecoder().decode(PrayerWidgetSnapshot.self, from: plain).liveZikr)
        let word = liveWord(heard: at(23, 20))
        let carried = try JSONEncoder().encode(snapshot(live: word))
        XCTAssertEqual(try JSONDecoder().decode(PrayerWidgetSnapshot.self, from: carried).liveZikr, word)
    }

    // MARK: - What is redrawn, and when a card comes forward

    /// The iPhone's "still on", once a minute, and a new stage change
    /// nothing a complication shows; the Zikr going on or ending does.
    func testOnlyNewsRedrawsTheComplications() {
        let first = snapshot(live: liveWord(heard: at(23, 20)))
        let again = snapshot(live: liveWord(heard: at(23, 21), stage: "4th Latifa", stageID: "latifa-4"))
        XCTAssertEqual(first.complicationContent, again.complicationContent)
        XCTAssertNotEqual(first.complicationContent, snapshot().complicationContent)
        XCTAssertNotEqual(
            first.complicationContent,
            snapshot(live: endedWord(at: at(23, 50), heard: at(23, 50))).complicationContent
        )
    }

    func testCardsComeForwardAroundTheZikrAndThePrayers() throws {
        let live = try XCTUnwrap(WatchRelevanceRule.relevance(for: snapshot(live: liveWord(heard: at(23, 24))), at: at(23, 24)))
        XCTAssertEqual(live.score, 100)
        let running = try XCTUnwrap(WatchRelevanceRule.relevance(for: snapshot(), at: at(23, 30)))
        XCTAssertEqual(running.score, 80)
        XCTAssertEqual(running.duration, 29 * 60, accuracy: 1)
        let soon = try XCTUnwrap(WatchRelevanceRule.relevance(for: snapshot(), at: at(22, 50)))
        XCTAssertEqual(soon.score, 70)
        // Dhuhr at 12:05, not marked: Now until half its window has gone.
        let now = try XCTUnwrap(WatchRelevanceRule.relevance(for: snapshot(), at: at(12, 10)))
        XCTAssertEqual(now.score, 60)
        let before = try XCTUnwrap(WatchRelevanceRule.relevance(for: snapshot(), at: at(14, 10)))
        XCTAssertEqual(before.score, 40)
        // Mid-morning, far from a prayer and from the Zikr, nothing is pressed forward.
        XCTAssertNil(WatchRelevanceRule.relevance(for: snapshot(), at: at(9, 30)))
    }

    func testTheZikrCardMattersFromHalfAnHourBeforeEachSession() {
        let spans = WatchRelevanceRule.zikrSpans(for: snapshot(), from: at(10, 0))
        XCTAssertEqual(spans.count, 3)
        XCTAssertEqual(spans.first, DateInterval(start: at(22, 45), end: at(23, 59)))
        XCTAssertEqual(spans.last, DateInterval(start: at(22, 45, day: 9), end: at(23, 59, day: 9)))
        XCTAssertTrue(WatchRelevanceRule.zikrSpans(for: snapshot(sessions: []), from: at(10, 0)).isEmpty)
    }

    // MARK: - The complications' lines

    func testTheHijriDateSplitsIntoItsParts() {
        XCTAssertEqual(
            WatchHijriParts.split("28 Jumada al-Thani 1448"),
            WatchHijriParts(day: "28", month: "Jumada al-Thani", year: "1448")
        )
        XCTAssertEqual(WatchHijriParts.split("1 Muharram"), WatchHijriParts(day: "1", month: "Muharram", year: nil))
        XCTAssertEqual(
            WatchHijriParts.split("15 ربیع الاول 1448"),
            WatchHijriParts(day: "15", month: "ربیع الاول", year: "1448")
        )
        // A text that does not begin with a day is shown whole.
        XCTAssertNil(WatchHijriParts.split("Muharram 1448"))
        XCTAssertNil(WatchHijriParts.split("15"))
        XCTAssertNil(WatchHijriParts.split(""))
    }

    func testTodaysPrayersGoByTheMarksTheIPhoneSent() {
        let marked = snapshot(marks: [dayKey(8): ["fajr": "jamaat", "dhuhr": "prayed", "asr": "qaza"]])
        let day = marked.prayersOfDay(on: at(15, 0))
        XCTAssertEqual(day.map(\.prayer.prayerKey), ["fajr", "dhuhr", "asr", "maghrib", "isha"])
        XCTAssertEqual(day.map(\.isMarked), [true, true, true, false, false])
        XCTAssertEqual(day.map(\.hasBegun), [true, true, true, false, false])
        XCTAssertEqual(day.first?.mark, .jamaat)
        XCTAssertEqual(marked.prayersMarked(on: at(15, 0)), 3)
        // No marks sent at all: nothing is claimed.
        XCTAssertEqual(snapshot().prayersMarked(on: at(15, 0)), 0)
        XCTAssertEqual(snapshot().prayersOfDay(on: at(15, 0)).map(\.isMarked), [false, false, false, false, false])
    }

    /// The small places of a face have room for "3:45" only, in Western
    /// digits in both languages.
    func testShortTimesLeaveOutAMAndPM() {
        let english = snapshot().shortTime(at(15, 45), locale: Locale(identifier: "en_US"))
        XCTAssertEqual(english, "3:45")
        let urdu = snapshot(language: "ur").shortTime(at(15, 45))
        XCTAssertTrue(urdu.contains("45"), urdu)
        XCTAssertTrue(urdu.unicodeScalars.allSatisfy { !(0x0660...0x0669).contains($0.value) && !(0x06F0...0x06F9).contains($0.value) }, urdu)
    }

    // MARK: - Where a tap leads

    func testEveryNoticeOfOurSheikhsZikrOpensTheStage() {
        for path in ["live", "live/our-sheikh", "zikr", "zikr/tahajjud", "groups/our-sheikh", "darulirfan://zikr",
                     "darulirfan://groups/our-sheikh?from=push", " Live "] {
            XCTAssertEqual(WatchDestination(path: path), .stage, path)
        }
        XCTAssertEqual(WatchDestination(path: "prayers"), .prayers)
        XCTAssertEqual(WatchDestination(path: "darulirfan://today"), .prayers)
        for path in ["groups", "groups/some-other-halqah", "quran/2/255", "https://example.org/zikr", "", "feed/abc"] {
            XCTAssertNil(WatchDestination(path: path), path)
        }
    }

    func testAComplicationsLinkOpensItsOwnPage() throws {
        for destination in WatchDestination.allCases {
            let link = try XCTUnwrap(destination.link)
            XCTAssertEqual(WatchDestination(path: link.absoluteString), destination)
        }
    }

    // MARK: - What the iPhone tells the Watch

    private final class Link: WatchLink {
        var watchAppIsThere = true
        private(set) var contexts: [[String: Any]] = []

        func updateApplicationContext(_ applicationContext: [String: Any]) throws {
            contexts.append(applicationContext)
        }

        var words: [WatchLiveZikr?] {
            contexts.map { context in
                (context[WatchHandOver.liveZikrKey] as? Data).flatMap { try? JSONDecoder().decode(WatchLiveZikr.self, from: $0) }
            }
        }
    }

    /// The word goes beside the times, and stays beside them when new times
    /// are handed over.
    func testTheWordOfTheZikrGoesBesideTheTimes() {
        let link = Link()
        let saved = snapshot()
        let handOver = WatchHandOver(link: link, stored: { saved })
        handOver.send(saved)
        XCTAssertEqual(link.words, [nil])

        let word = liveWord(heard: at(23, 20))
        handOver.sendLive(word)
        XCTAssertEqual(link.words, [nil, word])
        XCTAssertNotNil(link.contexts.last?[WatchHandOver.snapshotKey])

        handOver.send(saved)
        XCTAssertEqual(link.words, [nil, word, word])
    }

    /// Before the app has times there is nothing to hand over; the word is
    /// kept for the hand-over that brings them.
    func testTheWordWaitsForTheTimes() {
        let link = Link()
        let handOver = WatchHandOver(link: link, stored: { nil })
        let word = liveWord(heard: at(23, 20))
        handOver.sendLive(word)
        XCTAssertTrue(link.contexts.isEmpty)
        handOver.send(snapshot())
        XCTAssertEqual(link.words, [word])
    }

    private func heard(_ answers: [(SheikhLiveAnswer, Date)]) -> SheikhLiveMemory {
        var memory = SheikhLiveMemory()
        for (answer, moment) in answers { memory.hear(answer, at: moment) }
        return memory
    }

    private func zikr(stage: String = "latifa-3") -> SheikhLiveZikr {
        SheikhLiveZikr(startedAt: at(23, 15), stageTitle: "3rd Latifa", stageTitleUr: nil, stageAt: at(23, 18), stageID: stage)
    }

    /// The Watch is told what is new, and, while the Zikr is on, that it
    /// still is, once a minute. A server that cannot be reached tells it
    /// nothing, and so ends nothing.
    func testTheWatchIsToldOnlyWhatIsNew() throws {
        // Nothing on, nothing ended lately: the Watch assumes as much.
        let quiet = heard([(.offAir(lastEnded: nil), at(22, 0))])
        XCTAssertNil(WatchLiveZikrFeed.message(answer: .offAir(lastEnded: nil), memory: quiet, lastSent: nil, at: at(22, 0)))

        // The Zikr goes on.
        let on = heard([(.live(zikr()), at(23, 15))])
        let first = try XCTUnwrap(WatchLiveZikrFeed.message(answer: .live(zikr()), memory: on, lastSent: nil, at: at(23, 15)))
        XCTAssertTrue(first.isLive)
        XCTAssertEqual(first.stageID, "latifa-3")
        XCTAssertEqual(first.heardAt, at(23, 15))

        // Twenty seconds on, nothing has changed.
        XCTAssertNil(WatchLiveZikrFeed.message(answer: .live(zikr()), memory: on, lastSent: first, at: at(23, 15, 20)))
        // A minute on, it is said again.
        XCTAssertEqual(
            WatchLiveZikrFeed.message(answer: .live(zikr()), memory: on, lastSent: first, at: at(23, 16))?.heardAt,
            at(23, 16)
        )
        // A new stage is told at once.
        let next = heard([(.live(zikr(stage: "latifa-4")), at(23, 15, 20))])
        XCTAssertEqual(
            WatchLiveZikrFeed.message(answer: .live(zikr(stage: "latifa-4")), memory: next, lastSent: first, at: at(23, 15, 20))?.stageID,
            "latifa-4"
        )

        // No answer: nothing is told.
        var lost = on
        lost.hear(.unknown, at: at(23, 30))
        XCTAssertNil(WatchLiveZikrFeed.message(answer: .unknown, memory: lost, lastSent: first, at: at(23, 30)))

        // The server says it is over: told at once, with when.
        var over = on
        over.hear(.offAir(lastEnded: nil), at: at(23, 50))
        let ended = try XCTUnwrap(WatchLiveZikrFeed.message(answer: .offAir(lastEnded: nil), memory: over, lastSent: first, at: at(23, 50)))
        XCTAssertFalse(ended.isLive)
        XCTAssertEqual(ended.endedAt, at(23, 50))
        // And not again while nothing changes.
        XCTAssertNil(WatchLiveZikrFeed.message(answer: .offAir(lastEnded: nil), memory: over, lastSent: ended, at: at(23, 55)))
    }

    // MARK: - Apple's faces, set up

    /// Every place names a complication that exists: one of ours by the
    /// name the Watch shows it under, or one of Apple's.
    func testEverySetUpNamesComplicationsThatExist() {
        XCTAssertEqual(WatchFaceSetup.all.map(\.id), ["modular-ultra", "infograph", "photos"])
        XCTAssertEqual(Set(WatchFaceSetup.all.map(\.fileName)).count, WatchFaceSetup.all.count)
        for setup in WatchFaceSetup.all {
            XCTAssertFalse(setup.slots.isEmpty, setup.id)
            XCTAssertEqual(Set(setup.slots.map(\.place)).count, setup.slots.count, setup.id)
            for slot in setup.slots {
                let known = slot.isOurs ? WatchFaceSetup.ourComplications : WatchFaceSetup.appleComplications
                XCTAssertTrue(known.contains(slot.item), "\(setup.id): \(slot.item)")
            }
            XCTAssertTrue(setup.slots.contains(where: \.isOurs), setup.id)
        }
        // Only Modular Ultra is the Ultra's alone.
        XCTAssertEqual(WatchFaceSetup.all.filter(\.ultraOnly).map(\.id), ["modular-ultra"])
    }

    /// A set-up that cannot be made by hand is listed only with its file;
    /// without a file no set-up offers a button.
    func testASetUpWithoutItsFileOffersNoButton() {
        let empty = Bundle(for: WatchFaceTests.self)
        XCTAssertEqual(WatchFaceSetup.listed(in: empty).map(\.id), ["modular-ultra", "infograph"])
        for setup in WatchFaceSetup.all {
            XCTAssertNil(setup.fileURL(in: empty), setup.id)
        }
    }

    /// The page and the complications have their Urdu.
    func testTheGalleryHasItsUrdu() throws {
        let urdu = try XCTUnwrap(Bundle.main.path(forResource: "ur", ofType: "lproj").flatMap { Bundle(path: $0) })
        var keys = WatchFaceSetup.ourComplications + WatchFaceSetup.all.map(\.summary)
        keys += WatchFaceSetup.all.flatMap { $0.slots.map(\.place) }
        keys += ["Apple Watch faces", "The Darul Irfan dial", "Add Apple Watch Face", "The Zikr has ended", "Zikr Time"]
        for key in Set(keys) {
            let missing = "<missing>"
            let inUrdu = urdu.localizedString(forKey: key, value: missing, table: nil)
            XCTAssertNotEqual(inUrdu, missing, key)
            XCTAssertNotEqual(inUrdu, key, key)
        }
    }
}
