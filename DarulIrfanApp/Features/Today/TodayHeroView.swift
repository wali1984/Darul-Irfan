import SwiftUI

/// Today's top in the Markaz look (owner, 10 and 11 December 2026): the
/// living Silsila seal, DARUL IRFAN with the city and its weather under it,
/// the app's language and Search as round glass buttons; the Gregorian and
/// Hijri dates on one line (the Hijri opens its correction); the painting of
/// the Markaz for the prayer of the moment with the Silsila's verse in its
/// sky; the prayer the page shows (`PrayerFocusRule`) open on the scene; and
/// the five prayers to mark with a tap, on one line in a glass strip, with
/// the way to every time and alert. No greeting (owner, 11 December 2026).
///
/// While a prayer's time is on, not marked and in the first half of its
/// window, the page shows it as Now (no "Now" word, owner, 10 December):
/// the time left in its window, the window's line with its half point, when
/// it ends, and "I prayed". Then it shows the next prayer with its countdown,
/// and the last prayer close by with its mark (a tap on one not marked offers
/// the marks). During Ramadan the Suhoor or Iftar countdown takes the next
/// prayer's countdown line, and sits under the time left while a prayer is
/// Now. The hierarchy adapts to accessibility text sizes without shrinking
/// labels.
@MainActor
struct TodayHeroView: View {
    let viewModel: PrayerViewModel
    let dependencies: AppDependencies
    let appState: AppState
    /// The app's language, one tap from the first screen.
    var language: Binding<AppLanguage>? = nil
    /// Opens Search.
    var onSearch: (() -> Void)? = nil

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("today.weather.enabled") private var weatherEnabled = true
    @State private var weatherSnapshot: CityWeatherSnapshot?
    @State private var weatherSnapshotGrid: String?
    /// The last prayer whose marks are offered (a tap on it, not marked).
    @State private var choosingMark: WidgetPrayerTime?
    /// The page's width, for the painting that runs past the page's margins.
    @State private var width: CGFloat = 370
    /// Where the painting starts in Today's top, for the band of its colours.
    @State private var skyTop: CGFloat = 160
    @ScaledMetric(relativeTo: .largeTitle) private var prayerNameSize: CGFloat = 34
    @ScaledMetric(relativeTo: .largeTitle) private var countdownSize: CGFloat = 54
    @ScaledMetric(relativeTo: .title2) private var wordmarkSize: CGFloat = 21
    @ScaledMetric(relativeTo: .title2) private var urduWordmarkSize: CGFloat = 24
    private var readsUrdu: Bool { DIBrand.readsUrdu(locale) }
    private var ink: TodaySceneInk { TodaySceneInk(colorScheme) }
    /// The theme chosen under More > Themes.
    private var look: AppLook { AppLookStore.shared.look }

    private var timeZone: TimeZone {
        appState.activePlace?.timeZone ?? .current
    }
    private var weatherGrid: WeatherCityGrid? {
        guard let place = appState.activePlace else { return nil }
        return WeatherCityGrid(latitude: place.latitude, longitude: place.longitude)
    }
    private var weatherReloadKey: String { "\(weatherGrid?.key ?? "")|\(weatherEnabled)|\(scenePhase == .active)" }

    /// The painting runs 5 pt past each side of the screen (the page's
    /// margin is 16 pt).
    private static let space = "today.top"
    /// On a card it runs to the card's own edges.
    private var paintingWidth: CGFloat { look.hasCard ? width : width + 2 * (DISpacing.md + 5) }
    private var paintingHeight: CGFloat { paintingWidth / TodayMarkazPainting.aspect }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let now = AppClock.shifted(context.date)
            let focus = viewModel.hasLoaded ? viewModel.focus(at: now) : nil
            let period = PrayerTheme.scenePeriod(at: now, place: appState.activePlace,
                                                 preferences: appState.settings.calculation,
                                                 dark: colorScheme == .dark)
            VStack(alignment: .center, spacing: 0) {
                header(at: context.date)
                dateLine
                    .padding(.top, 14)
                switch look {
                case .fullPicture:
                    sky(period: period)
                        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.space)).minY } action: { skyTop = $0 }
                        .padding(.top, readsUrdu ? 8 : 12)
                case .markazCard:
                    cardPainting(period: period.isNight == ink.dark ? period : (ink.dark ? .isha : .dhuhr))
                case .emeraldVerse:
                    verseLine(night: ink.dark)
                        .padding(.top, 4)
                    TodayStarRule(color: ink.gold)
                        .padding(.vertical, 12)
                case .plainCard, .emerald:
                    TodayStarRule(color: ink.gold)
                        .padding(.top, look == .emerald ? 12 : 2)
                        .padding(.bottom, look == .emerald ? 24 : 12)
                }
                if !viewModel.hasLoaded {
                    ProgressView()
                        .tint(ink.ink)
                        .frame(maxWidth: .infinity, minHeight: 120)
                } else if appState.activePlace == nil {
                    TodayHeroLocationPrompt(viewModel: viewModel)
                        .padding(18)
                        .background { TodayHeroSurface(date: now, timeZone: timeZone) }
                } else if let schedule = viewModel.todaySchedule {
                    if let focus {
                        Group {
                            if focus.isNow {
                                nowRow(focus, now: now)
                            } else {
                                nextRow(focus, now: now)
                            }
                        }
                        // A new identity when the page turns to another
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
                        .background { TodayPrayerHalo(ink: ink) }
                    }
                    TodayHeroPrayerChips(
                        viewModel: viewModel,
                        schedule: schedule,
                        featured: focus?.prayer,
                        featuredIsNow: focus?.isNow ?? false,
                        fraction: focus.map { Self.fraction(of: $0, now: now, viewModel: viewModel) } ?? 0,
                        onCard: look.hasCard
                    ) {
                        footer
                    }
                    .padding(.top, 14)
                } else {
                    unavailable
                        .padding(18)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background { TodayHeroSurface(date: now, timeZone: timeZone) }
                }
                // Before the times are there, the footer stands alone: the
                // page it opens stays open while the strip comes in.
                if viewModel.hasLoaded, viewModel.todaySchedule == nil || appState.activePlace == nil {
                    footer
                        .padding(.top, 10)
                }
            }
            .padding(.horizontal, look.hasCard ? 12 : 0)
            .padding(.top, look.hasCard ? 14 : 0)
            .padding(.bottom, look.hasCard ? 4 : 0)
            .frame(maxWidth: .infinity)
            .background(alignment: .top) {
                if look.hasCard {
                    TodayLookCard()
                } else if look == .fullPicture {
                    TodaySceneBand(period: period, paintingTop: skyTop, paintingHeight: paintingHeight)
                        .frame(width: paintingWidth)
                        .animation(reduceMotion ? nil : .easeInOut(duration: 1.2), value: period)
                }
            }
            .coordinateSpace(.named(Self.space))
            .animation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.55, dampingFraction: 0.86), value: focus.map(Self.identity(of:)))
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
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

    /// The seal, DARUL IRFAN over the city and its weather, and the round
    /// glass buttons. No greeting (owner, 11 December 2026).
    private func header(at date: Date) -> some View {
        HStack(alignment: .center, spacing: 12) {
            DILivingSealMark(diameter: dynamicTypeSize.isAccessibilitySize ? 52 : 62)
                .diBreathingGlow(color: DIColor.goldGlow.opacity(0.45), maxRadius: 14)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: readsUrdu ? 6 : 5) {
                Text("DARUL IRFAN")
                    .diInterfaceFont(.title2, weight: .heavy, scaledSize: readsUrdu ? urduWordmarkSize : wordmarkSize)
                    .tracking(readsUrdu ? 0 : 2.8)
                    .foregroundStyle(ink.word)
                    .shadow(color: ink.dark ? Color(hex: 0xFFE3A0).opacity(0.35) : Color.white.opacity(0.9), radius: 3)
                    .fixedSize(horizontal: false, vertical: true)
                if let place = appState.activePlace {
                    let snapshot = (weatherEnabled && weatherSnapshotGrid == weatherGrid?.key
                                    && weatherSnapshot?.usable(at: date) == true) ? weatherSnapshot : nil
                    TodayWeatherView(snapshot: snapshot, city: place.name, timeZone: timeZone, pill: ink)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let language {
                Menu {
                    Picker("Language", selection: language) {
                        ForEach(AppLanguage.allCases) { language in
                            language.menuLabel.tag(language)
                        }
                    }
                } label: {
                    TodayGlassCircle(ink: ink) { Image(systemName: "character.bubble") }
                }
                .accessibilityLabel("Change app language")
            }
            if let onSearch {
                Button(action: onSearch) {
                    TodayGlassCircle(ink: ink) { Image(systemName: "magnifyingglass") }
                }
                .buttonStyle(DIPressableStyle())
                .accessibilityLabel(Text("Search"))
            }
        }
        .frame(minHeight: 62)
    }

    /// The Gregorian and Hijri dates on one line, the Hijri opening its
    /// correction; stacked at the largest text sizes.
    private var dateLine: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 2))
            : AnyLayout(HStackLayout(spacing: 7))
        return layout {
            Text(verbatim: viewModel.gregorianShortText)
                .diInterfaceFont(.subheadline, weight: .semibold, scaledSize: readsUrdu ? nil : 13.5)
                .foregroundStyle(ink.ink.opacity(0.92))
            if !dynamicTypeSize.isAccessibilitySize {
                Text(verbatim: "·")
                    .diInterfaceFont(.subheadline)
                    .foregroundStyle(ink.gold.opacity(0.7))
                    .accessibilityHidden(true)
            }
            NavigationLink {
                HijriSettingsView(dependencies: dependencies, appState: appState)
            } label: {
                HStack(spacing: 5) {
                    Text(verbatim: viewModel.hijriDateText)
                        .diInterfaceFont(.subheadline, weight: .semibold, scaledSize: readsUrdu ? nil : 13.5)
                    Image(systemName: "pencil").font(.system(size: 11)).foregroundStyle(ink.gold.opacity(0.7))
                }
                .foregroundStyle(ink.gold)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(DIPressableStyle())
            .accessibilityHint(Text("Correct Islamic date"))
            .accessibilityIdentifier("today.hijri-correction")
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity)
    }

    /// The painting for the prayer of the moment, running past the page's
    /// margins, with the Silsila's verse in its sky (no reference, owner).
    /// The prayer starts at 0.82 of the painting's height.
    private func sky(period: PrayerTheme.Period) -> some View {
        verseLine(night: period.isNight)
            .padding(.top, 10)
            .frame(minHeight: paintingHeight * 0.82, alignment: .top)
            .background(alignment: .top) {
                TodayMarkazPainting(period: period)
                    .frame(width: paintingWidth, height: paintingHeight)
                    .id(period)
                    .transition(.opacity)
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 1.2), value: period)
    }

    /// The painting on the card, to its edges, its top and foot fading into
    /// the card; the prayer starts under the Markaz.
    private func cardPainting(period: PrayerTheme.Period) -> some View {
        Color.clear
            .frame(height: paintingHeight * 0.9)
            .frame(maxWidth: .infinity)
            .background(alignment: .top) {
                TodayMarkazPainting(period: period)
                    .frame(width: paintingWidth, height: paintingHeight)
                    .mask(
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0),
                                .init(color: .black, location: 0.28),
                                .init(color: .black, location: 0.74),
                                .init(color: .clear, location: 0.98)
                            ],
                            startPoint: .top, endPoint: .bottom)
                    )
                    .id(period)
                    .transition(.opacity)
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 1.2), value: period)
            .accessibilityHidden(true)
    }

    /// The Silsila's verse, inked for a night or a day ground.
    private func verseLine(night: Bool) -> some View {
        let verse = TodaySkyVerseStyle(night: night)
        return Text(DIBrand.anchorVerseArabic)
            .font(DIFont.quranArabic())
            .lineSpacing(10)
            .environment(\.layoutDirection, .rightToLeft)
            .diGoldTextShimmer(highlight: verse.highlight)
            .foregroundStyle(verse.color)
            .shadow(color: verse.glow, radius: 9)
            .shadow(color: verse.shade.opacity(0.5), radius: 5, y: 1)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }

    // MARK: - The prayer the page shows

    /// Changes when the page turns to another prayer, or from Now to Next.
    private static func identity(of focus: PrayerFocus) -> String {
        "\(focus.isNow ? "now" : "next")|\(focus.prayer.prayerKey)|\(focus.prayer.time.timeIntervalSince1970)"
    }

    /// How far along the line the page's prayer is: its window while Now,
    /// the wait for it while Next.
    static func fraction(of focus: PrayerFocus, now: Date, viewModel: PrayerViewModel) -> Double {
        if focus.isNow { return focus.windowProgress(at: now) }
        return focus.last == nil
            ? min(1, max(0, viewModel.nextPrayerProgress(at: now)))
            : focus.waitProgress(at: now)
    }

    /// Now: the prayer whose time it is and its start (no "Now" word,
    /// owner, 10 December 2026), the time left in its window, the window's
    /// line with a mark at its half point (past it, a prayer not marked gives
    /// way to the next), when the window ends, and "I prayed".
    private func nowRow(_ focus: PrayerFocus, now: Date) -> some View {
        let end = focus.windowEnd ?? focus.prayer.time
        return VStack(spacing: readsUrdu ? 4 : 6) {
            if look != .fullPicture {
                Text("Current prayer")
                    .diInterfaceFont(.footnote, weight: .medium, scaledSize: readsUrdu ? nil : 13)
                    .tracking(readsUrdu ? 0 : 2.6)
                    .textCase(readsUrdu ? nil : .uppercase)
                    .foregroundStyle(ink.soft)
            }
            // The time left beside the name, small and gold; the prayer's
            // time large in its place (owner, 11 December 2026).
            nameRow(focus.prayer, countdownTo: end, now: now)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("today.prayer-focus.now")
            bigTime(focus.prayer.time)
            progressLine(fraction: focus.windowProgress(at: now), halfMark: true)
            endsText(end, now: now)
                .diInterfaceFont(.caption, weight: .medium, scaledSize: readsUrdu ? nil : 12.5)
                .foregroundStyle(ink.soft)
                .padding(.top, 4)
            if let ramadan = viewModel.ramadanCountdown {
                ramadanLine(ramadan, now: now)
            }
            Button {
                DIHaptics.success()
                mark(focus.prayer, .prayed)
            } label: {
                Label("I prayed", systemImage: "checkmark")
                    .diInterfaceFont(.subheadline, weight: .bold, scaledSize: readsUrdu ? nil : 15.5)
                    .foregroundStyle(ink.dark ? TodayGradients.onGold : Color.white)
                    .padding(.horizontal, 30)
                    .frame(minHeight: 46)
                    .background(
                        Capsule().fill(ink.dark ? TodayGradients.gold : TodayGradients.emerald)
                    )
                    .overlay(Capsule().stroke(Color.white.opacity(ink.dark ? 0.45 : 0.3), lineWidth: 1).blendMode(.overlay))
                    .diShimmer()
                    .clipShape(Capsule())
                    .shadow(color: ink.dark ? DIColor.goldGlow.opacity(0.40) : Color(hex: 0x0B7250).opacity(0.35), radius: 10, y: 4)
                    .contentShape(Capsule())
            }
            .buttonStyle(DIPressableStyle())
            .accessibilityIdentifier("today.prayer-focus.prayed")
            .padding(.top, readsUrdu ? 14 : 10)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 6)
    }

    /// When the window ends; a window that runs past midnight says tomorrow.
    private func endsText(_ end: Date, now: Date) -> Text {
        guard look != .fullPicture else { return Text("Ends \(viewModel.timeText(end))") }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.isDate(end, inSameDayAs: now)
            ? Text("Ends at \(viewModel.timeText(end))")
            : Text("Ends tomorrow at \(viewModel.timeText(end))")
    }

    /// Next: the next prayer, its countdown and the line of the wait, and the
    /// last prayer before it with its mark.
    private func nextRow(_ focus: PrayerFocus, now: Date) -> some View {
        VStack(spacing: readsUrdu ? 2 : 4) {
            Text("Next prayer")
                .diInterfaceFont(.footnote, weight: .bold, scaledSize: readsUrdu ? nil : 13)
                .tracking(readsUrdu ? 0 : 1.6)
                .textCase(readsUrdu ? nil : .uppercase)
                .foregroundStyle(ink.soft)
                .accessibilityIdentifier("today.prayer-focus.next")
            nameRow(focus.prayer, countdownTo: focus.prayer.time, now: now)
                .accessibilityElement(children: .combine)
            bigTime(focus.prayer.time)
            if let ramadan = viewModel.ramadanCountdown {
                ramadanLine(ramadan, now: now)
            }
            progressLine(fraction: Self.fraction(of: focus, now: now, viewModel: viewModel), halfMark: false)
            if let last = focus.last {
                lastPrayer(last)
                    .padding(.top, 12)
            }
        }
        .frame(maxWidth: .infinity).padding(.vertical, 6)
    }

    /// The prayer's name, a gold hairline, and its time; stacked when they
    /// do not fit side by side.
    /// With `countdownTo`, the time left to it stands where the time stood.
    private func nameRow(_ time: WidgetPrayerTime, countdownTo: Date? = nil, now: Date = Date()) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                prayerName(time)
                Rectangle().fill(ink.gold.opacity(0.55)).frame(width: 1, height: 24).accessibilityHidden(true)
                besideName(time, countdownTo: countdownTo, now: now)
            }
            VStack(spacing: 4) { prayerName(time); besideName(time, countdownTo: countdownTo, now: now) }
        }
        .padding(.vertical, readsUrdu ? 2 : 0)
    }

    private func prayerName(_ time: WidgetPrayerTime) -> some View {
        Text(LocalizedStringKey(time.displayName))
            .diInterfaceFont(.largeTitle, weight: .semibold, scaledSize: readsUrdu ? prayerNameSize * 0.8 : prayerNameSize)
            .tracking(readsUrdu ? 0 : -0.6)
            .foregroundStyle(ink.ink)
    }

    @ViewBuilder
    private func besideName(_ time: WidgetPrayerTime, countdownTo: Date?, now: Date) -> some View {
        if let countdownTo {
            timer(to: countdownTo, now: now)
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(ink.gold)
                .accessibilityLabel(Text(verbatim: viewModel.timeText(time.time)))
        } else {
            prayerTime(time.time)
        }
    }

    /// The prayer's time, large and light where the countdown stood.
    private func bigTime(_ time: Date) -> some View {
        TodayClockText(text: viewModel.timeText(time), size: countdownSize, weight: .light, color: ink.ink)
            .shadow(color: ink.dark ? Color(hex: 0xFBCE54).opacity(0.22) : Color.white.opacity(0.9), radius: ink.dark ? 12 : 9)
            .minimumScaleFactor(0.6)
            .accessibilityHidden(true)
    }

    /// A time as it reads in both languages: 6:29 PM, the AM or PM smaller.
    private func prayerTime(_ time: Date) -> some View {
        TodayClockText(text: viewModel.timeText(time), size: 19, weight: .medium, color: ink.gold)
    }

    /// The line of the window or the wait: a 2 pt track 40 pt in from each
    /// side, its gold fill with a pulsing tip, and the half mark of a
    /// window. The half mark stands in the middle in either direction.
    private func progressLine(fraction: Double, halfMark: Bool) -> some View {
        TodayProgressLine(fraction: fraction, halfMark: halfMark, ink: ink)
            .frame(height: 10)
            .padding(.horizontal, 40)
            .padding(.top, 8)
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
        .foregroundStyle(ink.goldHi)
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
        let pill = HStack(spacing: 7) {
            PrayerMarkBadge(mark: mark, surface: ink.dark ? .hero : .glass, size: 17)
            Text("Last prayer")
                .foregroundStyle(ink.soft)
                .diWholeInk(evenWhenShrinking: readsUrdu)
            Text(LocalizedStringKey(last.displayName))
                .fontWeight(.bold)
                .foregroundStyle(ink.ink)
                .diWholeInk(evenWhenShrinking: readsUrdu)
            Text(verbatim: viewModel.timeText(last.time))
                .monospacedDigit()
                .foregroundStyle(ink.gold)
            Text(verbatim: "·")
                .foregroundStyle(ink.soft.opacity(0.6))
            Text(LocalizedStringKey(Self.word(for: mark)))
                .foregroundStyle(ink.soft)
                .diWholeInk(evenWhenShrinking: readsUrdu)
            if mark == .unmarked {
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(ink.gold)
            }
        }
        .diInterfaceFont(.caption, weight: .medium)
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .padding(.leading, 9)
        .padding(.trailing, 14)
        .padding(.vertical, 7)
        .frame(minHeight: 36)
        .background(Capsule().fill(ink.dark ? Color.white.opacity(0.08) : Color.white.opacity(0.7)))
        .overlay(Capsule().stroke(mark == .unmarked
                                  ? (ink.dark ? Color(hex: 0xFBCE54).opacity(0.85) : Color(hex: 0xC6A253))
                                  : ink.glassEdge.opacity(ink.dark ? 0.6 : 1), lineWidth: 1))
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

    /// Marks one of the page's prayers; the page moves on as the mark lands.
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
        .font(.system(size: viewModel.ramadanCountdown == nil ? countdownSize : 26, weight: .light))
        .tracking(viewModel.ramadanCountdown == nil ? -1 : 0)
        .foregroundStyle(ink.ink)
        .shadow(color: ink.dark ? Color(hex: 0xFBCE54).opacity(0.22) : Color.white.opacity(0.9), radius: ink.dark ? 12 : 9)
        .lineLimit(1)
        .minimumScaleFactor(0.6)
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
        .foregroundStyle(ink.dark ? ink.soft : DIColor.textMuted)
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
            .diInterfaceFont(readsUrdu ? .subheadline : .footnote, weight: .bold)
            .foregroundStyle(ink.dark ? Color(hex: 0xE9CE86) : DIColor.primary)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(DIPressableStyle())
    }
}

// MARK: - Pieces of the prayer block

/// A time that reads the same in both languages: the hours and minutes, and
/// AM or PM at 0.72 of their size.
struct TodayClockText: View {
    let text: String
    var size: CGFloat
    var weight: Font.Weight = .semibold
    var color: Color

    var body: some View {
        let parts = Self.split(text)
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(verbatim: parts.time)
                .font(.system(size: size, weight: weight).monospacedDigit())
            if let suffix = parts.suffix {
                Text(verbatim: suffix)
                    .font(.system(size: (size * 0.72).rounded(), weight: weight))
                    .opacity(0.9)
            }
        }
        .foregroundStyle(color)
        .environment(\.layoutDirection, .leftToRight)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: text))
    }

    /// "6:29 PM" as ("6:29", "PM"); a time without a suffix stays whole.
    static func split(_ text: String) -> (time: String, suffix: String?) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard let space = trimmed.lastIndex(where: { $0 == " " || $0 == "\u{202F}" || $0 == "\u{00A0}" }) else {
            return (trimmed, nil)
        }
        let suffix = String(trimmed[trimmed.index(after: space)...])
        guard !suffix.isEmpty, suffix.allSatisfy({ $0.isLetter || $0 == "." }) else { return (trimmed, nil) }
        return (String(trimmed[..<space]), suffix)
    }
}

/// The line under the countdown: its track, its gold fill with a glowing
/// tip that pulses, and the window's half mark.
struct TodayProgressLine: View {
    let fraction: Double
    let halfMark: Bool
    let ink: TodaySceneInk

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    var body: some View {
        GeometryReader { geometry in
            let value = min(max(fraction.isFinite ? fraction : 0, 0), 1)
            let filled = geometry.size.width * value
            ZStack(alignment: .leading) {
                Capsule().fill(ink.track).frame(height: 2)
                Capsule().fill(ink.fill).frame(width: filled, height: 2)
                    .shadow(color: ink.tip, radius: 4)
                Circle()
                    .fill(Color(hex: 0xFFF4CF))
                    .frame(width: 8, height: 8)
                    .shadow(color: ink.tip, radius: pulse ? 8 : 3)
                    .scaleEffect(pulse ? 1.15 : 0.9)
                    .offset(x: filled - 4)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .center) {
                if halfMark {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(ink.goldHi)
                        .frame(width: 2, height: 8)
                }
            }
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) { pulse = true }
        }
    }
}

/// Behind the prayer: a gold octagram turning, a still one inside it, and a
/// soft aurora, all quiet.
struct TodayPrayerHalo: View {
    let ink: TodaySceneInk

    var body: some View {
        ZStack {
            Ellipse()
                .fill(ink.dark ? Color(red: 14 / 255, green: 138 / 255, blue: 96 / 255).opacity(0.42)
                                : Color(red: 1, green: 250 / 255, blue: 236 / 255).opacity(0.85))
                .frame(width: 300, height: 190)
                .blur(radius: 26)
            TodayTurningOctagram(size: 250, color: ink.patternInk, lineWidth: 1.75, period: 120)
                .opacity(ink.dark ? 0.16 : 0.22)
            TodayTurningOctagram(size: 150, color: ink.patternInk, lineWidth: 1.75, turns: false)
                .opacity(ink.dark ? 0.10 : 0.16)
        }
        .frame(width: 10, height: 10)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - The five prayers

/// The five prayers of the day on one connected line in a glass strip, with
/// their times. The prayer the page shows (Now or Next) is lit with a
/// pulsing halo; the line fills up to where the day has got. A tap moves a
/// prayer's mark on (not marked, prayed, in congregation, qaza, and round
/// again), saved as the tracker always has. At the largest text sizes the
/// prayers stand one under another.
@MainActor
struct TodayHeroPrayerChips<Footer: View>: View {
    let viewModel: PrayerViewModel
    let schedule: PrayerDaySchedule
    /// The prayer the page shows; nil leaves the next prayer glowing.
    var featured: WidgetPrayerTime? = nil
    var featuredIsNow = false
    /// How far through its window (Now) or its wait (Next) the page's prayer is.
    var fraction: Double = 0
    /// On the theme's card: no glass of its own, a hairline above instead.
    var onCard = false
    @ViewBuilder var footer: () -> Footer
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var colorScheme

    private var ink: TodaySceneInk { TodaySceneInk(colorScheme) }

    var body: some View {
        VStack(spacing: 0) {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: 6) {
                    ForEach(Prayer.obligatory) { prayer in chip(prayer) }
                }
            } else {
                ZStack(alignment: .top) {
                    line
                    HStack(spacing: 2) {
                        ForEach(Prayer.obligatory) { prayer in chip(prayer) }
                    }
                }
            }
            Rectangle().fill(ink.track).frame(height: 1)
                .padding(.horizontal, 8)
                .padding(.top, 10)
                .padding(.bottom, 4)
                .accessibilityHidden(true)
            footer()
                .padding(.horizontal, 6)
        }
        .padding(.top, 10)
        .padding(.horizontal, 8)
        .padding(.bottom, 6)
        .modifier(TodayStripGlass(dark: ink.dark, bare: onCard))
    }

    /// The index (0 to 4) of the page's prayer among the five.
    private var featuredIndex: Int? {
        guard let featured else { return nil }
        return Prayer.obligatory.firstIndex { $0.rawValue == featured.prayerKey }
    }

    /// The connected line through the five marks, filled to the page's
    /// prayer: up to it while Next, a half step past it while Now.
    private var line: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let start = width * 0.1
            let span = width * 0.8
            let steps: Double = {
                guard let index = featuredIndex else { return 0 }
                let value = featuredIsNow ? Double(index) + fraction * 0.5 : Double(index) - 1 + fraction
                return min(max(value, 0), 4)
            }()
            ZStack(alignment: .leading) {
                Capsule().fill(ink.track).frame(width: span, height: 2).offset(x: start)
                Capsule()
                    .fill(LinearGradient(colors: [ink.fill, Color(hex: 0xFBCE54)], startPoint: .leading, endPoint: .trailing))
                    .frame(width: span * steps / 4, height: 2)
                    .shadow(color: Color(hex: 0xFBCE54).opacity(0.7), radius: 5)
                    .offset(x: start)
            }
            .frame(height: 2)
            .offset(y: 17)
        }
        .frame(height: 36)
        .accessibilityHidden(true)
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
        let urdu = DIBrand.readsUrdu(locale)
        return Button {
            DIHaptics.soft()
            Task { await viewModel.cycleCompletion(for: prayer) }
        } label: {
            let content = Group {
                ZStack {
                    Circle().fill(ink.node).frame(width: 24, height: 24)
                    PrayerMarkBadge(mark: mark, surface: ink.dark ? .hero : .glass, size: 24, emphasised: isNext)
                    if isNext { TodayStripHalo() }
                }
                .frame(width: 24, height: 24)
                .padding(.bottom, urdu ? 2 : 7)
                Text(LocalizedStringKey(prayer.englishName))
                    .diInterfaceFont(urdu ? .footnote : .caption, weight: .semibold,
                                     wholeInkEvenWhenShrinking: true)
                    .foregroundStyle(isNext ? ink.ink : ink.soft)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if let time {
                    TodayClockText(text: viewModel.timeText(time), size: 16, weight: .bold,
                                   color: isNext ? ink.goldHi : ink.ink)
                }
            }
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    HStack(spacing: 12) { content }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                } else {
                    VStack(spacing: urdu ? 0 : 2) { content }
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.top, 6)
            .padding(.bottom, 9)
            .background {
                if isNext {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(LinearGradient(
                            colors: ink.dark
                                ? [Color.white.opacity(0.16), Color.white.opacity(0.05)]
                                : [Color.white.opacity(0.95), Color(red: 1, green: 248 / 255, blue: 230 / 255).opacity(0.75)],
                            startPoint: UnitPoint(x: 0.41, y: 0), endPoint: UnitPoint(x: 0.59, y: 1)))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(ink.dark ? Color(hex: 0xFBCE54).opacity(0.85) : Color(hex: 0xC6A253), lineWidth: 1))
                        .shadow(color: Color(hex: 0xFBCE54).opacity(0.30), radius: 9)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(DIPressableStyle())
        .accessibilityLabel(PrayerMarkText.accessibilityLabel(prayer: prayer, completion: mark))
        .accessibilityValue(time.map { Text(verbatim: viewModel.timeText($0)) } ?? Text(verbatim: ""))
        .accessibilityHint(Text("Double tap to change how this prayer is marked."))
        .accessibilityIdentifier("today.chip.\(prayer.rawValue)")
    }
}

/// The pulsing gold halo round the lit prayer's mark.
private struct TodayStripHalo: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var on = false

    var body: some View {
        Circle()
            .stroke(Color(hex: 0xFBCE54).opacity(0.6), lineWidth: 1)
            .frame(width: 36, height: 36)
            .shadow(color: Color(hex: 0xFBCE54).opacity(0.55), radius: on ? 9 : 4)
            .opacity(reduceMotion ? 1 : (on ? 1 : 0.55))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true)) { on = true }
            }
    }
}

/// The strip's glass: white glass on the emerald night, bright frosted glass
/// by day, with a highlight along its top.
private struct TodayStripGlass: ViewModifier {
    let dark: Bool
    var bare = false

    @ViewBuilder
    func body(content: Content) -> some View {
        if bare {
            content
                .overlay(alignment: .top) {
                    Rectangle().fill(TodaySceneInk(dark ? .dark : .light).track).frame(height: 1).accessibilityHidden(true)
                }
        } else {
            glass(content)
        }
    }

    private func glass(_ content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        return content
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial).opacity(dark ? 0.35 : 0.8)
                    shape.fill(LinearGradient(
                        colors: dark
                            ? [Color.white.opacity(0.10), Color.white.opacity(0.04)]
                            : [Color.white.opacity(0.78), Color.white.opacity(0.52)],
                        startPoint: UnitPoint(x: 0.41, y: 0), endPoint: UnitPoint(x: 0.59, y: 1)))
                }
                .shadow(color: dark ? Color.black.opacity(0.35) : Color(hex: 0x064B34).opacity(0.13), radius: 20, y: 18)
            }
            .overlay(shape.stroke(dark ? Color.white.opacity(0.14) : Color.white.opacity(0.95), lineWidth: 1))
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

/// The emerald surface of the prayer's place before a place is set, or when
/// the times cannot be worked out: the emerald hero with its time-of-day
/// gradient, a gold edge, and the gold octagram turning slowly at its corner.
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
