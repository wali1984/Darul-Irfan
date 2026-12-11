import SwiftUI

/// Today's prayer card (board Main): the Darul Irfan wordmark, a greeting
/// and the place, the living Silsila seal, the prayer the card shows
/// (`PrayerFocusRule`), the five prayers to mark with a tap (not marked,
/// prayed, in congregation, qaza), and the way to every time and alert.
///
/// While a prayer's time is on, not marked and in the first half of its
/// window, the card shows it as Now: the time left in its window, the
/// window's line with its half point, when it ends, and "I prayed". Then it
/// shows the next prayer with its countdown, and the last prayer close by
/// with its mark (a tap on one not marked offers the marks). During Ramadan
/// the Suhoor or Iftar countdown takes the next prayer's countdown line, and
/// sits under the time left while a prayer is Now. The hierarchy adapts to
/// accessibility text sizes without shrinking labels.
@MainActor
struct TodayHeroView: View {
    let viewModel: PrayerViewModel
    let dependencies: AppDependencies
    let appState: AppState

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("today.weather.enabled") private var weatherEnabled = true
    @State private var weatherSnapshot: CityWeatherSnapshot?
    @State private var weatherSnapshotGrid: String?
    /// The last prayer whose marks are offered (a tap on it, not marked).
    @State private var choosingMark: WidgetPrayerTime?
    @ScaledMetric(relativeTo: .largeTitle) private var prayerNameSize: CGFloat = 28
    @ScaledMetric(relativeTo: .headline) private var urduWordmarkSize: CGFloat = 18
    private var readsUrdu: Bool { DIBrand.readsUrdu(locale) }

    private var timeZone: TimeZone {
        appState.activePlace?.timeZone ?? .current
    }
    private var weatherGrid: WeatherCityGrid? {
        guard let place = appState.activePlace else { return nil }
        return WeatherCityGrid(latitude: place.latitude, longitude: place.longitude)
    }
    private var weatherReloadKey: String { "\(weatherGrid?.key ?? "")|\(weatherEnabled)|\(scenePhase == .active)" }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let now = AppClock.shifted(context.date)
            let focus = viewModel.hasLoaded ? viewModel.focus(at: now) : nil
            VStack(alignment: .center, spacing: 12) {
                header(at: now)
                if !viewModel.hasLoaded {
                    ProgressView()
                        .tint(Color.white)
                        .frame(maxWidth: .infinity, minHeight: 120)
                } else if appState.activePlace == nil {
                    TodayHeroLocationPrompt(viewModel: viewModel)
                } else if let schedule = viewModel.todaySchedule {
                    if let focus {
                        Group {
                            if focus.isNow {
                                nowRow(focus, now: now)
                            } else {
                                nextRow(focus, now: now)
                            }
                        }
                        // A new identity when the card turns to another
                        // prayer, so that it moves in rather than morphs.
                        .id(Self.identity(of: focus))
                        .transition(
                            reduceMotion
                                ? .opacity
                                : .asymmetric(
                                    insertion: .move(edge: .bottom).combined(with: .opacity),
                                    removal: .move(edge: .top).combined(with: .opacity)
                                )
                        )
                    }
                    TodayHeroPrayerChips(viewModel: viewModel, schedule: schedule, featured: focus?.prayer)
                } else {
                    unavailable
                }
                // One footer in one place whatever the state above it: the
                // page it opens stays open while the card changes beneath.
                if viewModel.hasLoaded {
                    footer
                }
                if weatherEnabled, let place = appState.activePlace, let grid = weatherGrid,
                   weatherSnapshotGrid == grid.key, let snapshot = weatherSnapshot, snapshot.usable(at: context.date) {
                    TodayWeatherView(snapshot: snapshot, city: place.name, timeZone: timeZone)
                }
                Text(DIBrand.anchorVerseArabic)
                    .font(DIFont.quranArabic(scale: 1.08))
                    .lineSpacing(8)
                    .environment(\.layoutDirection, .rightToLeft)
                    .diGoldTextShimmer(highlight: Color(hex: 0xFFF7DA))
                    .foregroundStyle(Color(hex: 0xFFE3A0))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 4)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { TodayHeroSurface(date: now, timeZone: timeZone) }
            .animation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.55, dampingFraction: 0.86), value: focus.map(Self.identity(of:)))
        }
        .confirmationDialog(
            Text(LocalizedStringKey(choosingMark?.displayName ?? "")),
            isPresented: Binding(get: { choosingMark != nil }, set: { if !$0 { choosingMark = nil } }),
            titleVisibility: .visible,
            presenting: choosingMark
        ) { time in
            Button("I prayed") { mark(time, .prayed) }
            Button("In congregation") { mark(time, .jamaat) }
            Button("Qaza, to make up") { mark(time, .qaza) }
        }
        // SwiftUI's date Text resolves the environment's zone when rendering.
        // Scope the selected city here; personal Zikr reminders use device time.
        .environment(\.timeZone, timeZone)
        .task(id: weatherReloadKey) {
            guard weatherEnabled, let grid = weatherGrid else { weatherSnapshot = nil; return }
            // Inactive or in the background: keep what is showing, and refresh on return.
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                let value = await CityWeatherService.shared.current(for: grid)
                guard !Task.isCancelled else { return }
                weatherSnapshot = value; weatherSnapshotGrid = grid.key
                do { try await Task.sleep(for: .seconds(600)) } catch { return }
            }
        }
    }

    // MARK: - Header

    private func header(at date: Date) -> some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("DARUL IRFAN")
                        .diInterfaceFont(.footnote, weight: .bold, scaledSize: readsUrdu ? urduWordmarkSize : nil)
                        .tracking(readsUrdu ? 0 : 2.4)
                        .foregroundStyle(Color(hex: 0xFFE3A0))
                        .shadow(color: Color(hex: 0xFFE3A0).opacity(0.35), radius: 3)
                    Text(LocalizedStringKey(DIGradient.greeting(for: date, timeZone: timeZone)))
                        .diInterfaceFont(readsUrdu ? .callout : .subheadline).foregroundStyle(Color(hex: 0xF7F6ED).opacity(0.9))
                }
                Spacer(minLength: 0)
                DILivingSealMark(diameter: dynamicTypeSize.isAccessibilitySize ? 52 : 68).accessibilityHidden(true)
            }
            VStack(spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(verbatim: viewModel.gregorianShortText)
                        .diInterfaceFont(readsUrdu ? .subheadline : .footnote).foregroundStyle(Color(hex: 0xFFFDF4).opacity(0.96))
                    Spacer(minLength: 0)
                    Text(date, format: Date.FormatStyle(date: .omitted, time: .shortened, timeZone: timeZone))
                        .diInterfaceFont(.headline, weight: .medium).monospacedDigit().foregroundStyle(Color(hex: 0xF7F6ED))
                }
                HStack(spacing: 12) {
                    NavigationLink {
                        HijriSettingsView(dependencies: dependencies, appState: appState)
                    } label: {
                        HStack(spacing: 5) {
                            Text(verbatim: viewModel.hijriDateText).diInterfaceFont(readsUrdu ? .subheadline : .caption, weight: .medium)
                            Image(systemName: "pencil").font(.system(size: 11)).foregroundStyle(Color(hex: 0xE9CE86).opacity(0.65))
                        }
                        .foregroundStyle(Color(hex: 0xE9CE86))
                        .frame(minHeight: 48, alignment: .leading)
                    }
                    .buttonStyle(DIPressableStyle())
                    .accessibilityHint(Text("Correct Islamic date"))
                    .accessibilityIdentifier("today.hijri-correction")
                    Spacer(minLength: 0)
                    if let place = appState.activePlace { Text(verbatim: place.name).diInterfaceFont(.caption).foregroundStyle(Color(hex: 0xF7F6ED).opacity(0.72)) }
                }
            }
        }
    }

    // MARK: - The prayer the card shows

    /// Changes when the card turns to another prayer, or from Now to Next.
    private static func identity(of focus: PrayerFocus) -> String {
        "\(focus.isNow ? "now" : "next")|\(focus.prayer.prayerKey)|\(focus.prayer.time.timeIntervalSince1970)"
    }

    /// Now: the prayer whose time it is, its start, the time left in its
    /// window, the window's line with a mark at its half point (past it, a
    /// prayer not marked gives way to the next), when the window ends, and
    /// the gold "I prayed".
    private func nowRow(_ focus: PrayerFocus, now: Date) -> some View {
        let end = focus.windowEnd ?? focus.prayer.time
        return VStack(spacing: 8) {
            // Urdu shows no "Now" word above the prayer (owner, 2026-12-10).
            if !readsUrdu {
                Text("Now")
                    .diInterfaceFont(.footnote, weight: .semibold)
                    .foregroundStyle(Color(hex: 0xFFE3A0))
                    .accessibilityIdentifier("today.prayer-focus.now")
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { prayerName(focus.prayer); prayerTime(focus.prayer.time) }
                VStack(spacing: 4) { prayerName(focus.prayer); prayerTime(focus.prayer.time) }
            }
            timer(to: end, now: now)
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .accessibilityHidden(true)
            windowLine(focus, now: now)
            Text("Ends \(viewModel.timeText(end))")
                .diInterfaceFont(.caption, weight: .medium)
                .foregroundStyle(.white.opacity(0.8))
            if let ramadan = viewModel.ramadanCountdown {
                ramadanLine(ramadan, now: now)
            }
            Button {
                DIHaptics.success()
                mark(focus.prayer, .prayed)
            } label: {
                Label("I prayed", systemImage: "checkmark")
                    .diInterfaceFont(.subheadline, weight: .bold)
                    .foregroundStyle(TodayGradients.onGold)
                    .padding(.horizontal, 24)
                    .frame(minHeight: 44)
                    .background(TodayGradients.gold, in: Capsule())
                    .shadow(color: DIColor.goldGlow.opacity(0.35), radius: 8)
                    .contentShape(Capsule())
            }
            .buttonStyle(DIPressableStyle())
            .accessibilityIdentifier("today.prayer-focus.prayed")
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 6)
    }

    /// Next: the next prayer, its countdown and the line of the wait, and the
    /// last prayer before it with its mark.
    private func nextRow(_ focus: PrayerFocus, now: Date) -> some View {
        VStack(spacing: 8) {
            Text("Next prayer")
                .diInterfaceFont(.footnote, weight: .medium)
                .foregroundStyle(.white.opacity(0.82))
                .accessibilityIdentifier("today.prayer-focus.next")
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { prayerName(focus.prayer); prayerTime(focus.prayer.time) }
                VStack(spacing: 4) { prayerName(focus.prayer); prayerTime(focus.prayer.time) }
            }
            countdownLine(to: focus.prayer.time, now: now)
            GeometryReader { geometry in
                // The wait from the last prayer beside it, as the widgets'
                // rings count it: from Fajr between sunrise and Dhuhr, from
                // the day before's Isha after midnight.
                let fraction = focus.last == nil
                    ? min(1, max(0, viewModel.nextPrayerProgress(at: now)))
                    : focus.waitProgress(at: now)
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.14))
                    Capsule().fill(Color(hex: 0xE9CE86)).frame(width: geometry.size.width * fraction)
                }
            }
            .frame(height: 2).padding(.horizontal, 18)
            if let last = focus.last {
                lastPrayer(last)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity).padding(.vertical, 6)
    }

    private func prayerName(_ time: WidgetPrayerTime) -> some View {
        Text(LocalizedStringKey(time.displayName))
            .diInterfaceFont(.largeTitle, weight: .semibold, scaledSize: readsUrdu ? prayerNameSize * (30.0 / 28.0) : prayerNameSize)
            .foregroundStyle(.white)
    }
    private func prayerTime(_ time: Date) -> some View {
        Text(time, format: Date.FormatStyle(date: .omitted, time: .shortened, timeZone: timeZone)).diInterfaceFont(.callout, weight: .medium).monospacedDigit().foregroundStyle(Color(hex: 0xE9CE86))
    }

    /// The window's line: how much of it has gone, with a mark at its half
    /// point. The mark stands in the middle in either direction.
    private func windowLine(_ focus: PrayerFocus, now: Date) -> some View {
        GeometryReader { geometry in
            let fraction = focus.windowProgress(at: now)
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.14)).frame(height: 2)
                Capsule().fill(Color(hex: 0xE9CE86)).frame(width: geometry.size.width * fraction, height: 2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .center) {
                RoundedRectangle(cornerRadius: 1)
                    .fill(Color(hex: 0xFFE3A0))
                    .frame(width: 2, height: 8)
            }
        }
        .frame(height: 8).padding(.horizontal, 18)
        .accessibilityHidden(true)
    }

    /// While a prayer is Now in Ramadan: the Suhoor or Iftar countdown, small.
    private func ramadanLine(_ ramadan: RamadanCountdownTarget, now: Date) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "moon.stars.fill")
            if ramadan.kind == .suhoorEnds {
                Text("Suhoor ends in")
            } else {
                Text("Iftar in")
            }
            timer(to: ramadan.time, now: now)
        }
        // Words, and a timer that keeps its own size (`fixedSize`).
        .diInterfaceFont(.footnote, weight: .semibold, wholeInkEvenWhenShrinking: true)
        .foregroundStyle(Color(hex: 0xFFE3A0))
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .accessibilityHidden(true)
    }

    /// The last prayer before the next one: its mark, name, time and the
    /// mark's word. One not marked offers the marks when tapped.
    @ViewBuilder
    private func lastPrayer(_ last: WidgetPrayerTime) -> some View {
        let mark = viewModel.mark(of: last) ?? .unmarked
        // The words are drawn whole in Urdu even while the pill shrinks; the
        // time and the dot alone are not (WholeInkText.swift says why).
        let pill = HStack(spacing: 6) {
            PrayerMarkBadge(mark: mark, surface: .hero, size: 16)
            Text("Last prayer")
                .foregroundStyle(.white.opacity(0.7))
                .diWholeInk(evenWhenShrinking: readsUrdu)
            Text(LocalizedStringKey(last.displayName))
                .fontWeight(.semibold)
                .foregroundStyle(.white)
                .diWholeInk(evenWhenShrinking: readsUrdu)
            Text(verbatim: viewModel.timeText(last.time))
                .monospacedDigit()
                .foregroundStyle(Color(hex: 0xE9CE86))
            Text(verbatim: "·")
                .foregroundStyle(.white.opacity(0.5))
            Text(LocalizedStringKey(Self.word(for: mark)))
                .foregroundStyle(.white.opacity(0.88))
                .diWholeInk(evenWhenShrinking: readsUrdu)
            if mark == .unmarked {
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color(hex: 0xE9CE86))
            }
        }
        .diInterfaceFont(.caption, weight: .medium)
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Capsule().fill(Color.white.opacity(0.08)))
        .overlay(Capsule().stroke(Color.white.opacity(mark == .unmarked ? 0.3 : 0.14), lineWidth: 1))
        if mark == .unmarked {
            Button {
                DIHaptics.light()
                choosingMark = last
            } label: {
                pill.frame(minHeight: 44)
            }
            .buttonStyle(DIPressableStyle())
            .accessibilityElement(children: .combine)
            .accessibilityHint(Text("Double tap to mark this prayer."))
            .accessibilityIdentifier("today.prayer-focus.last")
        } else {
            pill
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("today.prayer-focus.last")
        }
    }

    /// A mark's word, a key of the string catalogue.
    private static func word(for mark: PrayerCompletion) -> String {
        switch mark {
        case .unmarked: return "Not marked"
        case .prayed: return "Prayed"
        case .jamaat: return "In congregation"
        case .qaza: return "Qaza"
        }
    }

    /// Marks one of the card's prayers; the card moves on as the mark lands.
    private func mark(_ time: WidgetPrayerTime, _ mark: PrayerCompletion) {
        Task { await viewModel.setMark(mark, for: time) }
    }

    /// The live countdown to the next prayer; in Ramadan, to the end of
    /// Suhoor or to Iftar. VoiceOver reads the stable prayer and time
    /// instead: a changing second counter interrupts navigation.
    private func countdownLine(to time: Date, now: Date) -> some View {
        HStack(spacing: 7) {
            if let ramadan = viewModel.ramadanCountdown {
                Image(systemName: "moon.stars.fill")
                Group {
                    if ramadan.kind == .suhoorEnds {
                        Text("Suhoor ends in")
                    } else {
                        Text("Iftar in")
                    }
                }
                .diInterfaceFont(.subheadline, weight: .semibold, wholeInkEvenWhenShrinking: true)
                timer(to: ramadan.time, now: now)
            } else {
                timer(to: time, now: now)
            }
        }
        .font(.system(size: viewModel.ramadanCountdown == nil ? 40 : 24, weight: .light))
        .foregroundStyle(.white)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func timer(to target: Date, now: Date) -> some View {
        // Not tied to scenePhase: swiping up makes the app inactive while it is
        // still on screen, and the countdown must stay.
        if target > now {
            Text(timerInterval: now...target, countsDown: true)
                .monospacedDigit()
                .fixedSize()
        } else {
            Text("Prayer time")
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Unavailable

    private var unavailable: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Prayer times unavailable", systemImage: "sun.horizon")
                .diInterfaceFont(.headline)
                .foregroundStyle(.white)
            Text("Times could not be calculated for this location today. A different high-latitude rule in Settings may help.")
                .diInterfaceFont(.subheadline)
                .foregroundStyle(.white.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Footer

    /// Side by side, or stacked at the largest text sizes. The layout is
    /// chosen by text size alone, so the link keeps its identity (and the
    /// page it opened) as the counts change.
    private var footer: some View {
        let stacked = dynamicTypeSize.isAccessibilitySize
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .center, spacing: DISpacing.sm))
        return layout {
            prayedLine
            if !stacked {
                Spacer(minLength: DISpacing.sm)
            }
            allTimesLink
        }
        .padding(.horizontal, 2)
    }

    /// "1 of 5 prayed · 4-day streak": today's marks and the gentle streak.
    private var prayedLine: some View {
        let count = viewModel.completedPrayerCount
        let streak = viewModel.streakSummary?.currentStreakDays ?? 0
        return Group {
            if streak >= 1 {
                Text("\(count) of 5 prayed · \(streak)-day streak")
            } else {
                Text("\(count) of 5 prayed")
            }
        }
        .diInterfaceFont(.caption, weight: .medium)
        .foregroundStyle(.white.opacity(0.85))
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Opens the Prayer times page: every time with its bell, the method,
    /// the Ramadan card, the tracker for earlier days, the timetable.
    private var allTimesLink: some View {
        NavigationLink {
            PrayerTimesView(viewModel: viewModel, dependencies: dependencies, appState: appState)
        } label: {
            HStack(spacing: 4) {
                Text("All times and alerts")
                Image(systemName: "chevron.forward")
                    .diInterfaceFont(.caption2, weight: .bold)
                    .accessibilityHidden(true)
            }
            .diInterfaceFont(readsUrdu ? .subheadline : .footnote, weight: .semibold)
            .foregroundStyle(Color(hex: 0xE9CE86))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(DIPressableStyle())
    }
}

// MARK: - The five prayers

/// The five prayers of the day on the prayer card, with their times. The
/// prayer the card shows (Now or Next) glows; a tap moves its mark on (not
/// marked, prayed, in congregation, qaza, and round again), saved as the
/// tracker always has.
@MainActor
struct TodayHeroPrayerChips: View {
    let viewModel: PrayerViewModel
    let schedule: PrayerDaySchedule
    /// The prayer the card shows; nil leaves the next prayer glowing.
    var featured: WidgetPrayerTime? = nil
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.locale) private var locale

    @ScaledMetric(relativeTo: .caption) private var minimumChipWidth: CGFloat = 58

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: 6) {
                ForEach(Prayer.obligatory) { prayer in chip(prayer) }
            }
        } else {
            // Reflow before scaled times are forced into five narrow columns.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: max(58, minimumChipWidth)), spacing: 6)], spacing: 6) {
                ForEach(Prayer.obligatory) { prayer in chip(prayer) }
            }
        }
    }

    private func chip(_ prayer: Prayer) -> some View {
        let time = schedule.time(for: prayer)
        let isNext = time.map { at -> Bool in
            if let featured {
                return featured.prayerKey == prayer.rawValue && abs(featured.time.timeIntervalSince(at)) < 1
            }
            return viewModel.isNext(prayer: prayer, time: at)
        } ?? false
        let mark = viewModel.completion(for: prayer)
        return Button {
            DIHaptics.soft()
            Task { await viewModel.cycleCompletion(for: prayer) }
        } label: {
            VStack(spacing: 3) {
                Text(LocalizedStringKey(prayer.englishName))
                    .diInterfaceFont(DIBrand.readsUrdu(locale) ? .footnote : .caption, weight: .medium,
                                     wholeInkEvenWhenShrinking: true)
                    .foregroundStyle(.white.opacity(isNext ? 1 : 0.8))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if let time {
                    Text(verbatim: viewModel.timeText(time))
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(isNext ? Color(hex: 0xE9CE86) : Color(hex: 0xF7F6ED))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                PrayerMarkBadge(mark: mark, surface: .hero, size: 18, emphasised: isNext)
                    .padding(.top, 2)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 9)
            .padding(.bottom, 8)
            .padding(.horizontal, 2)
            .background(chipFill(isNext), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(isNext ? Color(hex: 0xE9CE86).opacity(0.65) : Color.white.opacity(0.16), lineWidth: 1)
            )
            .shadow(color: isNext ? DIColor.goldGlow.opacity(0.18) : Color.clear, radius: 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(DIPressableStyle())
        .accessibilityLabel(PrayerMarkText.accessibilityLabel(prayer: prayer, completion: mark))
        .accessibilityValue(time.map { Text(verbatim: viewModel.timeText($0)) } ?? Text(verbatim: ""))
        .accessibilityHint(Text("Double tap to change how this prayer is marked."))
        .accessibilityIdentifier("today.chip.\(prayer.rawValue)")
    }

    private func chipFill(_ isNext: Bool) -> AnyShapeStyle {
        if isNext {
            return AnyShapeStyle(
                LinearGradient(
                    colors: [Color.white.opacity(0.18), Color.white.opacity(0.06)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
        }
        return AnyShapeStyle(Color.white.opacity(0.08))
    }
}

// MARK: - Before a place is set

/// The prayer card before a place is set: why one is needed, and the button
/// that finds the phone's location. Choosing a city stays in Settings.
@MainActor
struct TodayHeroLocationPrompt: View {
    let viewModel: PrayerViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: DISpacing.sm) {
            Label("Set your location to see prayer times", systemImage: "location.circle")
                .diInterfaceFont(.headline)
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
            Text("Prayer times are calculated privately on your device once a location is set.")
                .diInterfaceFont(.subheadline)
                .foregroundStyle(.white.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
            Button {
                Task { await viewModel.requestDeviceLocation() }
            } label: {
                Group {
                    if viewModel.isRequestingLocation {
                        ProgressView()
                            .tint(TodayGradients.onGold)
                    } else {
                        Text("Use My Current Location")
                    }
                }
                .diInterfaceFont(.subheadline, weight: .bold)
                .foregroundStyle(TodayGradients.onGold)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(TodayGradients.gold, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(DIPressableStyle())
            .disabled(viewModel.isRequestingLocation)
            Group {
                if viewModel.locationRequestFailed {
                    Text("We couldn't determine your location. You can allow location access in iOS Settings, or choose a city in the Halqah tab under Settings.")
                } else {
                    Text("Prefer a specific city? You can choose one anytime in the Halqah tab under Settings.")
                }
            }
            .diInterfaceFont(.footnote)
            .foregroundStyle(.white.opacity(0.8))
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Surface

/// The prayer card's surface: the emerald hero with its drifting aurora,
/// and the gold octagram turning slowly at its corner.
struct TodayHeroSurface: View {
    var date = Date()
    var timeZone = TimeZone.current
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 30).fill(DIGradient.hero(for: date, timeZone: timeZone))
                .overlay(RoundedRectangle(cornerRadius: 30).stroke(Color(hex: 0xE9CE86).opacity(0.25), lineWidth: 1))
            TodayTurningOctagram(size: 180, color: DIColor.goldGlow, lineWidth: 2, period: 180)
                .opacity(0.045)
                .offset(x: 50, y: -50)
                // Takes the card's size whatever the octagram's, so it never
                // widens the surface; the clip trims it.
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topTrailing)
                .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Ring

/// The next prayer's ring: how far the time has run since the last prayer,
/// a light at the arc's end, and the next prayer's time inside.
struct TodayPrayerRing: View {
    let progress: Double
    let time: Date
    let timeZone: TimeZone
    var diameter: CGFloat = 92

    var body: some View {
        let value = min(max(progress.isFinite ? progress : 0, 0), 1)
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.14), lineWidth: 6)
            Circle()
                .trim(from: 0, to: value)
                .stroke(
                    AngularGradient(
                        colors: [DIColor.goldGlow.opacity(0.35), DIColor.goldGlow],
                        center: .center
                    ),
                    style: StrokeStyle(lineWidth: 6, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .environment(\.layoutDirection, .leftToRight)
                .accessibilityHidden(true)
            Circle()
                .fill(Color(hex: 0xFFF4CF))
                .frame(width: 9, height: 9)
                .diBreathingGlow(color: DIColor.goldGlow, maxRadius: 8)
                .offset(y: -diameter / 2)
                .rotationEffect(.degrees(360 * value))
                .environment(\.layoutDirection, .leftToRight)
                .accessibilityHidden(true)
            Text(time, style: .time)
                .environment(\.timeZone, timeZone)
                .font(.headline.weight(.bold).monospacedDigit())
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, 10)
        }
        .frame(width: diameter, height: diameter)
    }
}

/// The ring's arithmetic, apart from the view so it is tested.
enum TodayHeroMath {
    /// How far the time has run (0...1) from the last of `earlierTimes` at
    /// or before `now` (or `dayStart`, before the day's first time) to
    /// `next`.
    static func ringProgress(now: Date, next: Date, earlierTimes: [Date], dayStart: Date) -> Double {
        let start = earlierTimes.filter { $0 <= now }.max() ?? dayStart
        let span = next.timeIntervalSince(start)
        guard span > 0 else { return 0 }
        return min(max(now.timeIntervalSince(start) / span, 0), 1)
    }
}
