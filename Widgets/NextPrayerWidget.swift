import SwiftUI
import WidgetKit

// "Next Prayer" widget: the prayer the cards show (`PrayerFocusRule`) with a
// live countdown: the prayer whose time it is while it is Now (the time left
// in its window), else the next prayer. Home Screen small/medium plus Lock
// Screen circular/rectangular/inline; medium and rectangular add the last
// prayer with its mark. The timeline places an entry at every moment the
// widget changes by itself (each prayer, each half point of a window, see
// WidgetTimelinePlan), so it turns over exactly on time without any
// background refresh; the app reloads it whenever a prayer is marked.

// MARK: - Timeline entry

struct NextPrayerEntry: TimelineEntry {
    let date: Date
    let snapshot: PrayerWidgetSnapshot?

    /// What the entry shows, nil when no data is available.
    var focus: PrayerFocus? { snapshot?.focus(at: date) }

    var relevance: TimelineEntryRelevance? {
        guard let focus else { return nil }
        if focus.isNow, let halfway = focus.halfway {
            // The prayer's time is on: most relevant until its half point.
            return TimelineEntryRelevance(score: 90, duration: max(halfway.timeIntervalSince(date), 60))
        }
        let interval = focus.prayer.time.timeIntervalSince(date)
        guard interval >= 0 else { return nil }
        let score = Float(max(10, 90 - min(interval / 60, 80)))
        return TimelineEntryRelevance(score: score, duration: min(max(interval, 15 * 60), 2 * 60 * 60))
    }
}

/// A Ramadan moment ("Suhoor ends" / "Iftar") relevant to the next prayer.
struct RamadanMoment {
    enum Kind {
        case suhoorEnds
        case iftar
    }

    let kind: Kind
    let time: Date
}

extension NextPrayerEntry {
    /// Suhoor caption when the next prayer is Fajr, Iftar caption when it is
    /// Maghrib — only while the moment is still ahead of this entry's date.
    var ramadanMoment: RamadanMoment? {
        guard let snapshot, let next = snapshot.nextPrayer(after: date) else { return nil }
        if next.prayerKey == "fajr", let suhoor = snapshot.suhoorEndsAt, suhoor >= date {
            return RamadanMoment(kind: .suhoorEnds, time: suhoor)
        }
        if next.prayerKey == "maghrib", let iftar = snapshot.iftarAt, iftar >= date {
            return RamadanMoment(kind: .iftar, time: iftar)
        }
        return nil
    }

    /// Today's times still ahead of this entry, excluding the prayer it
    /// shows (used by the medium family's bottom row).
    var remainingToday: [WidgetPrayerTime] {
        guard let snapshot else { return [] }
        let shown = focus?.prayer
        return snapshot.times(onSameDayAs: date).filter { item in
            item.time > date && item != shown
        }
    }
}

// MARK: - Timeline provider

struct NextPrayerProvider: TimelineProvider {
    func placeholder(in context: Context) -> NextPrayerEntry {
        let now = Date()
        return NextPrayerEntry(date: now, snapshot: PrayerWidgetSnapshot.sample(referenceDate: now))
    }

    func getSnapshot(in context: Context, completion: @escaping (NextPrayerEntry) -> Void) {
        let now = Date()
        if context.isPreview {
            completion(NextPrayerEntry(date: now, snapshot: PrayerWidgetSnapshot.sample(referenceDate: now)))
            return
        }
        completion(NextPrayerEntry(date: now, snapshot: PrayerWidgetSnapshot.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NextPrayerEntry>) -> Void) {
        // An entry at each prayer (sunrise included, for the medium row of
        // the rest of today), each half point of a prayer's window, each zikr
        // boundary and each midnight; each shows what the cards show at its
        // own date, so the widget turns over exactly on time.
        completion(PrayerTimelines.timeline { NextPrayerEntry(date: $0, snapshot: $1) })
    }
}

// MARK: - Widget

struct NextPrayerWidget: Widget {
    let kind: String = "us.naqshbaniaowaisiah.nextprayer"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: NextPrayerProvider()) { entry in
            NextPrayerWidgetView(entry: entry)
        }
        .configurationDisplayName("Next Prayer")
        .description("The upcoming prayer with a live countdown.")
        .supportedFamilies([
            .systemSmall,
            .systemMedium,
            .accessoryCircular,
            .accessoryRectangular,
            .accessoryInline
        ])
    }
}

// MARK: - Views

struct NextPrayerWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorScheme

    let entry: NextPrayerEntry

    var body: some View {
        Group {
            if let snapshot = entry.snapshot, let focus = entry.focus {
                switch family {
                case .systemMedium:
                    NextPrayerMediumView(entry: entry, snapshot: snapshot, focus: focus)
                case .accessoryCircular:
                    NextPrayerCircularView(
                        focus: focus,
                        interval: snapshot.countdownInterval(for: focus, at: entry.date)
                    )
                case .accessoryRectangular:
                    NextPrayerRectangularView(
                        snapshot: snapshot,
                        focus: focus,
                        interval: snapshot.countdownInterval(for: focus, at: entry.date),
                        moment: entry.ramadanMoment
                    )
                case .accessoryInline:
                    Label {
                        if focus.isNow {
                            Text("Now: \(focus.prayer.displayName)")
                        } else {
                            Text("\(focus.prayer.displayName) \(focus.prayer.time, style: .time)")
                        }
                    } icon: {
                        Image(systemName: "moon.stars.fill")
                    }
                default:
                    NextPrayerSmallView(entry: entry, snapshot: snapshot, focus: focus)
                }
            } else {
                WidgetEmptyStateView()
            }
        }
        // Times on the place's clock, in the app's language.
        .widgetPlace(entry.snapshot)
        .containerBackground(for: .widget) {
            WidgetPalette.background(for: colorScheme)
        }
        .widgetURL(URL(string: "darulirfan://today"))
    }
}

/// Small caption line for "Suhoor ends 4:20 AM" / "Iftar 7:05 PM".
private struct RamadanCaptionView: View {
    @Environment(\.colorScheme) private var colorScheme

    let moment: RamadanMoment

    var body: some View {
        Group {
            switch moment.kind {
            case .suhoorEnds:
                Text("Suhoor ends \(moment.time, style: .time)")
            case .iftar:
                Text("Iftar \(moment.time, style: .time)")
            }
        }
        .font(.caption2)
        .foregroundStyle(WidgetPalette.goldTone(for: colorScheme))
        .lineLimit(1)
    }
}

/// Small: the prayer the cards show alone. Now: its start, the time left in
/// its window and when the window ends. Next: its time, the countdown and the
/// place.
private struct NextPrayerSmallView: View {
    @Environment(\.colorScheme) private var colorScheme

    let entry: NextPrayerEntry
    let snapshot: PrayerWidgetSnapshot
    let focus: PrayerFocus

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                WidgetSeal(size: 24)
                WidgetFocusHeading(focus: focus)
                    .font(.caption2.weight(focus.isNow ? .semibold : .regular))
                    .foregroundStyle(focus.isNow
                        ? WidgetPalette.goldTone(for: colorScheme)
                        : WidgetPalette.mutedTone(for: colorScheme))
            }
            Text(focus.prayer.displayName)
                .font(.system(.title3, design: .serif).weight(.semibold))
                .foregroundStyle(WidgetPalette.emeraldTone(for: colorScheme))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(focus.prayer.time, style: .time)
                .font(.title3.weight(.medium))
                .foregroundStyle(WidgetPalette.textTone(for: colorScheme))
            WidgetCountdown(interval: snapshot.countdownInterval(for: focus, at: entry.date))
                .font(.caption)
                .foregroundStyle(WidgetPalette.goldTone(for: colorScheme))
                .widgetAccentable()
            if let moment = entry.ramadanMoment {
                RamadanCaptionView(moment: moment)
            }
            Spacer(minLength: 0)
            if focus.isNow, let end = focus.windowEnd {
                WidgetFocusEnds(end: end)
                    .font(.caption2)
                    .foregroundStyle(WidgetPalette.mutedTone(for: colorScheme))
                    .lineLimit(1)
            } else {
                Text(snapshot.placeName)
                    .font(.caption2)
                    .foregroundStyle(WidgetPalette.mutedTone(for: colorScheme))
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }
}

/// Medium: the prayer the cards show and its countdown; beside the
/// countdown, when its window ends (Now) or the last prayer with its mark
/// (Next); the rest of today's times below.
private struct NextPrayerMediumView: View {
    @Environment(\.colorScheme) private var colorScheme

    let entry: NextPrayerEntry
    let snapshot: PrayerWidgetSnapshot
    let focus: PrayerFocus

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        WidgetSeal(size: 28)
                        WidgetFocusHeading(focus: focus)
                            .font(.caption2.weight(focus.isNow ? .semibold : .regular))
                            .foregroundStyle(focus.isNow
                                ? WidgetPalette.goldTone(for: colorScheme)
                                : WidgetPalette.mutedTone(for: colorScheme))
                    }
                    Text(focus.prayer.displayName)
                        .font(.system(.title2, design: .serif).weight(.semibold))
                        .foregroundStyle(WidgetPalette.emeraldTone(for: colorScheme))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(focus.prayer.time, style: .time)
                        .font(.title3.weight(.medium))
                        .foregroundStyle(WidgetPalette.textTone(for: colorScheme))
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    WidgetCountdown(interval: snapshot.countdownInterval(for: focus, at: entry.date))
                        .font(.title3.weight(.light))
                        .foregroundStyle(WidgetPalette.goldTone(for: colorScheme))
                        .multilineTextAlignment(.trailing)
                        .widgetAccentable()
                    if focus.isNow, let end = focus.windowEnd {
                        WidgetFocusEnds(end: end)
                            .font(.caption2)
                            .foregroundStyle(WidgetPalette.textTone(for: colorScheme))
                            .lineLimit(1)
                    } else if let last = focus.last {
                        WidgetLastPrayerLine(last: last, mark: snapshot.mark(of: last))
                            .font(.caption2)
                    }
                    if let moment = entry.ramadanMoment {
                        RamadanCaptionView(moment: moment)
                    }
                    Text(snapshot.placeName)
                        .font(.caption2)
                        .foregroundStyle(WidgetPalette.mutedTone(for: colorScheme))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            remainingRow
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var remainingRow: some View {
        let remaining: [WidgetPrayerTime] = Array(entry.remainingToday.prefix(4))
        return Group {
            if remaining.isEmpty {
                Text("Today's prayers are complete")
                    .font(.caption2)
                    .foregroundStyle(WidgetPalette.mutedTone(for: colorScheme))
            } else {
                HStack(spacing: 8) {
                    ForEach(remaining, id: \.time) { item in
                        VStack(spacing: 1) {
                            Text(item.displayName)
                                .font(.caption2)
                                .foregroundStyle(WidgetPalette.mutedTone(for: colorScheme))
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                            Text(item.time, style: .time)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(WidgetPalette.textTone(for: colorScheme))
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }
}

/// Lock Screen circular: a ring that empties as the next prayer draws near,
/// or, while a prayer is Now, as its window runs out ("Now" over its name),
/// with the prayer's name and the time left inside.
private struct NextPrayerCircularView: View {
    let focus: PrayerFocus
    let interval: ClosedRange<Date>

    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            WidgetCountdownRing(interval: interval)
            VStack(spacing: 0) {
                if focus.isNow {
                    Text("Now")
                        .font(.system(size: 8, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                Text(focus.prayer.displayName)
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                WidgetCountdown(interval: interval)
                    .font(.system(.caption2, design: .rounded))
                    .multilineTextAlignment(.center)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }
            .padding(9)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Lock Screen rectangular: the seal beside the prayer and the time left.
/// Now: "Now: Dhuhr" and when its window ends. Next: the prayer and its
/// time, and the last prayer with its mark; the Suhoor or Iftar line under
/// them where it fits.
private struct NextPrayerRectangularView: View {
    let snapshot: PrayerWidgetSnapshot
    let focus: PrayerFocus
    let interval: ClosedRange<Date>
    let moment: RamadanMoment?

    var body: some View {
        HStack(spacing: 6) {
            WidgetSeal(size: 34)
            ViewThatFits(in: .vertical) {
                lines(withMoment: true)
                lines(withMoment: false)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func lines(withMoment: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if focus.isNow {
                Text("Now: \(focus.prayer.displayName)")
                    .font(.headline)
                    .widgetAccentable()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            } else {
                HStack(spacing: 4) {
                    Text(focus.prayer.displayName)
                        .font(.headline)
                        .widgetAccentable()
                    Text(focus.prayer.time, style: .time)
                        .font(.caption)
                }
                .lineLimit(1)
            }
            WidgetCountdown(interval: interval)
                .font(.caption)
                .lineLimit(1)
            if focus.isNow, let end = focus.windowEnd {
                WidgetFocusEnds(end: end)
                    .font(.caption2)
                    .lineLimit(1)
            } else if let last = focus.last {
                WidgetLastPrayerLine(last: last, mark: snapshot.mark(of: last), prefersLabel: false)
                    .font(.caption2)
            }
            if withMoment, let moment {
                switch moment.kind {
                case .suhoorEnds:
                    Text("Suhoor ends \(moment.time, style: .time)")
                        .font(.caption2)
                case .iftar:
                    Text("Iftar \(moment.time, style: .time)")
                        .font(.caption2)
                }
            }
        }
    }
}
