import Foundation
import XCTest
@testable import DarulIrfan

/// The Zikr tab: one Our Sheikh card for Daily Zikr and the Tahajjud zikr
/// (owner, 2026-12-05), both joined on Our Sheikh's live stage, one Reminders
/// menu over the existing switches, this phone's time and Pakistan's, and the
/// Tasbih tile.
final class ZikrTabTests: XCTestCase {

    func testLegacyScheduleNotesFollowUrduButExplicitTranslationWins() {
        var value = tahajjud
        value.availabilityNote = "The time follows Fajr at Dar-ul-Irfan and changes through the year."
        XCTAssertFalse(value.displayAvailabilityNote(urdu: true)!.contains("Fajr"))
        XCTAssertEqual(value.displayAvailabilityNote(urdu: false), value.availabilityNote)
        value.availabilityNoteUrdu = "منتظم کا نوٹ"
        XCTAssertEqual(value.displayAvailabilityNote(urdu: true), "منتظم کا نوٹ")
        value.availabilityNoteUrdu = nil
        value.availabilityNote = "A custom schedule note"
        XCTAssertEqual(value.displayAvailabilityNote(urdu: true), "A custom schedule note")
    }

    func testTasbihTargetAcceptsUrduAndArabicKeyboardDigits() {
        XCTAssertEqual(TasbihCounter.parseTarget(" 100 "), 100)
        XCTAssertEqual(TasbihCounter.parseTarget("\u{0663}\u{0663}"), 33)
        XCTAssertEqual(TasbihCounter.parseTarget("\u{06F9}\u{06F9}"), 99)
        for input in ["", "0", "-5", "abc", "999999999999999999999999"] {
            XCTAssertNil(TasbihCounter.parseTarget(input))
        }
    }

    private let https = URL(string: "https://example.com/live") ?? URL(fileURLWithPath: "/")

    private func session(id: String, title: String, hour: Int, minute: Int, anchor: String? = nil) -> ZikrSession {
        ZikrSession(
            id: id,
            title: title,
            weekdays: Array(1...7),
            startHour: hour,
            startMinute: minute,
            durationMinutes: 30,
            timeZoneIdentifier: "Asia/Karachi",
            joinUrl: nil,
            instructions: nil,
            availabilityNote: nil,
            sourceUrl: nil,
            anchor: anchor,
            anchorOffsetMinutes: anchor == nil ? nil : 60
        )
    }

    private var daily: ZikrSession {
        session(id: "zikr-after-isha", title: "Daily Zikr", hour: 21, minute: 15)
    }

    private var tahajjud: ZikrSession {
        session(id: "zikr-tahajjud", title: "Tahajjud Zikr", hour: 4, minute: 0, anchor: "beforeFajr")
    }

    // MARK: - One Our Sheikh card

    /// Daily Zikr's session and the Tahajjud zikr's are both on the Our
    /// Sheikh card: neither has a panel of its own. The schedule itself keeps
    /// both, for the reminders, the widgets and Today.
    func testDailyZikrAndTheTahajjudZikrShareTheOurSheikhCard() {
        let sessions = [daily, tahajjud]
        XCTAssertEqual(ZikrSessionRoles.dailySession(in: sessions)?.id, "zikr-after-isha")
        XCTAssertEqual(ZikrSessionRoles.tahajjudSession(in: sessions)?.id, "zikr-tahajjud")
        XCTAssertTrue(ZikrSessionRoles.otherSessions(in: sessions).isEmpty)
        XCTAssertEqual(sessions.count, 2, "Nothing is taken out of the schedule")
    }

    /// A schedule the administrators publish names its sessions itself: the
    /// first one that is not the Tahajjud zikr is Daily Zikr's, and a
    /// session that is neither keeps a panel of its own.
    func testPublishedScheduleFindsItsSessionsByHowTheyAreJoined() {
        let evening = session(id: "evening", title: "Online Zikr", hour: 21, minute: 15)
        let friday = session(id: "friday", title: "Friday Zikr", hour: 15, minute: 0)
        XCTAssertEqual(ZikrSessionRoles.dailySession(in: [tahajjud, evening])?.id, "evening")
        XCTAssertEqual(ZikrSessionRoles.tahajjudSession(in: [tahajjud, evening])?.id, "zikr-tahajjud")
        XCTAssertTrue(ZikrSessionRoles.otherSessions(in: [tahajjud, evening]).isEmpty)
        XCTAssertEqual(ZikrSessionRoles.otherSessions(in: [evening, tahajjud, friday]).map(\.id), ["friday"])
        XCTAssertNil(ZikrSessionRoles.dailySession(in: [tahajjud]))
        XCTAssertNil(ZikrSessionRoles.tahajjudSession(in: [evening]))
        XCTAssertTrue(ZikrSessionRoles.otherSessions(in: [tahajjud]).isEmpty)
    }

    /// A link to Daily Zikr's session or to the Tahajjud zikr lands on the
    /// Our Sheikh card; one to a further session on that session's panel.
    func testSessionLinksScrollToTheOurSheikhCard() {
        let friday = session(id: "friday", title: "Friday Zikr", hour: 15, minute: 0)
        let sessions = [daily, tahajjud, friday]
        XCTAssertEqual(ZikrSessionRoles.scrollTarget(forSessionNamed: "tahajjud", in: sessions, cardTarget: "live"), "live")
        XCTAssertEqual(ZikrSessionRoles.scrollTarget(forSessionNamed: "zikr-tahajjud", in: sessions, cardTarget: "live"), "live")
        XCTAssertEqual(ZikrSessionRoles.scrollTarget(forSessionNamed: "zikr-after-isha", in: sessions, cardTarget: "live"), "live")
        XCTAssertEqual(ZikrSessionRoles.scrollTarget(forSessionNamed: "friday", in: sessions, cardTarget: "live"), "friday")
        XCTAssertNil(ZikrSessionRoles.scrollTarget(forSessionNamed: "sunday", in: sessions, cardTarget: "live"))
        XCTAssertEqual(
            ZikrSessionRoles.scrollTarget(forSessionNamed: "tahajjud", in: [daily], cardTarget: "live"), "live",
            "The card stands for the Tahajjud zikr whatever the schedule holds"
        )
    }

    // MARK: - Which session the card names

    /// Not live, the card counts to whichever of the two sessions begins
    /// next, with the other's next start under it.
    func testTheCardCountsToTheSessionThatBeginsNext() throws {
        let noon = TestDates.make(year: 2026, month: 1, day: 15, hour: 12, minute: 0, timeZone: TestDates.karachi)
        let beforeDaily = try XCTUnwrap(OurSheikhCard.counting(daily: daily, tahajjud: tahajjud, at: noon))
        XCTAssertEqual(beforeDaily.which, .daily)
        XCTAssertEqual(beforeDaily.session.id, "zikr-after-isha")
        XCTAssertEqual(
            beforeDaily.window.start,
            TestDates.make(year: 2026, month: 1, day: 15, hour: 21, minute: 15, timeZone: TestDates.karachi)
        )
        XCTAssertFalse(beforeDaily.window.isActive(at: noon))
        XCTAssertEqual(beforeDaily.other, OurSheikhCard.Other(
            which: .tahajjud,
            start: TestDates.make(year: 2026, month: 1, day: 16, hour: 4, minute: 0, timeZone: TestDates.karachi)
        ))

        let lateEvening = TestDates.make(year: 2026, month: 1, day: 15, hour: 22, minute: 0, timeZone: TestDates.karachi)
        let beforeTahajjud = try XCTUnwrap(OurSheikhCard.counting(daily: daily, tahajjud: tahajjud, at: lateEvening))
        XCTAssertEqual(beforeTahajjud.which, .tahajjud)
        XCTAssertEqual(beforeTahajjud.session.id, "zikr-tahajjud")
        XCTAssertEqual(
            beforeTahajjud.window.start,
            TestDates.make(year: 2026, month: 1, day: 16, hour: 4, minute: 0, timeZone: TestDates.karachi)
        )
        XCTAssertEqual(beforeTahajjud.other, OurSheikhCard.Other(
            which: .daily,
            start: TestDates.make(year: 2026, month: 1, day: 16, hour: 21, minute: 15, timeZone: TestDates.karachi)
        ))
    }

    /// A session in its scheduled time is the one the card shows, before
    /// the other that begins later.
    func testTheCardStaysWithTheSessionInItsScheduledTime() throws {
        let duringTahajjud = TestDates.make(year: 2026, month: 1, day: 15, hour: 4, minute: 10, timeZone: TestDates.karachi)
        let dawn = try XCTUnwrap(OurSheikhCard.counting(daily: daily, tahajjud: tahajjud, at: duringTahajjud))
        XCTAssertEqual(dawn.which, .tahajjud)
        XCTAssertTrue(dawn.window.isActive(at: duringTahajjud))
        XCTAssertEqual(dawn.other, OurSheikhCard.Other(
            which: .daily,
            start: TestDates.make(year: 2026, month: 1, day: 15, hour: 21, minute: 15, timeZone: TestDates.karachi)
        ))

        let duringDaily = TestDates.make(year: 2026, month: 1, day: 15, hour: 21, minute: 20, timeZone: TestDates.karachi)
        let evening = try XCTUnwrap(OurSheikhCard.counting(daily: daily, tahajjud: tahajjud, at: duringDaily))
        XCTAssertEqual(evening.which, .daily)
        XCTAssertTrue(evening.window.isActive(at: duringDaily))
        XCTAssertEqual(evening.other?.which, .tahajjud)
    }

    /// Our Sheikh's Zikr has ended (owner, 2026-12-08: "Switch as soon as
    /// the live session ends"): the card leaves the session it ended in,
    /// though its scheduled time is not over, and counts to the next one.
    func testTheCardLeavesASessionOnceItsZikrHasEnded() throws {
        let start = TestDates.make(year: 2026, month: 1, day: 15, hour: 21, minute: 15, timeZone: TestDates.karachi)
        let ended = TestDates.make(year: 2026, month: 1, day: 15, hour: 21, minute: 30, timeZone: TestDates.karachi)
        let after = TestDates.make(year: 2026, month: 1, day: 15, hour: 21, minute: 32, timeZone: TestDates.karachi)

        // No end known: Daily Zikr is still in its scheduled time.
        let scheduled = try XCTUnwrap(OurSheikhCard.counting(daily: daily, tahajjud: tahajjud, at: after))
        XCTAssertEqual(scheduled.which, .daily)
        XCTAssertTrue(scheduled.window.isActive(at: after))

        let counting = try XCTUnwrap(OurSheikhCard.counting(daily: daily, tahajjud: tahajjud, at: after, endedAt: ended))
        XCTAssertEqual(counting.which, .tahajjud)
        XCTAssertFalse(counting.window.isActive(at: after))
        XCTAssertEqual(
            counting.window.start,
            TestDates.make(year: 2026, month: 1, day: 16, hour: 4, minute: 0, timeZone: TestDates.karachi)
        )
        XCTAssertEqual(counting.other, OurSheikhCard.Other(
            which: .daily,
            start: TestDates.make(year: 2026, month: 1, day: 16, hour: 21, minute: 15, timeZone: TestDates.karachi)
        ))

        // With Daily Zikr alone in the schedule it counts to tomorrow's.
        let alone = try XCTUnwrap(OurSheikhCard.counting(daily: daily, tahajjud: nil, at: after, endedAt: ended))
        XCTAssertEqual(alone.which, .daily)
        XCTAssertEqual(alone.window.start, start.addingTimeInterval(86_400))
        XCTAssertEqual(alone.window.end, start.addingTimeInterval(86_400 + 30 * 60))
        XCTAssertFalse(alone.window.isActive(at: after))
        XCTAssertNil(alone.other)
    }

    /// An end that is not this occurrence's changes nothing: the morning's
    /// Tahajjud zikr ended long before Daily Zikr began, and a time the
    /// phone's clock has not reached is no end at all.
    func testAnEndFromBeforeTheSessionLeavesItInItsScheduledTime() throws {
        let during = TestDates.make(year: 2026, month: 1, day: 15, hour: 21, minute: 20, timeZone: TestDates.karachi)
        let morning = TestDates.make(year: 2026, month: 1, day: 15, hour: 4, minute: 40, timeZone: TestDates.karachi)
        let ahead = TestDates.make(year: 2026, month: 1, day: 15, hour: 21, minute: 25, timeZone: TestDates.karachi)
        for end in [morning, ahead] {
            let counting = try XCTUnwrap(OurSheikhCard.counting(daily: daily, tahajjud: tahajjud, at: during, endedAt: end))
            XCTAssertEqual(counting.which, .daily)
            XCTAssertTrue(counting.window.isActive(at: during))
        }
        // Outside any scheduled time an end changes nothing either.
        let noon = TestDates.make(year: 2026, month: 1, day: 15, hour: 12, minute: 0, timeZone: TestDates.karachi)
        XCTAssertEqual(
            OurSheikhCard.counting(daily: daily, tahajjud: tahajjud, at: noon, endedAt: morning),
            OurSheikhCard.counting(daily: daily, tahajjud: tahajjud, at: noon)
        )
    }

    /// An end is the server saying the Zikr is no longer on, after saying
    /// it was. A lost connection shows nothing live, and ends nothing.
    func testOnlyTheServersWordEndsTheZikr() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        var memory = SheikhLiveMemory()
        memory.hear(.offAir(lastEnded: nil), at: t0)
        XCTAssertNil(memory.live)
        XCTAssertNil(memory.endedAt, "Never heard to be on: nothing ended")

        memory.hear(.live(SheikhLiveZikr()), at: t0.addingTimeInterval(10))
        XCTAssertNotNil(memory.live)
        XCTAssertNil(memory.endedAt)

        // The connection drops: not shown as live, and not ended.
        memory.hear(.unknown, at: t0.addingTimeInterval(20))
        XCTAssertNil(memory.live)
        XCTAssertNil(memory.endedAt)
        // Back, and still on.
        memory.hear(.live(SheikhLiveZikr()), at: t0.addingTimeInterval(30))
        XCTAssertNotNil(memory.live)
        XCTAssertNil(memory.endedAt)

        // Lost again; the next answer says it is over. It ended, as far as
        // this phone can tell, when that was heard.
        memory.hear(.unknown, at: t0.addingTimeInterval(40))
        memory.hear(.offAir(lastEnded: nil), at: t0.addingTimeInterval(50))
        XCTAssertNil(memory.live)
        XCTAssertEqual(memory.endedAt, t0.addingTimeInterval(50))
        // Said again: the end does not move.
        memory.hear(.offAir(lastEnded: nil), at: t0.addingTimeInterval(80))
        XCTAssertEqual(memory.endedAt, t0.addingTimeInterval(50))
    }

    /// A phone opened after the end takes the server's own time for it: the
    /// later of the times it knows, and never one ahead of its own clock.
    func testTheServersOwnEndIsTakenWhereItIsGiven() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        var memory = SheikhLiveMemory()
        memory.hear(.offAir(lastEnded: t0.addingTimeInterval(-300)), at: t0)
        XCTAssertEqual(memory.endedAt, t0.addingTimeInterval(-300))
        memory.hear(.offAir(lastEnded: t0.addingTimeInterval(-900)), at: t0.addingTimeInterval(30))
        XCTAssertEqual(memory.endedAt, t0.addingTimeInterval(-300), "An older end does not replace a later one")
        memory.hear(.offAir(lastEnded: t0.addingTimeInterval(3_600)), at: t0.addingTimeInterval(60))
        XCTAssertEqual(memory.endedAt, t0.addingTimeInterval(-300), "A time this phone's clock has not reached is not an end")
    }

    /// A schedule with only one of the two sessions counts to it, with no
    /// line for the other; with neither there is nothing to count to.
    func testTheCardCountsToTheOnlySessionTheScheduleHas() throws {
        let noon = TestDates.make(year: 2026, month: 1, day: 15, hour: 12, minute: 0, timeZone: TestDates.karachi)
        let onlyDaily = try XCTUnwrap(OurSheikhCard.counting(daily: daily, tahajjud: nil, at: noon))
        XCTAssertEqual(onlyDaily.which, .daily)
        XCTAssertNil(onlyDaily.other)
        let onlyTahajjud = try XCTUnwrap(OurSheikhCard.counting(daily: nil, tahajjud: tahajjud, at: noon))
        XCTAssertEqual(onlyTahajjud.which, .tahajjud)
        XCTAssertNil(onlyTahajjud.other)
        XCTAssertNil(OurSheikhCard.counting(daily: nil, tahajjud: nil, at: noon))
    }

    /// Live, the heading names the session that is live: the Tahajjud zikr
    /// before 07:00 in Pakistan, Daily Zikr otherwise, whatever the schedule
    /// counts to. Not live, it names the session counted to.
    func testTheHeadingNamesTheSessionLiveOrCountedTo() throws {
        let beforeDawn = TestDates.make(year: 2026, month: 1, day: 15, hour: 4, minute: 10, timeZone: TestDates.karachi)
        let evening = TestDates.make(year: 2026, month: 1, day: 15, hour: 21, minute: 20, timeZone: TestDates.karachi)
        let lateEvening = TestDates.make(year: 2026, month: 1, day: 15, hour: 22, minute: 0, timeZone: TestDates.karachi)

        XCTAssertEqual(OurSheikhCard.named(isLive: true, counting: nil, at: beforeDawn), .tahajjud)
        XCTAssertEqual(OurSheikhCard.named(isLive: true, counting: nil, at: evening), .daily)

        let counting = try XCTUnwrap(OurSheikhCard.counting(daily: daily, tahajjud: tahajjud, at: lateEvening))
        XCTAssertEqual(OurSheikhCard.named(isLive: false, counting: counting, at: lateEvening), .tahajjud)
        XCTAssertEqual(OurSheikhCard.named(isLive: true, counting: counting, at: lateEvening), .daily,
                       "Live in the evening is Daily Zikr, though the Tahajjud zikr begins next")
        XCTAssertEqual(OurSheikhCard.named(isLive: false, counting: nil, at: lateEvening), .daily)

        XCTAssertEqual(OurSheikhCard.nameKey(.daily), "Daily Online Zikr")
        XCTAssertEqual(OurSheikhCard.nameKey(.tahajjud), "Tahajjud Zikr")
    }

    /// The one Join names the session the heading names; one who leads Our
    /// Sheikh sees Start.
    func testTheJoinNamesTheSessionTheHeadingNames() {
        XCTAssertEqual(OurSheikhCard.joinKey(.daily, starts: false), "Join Daily Online Zikr")
        XCTAssertEqual(OurSheikhCard.joinKey(.daily, starts: true), "Start Daily Online Zikr")
        XCTAssertEqual(OurSheikhCard.joinKey(.tahajjud, starts: false), "Join Tahajjud Zikr")
        XCTAssertEqual(OurSheikhCard.joinKey(.tahajjud, starts: true), "Start Tahajjud Zikr")
    }

    /// The card calls Daily Zikr "Daily Online Zikr" in its heading, its Join
    /// and its Start (owner, 2026-12-09), in English and in Urdu. The Tahajjud
    /// zikr's words on the card stay, and so do the old keys, kept in the
    /// catalogue for titles the server sends (the other screens' words are
    /// in DailyOnlineZikrNameTests).
    func testTheCardCallsDailyZikrDailyOnlineZikrInEnglishAndUrdu() throws {
        let card = [
            OurSheikhCard.nameKey(.daily),
            OurSheikhCard.joinKey(.daily, starts: false),
            OurSheikhCard.joinKey(.daily, starts: true),
        ]
        XCTAssertEqual(card, ["Daily Online Zikr", "Join Daily Online Zikr", "Start Daily Online Zikr"])
        XCTAssertEqual(OurSheikhCard.name(.daily), String(localized: "Daily Online Zikr"))
        XCTAssertEqual(OurSheikhCard.name(.tahajjud), String(localized: "Tahajjud Zikr"))

        // English is the catalogue's key. Where the English strings hold
        // their keys, as the old Join's shows, the card's are there as well.
        let missing = "<missing>"
        if let english = Bundle.main.path(forResource: "en", ofType: "lproj").flatMap({ Bundle(path: $0) }),
           english.localizedString(forKey: "Join Daily Zikr", value: missing, table: nil) != missing {
            for key in card {
                XCTAssertEqual(english.localizedString(forKey: key, value: missing, table: nil), key, key)
            }
        }

        let urdu = try XCTUnwrap(Bundle.main.path(forResource: "ur", ofType: "lproj").flatMap { Bundle(path: $0) })
        let expected = [
            // The card's own words for Daily Zikr.
            "Daily Online Zikr": "روزانہ آن لائن ذکر",
            "Join Daily Online Zikr": "روزانہ آن لائن ذکر میں شامل ہوں",
            "Start Daily Online Zikr": "روزانہ آن لائن ذکر شروع کریں",
            // The Tahajjud zikr's, on the same card, as they were.
            "Tahajjud Zikr": "تہجد ذکر",
            "Join Tahajjud Zikr": "تہجد ذکر میں شامل ہوں",
            "Start Tahajjud Zikr": "تہجد ذکر شروع کریں",
            // The old keys, kept in the catalogue, as they were.
            "Daily Zikr": "روزانہ ذکر",
            "Join Daily Zikr": "روزانہ ذکر میں شامل ہوں",
            "Start Daily Zikr": "روزانہ ذکر شروع کریں",
        ]
        for (key, value) in expected {
            XCTAssertEqual(urdu.localizedString(forKey: key, value: missing, table: nil), value, key)
        }
    }

    /// Under the countdown: the other session and its next start in this
    /// phone's time.
    func testTheOtherSessionsNextStartIsGivenInThisPhonesTime() {
        let start = TestDates.make(year: 2026, month: 1, day: 16, hour: 4, minute: 0, timeZone: TestDates.karachi)
        let other = OurSheikhCard.Other(which: .tahajjud, start: start)
        let locale = Locale(identifier: "en_US")
        let clock = start.formatted(Date.FormatStyle(locale: locale, timeZone: TestDates.newYork).hour().minute())
        XCTAssertEqual(
            OurSheikhCard.otherLine(other, timeZone: TestDates.newYork, locale: locale),
            "\(String(localized: "Tahajjud Zikr")) · \(clock)"
        )
        let karachiClock = start.formatted(Date.FormatStyle(locale: locale, timeZone: TestDates.karachi).hour().minute())
        XCTAssertTrue(OurSheikhCard.otherLine(other, timeZone: TestDates.karachi, locale: locale).hasSuffix(karachiClock))
        XCTAssertNotEqual(clock, karachiClock)

        let urdu = OurSheikhCard.otherLine(other, timeZone: TestDates.newYork, locale: Locale(identifier: "ur"))
        XCTAssertTrue(urdu.contains("\u{2066}"), "In Urdu the clock is a left-to-right run of its own")

        // Daily Zikr, when the Tahajjud zikr is the one counted to, is named
        // as the card names it.
        let dailyNext = OurSheikhCard.Other(which: .daily, start: start)
        XCTAssertEqual(
            OurSheikhCard.otherLine(dailyNext, timeZone: TestDates.newYork, locale: locale),
            "\(String(localized: "Daily Online Zikr")) · \(clock)"
        )
    }

    // MARK: - Joining

    /// Daily Zikr is our own stream (owner, 2026-11-06): Join opens Our
    /// Sheikh's live stage while that Zikr is live, one who leads Our Sheikh
    /// may start it, and otherwise it waits greyed. The YouTube stream and the
    /// Paltalk room never make it live.
    func testDailyZikrJoinOpensOurSheikhsStageOnlyWhileItIsLive() {
        XCTAssertEqual(DailyZikrPresentation.join(sheikhLive: true, canLead: false), .joinLive)
        XCTAssertEqual(DailyZikrPresentation.join(sheikhLive: true, canLead: true), .joinLive)
        XCTAssertEqual(DailyZikrPresentation.join(sheikhLive: false, canLead: true), .start)
        XCTAssertEqual(DailyZikrPresentation.join(sheikhLive: false, canLead: false), .unavailable)

        XCTAssertEqual(DailyZikrPresentation.statusKey(sheikhLive: true, broadcast: .offline), "LIVE")
        XCTAssertEqual(DailyZikrPresentation.statusKey(sheikhLive: false, broadcast: .live), "OFF AIR",
                       "The channel's own live video no longer makes Daily Zikr live")
        XCTAssertEqual(DailyZikrPresentation.statusKey(sheikhLive: false, broadcast: .scheduled), "SCHEDULED")
        XCTAssertEqual(DailyZikrPresentation.statusKey(sheikhLive: false, broadcast: .ended), "OFF AIR")
    }

    /// The Tahajjud zikr is our relay, joined like Daily Zikr from the Our
    /// Sheikh card; an open Paltalk room or the channel's live video never
    /// joins it. A further published session still follows the channel's
    /// live video.
    func testOnlyAFurtherSessionFollowsTheChannelsLiveVideo() {
        XCTAssertTrue(ZikrSessionJoin.isTahajjud(tahajjud))
        XCTAssertFalse(ZikrSessionJoin.isTahajjud(daily))

        var live = LiveBroadcast.offline
        live.room = LiveRoom(platform: "paltalk", listeners: 12, since: nil, url: URL(string: "https://paltalk.im/room"))
        live.state = .live
        live.sources = [LiveSource(kind: .youtube, url: https, videoID: "video", supportsBackgroundAudio: false)]
        let published = session(id: "friday", title: "Friday Zikr", hour: 15, minute: 0)
        XCTAssertEqual(ZikrSessionJoin.liveVideoID(for: published, live: live), "video")
        XCTAssertNil(ZikrSessionJoin.liveVideoID(for: tahajjud, live: live))
    }

    func testTahajjudSubtitleSaysWhereItIsJoined() {
        XCTAssertEqual(
            ZikrSessionJoin.subtitle(for: tahajjud),
            [String(localized: "Before Fajr at Dar-ul-Irfan"), String(localized: "live in Darul Irfan")].joined(separator: " · ")
        )
        XCTAssertFalse(ZikrSessionJoin.subtitle(for: tahajjud).localizedCaseInsensitiveContains("Paltalk"))
    }

    // MARK: - Headline and notes

    /// The server's name for the broadcast is split as the card shows it:
    /// the zikr, then its host and length. A name an administrator gives a
    /// special broadcast is shown as sent.
    func testOfficialBroadcastShowsItsHostUnderTheTitle() {
        var live = LiveBroadcast.offline
        live.title = DailyZikrPresentation.officialTitle
        let headline = DailyZikrPresentation.headline(for: live)
        XCTAssertEqual(headline.title, String(localized: "Online Zikr with Sheikh-ul-Mukarram"))
        XCTAssertEqual(headline.host, String(localized: "Hazrat Ameer Abdul Qadeer Awan MZA"))
        XCTAssertEqual(DailyZikrPresentation.headline(for: .offline), headline, "The same before the server answers")

        live.title = "Salana Ijtema Zikr"
        let special = DailyZikrPresentation.headline(for: live)
        XCTAssertEqual(special.title, "Salana Ijtema Zikr")
        XCTAssertNil(special.host)

        live.title = "100% Zikr"
        XCTAssertEqual(DailyZikrPresentation.headline(for: live).title, "100% Zikr")

        XCTAssertEqual(
            DailyZikrPresentation.subtitle(host: headline.host, durationMinutes: 30),
            [String(localized: "Hazrat Ameer Abdul Qadeer Awan MZA"), String(localized: "About \(30) minutes")].joined(separator: " · ")
        )
        XCTAssertNil(DailyZikrPresentation.subtitle(host: nil, durationMinutes: 0))
    }

    /// The server's standing sentence is said under Join already; an
    /// administrator's own note is shown.
    func testOnlyAnAdministratorsNoteIsShown() {
        var live = LiveBroadcast.offline
        live.details = DailyZikrPresentation.standingDetails
        XCTAssertNil(DailyZikrPresentation.note(for: live))
        live.details = "  "
        XCTAssertNil(DailyZikrPresentation.note(for: live))
        live.details = "Tonight's zikr is from the Salana Ijtema."
        XCTAssertEqual(DailyZikrPresentation.note(for: live), "Tonight's zikr is from the Salana Ijtema.")
    }

    func testStatusBadgeKeepsItsFourStates() {
        XCTAssertEqual(DailyZikrPresentation.statusKey(for: .offline), "OFF AIR")
        XCTAssertEqual(DailyZikrPresentation.statusKey(for: .scheduled), "SCHEDULED")
        XCTAssertEqual(DailyZikrPresentation.statusKey(for: .live), "LIVE")
        XCTAssertEqual(DailyZikrPresentation.statusKey(for: .ended), "ENDED")
    }

    func testOnAirDetailSaysThatItPlaysInTheApp() {
        let now = Date()
        let plays = String(localized: "Plays here in the app")
        XCTAssertEqual(DailyZikrPresentation.onAirDetail(startedAt: nil, now: now), plays)
        let began = DailyZikrPresentation.onAirDetail(startedAt: now.addingTimeInterval(-720), now: now)
        XCTAssertTrue(began.hasSuffix(" · " + plays))
        XCTAssertNotEqual(began, plays)
    }

    func testOnAirElapsedTimeUsesSelectedUrduLocaleAndWesternDigits() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let result = DailyZikrPresentation.onAirDetail(
            startedAt: now.addingTimeInterval(-720), now: now,
            locale: Locale(identifier: "ur-PK-u-nu-latn")
        )
        XCTAssertTrue(result.contains("12"))
        XCTAssertFalse(result.contains("minutes ago"))
        XCTAssertTrue(result.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) })
    }

    // MARK: - Countdown and times

    func testRingFillsThroughTheDayThenThroughTheSession() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let window = ZikrCountdown.Window(start: start, end: start.addingTimeInterval(1_800))
        XCTAssertEqual(ZikrCountdown.ringProgress(window, at: start.addingTimeInterval(-90_000)), 0)
        XCTAssertEqual(ZikrCountdown.ringProgress(window, at: start.addingTimeInterval(-21_600)), 0.75, accuracy: 0.0001)
        XCTAssertEqual(ZikrCountdown.ringProgress(window, at: start), 0)
        XCTAssertEqual(ZikrCountdown.ringProgress(window, at: start.addingTimeInterval(900)), 0.5, accuracy: 0.0001)
        XCTAssertTrue(window.isActive(at: start.addingTimeInterval(900)))
        XCTAssertFalse(window.isActive(at: start.addingTimeInterval(1_800)))
    }

    /// The countdown follows the session under way, else the next one.
    func testCountdownWindowKeepsTheSessionUnderWay() throws {
        let during = TestDates.make(year: 2026, month: 1, day: 15, hour: 21, minute: 30, timeZone: TestDates.karachi)
        let window = try XCTUnwrap(ZikrCountdown.window(for: daily, at: during))
        XCTAssertEqual(window.start, TestDates.make(year: 2026, month: 1, day: 15, hour: 21, minute: 15, timeZone: TestDates.karachi))
        XCTAssertEqual(window.end.timeIntervalSince(window.start), 1_800, accuracy: 0.5)
        XCTAssertTrue(window.isActive(at: during))
    }

    /// A phone in New York sees its own time, then Pakistan's; a phone in
    /// Pakistan only its own. The Tahajjud zikr's Pakistan time is "about".
    func testTimeLineGivesThisPhonesTimeThenPakistans() {
        let start = TestDates.make(year: 2026, month: 1, day: 15, hour: 21, minute: 15, timeZone: TestDates.karachi)
        let locale = Locale(identifier: "en_US")
        let pakistanTime = start.formatted(Date.FormatStyle(locale: locale, timeZone: TestDates.karachi).hour().minute())
        let newYorkTime = ZikrScheduleMath.localTimeText(start, timeZone: TestDates.newYork, locale: locale)
        let karachiTime = ZikrScheduleMath.localTimeText(start, timeZone: TestDates.karachi, locale: locale)

        XCTAssertEqual(
            ZikrTimeLine.text(for: start, session: daily, timeZone: TestDates.newYork, locale: locale),
            [String(localized: "Your time: \(newYorkTime)"), String(localized: "In Pakistan: \(pakistanTime)")].joined(separator: "\n")
        )
        XCTAssertEqual(
            ZikrTimeLine.text(for: start, session: daily, timeZone: TestDates.karachi, locale: locale),
            String(localized: "Your time: \(karachiTime)")
        )
        XCTAssertTrue(
            ZikrTimeLine.text(for: start, session: tahajjud, timeZone: TestDates.newYork, locale: locale)
                .hasSuffix(String(localized: "In Pakistan: about \(pakistanTime)"))
        )
    }

    // MARK: - One Reminders menu

    /// The menu's line says which of the existing switches are on: both
    /// sessions' reminders together, or the one session named, Daily Zikr as
    /// the card names it.
    func testRemindersSummaryNamesWhatIsOn() {
        let before = String(localized: "\(ZikrReminders.leadMinutes) minutes before")
        let beforeDaily = String(localized: "\(ZikrReminders.leadMinutes) minutes before Daily Online Zikr")
        let beforeTahajjud = String(localized: "\(ZikrReminders.leadMinutes) minutes before Tahajjud Zikr")
        let whenLive = String(localized: "When live")
        XCTAssertEqual(
            ZikrReminderSummary.text(beforeDaily: true, beforeTahajjud: true, whenLive: true),
            before + " · " + whenLive
        )
        XCTAssertEqual(ZikrReminderSummary.text(beforeDaily: true, beforeTahajjud: true, whenLive: false), before)
        XCTAssertEqual(ZikrReminderSummary.text(beforeDaily: true, beforeTahajjud: false, whenLive: false), beforeDaily)
        XCTAssertEqual(ZikrReminderSummary.text(beforeDaily: true, beforeTahajjud: nil, whenLive: false), beforeDaily)
        XCTAssertEqual(
            ZikrReminderSummary.text(beforeDaily: false, beforeTahajjud: true, whenLive: true),
            beforeTahajjud + " · " + whenLive
        )
        XCTAssertEqual(ZikrReminderSummary.text(beforeDaily: false, beforeTahajjud: false, whenLive: true), whenLive)
        XCTAssertEqual(ZikrReminderSummary.text(beforeDaily: nil, beforeTahajjud: nil, whenLive: false), String(localized: "Off"))
    }

    // MARK: - Tasbih tile

    func testTasbihTileShowsTheCounterUsedLast() throws {
        let older = TasbihCounter(id: UUID(), title: "SubhanAllah", target: 33, count: 20, lifetimeCount: 0,
                                  updatedAt: Date(timeIntervalSince1970: 1_700_000_000))
        let newer = TasbihCounter(id: UUID(), title: "Astaghfirullah", target: 100, count: 25, lifetimeCount: 0,
                                  updatedAt: Date(timeIntervalSince1970: 1_700_000_100))
        let openEnded = TasbihCounter(id: UUID(), title: "Allah", target: nil, count: 7, lifetimeCount: 0,
                                      updatedAt: Date(timeIntervalSince1970: 1_600_000_000))

        let summary = try XCTUnwrap(ZikrPracticeSummary.latest(from: [older, newer, openEnded]))
        XCTAssertEqual(summary.count, 25)
        XCTAssertEqual(summary.progress ?? -1, 0.25, accuracy: 0.0001)
        XCTAssertNil(ZikrPracticeSummary.latest(from: [openEnded])?.progress)
        XCTAssertNil(ZikrPracticeSummary.latest(from: []))
    }
}
