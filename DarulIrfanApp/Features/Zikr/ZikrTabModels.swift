import Foundation

// What the Zikr tab decides from data rather than draws: which official
// session each card shows, how a session is joined, the Our Sheikh card's
// headline and Join and which of its two sessions it names, the time line
// under a countdown, the ring's fill, the Reminders menu's summary and the
// Tasbih tile. Kept apart from the views so each rule has a test.

// MARK: - Which card shows which session

enum ZikrSessionRoles {
    /// Daily Zikr's own session in the bundled schedule.
    static let dailySessionID = "zikr-after-isha"

    /// Daily Zikr's session: the bundled "zikr-after-isha", or in a schedule
    /// the administrators publish, the first session that is not the Tahajjud
    /// zikr. The Our Sheikh card shows its countdown and reminder; the
    /// session itself stays in the schedule for reminders, widgets and Today.
    static func dailySession(in sessions: [ZikrSession]) -> ZikrSession? {
        sessions.first { $0.id == dailySessionID }
            ?? sessions.first { !ZikrSessionJoin.isTahajjud($0) }
    }

    /// The Tahajjud zikr's session, which the Our Sheikh card shows with
    /// Daily Zikr's (owner, 2026-12-05); nil when the schedule has none.
    static func tahajjudSession(in sessions: [ZikrSession]) -> ZikrSession? {
        sessions.first { ZikrSessionJoin.isTahajjud($0) }
    }

    /// The sessions that keep a panel of their own, in schedule order: any
    /// the administrators publish that is neither Daily Zikr's nor the
    /// Tahajjud zikr's.
    static func otherSessions(in sessions: [ZikrSession]) -> [ZikrSession] {
        let daily = dailySession(in: sessions)
        return sessions.filter { $0.id != daily?.id && !ZikrSessionJoin.isTahajjud($0) }
    }

    /// Where a link to a session ("zikr/tahajjud", or a session's id) scrolls:
    /// the Our Sheikh card for Daily Zikr's session and for the Tahajjud
    /// zikr, that session's own panel for any other; nil when none matches.
    static func scrollTarget(forSessionNamed name: String, in sessions: [ZikrSession], cardTarget: String) -> String? {
        // The card stands for the Tahajjud zikr whatever the schedule holds.
        if name == "tahajjud" { return cardTarget }
        let match = sessions.first { session in
            session.id == name || session.id.contains(name)
        }
        guard let match else { return nil }
        if match.id == dailySession(in: sessions)?.id || ZikrSessionJoin.isTahajjud(match) { return cardTarget }
        return match.id
    }
}

// MARK: - How a session is joined

enum ZikrSessionJoin {
    /// The Tahajjud zikr, held before Fajr. Like Daily Zikr it is joined on
    /// Our Sheikh's live stage with the app's own live sound (owner,
    /// 2026-11-06: "our relay for tahajjud zikr"), never in the Paltalk app.
    static func isTahajjud(_ session: ZikrSession) -> Bool {
        session.zikrAnchor == .beforeFajr || session.zikrAnchor == .tahajjud || session.id.contains("tahajjud")
    }

    /// The channel's live video while it is on air, for a further session
    /// the administrators publish (never Daily Zikr's or the Tahajjud zikr's,
    /// which are joined on Our Sheikh's stage).
    static func liveVideoID(for session: ZikrSession, live: LiveBroadcast) -> String? {
        guard !isTahajjud(session), live.state == .live else { return nil }
        return live.sources.first { $0.kind == .youtube && $0.videoID != nil }?.videoID
    }

    /// The line under a session's name: how it is announced ("Before Fajr at
    /// Dar-ul-Irfan"), or its days, then where it is joined ("live in Darul Irfan"),
    /// or else how long it lasts.
    static func subtitle(for session: ZikrSession) -> String {
        var parts: [String] = []
        if let announcement = ZikrAnchorResolver.announcement(for: session) {
            parts.append(announcement)
        } else if ZikrScheduleMath.isDaily(session.weekdays) {
            parts.append(String(localized: "Daily"))
        } else {
            parts.append(ZikrScheduleMath.shortWeekdaySymbols(for: session.weekdays).joined(separator: " · "))
        }
        if isTahajjud(session) {
            parts.append(String(localized: "live in Darul Irfan"))
        } else if session.durationMinutes > 0 {
            parts.append(String(localized: "About \(session.durationMinutes) minutes"))
        }
        return parts.joined(separator: " · ")
    }
}

// MARK: - The Our Sheikh card: Daily Zikr and the Tahajjud zikr

/// What the one Our Sheikh card shows of its two sessions (owner,
/// 2026-12-05: "Our Sheikh widget serve both Daily Zikr and Tahajjud Zikr").
/// Live, it names the session that is live; otherwise it counts to whichever
/// of the two begins next, or is in its scheduled time now, and gives the
/// other's next start on one line under it. A session whose Zikr has ended
/// is over, however much of its scheduled time is left: the card goes to the
/// next one at once (owner, 2026-12-08: "Switch as soon as the live session
/// ends").
enum OurSheikhCard {
    /// What the card counts to while Our Sheikh's Zikr is not live.
    struct Counting: Equatable {
        /// Which of the two sessions it is.
        let which: SheikhLiveZikr.Session
        let session: ZikrSession
        /// Its occurrence under way, or else its next one.
        let window: ZikrCountdown.Window
        /// The other session's next start; nil when the schedule has only
        /// one of the two.
        let other: Other?
    }

    /// The session the card is not counting to, and when it next begins.
    struct Other: Equatable {
        let which: SheikhLiveZikr.Session
        let start: Date
    }

    private struct Candidate {
        let which: SheikhLiveZikr.Session
        let session: ZikrSession
        let window: ZikrCountdown.Window
    }

    private static func candidate(
        _ which: SheikhLiveZikr.Session,
        _ session: ZikrSession?,
        at now: Date,
        endedAt: Date?
    ) -> Candidate? {
        guard let session, var window = ZikrCountdown.window(for: session, at: now) else { return nil }
        // Our Sheikh's Zikr ended during this occurrence: it is over, and
        // the session's next one is what is counted to.
        if let endedAt, endedAt <= now, window.isActive(at: now), window.start <= endedAt {
            guard let next = ZikrScheduleMath.nextOccurrence(of: session, after: window.end) else { return nil }
            window = ZikrCountdown.Window(start: next, end: next.addingTimeInterval(window.end.timeIntervalSince(window.start)))
        }
        return Candidate(which: which, session: session, window: window)
    }

    /// The session the card counts to at `now`: one in its scheduled time
    /// comes first (the later begun, should both be), otherwise the one that
    /// begins next. Nil when the schedule has neither. `endedAt` is when Our
    /// Sheikh's Zikr last ended (`SheikhLiveMemory`): a session in whose
    /// scheduled time it ended is not "in progress" any more.
    static func counting(daily: ZikrSession?, tahajjud: ZikrSession?, at now: Date, endedAt: Date? = nil) -> Counting? {
        let candidates = [
            candidate(.daily, daily, at: now, endedAt: endedAt),
            candidate(.tahajjud, tahajjud, at: now, endedAt: endedAt),
        ].compactMap { $0 }
        let underWay = candidates
            .filter { $0.window.isActive(at: now) }
            .max(by: { $0.window.start < $1.window.start })
        let next = candidates.min(by: { $0.window.start < $1.window.start })
        guard let chosen = underWay ?? next else { return nil }
        var other: Other?
        if let rest = candidates.first(where: { $0.which != chosen.which }),
           let start = ZikrScheduleMath.nextOccurrence(of: rest.session, after: now) {
            other = Other(which: rest.which, start: start)
        }
        return Counting(which: chosen.which, session: chosen.session, window: chosen.window, other: other)
    }

    /// What the card counts to while off air (owner, 11 December 2026:
    /// "another card shows up during the zikr"): Daily Online Zikr alone,
    /// with no line for the other session; the Tahajjud zikr only when the
    /// schedule has no Daily Zikr.
    static func offAir(daily: ZikrSession?, tahajjud: ZikrSession?, at now: Date, endedAt: Date? = nil) -> Counting? {
        counting(daily: daily, tahajjud: nil, at: now, endedAt: endedAt)
            ?? counting(daily: nil, tahajjud: tahajjud, at: now, endedAt: endedAt)
    }

    /// The countdown's three tiles: whole hours, minutes and seconds left
    /// until `target` (all nought once it has come).
    static func tiles(until target: Date, at now: Date) -> (hours: Int, minutes: Int, seconds: Int) {
        let left = max(0, Int(target.timeIntervalSince(now).rounded(.up)))
        return (left / 3600, (left % 3600) / 60, left % 60)
    }

    /// The session the card's small heading and its Join name: the one that
    /// is live ("Tahajjud Zikr" before 07:00 in Pakistan, "Daily Online
    /// Zikr" otherwise), or else the one it counts to. Daily Zikr with
    /// neither.
    static func named(isLive: Bool, counting: Counting?, at now: Date) -> SheikhLiveZikr.Session {
        if isLive { return SheikhLiveZikr.session(at: now) }
        return counting?.which ?? .daily
    }

    // The card calls Daily Zikr "Daily Online Zikr" in its heading, its Join
    // and Start and the line under its countdown (owner, 2026-12-09: "Rename
    // Daily Zikr card heading to Daily Online Zikr"), and so, since the same
    // evening, do the Join form inside Our Sheikh's Halqah, Today, My
    // Halqahs, the reminders, the notifications, the widgets and the Watch.
    // The old keys "Daily Zikr", "Join Daily Zikr" and "Start Daily Zikr"
    // stay in the catalogue, for titles the server sends.

    /// The session's name on the card, as a catalogue key.
    static func nameKey(_ which: SheikhLiveZikr.Session) -> String {
        switch which {
        case .daily: return "Daily Online Zikr"
        case .tahajjud: return "Tahajjud Zikr"
        }
    }

    /// The session's name on the card, in the app's language.
    static func name(_ which: SheikhLiveZikr.Session) -> String {
        switch which {
        case .daily: return String(localized: "Daily Online Zikr")
        case .tahajjud: return String(localized: "Tahajjud Zikr")
        }
    }

    /// The Join's own words, as a catalogue key: it names the session the
    /// heading names. One who leads Our Sheikh sees "Start" before it begins.
    static func joinKey(_ which: SheikhLiveZikr.Session, starts: Bool) -> String {
        switch which {
        case .daily: return starts ? "Start Daily Online Zikr" : "Join Daily Online Zikr"
        case .tahajjud: return starts ? "Start Tahajjud Zikr" : "Join Tahajjud Zikr"
        }
    }

    /// The line under the countdown: the other session and its next start in
    /// this phone's time, "Tahajjud Zikr · 6:00 PM".
    static func otherLine(_ other: Other, timeZone: TimeZone = .current, locale: Locale = .current) -> String {
        let clock = other.start.formatted(Date.FormatStyle(locale: locale, timeZone: timeZone).hour().minute())
        // In Urdu the clock is a left-to-right run of its own, as in the
        // time line above it.
        let shown = locale.language.languageCode?.identifier == "ur" ? "\u{2066}\(clock)\u{2069}" : clock
        return "\(name(other.which)) · \(shown)"
    }
}

// MARK: - The card's headline, Join and status

enum DailyZikrPresentation {
    /// The name the server gives the official broadcast
    /// (`OFFICIAL_LIVE_TITLE` in Server/src/sources.ts).
    static let officialTitle = "Online Zikr with Sheikh-ul-Mukarram Hazrat Ameer Abdul Qadeer Awan MZA"

    /// The details the server holds until an administrator writes their own.
    static let standingDetails = "Join the official live zikr when a broadcast is available."

    struct Headline: Equatable {
        let title: String
        /// Who leads it, on the line under the title; nil for a broadcast an
        /// administrator has named themselves.
        let host: String?
    }

    /// The official broadcast's name, split as the card shows it: the zikr,
    /// then its host. A broadcast an administrator has named shows that name
    /// as sent (or its catalogue translation), with no host line.
    static func headline(for broadcast: LiveBroadcast) -> Headline {
        let title = broadcast.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if title.isEmpty || title == officialTitle || title == LiveBroadcast.offline.title {
            return Headline(
                title: String(localized: "Online Zikr with Sheikh-ul-Mukarram"),
                host: String(localized: "Hazrat Ameer Abdul Qadeer Awan MZA")
            )
        }
        // Looked up only when it cannot be read as a format.
        let shown = title.contains("%") ? title : String(localized: String.LocalizationValue(title))
        return Headline(title: shown, host: nil)
    }

    /// "Hazrat Ameer Abdul Qadeer Awan MZA · About 30 minutes"; nil when
    /// there is neither a host nor a length.
    static func subtitle(host: String?, durationMinutes: Int?) -> String? {
        var parts: [String] = []
        if let host, !host.isEmpty { parts.append(host) }
        if let durationMinutes, durationMinutes > 0 {
            parts.append(String(localized: "About \(durationMinutes) minutes"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// An administrator's note on the broadcast. The server's standing
    /// sentence is left out: the card says the same under Join.
    static func note(for broadcast: LiveBroadcast) -> String? {
        guard let details = broadcast.details?.trimmingCharacters(in: .whitespacesAndNewlines),
              !details.isEmpty, details != standingDetails else { return nil }
        return details
    }

    /// What the Our Sheikh card's Join does, for Daily Zikr and the Tahajjud
    /// zikr alike: open Our Sheikh's live stage with the app's own live sound
    /// while that Zikr is live; let one who leads Our Sheikh start it;
    /// otherwise wait, greyed. Never the YouTube stream or the Paltalk app
    /// (owner, 2026-11-06).
    enum Join: Equatable {
        case joinLive
        case start
        case unavailable
    }

    static func join(sheikhLive: Bool, canLead: Bool) -> Join {
        if sheikhLive { return .joinLive }
        return canLead ? .start : .unavailable
    }

    /// The status badge's catalogue key: live only while Our Sheikh's Zikr
    /// is; a broadcast the channel has scheduled says so; otherwise off air
    /// (the channel's own live video no longer makes it live).
    static func statusKey(sheikhLive: Bool, broadcast state: LiveBroadcastState) -> String {
        if sheikhLive { return statusKey(for: .live) }
        return state == .scheduled ? statusKey(for: .scheduled) : statusKey(for: .offline)
    }

    /// The status badge's catalogue key.
    static func statusKey(for state: LiveBroadcastState) -> String {
        switch state {
        case .offline: return "OFF AIR"
        case .scheduled: return "SCHEDULED"
        case .live: return "LIVE"
        case .ended: return "ENDED"
        }
    }

    /// Under "On air now": when it began, and that it plays in the app.
    static func onAirDetail(startedAt: Date?, now: Date = Date(), locale: Locale = .current) -> String {
        var parts: [String] = []
        if let startedAt, startedAt <= now {
            let formatter = RelativeDateTimeFormatter()
            formatter.locale = locale
            formatter.dateTimeStyle = .named
            formatter.unitsStyle = .full
            let began = formatter.localizedString(for: startedAt, relativeTo: now)
            parts.append(String(localized: "Began \(began)", locale: locale))
        }
        parts.append(String(localized: "Plays here in the app", locale: locale))
        return parts.joined(separator: " · ")
    }
}

// MARK: - Countdown

enum ZikrCountdown {
    /// One occurrence of a session: under way, or the next one.
    struct Window: Equatable {
        let start: Date
        let end: Date

        func isActive(at now: Date) -> Bool { start <= now && now < end }
    }

    /// The occurrence in progress, or else the next one.
    static func window(for session: ZikrSession, at now: Date) -> Window? {
        guard let start = ZikrScheduleMath.currentOrNextOccurrence(of: session, at: now) else { return nil }
        return Window(start: start, end: start.addingTimeInterval(TimeInterval(max(session.durationMinutes, 1) * 60)))
    }

    /// How far the ring has filled, 0 to 1: through the day before a start
    /// (empty a day out, full as it begins), then through the session.
    static func ringProgress(_ window: Window, at now: Date) -> Double {
        if window.start <= now {
            let span = window.end.timeIntervalSince(window.start)
            guard span > 0 else { return 1 }
            return min(max(now.timeIntervalSince(window.start) / span, 0), 1)
        }
        let remaining = window.start.timeIntervalSince(now)
        return min(max(1 - remaining / 86_400, 0), 1)
    }
}

// MARK: - Your time and Pakistan's

enum ZikrTimeLine {
    /// "Your time: Fri 12:15 PM EDT · In Pakistan: 9:15 PM", the time the
    /// Silsila announces in after this phone's own. "about" for a session that
    /// follows a prayer time at Dar-ul-Irfan; only this phone's time when it
    /// already keeps Pakistan's.
    static func text(
        for start: Date,
        session: ZikrSession,
        timeZone: TimeZone = .current,
        locale: Locale = .current
    ) -> String {
        let formattedLocal = ZikrScheduleMath.localTimeText(start, timeZone: timeZone, locale: locale)
        // The weekday is RTL prose; only the clock and zone form an LTR segment.
        let local: String
        if locale.language.languageCode?.identifier == "ur" {
            let day = start.formatted(Date.FormatStyle(locale: locale, timeZone: timeZone).weekday(.abbreviated))
            let clock = start.formatted(Date.FormatStyle(locale: locale, timeZone: timeZone).hour().minute())
            let zone = ZikrScheduleMath.zoneName(timeZone, at: start, locale: locale)
            // An abbreviation ("EST") reads with the clock; an Urdu zone name
            // follows it as Urdu, outside the left-to-right run.
            if zone.unicodeScalars.contains(where: { (0x0600...0x06FF).contains($0.value) }) {
                local = "\(day) \u{2066}\(clock)\u{2069} \(zone)"
            } else {
                local = "\(day) \u{2066}\(clock) \(zone)\u{2069}"
            }
        } else {
            local = formattedLocal
        }
        let yours = String(localized: "Your time: \(local)")
        let announced = TimeZone(identifier: session.timeZoneIdentifier) ?? timeZone
        guard announced.secondsFromGMT(for: start) != timeZone.secondsFromGMT(for: start) else { return yours }
        let there = start.formatted(Date.FormatStyle(locale: locale, timeZone: announced).hour().minute())
        let pakistan = session.zikrAnchor == nil
            ? String(localized: "In Pakistan: \(there)")
            : String(localized: "In Pakistan: about \(there)")
        return [yours, pakistan].joined(separator: "\n")
    }
}

// MARK: - Reminders menu

enum ZikrReminderSummary {
    /// The Reminders menu's own line, saying what is switched on: "10 minutes
    /// before · When live" with the reminders before both sessions on, the
    /// session named when only one is ("10 minutes before Daily Online Zikr",
    /// "10 minutes before Tahajjud Zikr"), or "Off". A session's value is nil
    /// when the schedule has none to remind before.
    static func text(beforeDaily: Bool?, beforeTahajjud: Bool?, whenLive: Bool) -> String {
        var parts: [String] = []
        switch (beforeDaily == true, beforeTahajjud == true) {
        case (true, true):
            parts.append(String(localized: "\(ZikrReminders.leadMinutes) minutes before"))
        case (true, false):
            parts.append(String(localized: "\(ZikrReminders.leadMinutes) minutes before Daily Online Zikr"))
        case (false, true):
            parts.append(String(localized: "\(ZikrReminders.leadMinutes) minutes before Tahajjud Zikr"))
        case (false, false):
            break
        }
        if whenLive {
            parts.append(String(localized: "When live"))
        }
        return parts.isEmpty ? String(localized: "Off") : parts.joined(separator: " · ")
    }
}

// MARK: - Tasbih tile

/// The counter used last, as the Tasbih tile shows it.
struct ZikrPracticeSummary: Equatable {
    let count: Int
    /// Towards its target, 0 to 1; nil for an open-ended counter.
    let progress: Double?
    var counter: TasbihCounter? = nil

    static func latest(from counters: [TasbihCounter]) -> ZikrPracticeSummary? {
        guard let counter = counters.max(by: { $0.updatedAt < $1.updatedAt }) else { return nil }
        var progress: Double?
        if let target = counter.target, target > 0 {
            progress = min(1, Double(max(counter.count, 0)) / Double(target))
        }
        return ZikrPracticeSummary(count: counter.count, progress: progress, counter: counter)
    }
}
