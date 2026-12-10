import SwiftUI

// The strip of days at the top of My Day (owner, 8 December 2026: "an option
// to modify all Self accountability and other trackers for past 90 days
// manually"): today and the 89 days before it, today at the end. Each day
// shows its weekday, its date and a small gold ring for how much of it is
// marked; Jumu'ah carries a gold dot. The chosen day sits on an emerald pill
// that springs from day to day (under Reduce Motion it fades from one to the
// other), and everything under the strip shows and changes that day. Over
// the strip, the chosen day's month and, on any other day, the way back to
// today.

struct MyDayStripHeader: View {
    let selected: Date
    let isToday: Bool
    let onToday: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: DISpacing.sm) {
            Text(selected, format: .dateTime.month(.wide).year())
                .diInterfaceFont(.headline, weight: .heavy)
                .foregroundStyle(DIColor.textPrimary)
                .contentTransition(.opacity)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: DISpacing.sm)
            if !isToday {
                Button {
                    DIHaptics.soft()
                    onToday()
                } label: {
                    TodayPill(titleKey: "Today", systemImage: "arrow.uturn.forward", kind: .gold)
                }
                .buttonStyle(DIPressableStyle())
                .transition(reduceMotion ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
                .accessibilityLabel(Text("Back to today"))
                .accessibilityIdentifier("my-day-strip-today")
            }
        }
        .frame(minHeight: 44)
        .animation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.8), value: isToday)
    }
}

struct MyDayDayStrip: View {
    /// The oldest first, today last.
    let days: [Date]
    let selected: Date
    let today: Date
    let calendar: Calendar
    /// How much of a day is marked: done and the whole.
    let counts: (Date) -> (done: Int, total: Int)
    /// The strip runs to the screen's edges; at rest its first and last days
    /// keep this far in, in line with the page.
    var inset: CGFloat = DISpacing.md
    let onSelect: (Date) -> Void

    @Namespace private var pill
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(days, id: \.self) { day in
                        chip(day)
                            .id(key(day))
                    }
                }
                // In line with the page at either end; and room for the
                // chosen day's shadow, which the strip would otherwise cut
                // (the page does not keep that room).
                .padding(.horizontal, inset)
                .padding(.vertical, 12)
            }
            .padding(.vertical, -10)
            .onAppear {
                proxy.scrollTo(key(selected), anchor: .center)
                // Once more after the first layout, so the strip opens on
                // the chosen day (today) and not on its oldest.
                Task { @MainActor in
                    proxy.scrollTo(key(selected), anchor: .center)
                }
            }
            .onChange(of: key(selected)) { _, newKey in
                if reduceMotion {
                    proxy.scrollTo(newKey, anchor: .center)
                } else {
                    withAnimation(.spring(response: 0.5, dampingFraction: 0.88)) {
                        proxy.scrollTo(newKey, anchor: .center)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("my-day-strip")
    }

    private func key(_ day: Date) -> String {
        DayKey.make(from: day, timeZone: calendar.timeZone)
    }

    private func chip(_ day: Date) -> some View {
        let isSelected = calendar.isDate(day, inSameDayAs: selected)
        let isToday = calendar.isDate(day, inSameDayAs: today)
        let jumuah = MyDayCalendar.isJumuah(day, calendar: calendar)
        let count = counts(day)
        let share = count.total > 0 ? min(1, Double(count.done) / Double(count.total)) : 0
        let back = calendar.dateComponents([.day], from: calendar.startOfDay(for: day), to: calendar.startOfDay(for: today)).day ?? 0
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return Button {
            DIHaptics.soft()
            onSelect(day)
        } label: {
            VStack(spacing: 5) {
                Group {
                    if isToday {
                        Text("Today")
                    } else {
                        Text(day, format: .dateTime.weekday(.abbreviated))
                    }
                }
                .diInterfaceFont(.caption2, weight: .bold, wholeInkEvenWhenShrinking: true)
                .foregroundStyle(weekdayInk(selected: isSelected, jumuah: jumuah))
                .lineLimit(1)
                .minimumScaleFactor(0.55)
                ZStack {
                    Circle()
                        .stroke(isSelected ? Color.white.opacity(0.28) : TodayPalette.track, lineWidth: 3)
                    Circle()
                        .trim(from: 0, to: share)
                        .stroke(
                            isSelected ? AnyShapeStyle(TodayGradients.brightGold) : AnyShapeStyle(TodayGradients.gold),
                            style: StrokeStyle(lineWidth: 3, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .animation(reduceMotion ? nil : .spring(response: 0.6, dampingFraction: 0.8), value: share)
                    Text(day, format: .dateTime.day())
                        .font(.system(size: 14, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(isSelected ? Color.white : DIColor.textPrimary)
                }
                .frame(width: 34, height: 34)
                Circle()
                    .fill(jumuah ? (isSelected ? Color(hex: 0xFFE9A8) : TodayPalette.accent) : Color.clear)
                    .frame(width: 5, height: 5)
            }
            .frame(width: 48, height: 76)
            .background {
                if isSelected {
                    shape
                        .fill(TodayGradients.emerald)
                        .matchedGeometryEffect(id: MyDayPillID.strip(dayKey: key(day), reduceMotion: reduceMotion), in: pill)
                        .shadow(color: Color(hex: 0x0B7250).opacity(0.35), radius: 8, y: 4)
                } else if isToday {
                    shape.strokeBorder(TodayPalette.accent, lineWidth: 1.5)
                } else {
                    shape.fill(TodayPalette.chipFill)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(DIPressableStyle())
        .accessibilityLabel(Text(day, format: .dateTime.weekday(.wide).day().month(.wide)))
        .accessibilityValue(Text("\(count.done) of \(count.total)"))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("my-day-strip-day-\(back)")
    }

    private func weekdayInk(selected: Bool, jumuah: Bool) -> Color {
        if selected { return Color.white.opacity(0.92) }
        return jumuah ? TodayPalette.goldText : DIColor.textMuted
    }
}
