import Foundation

// Compiled into the app, the iPhone widgets, the Watch app and the Watch
// complications (see project.yml). Foundation only.
//
// The rules of the Watch's own dial and of what the Watch says about the
// Zikr. Apple Watch has no faces made by apps and no way for an app to put
// anything into Apple's Face Gallery (Docs/APPLE_WATCH_FACES.md): the dial
// below is the Watch app's first screen, and the complications carry the
// same prayer and Zikr lines onto Apple's own faces.

// MARK: - Our Sheikh's Zikr, as the iPhone heard it

/// Our Sheikh's Zikr as the iPhone last heard it from the server, handed to
/// the Watch beside the times (`WatchHandOver`). The Watch asks no server
/// itself: it shows the Zikr as live only on the iPhone's word, and only
/// while that word is fresh.
struct WatchLiveZikr: Codable, Sendable, Equatable {
    /// The server said the Zikr is on.
    var isLive: Bool
    /// When the Zikr began, as the server says.
    var startedAt: Date?
    /// The stage being followed now, as it was announced.
    var stageTitle: String?
    var stageTitleUr: String?
    var stageID: String?
    /// When the Zikr last ended, as far as the iPhone knows.
    var endedAt: Date?
    /// When the iPhone last had the server's answer.
    var heardAt: Date

    /// How long "the Zikr is on" stands without being heard again. The
    /// iPhone repeats it every minute while it can; an iPhone gone quiet
    /// (asleep, out of reach) proves nothing, so the Watch stops saying
    /// live and goes by the schedule.
    static let trust: TimeInterval = 180
    /// How long after its end the Watch still says that the Zikr has ended.
    static let endedNote: TimeInterval = 15 * 60
    /// The most the iPhone's clock may run ahead of the Watch's.
    static let clockSlack: TimeInterval = 90
    /// How long a face of the Watch goes on saying live on one word. A face
    /// is drawn ahead of time and watchOS allows it only so many new
    /// drawings a day, so it cannot follow the iPhone minute by minute: the
    /// Watch app has the faces drawn again every `faceRenewal` while the
    /// Zikr is on, and a face left without that stops saying live here.
    static let faceTrust: TimeInterval = 20 * 60
    static let faceRenewal: TimeInterval = 8 * 60

    /// Whether the Watch may call the Zikr live at `date`, on a word no
    /// older than `trust`.
    func isConfirmedLive(at date: Date, trust: TimeInterval = WatchLiveZikr.trust) -> Bool {
        guard isLive else { return false }
        let age = date.timeIntervalSince(heardAt)
        return age <= trust && age >= -Self.clockSlack
    }

    /// Whether the faces are drawn again for this word though it says
    /// nothing new: the Zikr is still on, and the faces were last drawn on a
    /// word heard at `last`, `faceRenewal` ago or more.
    func renewsFaces(lastDrawnOn last: Date?) -> Bool {
        guard isLive else { return false }
        guard let last else { return true }
        return heardAt.timeIntervalSince(last) >= Self.faceRenewal
    }

    /// The end to speak of at `date`: the iPhone said the Zikr is not on,
    /// and it ended a short while ago.
    func recentEnd(at date: Date) -> Date? {
        guard !isLive, let endedAt else { return nil }
        let age = date.timeIntervalSince(endedAt)
        return age >= 0 && age <= Self.endedNote ? endedAt : nil
    }

    /// The stage now, in the app's language; nil before the first one.
    func stage(urdu: Bool) -> String? {
        func clean(_ text: String?) -> String? {
            guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
            return trimmed
        }
        return urdu ? clean(stageTitleUr) ?? clean(stageTitle) : clean(stageTitle)
    }
}

/// What the Watch shows of the Zikr at a moment.
enum WatchZikrState: Equatable, Sendable {
    /// The iPhone confirmed, moments ago, that Our Sheikh's Zikr is on.
    /// `session` is the scheduled session it belongs to, where one fits.
    case live(WatchLiveZikr, session: WidgetZikrSession?)
    /// A session's time by the schedule, with no fresh word from the iPhone:
    /// shown as the session's time, never as live.
    case scheduledNow(WidgetZikrSession)
    /// The session that begins next. `endedAt` is set for a short while
    /// after the iPhone said the Zikr ended.
    case next(WidgetZikrSession, endedAt: Date?)
    /// No session is known. `endedAt` as above.
    case none(endedAt: Date?)

    var isLive: Bool {
        if case .live = self { return true }
        return false
    }

    /// A Zikr is going on: confirmed live, or its scheduled time. What the
    /// complications count down to the end of; only `isLive` is called live.
    var isRunning: Bool {
        switch self {
        case .live, .scheduledNow: return true
        case .next, .none: return false
        }
    }

    /// The session the state speaks of.
    var session: WidgetZikrSession? {
        switch self {
        case .live(_, let session): return session
        case .scheduledNow(let session): return session
        case .next(let session, _): return session
        case .none: return nil
        }
    }

    /// When the Zikr ended, while the Watch still says so.
    var endedAt: Date? {
        switch self {
        case .next(_, let endedAt): return endedAt
        case .none(let endedAt): return endedAt
        default: return nil
        }
    }
}

extension PrayerWidgetSnapshot {
    /// The Zikr at `date` (`WatchZikrState`).
    ///
    /// Live needs the iPhone's fresh word; an iPhone that cannot be heard
    /// ends nothing and starts nothing. A session in whose scheduled time
    /// the iPhone said the Zikr ended is over at once, whatever is left of
    /// that time (owner, 8 December 2026: the next session "as soon as the
    /// live session ends"), as the Our Sheikh card on the iPhone does.
    func zikrState(at date: Date, trust: TimeInterval = WatchLiveZikr.trust) -> WatchZikrState {
        let sessions = (zikrSessions ?? []).sorted { $0.startsAt < $1.startsAt }
        if let live = liveZikr, live.isConfirmedLive(at: date, trust: trust) {
            let running = sessions.first { $0.isActive(at: date) }
            // A Zikr that began a little before its time belongs to the
            // session about to begin.
            let near = sessions.first { $0.startsAt > date && $0.startsAt.timeIntervalSince(date) <= 30 * 60 }
            return .live(live, session: running ?? near)
        }
        let saidEnded = liveZikr.flatMap { $0.isLive ? nil : $0.endedAt }.flatMap { $0 <= date ? $0 : nil }
        let ended = liveZikr?.recentEnd(at: date)
        let ahead = sessions.filter { session in
            guard session.endsAt > date else { return false }
            if let saidEnded, session.isActive(at: date), session.startsAt <= saidEnded { return false }
            return true
        }
        if let running = ahead.first(where: { $0.isActive(at: date) }) {
            return .scheduledNow(running)
        }
        if let next = ahead.first {
            return .next(next, endedAt: ended)
        }
        return .none(endedAt: ended)
    }
}

extension PrayerWidgetSnapshot {
    /// The Zikr as a face of the Watch shows it at `date`: as `zikrState`,
    /// but on a word as old as a face may go by (`WatchLiveZikr.faceTrust`).
    func faceZikrState(at date: Date) -> WatchZikrState {
        zikrState(at: date, trust: WatchLiveZikr.faceTrust)
    }

    /// The moments a face of the Watch is drawn for: the widgets' own
    /// (`WidgetTimelinePlan`), and the moment the iPhone's "the Zikr is on"
    /// runs out for a face.
    func faceDates(from now: Date) -> [Date] {
        var dates = WidgetTimelinePlan.dates(for: self, from: now)
        if let live = liveZikr, live.isLive {
            let runsOut = live.heardAt.addingTimeInterval(WatchLiveZikr.faceTrust + 1)
            if runsOut > now, !dates.contains(runsOut) {
                dates.append(runsOut)
                dates.sort()
            }
        }
        return dates
    }

    /// The snapshot as far as the complications draw from it: without the
    /// moment it was made or the iPhone last spoke, and without the stage's
    /// name. Two hand-overs that are equal in this need no redraw.
    var complicationContent: PrayerWidgetSnapshot {
        var copy = self
        copy.generatedAt = .distantPast
        if var live = copy.liveZikr {
            live.heardAt = .distantPast
            live.stageTitle = nil
            live.stageTitleUr = nil
            live.stageID = nil
            copy.liveZikr = live
        }
        return copy
    }

    /// A clock time without its AM or PM, on the place's clock and in the
    /// app's language with Western digits: the small places of a face have
    /// room for "3:45" only.
    func shortTime(_ date: Date, locale: Locale? = nil) -> String {
        var style = Date.FormatStyle()
        style.timeZone = timeZone
        style.locale = locale ?? displayLocale ?? .current
        return date.formatted(style.hour(.defaultDigits(amPM: .omitted)).minute())
    }

    /// The civil date of `date` at the place, short: "Tue, Dec 8".
    func shortDate(_ date: Date, locale: Locale? = nil) -> String {
        var style = Date.FormatStyle()
        style.timeZone = timeZone
        style.locale = locale ?? displayLocale ?? .current
        return date.formatted(style.weekday(.abbreviated).month(.abbreviated).day())
    }
}

// MARK: - The dial

/// Where the hands and the marks of the Watch's dial stand. Angles are in
/// degrees, clockwise from twelve.
enum WatchDial {
    struct Hands: Equatable, Sendable {
        var hour: Double
        var minute: Double
        var second: Double
    }

    /// An arc of the rim, from `start`, `sweep` degrees clockwise.
    struct Arc: Equatable, Sendable {
        var start: Double
        var sweep: Double
    }

    static func hands(at date: Date, in timeZone: TimeZone) -> Hands {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.hour, .minute, .second, .nanosecond], from: date)
        let second = Double(parts.second ?? 0) + Double(parts.nanosecond ?? 0) / 1_000_000_000
        let minute = Double(parts.minute ?? 0) + second / 60
        let hour = Double((parts.hour ?? 0) % 12) + minute / 60
        return Hands(hour: hour * 30, minute: minute * 6, second: second * 6)
    }

    /// Where a time sits on the rim: where the hour hand points at it.
    static func rimDegrees(of date: Date, in timeZone: TimeZone) -> Double {
        hands(at: date, in: timeZone).hour
    }

    /// The gold arc of the time left until `target`: from the hour hand on
    /// to the mark of `target`, so the hand closes it as the time comes. A
    /// whole turn for twelve hours and more; nil when `target` is not ahead.
    static func arc(from now: Date, to target: Date, in timeZone: TimeZone) -> Arc? {
        let left = target.timeIntervalSince(now)
        guard left > 0 else { return nil }
        return Arc(start: rimDegrees(of: now, in: timeZone), sweep: min(left / (12 * 60 * 60), 1) * 360)
    }
}

/// One frame of the dial's moving parts: the eight-pointed star turning
/// behind the seal, the gold arc travelling the other way round the rim and
/// the halo breathing, as the Zikr stage on the iPhone moves. The seal
/// itself never turns. Held still for Reduce Motion; held still and dimmed,
/// without the halo, while the wrist is down.
struct WatchDialMotion: Equatable, Sendable {
    /// One turn of the star, clockwise.
    static let starPeriod: TimeInterval = 40
    /// One turn of the rim's arc, counter-clockwise.
    static let arcPeriod: TimeInterval = 20
    /// One breath of the halo: 2.6 seconds up, 2.6 down.
    static let breathPeriod: TimeInterval = 5.2
    static let glowRange: ClosedRange<Double> = 0.25...0.60

    var starDegrees: Double
    var arcDegrees: Double
    /// Opacity of the gold halo.
    var glow: Double
    /// 0...1 with the breath: what the live dot pulses by.
    var pulse: Double
    /// Whether the travelling arc is drawn at all.
    var showsArc: Bool
    var opacity: Double

    static func frame(_ motion: WatchSealMotion, elapsed: TimeInterval) -> WatchDialMotion {
        switch motion {
        case .animated:
            let t = max(0, elapsed)
            let breath = (1 - cos(2 * Double.pi * t / breathPeriod)) / 2
            let star = (t / starPeriod).truncatingRemainder(dividingBy: 1) * 360
            let arc = -(t / arcPeriod).truncatingRemainder(dividingBy: 1) * 360
            let glow = glowRange.lowerBound + (glowRange.upperBound - glowRange.lowerBound) * breath
            return WatchDialMotion(starDegrees: star, arcDegrees: arc, glow: glow, pulse: breath, showsArc: true, opacity: 1)
        case .still:
            return WatchDialMotion(starDegrees: 0, arcDegrees: 0, glow: 0.4, pulse: 1, showsArc: true, opacity: 1)
        case .dimmed:
            return WatchDialMotion(starDegrees: 0, arcDegrees: 0, glow: 0, pulse: 1, showsArc: false, opacity: 0.55)
        }
    }
}

// MARK: - The Hijri date in parts

/// The Hijri date text in its parts, for the faces that give the day its
/// own place ("15" over "Rabi al-Awwal").
struct WatchHijriParts: Equatable, Sendable {
    var day: String
    var month: String
    var year: String?

    /// Splits "15 Rabi al-Awwal 1448" as the app writes it (the day first,
    /// in Western digits); nil for a text that does not begin with a day.
    static func split(_ text: String) -> WatchHijriParts? {
        var words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard words.count >= 2, let first = words.first, isNumber(first), first.count <= 2 else { return nil }
        words.removeFirst()
        var year: String?
        if let last = words.last, words.count >= 2, isNumber(last) {
            year = last
            words.removeLast()
        }
        let month = words.joined(separator: " ")
        guard !month.isEmpty else { return nil }
        return WatchHijriParts(day: first, month: month, year: year)
    }

    private static func isNumber(_ word: String) -> Bool {
        !word.isEmpty && word.allSatisfy { $0 >= "0" && $0 <= "9" }
    }
}

// MARK: - Today's prayers

/// One of the day's five prayers with its mark, for the ring and the row of
/// five on the faces.
struct WatchPrayerOfDay: Equatable, Sendable {
    var prayer: WidgetPrayerTime
    /// Nil where the iPhone sent no marks for the prayer's day.
    var mark: WidgetPrayerMark?
    /// Its time has come.
    var hasBegun: Bool

    var isMarked: Bool { mark?.isMarked ?? false }
}

extension PrayerWidgetSnapshot {
    /// The five prayers of the place's day of `date`, each with the mark the
    /// iPhone last sent for it.
    func prayersOfDay(on date: Date) -> [WatchPrayerOfDay] {
        fivePrayers(on: date).map {
            WatchPrayerOfDay(prayer: $0, mark: mark(of: $0), hasBegun: $0.time <= date)
        }
    }

    /// How many of the day's prayers are marked: by the marks themselves
    /// where the iPhone sent them, else by the count it sent for its own day.
    func prayersMarked(on date: Date) -> Int {
        let day = prayersOfDay(on: date)
        if day.contains(where: { $0.mark != nil }) {
            return day.filter(\.isMarked).count
        }
        return devotionalMetrics?.completedPrayers(on: date) ?? 0
    }
}

// MARK: - Where a tap leads on the Watch

/// A page of the Watch app that can be asked for from outside it: by a
/// complication's tap ("darulirfan://zikr") or by the path a notice carries.
enum WatchDestination: String, Hashable, Sendable, CaseIterable {
    /// Our Sheikh's Zikr: the stage while it is on, else the next session.
    case stage
    /// The day's prayer times.
    case prayers

    /// The page a link or a notice's path opens; nil for one that belongs
    /// to no page of the Watch app (the app then opens where it was).
    ///
    /// Every notice that opens Our Sheikh's stage on the iPhone ("live",
    /// "zikr/tahajjud", "groups/our-sheikh") opens the stage here.
    init?(path raw: String) {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let separator = text.range(of: "://") {
            guard text[..<separator.lowerBound].lowercased() == "darulirfan" else { return nil }
            text = String(text[separator.upperBound...])
        }
        let path = text.split(separator: "?", maxSplits: 1).first.map(String.init) ?? ""
        let parts = path.split(separator: "/").map { $0.lowercased() }
        guard let head = parts.first else { return nil }
        switch head {
        case "zikr", "live":
            self = .stage
        case "groups", "group", "halqah":
            guard parts.count > 1, parts[1] == "our-sheikh" else { return nil }
            self = .stage
        case "today", "prayer", "prayers":
            self = .prayers
        default:
            return nil
        }
    }

    /// The link a complication opens the page with.
    var link: URL? {
        switch self {
        case .stage: return URL(string: "darulirfan://zikr")
        case .prayers: return URL(string: "darulirfan://prayers")
        }
    }
}

// MARK: - When the Watch brings the cards forward

/// When a card of ours matters most, so the Smart Stack can bring it up by
/// itself: during the Zikr and the half hour before it, while a prayer is
/// Now, and the half hour before the next prayer.
enum WatchRelevanceRule {
    struct Relevance: Equatable, Sendable {
        var score: Float
        var duration: TimeInterval
    }

    /// How long before a session or a prayer its card starts to matter.
    static let lead: TimeInterval = 30 * 60

    static func relevance(for snapshot: PrayerWidgetSnapshot, at date: Date) -> Relevance? {
        switch snapshot.faceZikrState(at: date) {
        case .live(let live, _):
            let left = live.heardAt.addingTimeInterval(WatchLiveZikr.faceTrust).timeIntervalSince(date)
            return Relevance(score: 100, duration: max(60, left))
        case .scheduledNow(let session):
            return Relevance(score: 80, duration: max(60, session.endsAt.timeIntervalSince(date)))
        case .next(let session, _):
            let wait = session.startsAt.timeIntervalSince(date)
            if wait <= lead { return Relevance(score: 70, duration: max(60, wait)) }
        case .none:
            break
        }
        guard let focus = snapshot.focus(at: date) else { return nil }
        if focus.isNow, let halfway = focus.halfway {
            return Relevance(score: 60, duration: max(60, halfway.timeIntervalSince(date)))
        }
        let wait = focus.prayer.time.timeIntervalSince(date)
        if wait <= lead { return Relevance(score: 40, duration: max(60, wait)) }
        return nil
    }

    /// The spans in which the Zikr card matters: each session ahead, from
    /// half an hour before it to its end.
    static func zikrSpans(for snapshot: PrayerWidgetSnapshot, from now: Date, limit: Int = 12) -> [DateInterval] {
        (snapshot.zikrSessions ?? [])
            .filter { $0.endsAt > now && $0.endsAt > $0.startsAt }
            .sorted { $0.startsAt < $1.startsAt }
            .prefix(limit)
            .map { DateInterval(start: $0.startsAt.addingTimeInterval(-lead), end: $0.endsAt) }
    }
}
