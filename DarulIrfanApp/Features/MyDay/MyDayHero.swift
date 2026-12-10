import SwiftUI

// The head of My Day (owner, 8 December 2026: "Dont like the My Day layout and
// how its designed. Please make it better"): the chosen day, Gregorian and
// Hijri, beside one ring of three bands, the day's practices, its prayers
// and its fast, with how much of the day is marked at its centre. A legend
// beside the ring names each band with its count; a tap on one brings its
// card up. Over the day, the name the person gave under More > Name, when
// they gave one (owner, 9 December 2026: "display it in Main card where the
// date and summary is").
//
// Its motion (owner's list of 9 December 2026, item 4: "My Day page over all
// is static and has no effects or animations"): each time the page comes on
// the screen the bands draw from nothing and the number at the centre counts
// up with them; they move with every mark; the card drifts and fades as the
// page scrolls past it; and when the day's last practice is marked, a soft
// light opens behind the ring once. Under Reduce Motion all of it stands
// still at its values.

/// The parts of My Day the head's legend leads to, in the page's order.
enum MyDayPart: String, Hashable {
    case practices
    case prayers
    case fasting
}

/// The three bands' colours, shared by the ring and its legend.
enum MyDayBand {
    /// Practices: the gold of the redesign.
    static let practices = LinearGradient(
        colors: [Color(hex: 0xFFF1C2), Color(hex: 0xE8BD5E)],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )
    /// Prayers: a light emerald that reads on the hero's deep emerald.
    static let prayers = LinearGradient(
        colors: [Color(hex: 0xC4F7E1), Color(hex: 0x62D9AA)],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )
    /// The fast: cream.
    static let fast = LinearGradient(
        colors: [Color.white, Color(hex: 0xFFE9C4)],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )

    static let practicesDot = Color(hex: 0xF1CB6E)
    static let prayersDot = Color(hex: 0x7FE3BA)
    static let fastDot = Color(hex: 0xFFF1D8)
}

struct MyDayHero: View {
    let day: Date
    /// The name given under More > Name (`PersonalProfile`), shown as typed
    /// over the weekday; nil when none was given.
    var name: String? = nil
    /// The Hijri date in the app's language, with the person's own
    /// adjustment; empty when there is none to show.
    let hijriText: String
    let practicesDone: Int
    let practicesTotal: Int
    let prayed: Int
    let fast: FastKind?
    /// Changed each time the page comes back on the screen: the ring is
    /// drawn afresh, its bands sweeping and its number counting up again.
    var replay = 0
    /// Whether the page is on the screen now.
    var isOnScreen = true
    /// Whether the page has read the day (its first load done): from then on
    /// the day's last practice marked lights the ring, and a file read late
    /// does not.
    var settled = true
    let onOpen: (MyDayPart) -> Void

    /// The day's last practice was marked and its light has not been seen.
    @State private var lightWaits = false
    /// The light behind the ring is showing.
    @State private var lit = false
    /// Once for the day shown: marking the last practice again, after taking
    /// a mark off, does not light it a second time.
    @State private var litOnce = false
    /// At least half of the card is on the screen.
    @State private var inView = true

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let paleGold = Color(hex: 0xFFE9A8)

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 30, style: .continuous)
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 18))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 14))
        layout {
            VStack(alignment: .leading, spacing: 16) {
                dateBlock
                legend
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ring
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        // The light behind the ring, inside the card and under all it holds.
        .backgroundPreferenceValue(MyDayRingBounds.self) { ringAnchor in
            GeometryReader { geometry in
                if lit, !reduceMotion, let ringAnchor {
                    let bounds = geometry[ringAnchor]
                    MyDayRingBloom()
                        .position(x: bounds.midX, y: bounds.midY)
                }
            }
            .clipShape(shape)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .background {
            ZStack {
                DIHeroBackground(cornerRadius: 30)
                // The redesign's octagram, turning slowly at the far corner.
                TodayTurningOctagram(size: 170, color: Color.white.opacity(0.12), lineWidth: 1.2, period: 120)
                    .offset(x: layoutDirection == .rightToLeft ? -52 : 52, y: -58)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .clipShape(shape)
            }
        }
        .background { inViewReader }
        .onPreferenceChange(MyDayHeroInView.self) { shown in
            Task { @MainActor in inView = shown }
        }
        .onChange(of: practicesDone) { before, now in
            practicesChanged(from: before, to: now)
        }
        // Back on the screen: after the bands have swept.
        .onChange(of: isOnScreen) { _, shown in
            if shown { lightIfWaiting(after: 1.0, onScreen: true, inView: inView) }
        }
        // Scrolled back to the card.
        .onChange(of: inView) { _, shown in
            if shown { lightIfWaiting(after: 0.3, onScreen: isOnScreen, inView: true) }
        }
    }

    // MARK: The light behind the ring

    /// Whether at least half of the card is on the screen. It heads the page,
    /// so it leaves by the top.
    private var inViewReader: some View {
        GeometryReader { geometry in
            Color.clear.preference(
                key: MyDayHeroInView.self,
                value: geometry.frame(in: .scrollView).maxY > geometry.size.height / 2
            )
        }
        .accessibilityHidden(true)
    }

    /// The day's last practice marked: its light waits for the card to be
    /// seen. A mark taken off first leaves nothing to light.
    private func practicesChanged(from before: Int, to now: Int) {
        guard now >= practicesTotal else {
            lightWaits = false
            return
        }
        guard !reduceMotion,
              MyDayBloomRule.lights(from: before, to: now, total: practicesTotal, settled: settled, alreadyLit: litOnce)
        else { return }
        lightWaits = true
        lightIfWaiting(after: 0.2, onScreen: isOnScreen, inView: inView)
    }

    /// Lights the ring once, when its light is waiting and the card is seen.
    private func lightIfWaiting(after wait: Double, onScreen: Bool, inView: Bool) {
        guard lightWaits, onScreen, inView, !reduceMotion else { return }
        lightWaits = false
        litOnce = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(wait))
            lit = true
            // Let go when it has faded: nothing keeps turning out of sight.
            try? await Task.sleep(for: .seconds(MyDayRingBloom.duration + 0.3))
            lit = false
        }
    }

    // MARK: The day

    private var dateBlock: some View {
        VStack(alignment: .leading, spacing: 3) {
            // The person's name, as typed, on one line: it runs the way its
            // own letters read, and is read with the date as one header.
            if let shownName {
                // A name with Arabic-script letters is words: drawn whole in
                // Urdu even while it shrinks. One of Latin letters, digits or
                // a sign alone is left to SwiftUI's drawing (WholeInkText.swift).
                Text(verbatim: shownName)
                    .diInterfaceFont(.headline, weight: .bold,
                                     wholeInkEvenWhenShrinking: ScriptDirection.hasArabicLetters(shownName))
                    .foregroundStyle(Self.paleGold)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .environment(\.layoutDirection, nameReadsRightToLeft(shownName) ? .rightToLeft : .leftToRight)
            }
            Text(day, format: .dateTime.weekday(.wide))
                .diInterfaceFont(.title, weight: .heavy, wholeInkEvenWhenShrinking: true)
                .foregroundStyle(Color.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(day, format: .dateTime.day().month(.wide).year())
                .diInterfaceFont(.subheadline, weight: .semibold)
                .foregroundStyle(Color.white.opacity(0.88))
            if !hijriText.isEmpty {
                Text(verbatim: hijriText)
                    .diInterfaceFont(.subheadline, weight: .bold)
                    .foregroundStyle(Self.paleGold)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("my-day-hero-date")
    }

    /// The name to show: nil when none was given or only spaces were.
    private var shownName: String? {
        name.flatMap(PersonalProfile.cleanName)
    }

    /// With no letters in the name, the app's own language decides.
    private func nameReadsRightToLeft(_ text: String) -> Bool {
        ScriptDirection.isRightToLeft(text, fallbackLanguage: locale.language.languageCode?.identifier)
    }

    // MARK: The legend

    private var legend: some View {
        VStack(alignment: .leading, spacing: 2) {
            legendRow(
                label: "Practices",
                detail: practicesTotal > 0 ? Text("\(practicesDone) of \(practicesTotal)") : Text("Not marked"),
                dot: MyDayBand.practicesDot,
                value: practicesDone,
                part: .practices,
                identifier: "my-day-ring-practices"
            )
            legendRow(
                label: "Prayers",
                detail: Text("\(prayed) of \(Prayer.obligatory.count)"),
                dot: MyDayBand.prayersDot,
                value: prayed,
                part: .prayers,
                identifier: "my-day-ring-prayers"
            )
            legendRow(
                label: "Fast",
                detail: fast.map { Text(LocalizedStringKey($0.title)) } ?? Text("Not recorded"),
                dot: MyDayBand.fastDot,
                value: fast == nil ? 0 : 1,
                part: .fasting,
                identifier: "my-day-ring-fast"
            )
        }
    }

    private func legendRow(
        label: LocalizedStringKey,
        detail: Text,
        dot: Color,
        value: Int,
        part: MyDayPart,
        identifier: String
    ) -> some View {
        Button {
            DIHaptics.soft()
            onOpen(part)
        } label: {
            HStack(spacing: 8) {
                Circle()
                    .fill(dot)
                    .frame(width: 9, height: 9)
                    .shadow(color: dot.opacity(0.6), radius: 3)
                    .accessibilityHidden(true)
                Text(label)
                    .diInterfaceFont(.footnote, weight: .bold, wholeInkEvenWhenShrinking: true)
                    .foregroundStyle(Color.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 6)
                // Words in every state, any count inside them (in Urdu the
                // count reads with words around it): drawn whole even while
                // it shrinks.
                MyDayRollingText(text: detail, value: value)
                    .diInterfaceFont(.footnote, weight: .semibold, wholeInkEvenWhenShrinking: true)
                    .foregroundStyle(Self.paleGold)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(minHeight: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(DIPressableStyle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(label))
        .accessibilityValue(detail)
        .accessibilityIdentifier(identifier)
    }

    // MARK: The ring

    private var ring: some View {
        let practiceShare = practicesTotal > 0 ? Double(practicesDone) / Double(practicesTotal) : 0
        let done = MyDayProgress.done(prayed: prayed, practicesDone: practicesDone)
        let total = MyDayProgress.total(practices: practicesTotal)
        return MyDayTripleRing(
            practices: practiceShare,
            prayers: Double(prayed) / Double(Prayer.obligatory.count),
            fast: fast == nil ? 0 : 1,
            lineWidth: 9,
            gap: 3
        ) {
            // Within the innermost band's opening, 70 points across: fixed
            // sizes (the legend beside the ring carries the same counts in
            // the reader's own text size), and a second line no wider than
            // the opening is where it sits, in either language.
            VStack(spacing: -2) {
                MyDayCountUp(value: done)
                    .font(.system(size: 26, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Color.white)
                Text("out of \(total)")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Self.paleGold)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(width: 50)
            }
        }
        .frame(width: 136, height: 136)
        .accessibilityHidden(true)
        .anchorPreference(key: MyDayRingBounds.self, value: .bounds) { $0 }
        // Made afresh each time the page comes back: the bands sweep and the
        // number counts up again.
        .id(reduceMotion ? 0 : replay)
    }
}

/// Where the ring is, for the light behind it.
private struct MyDayRingBounds: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}

/// Whether at least half of My Day's head is on the screen.
private struct MyDayHeroInView: PreferenceKey {
    static let defaultValue = true

    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value && nextValue()
    }
}

/// When the light behind My Day's ring opens: at the mark that completes the
/// day's practices, once for the day shown, and only once the page has read
/// the day (marks read from the phone are not marks made).
enum MyDayBloomRule {
    static func lights(from before: Int, to now: Int, total: Int, settled: Bool, alreadyLit: Bool) -> Bool {
        guard settled, !alreadyLit, total > 0 else { return false }
        return before == total - 1 && now == total
    }
}

/// The soft light that opens once behind My Day's ring when the day's last
/// practice is marked: slow gold rays and a glow that open out, then fade.
/// Never shown under Reduce Motion.
struct MyDayRingBloom: View {
    /// From opening to gone, in seconds.
    static let duration = 2.6

    @State private var open = false
    @State private var fading = false

    var body: some View {
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [DIColor.goldGlow.opacity(0.45), DIColor.goldGlow.opacity(0)],
                        center: .center,
                        startRadius: 8,
                        endRadius: 112
                    )
                )
            DILightRays(color: DIColor.goldGlow, opacity: 0.3, center: .center)
        }
        .frame(width: 240, height: 240)
        .scaleEffect(open ? 1 : 0.5)
        .opacity(fading ? 0 : (open ? 1 : 0))
        .onAppear {
            withAnimation(.easeOut(duration: 0.9)) { open = true }
            withAnimation(.easeInOut(duration: 1.3).delay(1.3)) { fading = true }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The number at the ring's centre: it counts up from nothing with the bands
/// each time the ring is drawn afresh, then rolls with every mark. Under
/// Reduce Motion it stands at its value.
struct MyDayCountUp: View {
    let value: Int
    /// When the count begins: with the first band.
    var delay: Double = 0.15

    @State private var counted: Double = 0
    @State private var counting = true
    /// The latest count asked for: an earlier one ending does not end it.
    @State private var run = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if counting && !reduceMotion {
                MyDayCountingNumber(number: counted)
            } else {
                MyDayRollingText(text: Text(verbatim: "\(value)"), value: value)
            }
        }
        .onAppear { count(to: value, over: 0.9, after: delay) }
        // The day's marks read while it counts: the count goes on to them.
        .onChange(of: value) { _, newValue in
            if counting { count(to: newValue, over: 0.6, after: 0) }
        }
    }

    private func count(to target: Int, over duration: Double, after wait: Double) {
        guard !reduceMotion else {
            counting = false
            return
        }
        run += 1
        let this = run
        withAnimation(.easeOut(duration: duration).delay(wait)) {
            counted = Double(target)
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(wait + duration))
            if run == this { counting = false }
        }
    }
}

/// A whole number, drawn at the value it is passing through.
private struct MyDayCountingNumber: View, Animatable {
    var number: Double

    var animatableData: Double {
        get { number }
        set { number = newValue }
    }

    var body: some View {
        Text(verbatim: "\(Int(number.rounded()))")
    }
}

/// Text whose digits roll when the value under it changes (not under Reduce
/// Motion).
struct MyDayRollingText: View {
    let text: Text
    let value: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        text
            .contentTransition(.numericText())
            .animation(reduceMotion ? nil : .snappy(duration: 0.35), value: value)
    }
}

/// One ring of three bands, the outer the practices, then the prayers, the
/// fast innermost, each over its own faint track.
struct MyDayTripleRing<Center: View>: View {
    /// Each from 0 to 1.
    let practices: Double
    let prayers: Double
    let fast: Double
    var lineWidth: CGFloat = 10
    var gap: CGFloat = 4
    @ViewBuilder var center: () -> Center

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            let step = lineWidth + gap
            ZStack {
                MyDayArc(progress: practices, lineWidth: lineWidth, fill: MyDayBand.practices, glowColor: MyDayBand.practicesDot, delay: 0.15)
                    .frame(width: side, height: side)
                MyDayArc(progress: prayers, lineWidth: lineWidth, fill: MyDayBand.prayers, glowColor: MyDayBand.prayersDot, delay: 0.3)
                    .frame(width: side - 2 * step, height: side - 2 * step)
                MyDayArc(progress: fast, lineWidth: lineWidth, fill: MyDayBand.fast, glowColor: MyDayBand.fastDot, delay: 0.45)
                    .frame(width: side - 4 * step, height: side - 4 * step)
                center()
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// One band of a ring: it draws from nothing when it appears and moves with
/// a spring whenever its share changes; a full band glows.
struct MyDayArc: View {
    /// From 0 to 1.
    let progress: Double
    var lineWidth: CGFloat = 10
    let fill: LinearGradient
    var glowColor: Color = DIColor.goldGlow
    var track: Color = Color.white.opacity(0.14)
    var delay: Double = 0.2

    @State private var shown: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle()
                .stroke(track, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(1, max(0, shown)))
                .stroke(fill, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: shown >= 1 ? glowColor.opacity(0.55) : Color.clear, radius: 4)
        }
        .padding(lineWidth / 2)
        .onAppear { draw(to: progress, after: delay) }
        .onChange(of: progress) { _, value in draw(to: value, after: 0) }
        .onChange(of: reduceMotion) { _, _ in shown = progress }
        .accessibilityHidden(true)
    }

    private func draw(to value: Double, after wait: Double) {
        guard !reduceMotion else {
            shown = value
            return
        }
        withAnimation(.spring(response: 0.9, dampingFraction: 0.8).delay(wait)) {
            shown = value
        }
    }
}
