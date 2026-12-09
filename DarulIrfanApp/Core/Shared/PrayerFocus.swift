import Foundation

// Compiled into the app, the iPhone widgets, the Watch app and the Watch
// complications (see project.yml). Foundation only.

/// What a prayer card shows first: the prayer whose time it is, or the next
/// one (owner, 8 December 2026: the next prayer only "after half the time
/// passed ... or if someone marked the prayer", with the last prayer near
/// it).
struct PrayerFocus: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// The prayer whose time it is: inside its window, not marked, and
        /// less than half the window gone.
        case now
        /// The next prayer.
        case next
    }

    var kind: Kind
    /// The prayer shown: the current one (now) or the next one (next).
    var prayer: WidgetPrayerTime
    /// Now: when the prayer's window ends, sunrise for Fajr and the next
    /// prayer's time for the others. Nil for next.
    var windowEnd: Date?
    /// Now: the half point of the window, where a prayer not marked by then
    /// gives way to the next. Nil for next.
    var halfway: Date?
    /// Next: the last prayer before it; nil when the times begin later, and
    /// for now.
    var last: WidgetPrayerTime?

    var isNow: Bool { kind == .now }

    /// How far the window has run at `date`, 0...1 (now); 0 for next.
    func windowProgress(at date: Date) -> Double {
        guard let end = windowEnd else { return 0 }
        let span = end.timeIntervalSince(prayer.time)
        guard span > 0 else { return 0 }
        return min(max(date.timeIntervalSince(prayer.time) / span, 0), 1)
    }

    /// How much of the wait for the next prayer has gone at `date`, 0...1,
    /// counted from the last prayer (next), as the widgets' rings count it
    /// (`countdownInterval(to:at:)`); 0 without a last prayer, and for now.
    func waitProgress(at date: Date) -> Double {
        guard let last else { return 0 }
        let span = prayer.time.timeIntervalSince(last.time)
        guard span > 0 else { return 0 }
        return min(max(date.timeIntervalSince(last.time) / span, 0), 1)
    }

    /// Now: the window, for a countdown to its end and a ring that empties
    /// as it runs out. Nil for next, which counts down to the prayer itself.
    var window: ClosedRange<Date>? {
        guard let end = windowEnd, end >= prayer.time else { return nil }
        return prayer.time...end
    }
}

/// The rule every prayer card follows: Today's card in the app, the widgets,
/// the Live Activity and the Watch.
///
/// A prayer's window runs from its time to sunrise for Fajr, and to the next
/// prayer's time for Dhuhr, Asr, Maghrib and Isha: Isha's to the next day's
/// Fajr, so after midnight the day before's Isha runs on until Fajr. Inside a
/// window, with the prayer not marked (any mark counts: prayed, in
/// congregation, qaza) and less than half the window gone, the prayer is shown
/// as now. Otherwise the next prayer is shown, with the last prayer before it
/// nearby: between sunrise and Dhuhr that is Dhuhr, with Fajr. Friday's Dhuhr
/// is shown as Dhuhr, as everywhere else in the app.
enum PrayerFocusRule {
    static let fajrKey = "fajr"
    static let sunriseKey = "sunrise"

    /// What to show at `now`; nil when the times hold no prayer after it.
    ///
    /// - Parameters:
    ///   - times: the prayer times around `now`, earliest first, sunrise
    ///     included, with the day before's for Isha after midnight.
    ///   - isMarked: whether a prayer is marked; nil where the marks cannot
    ///     be read, which goes by the time alone.
    static func focus(
        at now: Date,
        times: [WidgetPrayerTime],
        isMarked: (WidgetPrayerTime) -> Bool?
    ) -> PrayerFocus? {
        guard let next = times.first(where: { $0.isObligatory && $0.time > now }) else { return nil }
        let current = times.last { $0.isObligatory && $0.time <= now }
        if let current, let end = windowEnd(of: current, in: times), now < end {
            let halfway = midpoint(current.time, end)
            if now < halfway, isMarked(current) != true {
                return PrayerFocus(kind: .now, prayer: current, windowEnd: end, halfway: halfway, last: nil)
            }
        }
        return PrayerFocus(kind: .next, prayer: next, windowEnd: nil, halfway: nil, last: current)
    }

    /// When `prayer`'s window ends among `times`: at the sunrise after Fajr,
    /// at the next prayer's time after the others (and after Fajr when the
    /// times hold no sunrise); nil when that time is not among them.
    static func windowEnd(of prayer: WidgetPrayerTime, in times: [WidgetPrayerTime]) -> Date? {
        let nextPrayer = times.first { $0.isObligatory && $0.time > prayer.time }?.time
        if prayer.prayerKey == fajrKey,
           let sunrise = times.first(where: { $0.prayerKey == sunriseKey && $0.time > prayer.time })?.time,
           nextPrayer.map({ sunrise < $0 }) ?? true {
            return sunrise
        }
        return nextPrayer
    }

    /// The half point of every window among `times`: where a card changes
    /// with no mark made (a window's start and end are prayer times
    /// already), so the widgets have an entry there.
    static func halfPoints(in times: [WidgetPrayerTime]) -> [Date] {
        times.filter(\.isObligatory).compactMap { prayer in
            windowEnd(of: prayer, in: times).map { midpoint(prayer.time, $0) }
        }
    }

    static func midpoint(_ start: Date, _ end: Date) -> Date {
        start.addingTimeInterval(end.timeIntervalSince(start) / 2)
    }
}

/// A prayer's mark as the app writes it for the widgets and the Watch: the
/// app's `PrayerCompletion`, by its raw value.
enum WidgetPrayerMark: String, Sendable, CaseIterable {
    case unmarked, prayed, jamaat, qaza

    /// Any mark counts (prayed, in congregation, qaza): the card moves on.
    var isMarked: Bool { self != .unmarked }

    /// The mark's symbol, as the app's tracker draws it; nil when unmarked.
    var symbolName: String? {
        switch self {
        case .unmarked: return nil
        case .prayed: return "checkmark"
        case .jamaat: return "person.2.fill"
        case .qaza: return "clock.arrow.circlepath"
        }
    }

    /// The mark's word, a key of the string catalogue.
    var word: String {
        switch self {
        case .unmarked: return "Not marked"
        case .prayed: return "Prayed"
        case .jamaat: return "In congregation"
        case .qaza: return "Qaza"
        }
    }
}

extension PrayerWidgetSnapshot {
    /// How `prayer` is marked, as the app last wrote it; nil when the app
    /// wrote nothing for its day (a snapshot from an earlier build, or a day
    /// the app has not read).
    func mark(of prayer: WidgetPrayerTime) -> WidgetPrayerMark? {
        guard let dayKey = prayer.dayKey, let day = devotionalMetrics?.prayerMarks?[dayKey] else { return nil }
        return day[prayer.prayerKey].flatMap(WidgetPrayerMark.init(rawValue:)) ?? .unmarked
    }

    /// What a prayer card shows at `date` (`PrayerFocusRule`), by the marks
    /// the app last wrote. A prayer whose day it wrote no marks for goes by
    /// the time alone.
    func focus(at date: Date) -> PrayerFocus? {
        PrayerFocusRule.focus(at: date, times: upcomingTimes) { mark(of: $0)?.isMarked }
    }

    /// The span a card counts down over at `date`: the window while the
    /// prayer is now, the wait from the prayer before while it is next.
    func countdownInterval(for focus: PrayerFocus, at date: Date) -> ClosedRange<Date> {
        focus.window ?? countdownInterval(to: focus.prayer, at: date)
    }
}
