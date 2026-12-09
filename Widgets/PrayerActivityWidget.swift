import ActivityKit
import SwiftUI
import WidgetKit

struct PrayerActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PrayerActivityAttributes.self) { context in
            let face = PrayerActivityFace(state: context.state, isStale: context.isStale)
            HStack(spacing: 14) {
                ZStack {
                    Circle().fill(WidgetPalette.emerald.opacity(0.10))
                    Circle().stroke(WidgetPalette.gold.opacity(0.55), lineWidth: 1)
                    // The seal at about the size it is drawn: in place of the
                    // full-size seal the Lock Screen showed a grey square.
                    Image("ActivityEmblem")
                        .resizable()
                        .scaledToFit()
                        .padding(3)
                }
                .frame(width: 52, height: 52)

                VStack(alignment: .leading, spacing: 2) {
                    switch face.kind {
                    case .now:
                        Text("Now")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(WidgetPalette.gold)
                    case .next:
                        Text("Next Prayer")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    case .reached:
                        Text("Prayer time reached")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text(face.prayerName)
                        .font(.headline)
                        .foregroundStyle(WidgetPalette.emerald)
                    if face.kind == .reached {
                        Text("Open Darul Irfan to continue")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(WidgetPalette.gold)
                    } else {
                        PrayerActivityCountdown(target: face.countdownTarget)
                            .font(.title3.weight(.semibold).monospacedDigit())
                    }
                    if face.kind == .now {
                        Text("Ends \(face.countdownTarget, style: .time)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if let lastName = face.lastName, let lastTime = face.lastTime {
                        PrayerActivityLastLine(name: lastName, time: lastTime, mark: face.lastMark)
                            .font(.caption)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 3) {
                    Text(face.prayerTime, style: .time)
                        .font(.headline.monospacedDigit())
                    Text(context.attributes.placeName)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding()
            // Times on the place's clock, in the app's language, as the app
            // shows them.
            .environment(\.timeZone, context.attributes.timeZone)
            .activityLanguage(context.attributes)
            .activityBackgroundTint(WidgetPalette.cream)
            .activitySystemActionForegroundColor(WidgetPalette.emerald)
            .widgetURL(URL(string: "darulirfan://today"))
        } dynamicIsland: { context in
            let face = PrayerActivityFace(state: context.state, isStale: context.isStale)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label {
                        if face.kind == .now {
                            Text("Now: \(face.prayerName)")
                        } else {
                            Text(face.prayerName)
                        }
                    } icon: {
                        Image(systemName: "moon.stars.fill")
                    }
                    .foregroundStyle(WidgetPalette.gold)
                    .activityLanguage(context.attributes)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if face.kind == .reached {
                        Image(systemName: "arrow.clockwise")
                    } else {
                        PrayerActivityCountdown(target: face.countdownTarget)
                            .monospacedDigit()
                            .activityLanguage(context.attributes)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        switch face.kind {
                        case .reached:
                            Text("Open Darul Irfan to continue")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        case .now:
                            Text("Ends \(face.countdownTarget, style: .time)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        case .next:
                            if let lastName = face.lastName, let lastTime = face.lastTime {
                                PrayerActivityLastLine(name: lastName, time: lastTime, mark: face.lastMark, labelled: false)
                                    .font(.caption)
                            } else {
                                Text(context.attributes.placeName)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if let then = face.then {
                            // On the place's clock, in the app's language.
                            Text("Then \(then.name) at \(then.time, style: .time)")
                                .font(.caption)
                        }
                    }
                    .environment(\.timeZone, context.attributes.timeZone)
                    .activityLanguage(context.attributes)
                }
            } compactLeading: {
                Image(systemName: "moon.stars.fill")
            } compactTrailing: {
                if face.kind == .reached {
                    Image(systemName: "arrow.clockwise")
                } else {
                    PrayerActivityCountdown(target: face.countdownTarget)
                        .monospacedDigit()
                        .activityLanguage(context.attributes)
                }
            } minimal: {
                Image(systemName: "moon.stars.fill")
            }
            .widgetURL(URL(string: "darulirfan://today"))
            .keylineTint(WidgetPalette.gold)
        }
    }
}

/// What the activity shows, by the prayer cards' rule (`PrayerFocusRule`).
/// The app writes the state; when it goes stale (at the half point of the
/// window of the prayer whose time it is, or at the next prayer's time) the
/// activity shows what follows by itself until the app updates it.
struct PrayerActivityFace {
    enum Kind {
        /// The prayer whose time it is, and the time left in its window.
        case now
        /// The next prayer and its countdown, with the last prayer.
        case next
        /// The next prayer's time has come and the app has not run since.
        case reached
    }

    var kind: Kind
    var prayerName: String
    /// Now: the prayer's start. Next and reached: the prayer's time.
    var prayerTime: Date
    /// What the countdown runs to: the window's end (now) or the prayer (next).
    var countdownTarget: Date
    var lastName: String?
    var lastTime: Date?
    var lastMark: WidgetPrayerMark?
    /// The prayer after the one shown, for "Then … at …".
    var then: (name: String, time: Date)?

    init(state: PrayerActivityAttributes.ContentState, isStale: Bool) {
        if !isStale, let name = state.currentPrayerName, let start = state.currentPrayerTime,
           let end = state.currentPrayerEnds {
            kind = .now
            prayerName = name
            prayerTime = start
            countdownTarget = end
            then = (state.prayerName, state.prayerTime)
            return
        }
        // Stale with a prayer whose time it was: past its half point, so the
        // next prayer, with that one as the last. Stale without one: the
        // next prayer's time has come.
        kind = isStale && state.currentPrayerName == nil ? .reached : .next
        prayerName = state.prayerName
        prayerTime = state.prayerTime
        countdownTarget = state.prayerTime
        if let name = state.followingPrayerName, let time = state.followingPrayerTime {
            then = (name, time)
        }
        if kind == .next {
            lastName = state.lastPrayerName
            lastTime = state.lastPrayerTime
            lastMark = state.lastPrayerMark.flatMap(WidgetPrayerMark.init(rawValue:))
        }
    }
}

/// The last prayer before the next one, as Today's card shows it: the mark's
/// symbol, "Last prayer", the prayer and its time, and the mark's word.
private struct PrayerActivityLastLine: View {
    let name: String
    let time: Date
    let mark: WidgetPrayerMark?
    var labelled = true

    var body: some View {
        HStack(spacing: 4) {
            if let mark {
                Image(systemName: mark.symbolName ?? "circle")
                    .imageScale(.small)
                    .foregroundStyle(mark.isMarked ? WidgetPalette.emerald : WidgetPalette.gold)
                    .accessibilityHidden(true)
            }
            if labelled {
                Text("Last prayer")
                    .foregroundStyle(.secondary)
            }
            Text(verbatim: name)
                .fontWeight(.semibold)
            Text(time, style: .time)
                .monospacedDigit()
            if let mark {
                Text(verbatim: "·")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(LocalizedStringKey(mark.word))
                    .foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .accessibilityElement(children: .combine)
    }
}

private extension View {
    /// The app's language, with Western digits, and its direction, as the
    /// widgets have them (`widgetPlace`); the phone's for an activity an
    /// earlier build started.
    func activityLanguage(_ attributes: PrayerActivityAttributes) -> some View {
        self
            .transformEnvironment(\.locale) { locale in
                if let chosen = attributes.displayLocale { locale = chosen }
            }
            .transformEnvironment(\.layoutDirection) { direction in
                if let rtl = attributes.readsRightToLeft { direction = rtl ? .rightToLeft : .leftToRight }
            }
    }
}

private struct PrayerActivityCountdown: View {
    let target: Date

    var body: some View {
        // Clamp at zero after the boundary. A Date-style timer would begin
        // counting upward if iOS cannot refresh the Live Activity immediately.
        Text(timerInterval: min(Date(), target)...target, countsDown: true)
    }
}
