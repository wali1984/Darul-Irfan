import SwiftUI

// The Topics on Today. They left Discover's switch for a section at the foot
// of Today (owner, 2026-12-08: "Remove Topics from the menu and move it to
// Today main page"); later that day the owner kept only the Theme of the day
// there, under the prayer card, drawn with the Topics page's own card. On
// 9 December 2026 (owner's list, item 7: "Theme of the DAY card looks like
// that this doesnt belong here. Can you redesign it so it looks needed at
// Todays page") it took Today's own look (`TodayThemeCard`), and on 10
// December it moved to just below Today's Light (owner: "Move Today "Theme
// of the day" card below Today's light"); the Topics page keeps its emerald
// card (`ThemeOfTheDayCard`). The Topics page stays where it was besides: in
// All tools, on the Qur'an's topics card and in search; a link that asks for
// the topics opens it over Today.

/// The rules of the Topics on Today.
enum TodayTopics {
    /// Whether a link is Today's to open as the Topics page. It was
    /// Discover's while the Topics were a section there.
    static func opens(_ route: AppRoute?) -> Bool {
        route == AppRoute.topics
    }
}

/// The Theme of the day on Today, just below Today's Light: the whole card
/// opens the theme's verses, hadith, books and bayans. Today shows it only
/// when the themes could be read (`ThemeOfTheDay.topic(from:)`), so there is
/// never an empty box.
@MainActor
struct TodayThemeOfTheDay: View {
    let topic: Topic
    let dependencies: AppDependencies
    let appState: AppState

    var body: some View {
        NavigationLink {
            TopicDetailView(topic: topic, dependencies: dependencies, appState: appState)
        } label: {
            TodayThemeCard(topic: topic, language: appState.settings.language)
        }
        .buttonStyle(DIPressableStyle())
        .accessibilityIdentifier("today-theme-of-the-day")
    }
}

/// The card in the look of Today's Light: the daily cards' paper glass, a
/// gold head with the theme's glyph on an orb, the theme's name (its Urdu
/// name under it when the app is not in Urdu), how many ayat and hadith the
/// theme gathers, and Open. VoiceOver reads it as one button: the head, the
/// name and the count.
struct TodayThemeCard: View {
    let topic: Topic
    let language: AppLanguage

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: DISpacing.sm) {
                TodayEyebrow(titleKey: "Theme of the day", isHeader: false)
                Spacer(minLength: DISpacing.sm)
                TodayOrbIcon(systemImage: topic.systemIcon)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: topic.name(for: language))
                    .diInterfaceFont(.title2, weight: .heavy)
                    .foregroundStyle(DIColor.textPrimary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                if let urduName {
                    Text(verbatim: urduName)
                        .font(DIFont.urduBody(scale: 0.85))
                        .foregroundStyle(DIColor.textMuted)
                        .environment(\.layoutDirection, .rightToLeft)
                        .diWholeInk()
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DISpacing.sm) {
                    counts
                    Spacer(minLength: DISpacing.sm)
                    open
                }
                VStack(alignment: .leading, spacing: DISpacing.sm) {
                    counts
                    open
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { TodayLightCardBackground() }
        .todayGlassChrome(cornerRadius: 28)
        .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    /// The Urdu name, under the English one when the app is not in Urdu.
    private var urduName: String? {
        guard language.contentLanguageCode != "ur", let urdu = topic.nameUrdu, !urdu.isEmpty else { return nil }
        return urdu
    }

    @ViewBuilder
    private var counts: some View {
        if let line = TodayThemeCounts.line(for: topic) {
            Text(verbatim: line)
                .diInterfaceFont(.footnote, weight: .semibold)
                .foregroundStyle(DIColor.textMuted)
        }
    }

    /// What the card does, shown; the card itself is the button.
    private var open: some View {
        TodayPill(titleKey: "Open", kind: .emerald)
            .accessibilityHidden(true)
    }
}

/// The Theme of the day's quiet count: "6 ayahs · 3 hadith". It counts what
/// the theme's page lists, a reference to ayat (a range as one) and a
/// narration each. One of either reads in the singular, and a kind with none
/// is left out; with neither there is no line.
enum TodayThemeCounts {
    enum Part: Equatable {
        case ayat(Int)
        case hadith(Int)
    }

    static func parts(for topic: Topic) -> [Part] {
        parts(ayat: topic.ayahRefs.compactMap { AyahRef($0) }.count, hadith: topic.hadithRefs?.count ?? 0)
    }

    static func parts(ayat: Int, hadith: Int) -> [Part] {
        var shown: [Part] = []
        if ayat > 0 { shown.append(.ayat(ayat)) }
        if hadith > 0 { shown.append(.hadith(hadith)) }
        return shown
    }

    /// One part in the app's language, the number in Western digits in every
    /// language (`GoalText.format`).
    static func text(_ part: Part, inUse strings: Bundle = .main) -> String {
        switch part {
        case .ayat(let count):
            return count == 1 ? GoalText.format("1 ayah", inUse: strings) : GoalText.format("%lld ayahs", count, inUse: strings)
        case .hadith(let count):
            return count == 1 ? GoalText.format("1 hadith", inUse: strings) : GoalText.format("%lld hadith", count, inUse: strings)
        }
    }

    static func line(for topic: Topic, inUse strings: Bundle = .main) -> String? {
        line(parts(for: topic), inUse: strings)
    }

    /// The parts on one line, or nothing when there are none.
    static func line(_ shown: [Part], inUse strings: Bundle = .main) -> String? {
        shown.isEmpty ? nil : shown.map { text($0, inUse: strings) }.joined(separator: " · ")
    }
}

/// Opens the Topics page over Today when a notification or a link asks for
/// the topics ("darulirfan://topics"). The tab bar has moved to Today by
/// then (`RootView`); the request is taken here, once, on appear and on each
/// new request.
@MainActor
struct TodayTopicsLink: ViewModifier {
    let dependencies: AppDependencies
    let appState: AppState
    @State private var isOpen = false

    func body(content: Content) -> some View {
        content
            .navigationDestination(isPresented: $isOpen) {
                TopicsBrowseView(dependencies: dependencies, appState: appState)
            }
            .onAppear(perform: follow)
            .onChange(of: DeepLinkRouter.shared.requestCount) { _, _ in follow() }
    }

    private func follow() {
        let router = DeepLinkRouter.shared
        guard TodayTopics.opens(router.pending) else { return }
        router.clear(.topics)
        isOpen = true
    }
}
