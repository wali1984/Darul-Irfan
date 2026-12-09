import SwiftUI
import WidgetKit

// The prayer cards' rule (`PrayerFocusRule`, Core/Shared/PrayerFocus.swift)
// as the widgets draw it. While a prayer's time is on, not marked and in the
// first half of its window, a widget shows it as Now and counts down the time
// left in its window; otherwise it shows the next prayer, and the medium and
// large widgets and the rectangular Lock Screen widget add the last prayer
// with its mark. The marks are the ones the app last wrote into the snapshot
// (it writes them, and reloads every timeline, whenever a prayer is marked);
// a day it wrote none for goes by the time alone.

/// "Now" over the prayer whose time it is, "Next Prayer" over the next.
struct WidgetFocusHeading: View {
    let focus: PrayerFocus

    var body: some View {
        if focus.isNow {
            Text("Now")
        } else {
            Text("Next Prayer")
        }
    }
}

/// When the window of the prayer whose time it is ends: "Ends 3:45 PM".
struct WidgetFocusEnds: View {
    let end: Date

    var body: some View {
        Text("Ends \(end, style: .time)")
    }
}

/// The last prayer before the next one, as Today's card shows it: the mark's
/// symbol, the prayer and its time, and the mark's word ("Last prayer" first
/// where there is room). No mark when the app wrote none for its day.
struct WidgetLastPrayerLine: View {
    @Environment(\.colorScheme) private var colorScheme

    let last: WidgetPrayerTime
    let mark: WidgetPrayerMark?
    /// "Last prayer" before it when the line fits with it.
    var prefersLabel = true
    var showsTime = true

    var body: some View {
        Group {
            if prefersLabel {
                ViewThatFits(in: .horizontal) {
                    line(labelled: true)
                    line(labelled: false)
                }
            } else {
                line(labelled: false)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func line(labelled: Bool) -> some View {
        HStack(spacing: 4) {
            if let mark {
                Image(systemName: mark.symbolName ?? "circle")
                    .imageScale(.small)
                    .fontWeight(.bold)
                    .foregroundStyle(mark.isMarked
                        ? WidgetPalette.emeraldTone(for: colorScheme)
                        : WidgetPalette.goldTone(for: colorScheme))
                    .widgetAccentable()
                    .accessibilityHidden(true)
            }
            if labelled {
                Text("Last prayer")
                    .foregroundStyle(WidgetPalette.mutedTone(for: colorScheme))
            }
            Text(verbatim: last.displayName)
                .fontWeight(.semibold)
                .foregroundStyle(WidgetPalette.textTone(for: colorScheme))
            if showsTime {
                Text(last.time, style: .time)
                    .monospacedDigit()
                    .foregroundStyle(WidgetPalette.textTone(for: colorScheme))
            }
            if let mark {
                Text(verbatim: "·")
                    .foregroundStyle(WidgetPalette.mutedTone(for: colorScheme))
                    .accessibilityHidden(true)
                Text(LocalizedStringKey(mark.word))
                    .foregroundStyle(WidgetPalette.mutedTone(for: colorScheme))
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }
}
