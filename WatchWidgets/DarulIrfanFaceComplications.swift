import SwiftUI
import WidgetKit
import AppIntents
import RelevanceKit

// The complications that make one of Apple's faces Darul Irfan's own.
//
// An app cannot ship a watch face or put one into Apple's Face Gallery; what
// it can do is fill the places of Apple's faces. These three are made for
// the set-ups the iPhone app lists (Settings, Widgets, Apple Watch faces):
// "Prayer and Zikr" with the seal at its centre for the large place of
// Modular Ultra and the line of a Photos face, "Hijri Date" and "Today's
// Prayers" for the small places beside it. A complication cannot run an
// animation: the seal moves in the Watch app's own dial only.
//
// "Zikr Time" is not placed by anyone: on watchOS 26 and later the Smart
// Stack brings it up by itself around each Zikr.

// MARK: - Prayer and Zikr

struct PrayerAndZikrComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "DarulIrfan.PrayerAndZikr", provider: WatchPrayerProvider()) { entry in
            PrayerAndZikrComplicationView(entry: entry)
                .complicationPlace(entry.snapshot)
        }
        .configurationDisplayName("Prayer and Zikr")
        .description("The seal between the prayer and the next Zikr.")
        .supportedFamilies([.accessoryRectangular, .accessoryInline, .accessoryCircular, .accessoryCorner])
    }
}

/// The prayer the cards show on one side, the Zikr on the other, the seal
/// between them where there is room for it.
private struct PrayerAndZikrComplicationView: View {
    @Environment(\.widgetFamily) private var family
    let entry: WatchPrayerEntry

    var body: some View {
        if let snapshot = entry.snapshot, let focus = entry.focus {
            let zikr = snapshot.faceZikrState(at: entry.date)
            switch family {
            case .accessoryCircular:
                ZStack {
                    AccessoryWidgetBackground()
                    VStack(spacing: 0) {
                        Text(verbatim: focus.prayer.displayName)
                            .font(.system(size: 9, weight: .semibold))
                            .widgetAccentable()
                        prayerValue(snapshot: snapshot, focus: focus)
                            .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                        HStack(spacing: 1) {
                            Image(systemName: zikr.isRunning ? "dot.radiowaves.left.and.right" : "heart.fill")
                                .font(.system(size: 6))
                                .accessibilityHidden(true)
                            zikrValue(snapshot: snapshot, zikr: zikr)
                                .font(.system(size: 9, weight: .medium, design: .rounded).monospacedDigit())
                        }
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .padding(4)
                }
            case .accessoryCorner:
                prayerValue(snapshot: snapshot, focus: focus)
                    .font(.system(.title3, design: .rounded).weight(.semibold).monospacedDigit())
                    .widgetCurvesContent()
                    .widgetLabel {
                        Text("\(focus.prayer.displayName) · \(Text("Zikr")) \(zikrValue(snapshot: snapshot, zikr: zikr))")
                    }
            case .accessoryInline:
                Text("\(prayerLine(snapshot: snapshot, focus: focus)) · \(Text("Zikr")) \(zikrValue(snapshot: snapshot, zikr: zikr))")
            default:
                HStack(spacing: 4) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(verbatim: focus.prayer.displayName)
                            .font(.caption.weight(.semibold))
                            .widgetAccentable()
                        prayerValue(snapshot: snapshot, focus: focus)
                            .font(.system(.title3, design: .rounded).weight(.semibold).monospacedDigit())
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    ComplicationSeal()
                        .frame(maxHeight: .infinity)
                    VStack(alignment: .trailing, spacing: 0) {
                        Text("Zikr")
                            .font(.caption.weight(.semibold))
                            .widgetAccentable()
                        zikrValue(snapshot: snapshot, zikr: zikr)
                            .font(.system(.title3, design: .rounded).weight(.semibold).monospacedDigit())
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .accessibilityElement(children: .combine)
            }
        } else {
            EmptyComplicationView()
        }
    }

    /// The prayer in one line: "Now: Asr", or "Asr 3:45".
    private func prayerLine(snapshot: PrayerWidgetSnapshot, focus: PrayerFocus) -> Text {
        if focus.isNow { return Text("Now: \(focus.prayer.displayName)") }
        return Text("\(focus.prayer.displayName) \(Text(verbatim: snapshot.shortTime(focus.prayer.time)))")
    }

    /// "Now" while it is the prayer's time, else its time.
    private func prayerValue(snapshot: PrayerWidgetSnapshot, focus: PrayerFocus) -> Text {
        focus.isNow ? Text("Now") : Text(verbatim: snapshot.shortTime(focus.prayer.time))
    }

    /// "Live" on the iPhone's word, "Now" by the schedule alone, else the
    /// time the next session begins.
    private func zikrValue(snapshot: PrayerWidgetSnapshot, zikr: WatchZikrState) -> Text {
        switch zikr {
        case .live: return Text("Live")
        case .scheduledNow: return Text("Now")
        case .next(let session, _): return Text(verbatim: snapshot.shortTime(session.startsAt))
        case .none: return Text(verbatim: "–")
        }
    }
}

// MARK: - Hijri Date

struct HijriDateComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "DarulIrfan.HijriDate", provider: WatchPrayerProvider()) { entry in
            HijriDateComplicationView(entry: entry)
                .complicationPlace(entry.snapshot)
        }
        .configurationDisplayName("Hijri Date")
        .description("The Hijri date, as the app counts it.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular, .accessoryInline])
    }
}

private struct HijriDateComplicationView: View {
    @Environment(\.widgetFamily) private var family
    let entry: WatchPrayerEntry

    var body: some View {
        if let snapshot = entry.snapshot {
            let text = snapshot.hijriText(on: entry.date)
            let parts = WatchHijriParts.split(text)
            switch family {
            case .accessoryCircular:
                ZStack {
                    AccessoryWidgetBackground()
                    if let parts {
                        VStack(spacing: -1) {
                            Text(verbatim: parts.day)
                                .font(.system(size: 19, weight: .bold, design: .rounded).monospacedDigit())
                                .widgetAccentable()
                            Text(verbatim: parts.month)
                                .font(.system(size: 8, weight: .medium))
                        }
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .padding(4)
                    } else {
                        Text(verbatim: text)
                            .font(.system(size: 10, weight: .medium))
                            .multilineTextAlignment(.center)
                            .minimumScaleFactor(0.5)
                            .padding(4)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: text))
            case .accessoryCorner:
                if let parts {
                    Text(verbatim: parts.day)
                        .font(.system(.title2, design: .rounded).weight(.bold).monospacedDigit())
                        .widgetAccentable()
                        .widgetLabel { Text(verbatim: parts.month) }
                } else {
                    ComplicationSeal()
                        .padding(4)
                        .widgetLabel { Text(verbatim: text) }
                }
            case .accessoryInline:
                Label {
                    Text(verbatim: text)
                } icon: {
                    Image(systemName: "moon.stars.fill")
                }
            default:
                HStack(spacing: 6) {
                    ComplicationSeal()
                        .frame(width: 32, height: 32)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(verbatim: text)
                            .font(.headline)
                            .widgetAccentable()
                            .lineLimit(2)
                            .minimumScaleFactor(0.7)
                        Text(verbatim: snapshot.shortDate(entry.date))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        } else {
            EmptyComplicationView()
        }
    }
}

// MARK: - Today's Prayers

struct TodaysPrayersComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "DarulIrfan.TodaysPrayers", provider: WatchPrayerProvider()) { entry in
            TodaysPrayersComplicationView(entry: entry)
                .complicationPlace(entry.snapshot)
        }
        .configurationDisplayName("Today's Prayers")
        .description("The day's five prayers and the ones you have marked.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular, .accessoryInline])
    }
}

/// The day's five prayers as a ring, and as a row of five where there is
/// room. The marks are the ones the iPhone last sent: the Watch keeps none
/// of its own.
private struct TodaysPrayersComplicationView: View {
    @Environment(\.widgetFamily) private var family
    let entry: WatchPrayerEntry

    var body: some View {
        if let snapshot = entry.snapshot {
            let day = snapshot.prayersOfDay(on: entry.date)
            let goal = max(day.count, 5)
            let marked = min(snapshot.prayersMarked(on: entry.date), goal)
            switch family {
            case .accessoryCircular:
                Gauge(value: Double(marked), in: 0...Double(goal)) {
                    Image(systemName: "checkmark")
                } currentValueLabel: {
                    Text(verbatim: "\(marked)/\(goal)")
                        .font(.system(.body, design: .rounded).monospacedDigit())
                }
                .gaugeStyle(.accessoryCircularCapacity)
                .widgetAccentable()
                .accessibilityLabel(Text("Prayers today"))
                .accessibilityValue(Text("\(marked) of \(goal)"))
            case .accessoryCorner:
                Text(verbatim: "\(marked)/\(goal)")
                    .font(.system(.title3, design: .rounded).weight(.semibold).monospacedDigit())
                    .widgetCurvesContent()
                    .widgetLabel {
                        ProgressView(value: Double(marked), total: Double(goal)) {
                            Text("Prayers today")
                        }
                    }
            case .accessoryInline:
                Label {
                    Text("Prayers today \(Text(verbatim: "\(marked)/\(goal)"))")
                } icon: {
                    Image(systemName: "checkmark.circle")
                }
            default:
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text("Prayers today")
                            .font(.headline)
                            .widgetAccentable()
                        Spacer(minLength: 2)
                        Text(verbatim: "\(marked)/\(goal)")
                            .font(.system(.headline, design: .rounded).monospacedDigit())
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    HStack(spacing: 5) {
                        ForEach(Array(day.enumerated()), id: \.offset) { _, prayer in
                            mark(prayer)
                        }
                    }
                    if let focus = entry.focus {
                        if focus.isNow {
                            Text("Now: \(focus.prayer.displayName)")
                                .font(.caption)
                                .lineLimit(1)
                        } else {
                            Text("\(focus.prayer.displayName) \(focus.prayer.time, style: .time)")
                                .font(.caption.monospacedDigit())
                                .lineLimit(1)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text("Prayers today"))
                .accessibilityValue(Text("\(marked) of \(goal)"))
            }
        } else {
            EmptyComplicationView()
        }
    }

    /// One prayer of the row: its mark's symbol in a filled circle once it
    /// is marked, an open circle until then, fainter before its time.
    private func mark(_ prayer: WatchPrayerOfDay) -> some View {
        ZStack {
            if prayer.isMarked {
                Circle()
                    .fill(.primary.opacity(0.9))
                    .widgetAccentable()
                Image(systemName: prayer.mark?.symbolName ?? "checkmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.black)
            } else {
                Circle()
                    .stroke(.primary.opacity(prayer.hasBegun ? 0.7 : 0.35), lineWidth: 1.5)
            }
        }
        .frame(width: 17, height: 17)
        .accessibilityHidden(true)
    }
}

// MARK: - Zikr Time (the Smart Stack brings it up by itself)

/// The card needs no choice from anyone: its one configuration is "the
/// Zikr".
@available(watchOS 26.0, *)
struct ZikrTimeIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Zikr"

    init() {}
}

@available(watchOS 26.0, *)
struct ZikrTimeEntry: RelevanceEntry {
    var date: Date
    var snapshot: PrayerWidgetSnapshot?
}

/// Says when the card matters: each Zikr session the iPhone last sent, from
/// half an hour before it to its end (`WatchRelevanceRule.zikrSpans`).
@available(watchOS 26.0, *)
struct ZikrTimeProvider: RelevanceEntriesProvider {
    func relevance() async -> WidgetRelevance<ZikrTimeIntent> {
        guard let snapshot = PrayerWidgetSnapshot.load() else { return WidgetRelevance([]) }
        let spans = WatchRelevanceRule.zikrSpans(for: snapshot, from: Date())
        return WidgetRelevance(spans.map { span in
            WidgetRelevanceAttribute(
                configuration: ZikrTimeIntent(),
                context: .date(interval: span, kind: .scheduled)
            )
        })
    }

    func entry(configuration: ZikrTimeIntent, context: Context) async throws -> ZikrTimeEntry {
        ZikrTimeEntry(date: Date(), snapshot: PrayerWidgetSnapshot.load())
    }

    func placeholder(context: Context) -> ZikrTimeEntry {
        ZikrTimeEntry(date: Date(), snapshot: nil)
    }
}

@available(watchOS 26.0, *)
struct ZikrTimeWidget: Widget {
    var body: some WidgetConfiguration {
        RelevanceConfiguration(kind: "DarulIrfan.ZikrTime", provider: ZikrTimeProvider()) { entry in
            ZikrTimeCard(date: entry.date, snapshot: entry.snapshot)
                .complicationPlace(entry.snapshot)
                .widgetURL(WatchDestination.stage.link)
        }
        .configurationDisplayName("Zikr Time")
        .description("Comes up in the Smart Stack by itself around each Zikr.")
    }
}

/// The Zikr in the Smart Stack: the seal, the session and the time to it,
/// or to its end while it is on.
struct ZikrTimeCard: View {
    let date: Date
    let snapshot: PrayerWidgetSnapshot?

    var body: some View {
        if let snapshot {
            let state = snapshot.faceZikrState(at: date)
            HStack(spacing: 8) {
                ComplicationSeal()
                    .frame(width: 38, height: 38)
                VStack(alignment: .leading, spacing: 1) {
                    title(state)
                        .font(.headline)
                        .widgetAccentable()
                    if let session = state.session {
                        Text(verbatim: session.title)
                            .font(.caption)
                        let target = state.isRunning ? session.endsAt : session.startsAt
                        Text(timerInterval: date...max(date, target), countsDown: true)
                            .font(.caption.monospacedDigit())
                    } else {
                        Text("Open Zikr on iPhone")
                            .font(.caption)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        } else {
            HStack(spacing: 8) {
                ComplicationSeal()
                    .frame(width: 38, height: 38)
                Text("Open Darul Irfan on iPhone")
                    .font(.caption)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func title(_ state: WatchZikrState) -> Text {
        switch state {
        case .live: return Text("Live Zikr")
        case .scheduledNow: return Text("Zikr time")
        case .next, .none: return Text("Next zikr")
        }
    }
}
