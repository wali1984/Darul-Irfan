import SwiftUI
import WidgetKit

// Apple Watch complications. watchOS has no custom lock screen and no
// third-party watch faces: these are what a person adds to the face they
// use. Every family a face offers is supported: circular, corner,
// rectangular and inline. Complications cannot run animations; the seal's
// animation lives on the Watch app's own screen (WatchApp).

@main
struct DarulIrfanWatchWidgets: WidgetBundle {
    var body: some Widget {
        NextPrayerComplication()
        PrayerCountdownComplication()
        SealComplication()
        NextZikrComplication()
        // For the faces set up as Darul Irfan's own (DarulIrfanFaceComplications).
        PrayerAndZikrComplication()
        HijriDateComplication()
        TodaysPrayersComplication()
        if #available(watchOS 26.0, *) {
            ZikrTimeWidget()
        }
    }
}

struct WatchPrayerEntry: TimelineEntry {
    var date: Date
    var snapshot: PrayerWidgetSnapshot?

    /// What the prayer complications show, by the prayer cards' rule
    /// (`PrayerFocusRule`): the prayer whose time it is while it is Now, else
    /// the next prayer with the last one. The Watch keeps no marks of its
    /// own: it reads the marks the iPhone last sent with the times, so a day
    /// the iPhone sent none for, or a mark made since its last update reached
    /// the Watch, goes by the time alone.
    var focus: PrayerFocus? { snapshot?.focus(at: date) }

    /// When the card matters most (`WatchRelevanceRule`), so the Smart
    /// Stack can bring it up by itself: around the Zikr and the prayers.
    var relevance: TimelineEntryRelevance? {
        guard let snapshot, let rule = WatchRelevanceRule.relevance(for: snapshot, at: date) else { return nil }
        return TimelineEntryRelevance(score: rule.score, duration: rule.duration)
    }
}

struct WatchPrayerProvider: TimelineProvider {
    func placeholder(in context: Context) -> WatchPrayerEntry { WatchPrayerEntry(date: Date(), snapshot: nil) }

    func getSnapshot(in context: Context, completion: @escaping (WatchPrayerEntry) -> Void) {
        completion(WatchPrayerEntry(date: Date(), snapshot: PrayerWidgetSnapshot.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WatchPrayerEntry>) -> Void) {
        let now = Date()
        guard let snapshot = PrayerWidgetSnapshot.load() else {
            let entry = WatchPrayerEntry(date: now, snapshot: nil)
            completion(Timeline(entries: [entry], policy: .after(now.addingTimeInterval(WidgetTimelinePlan.emptyWait))))
            return
        }
        // An entry at each prayer, each half point of a prayer's window, each
        // zikr boundary and midnight, so the faces turn over on time, and
        // one where the iPhone's "the Zikr is on" runs out; a new timeline
        // when it runs out.
        let dates = snapshot.faceDates(from: now)
        completion(Timeline(
            entries: dates.map { WatchPrayerEntry(date: $0, snapshot: snapshot) },
            policy: .after(WidgetTimelinePlan.reloadDate(after: dates, from: now))
        ))
    }
}

// MARK: - Shared pieces

/// The seal: the original emblem where the face shows colour, its
/// monochrome cut in the face's tone where it does not.
struct ComplicationSeal: View {
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        Group {
            if renderingMode == .fullColor {
                Image("BrandEmblem")
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
            } else {
                Image("BrandEmblemMono")
                    .resizable()
                    .renderingMode(.template)
                    .interpolation(.high)
                    .scaledToFit()
                    .widgetAccentable()
            }
        }
        .accessibilityLabel(Text("Darul Irfan"))
    }
}

private struct ComplicationPlace: ViewModifier {
    let snapshot: PrayerWidgetSnapshot?

    func body(content: Content) -> some View {
        content
            // On the place's clock, as the iPhone app shows it, in the app's
            // language with Western digits.
            .environment(\.timeZone, snapshot?.timeZone ?? .current)
            .transformEnvironment(\.locale) { locale in
                if let chosen = snapshot?.displayLocale { locale = chosen }
            }
            .transformEnvironment(\.layoutDirection) { direction in
                if let rtl = snapshot?.readsRightToLeft { direction = rtl ? .rightToLeft : .leftToRight }
            }
            .containerBackground(.fill.tertiary, for: .widget)
    }
}

extension View {
    func complicationPlace(_ snapshot: PrayerWidgetSnapshot?) -> some View {
        modifier(ComplicationPlace(snapshot: snapshot))
    }
}

/// The last prayer before the next one: the mark's symbol (from the marks
/// the iPhone last sent; none when it sent none for the prayer's day), the
/// prayer and its time, and the mark's word where it fits.
private struct ComplicationLastPrayer: View {
    let last: WidgetPrayerTime
    let mark: WidgetPrayerMark?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            line(withWord: true)
            line(withWord: false)
        }
        .accessibilityElement(children: .combine)
    }

    private func line(withWord: Bool) -> some View {
        HStack(spacing: 3) {
            if let mark {
                Image(systemName: mark.symbolName ?? "circle")
                    .imageScale(.small)
                    .widgetAccentable()
                    .accessibilityHidden(true)
            }
            Text(verbatim: last.displayName)
            Text(last.time, style: .time)
                .monospacedDigit()
            if withWord, let mark {
                Text(verbatim: "·")
                    .accessibilityHidden(true)
                Text(LocalizedStringKey(mark.word))
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }
}

// MARK: - Next Prayer

struct NextPrayerComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "DarulIrfan.NextPrayer", provider: WatchPrayerProvider()) { entry in
            NextPrayerComplicationView(entry: entry)
                .complicationPlace(entry.snapshot)
        }
        .configurationDisplayName("Next Prayer")
        .description("The next prayer and its local time.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular, .accessoryInline])
    }
}

/// The prayer the cards show and its time: "Now" over the prayer whose time
/// it is (with when its window ends on the rectangular face), else the next
/// prayer, with the last prayer and its mark on the rectangular face.
private struct NextPrayerComplicationView: View {
    @Environment(\.widgetFamily) private var family
    let entry: WatchPrayerEntry

    var body: some View {
        if let focus = entry.focus {
            let prayer = focus.prayer
            switch family {
            case .accessoryCircular:
                ZStack {
                    AccessoryWidgetBackground()
                    VStack(spacing: 0) {
                        if focus.isNow {
                            Text("Now")
                                .font(.system(size: 9, weight: .semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                        }
                        Text(prayer.displayName)
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .widgetAccentable()
                        Text(prayer.time, style: .time)
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                    }
                    .padding(4)
                }
            case .accessoryCorner:
                ComplicationSeal()
                    .padding(4)
                    .widgetLabel {
                        if focus.isNow {
                            Text("Now: \(prayer.displayName)")
                        } else {
                            Text("\(prayer.displayName) \(prayer.time, style: .time)")
                        }
                    }
            case .accessoryInline:
                Label {
                    if focus.isNow {
                        Text("Now: \(prayer.displayName)")
                    } else {
                        Text("\(prayer.displayName) \(prayer.time, style: .time)")
                    }
                } icon: {
                    Image(systemName: "moon.stars.fill")
                }
            default:
                HStack(spacing: 6) {
                    ComplicationSeal()
                        .frame(width: 30, height: 30)
                    ViewThatFits(in: .vertical) {
                        rectangularLines(focus, hijri: true)
                        rectangularLines(focus, hijri: false)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            EmptyComplicationView()
        }
    }

    private func rectangularLines(_ focus: PrayerFocus, hijri: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if focus.isNow {
                Text("Now: \(focus.prayer.displayName)")
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .widgetAccentable()
                if let end = focus.windowEnd {
                    Text("Ends \(end, style: .time)")
                        .font(.body.monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            } else {
                Text(focus.prayer.displayName)
                    .font(.headline)
                    .widgetAccentable()
                Text(focus.prayer.time, style: .time)
                    .font(.body.monospacedDigit())
                if let last = focus.last, let snapshot = entry.snapshot {
                    ComplicationLastPrayer(last: last, mark: snapshot.mark(of: last))
                        .font(.caption2)
                }
            }
            if hijri, let snapshot = entry.snapshot {
                Text(verbatim: snapshot.hijriText(on: entry.date))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

// MARK: - Prayer Countdown

struct PrayerCountdownComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "DarulIrfan.PrayerCountdown", provider: WatchPrayerProvider()) { entry in
            PrayerCountdownComplicationView(entry: entry)
                .complicationPlace(entry.snapshot)
        }
        .configurationDisplayName("Prayer Countdown")
        .description("The time left until the next prayer.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular, .accessoryInline])
    }
}

/// The time left: until the next prayer, or, while a prayer is Now, until
/// its window ends (the ring and bar emptying as it runs out).
private struct PrayerCountdownComplicationView: View {
    @Environment(\.widgetFamily) private var family
    let entry: WatchPrayerEntry

    var body: some View {
        if let snapshot = entry.snapshot, let focus = entry.focus {
            let interval = snapshot.countdownInterval(for: focus, at: entry.date)
            switch family {
            case .accessoryCircular:
                ProgressView(timerInterval: interval, countsDown: true) {
                    title(focus)
                } currentValueLabel: {
                    Text(timerInterval: interval, countsDown: true)
                        .monospacedDigit()
                }
                .progressViewStyle(.circular)
                .widgetAccentable()
            case .accessoryCorner:
                Text(timerInterval: interval, countsDown: true)
                    .monospacedDigit()
                    .widgetCurvesContent()
                    .widgetLabel {
                        ProgressView(timerInterval: interval, countsDown: true) {
                            title(focus)
                        } currentValueLabel: {
                            EmptyView()
                        }
                    }
            case .accessoryInline:
                if focus.isNow {
                    Text("Now: \(focus.prayer.displayName) \(Text(timerInterval: interval, countsDown: true))")
                } else {
                    Text("\(focus.prayer.displayName) \(Text(timerInterval: interval, countsDown: true))")
                }
            default:
                ViewThatFits(in: .vertical) {
                    rectangular(snapshot: snapshot, focus: focus, interval: interval, extra: true)
                    rectangular(snapshot: snapshot, focus: focus, interval: interval, extra: false)
                }
            }
        } else {
            EmptyComplicationView()
        }
    }

    @ViewBuilder
    private func title(_ focus: PrayerFocus) -> some View {
        if focus.isNow {
            Text("Now: \(focus.prayer.displayName)")
        } else {
            Text(focus.prayer.displayName)
        }
    }

    /// The prayer, the time left and its bar; under them, where it fits,
    /// when the window ends (Now) or the last prayer with its mark (Next).
    private func rectangular(
        snapshot: PrayerWidgetSnapshot,
        focus: PrayerFocus,
        interval: ClosedRange<Date>,
        extra: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                if focus.isNow {
                    Text("Now: \(focus.prayer.displayName)")
                        .font(.headline)
                        .widgetAccentable()
                } else {
                    Text(focus.prayer.displayName)
                        .font(.headline)
                        .widgetAccentable()
                    Text(focus.prayer.time, style: .time)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            Text(timerInterval: interval, countsDown: true)
                .font(.title3.monospacedDigit())
            ProgressView(timerInterval: interval, countsDown: true) {
                EmptyView()
            } currentValueLabel: {
                EmptyView()
            }
            .widgetAccentable()
            if extra {
                if focus.isNow, let end = focus.windowEnd {
                    Text("Ends \(end, style: .time)")
                        .font(.caption2)
                        .lineLimit(1)
                } else if let last = focus.last {
                    ComplicationLastPrayer(last: last, mark: snapshot.mark(of: last))
                        .font(.caption2)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Seal

struct SealComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "DarulIrfan.Seal", provider: WatchPrayerProvider()) { entry in
            SealComplicationView(entry: entry)
                .complicationPlace(entry.snapshot)
        }
        .configurationDisplayName("Silsila Seal")
        .description("The Silsila's seal on your watch face. Tap it to open Darul Irfan.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular, .accessoryInline])
    }
}

private struct SealComplicationView: View {
    @Environment(\.widgetFamily) private var family
    let entry: WatchPrayerEntry

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                ComplicationSeal()
                    .padding(3)
            }
        case .accessoryCorner:
            ComplicationSeal()
                .padding(4)
                .widgetLabel {
                    if let snapshot = entry.snapshot {
                        Text(verbatim: snapshot.hijriText(on: entry.date))
                    } else {
                        Text("Darul Irfan")
                    }
                }
        case .accessoryInline:
            Label {
                if let snapshot = entry.snapshot {
                    Text(verbatim: snapshot.hijriText(on: entry.date))
                } else {
                    Text("Darul Irfan")
                }
            } icon: {
                Image(systemName: "moon.stars.fill")
            }
        default:
            HStack(spacing: 8) {
                ComplicationSeal()
                    .frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Darul Irfan")
                        .font(.headline)
                        .widgetAccentable()
                    if let snapshot = entry.snapshot {
                        Text(verbatim: snapshot.hijriText(on: entry.date))
                            .font(.caption2)
                            .lineLimit(2)
                            .minimumScaleFactor(0.7)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Before the iPhone has sent prayer times: the seal, and where to set up.
struct EmptyComplicationView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryInline:
            Text("Open Darul Irfan on iPhone")
        case .accessoryRectangular:
            HStack(spacing: 6) {
                ComplicationSeal()
                    .frame(width: 30, height: 30)
                Text("Open Darul Irfan on iPhone")
                    .font(.caption)
            }
        default:
            ComplicationSeal()
                .padding(4)
        }
    }
}

// MARK: - Next Zikr

struct NextZikrComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "DarulIrfan.NextZikr", provider: WatchPrayerProvider()) { entry in
            ZikrComplicationView(entry: entry)
                .complicationPlace(entry.snapshot)
                // A tap opens the Zikr's own page in the Watch app.
                .widgetURL(WatchDestination.stage.link)
        }
        .configurationDisplayName("Next Zikr")
        .description("The current or next online zikr session.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular, .accessoryInline])
    }
}

private struct ZikrComplicationView: View {
    let entry: WatchPrayerEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        // By the Watch's Zikr rule (`WatchZikrState`): a session the iPhone
        // said has ended is over at once, and the next one is counted to.
        let state = entry.snapshot?.faceZikrState(at: entry.date) ?? .none(endedAt: nil)
        let zikr = state.session
        let active = state.isRunning
        let target = zikr.map { active ? $0.endsAt : $0.startsAt }
        switch family {
        case .accessoryCircular:
            VStack(spacing: 0) {
                Image(systemName: active ? "dot.radiowaves.left.and.right" : "heart.fill")
                    .widgetAccentable()
                if let target {
                    Text(timerInterval: entry.date...max(entry.date, target), countsDown: true)
                        .font(.caption2.monospacedDigit())
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.65)
                }
            }
        case .accessoryCorner:
            Image(systemName: active ? "dot.radiowaves.left.and.right" : "heart.fill")
                .font(.title3)
                .widgetAccentable()
                .widgetLabel {
                    if let target {
                        Text(timerInterval: entry.date...max(entry.date, target), countsDown: true)
                    } else {
                        Text("Sync zikr")
                    }
                }
        case .accessoryInline:
            if let target {
                Label {
                    if active {
                        Text("Zikr live · \(target, style: .timer)")
                    } else {
                        Text("Zikr · \(target, style: .timer)")
                    }
                } icon: {
                    Image(systemName: active ? "dot.radiowaves.left.and.right" : "heart.fill")
                }
            } else {
                Label("Sync zikr", systemImage: "heart")
            }
        default:
            VStack(alignment: .leading, spacing: 2) {
                Label(active ? LocalizedStringKey("Zikr live") : LocalizedStringKey("Next zikr"), systemImage: active ? "dot.radiowaves.left.and.right" : "heart.fill")
                    .font(.headline)
                    .widgetAccentable()
                if let zikr, let target {
                    Text(zikr.title).font(.caption).lineLimit(1)
                    Text(timerInterval: entry.date...max(entry.date, target), countsDown: true)
                        .font(.caption.monospacedDigit())
                } else {
                    Text("Open Zikr on iPhone").font(.caption)
                }
            }
        }
    }
}
