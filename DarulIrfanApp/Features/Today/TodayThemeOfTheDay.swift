import SwiftUI

// The Topics on Today. They left Discover's switch for a section at the foot
// of Today (owner, 2026-12-08: "Remove Topics from the menu and move it to
// Today main page"); later that day the owner kept only the Theme of the day
// there, alone under the prayer card where Personal Zikr's card was, drawn
// with the Topics page's own card (`ThemeOfTheDayCard`). The Topics page
// stays where it was besides: in All tools, on the Qur'an's topics card and
// in search; a link that asks for the topics opens it over Today.

/// The rules of the Topics on Today.
enum TodayTopics {
    /// Whether a link is Today's to open as the Topics page. It was
    /// Discover's while the Topics were a section there.
    static func opens(_ route: AppRoute?) -> Bool {
        route == AppRoute.topics
    }
}

/// The Theme of the day under Today's prayer card, as the Topics page shows
/// it: it opens the theme's verses, hadith, books and bayans. Today shows it
/// only when the themes could be read (`ThemeOfTheDay.topic(from:)`), so
/// there is never an empty box.
@MainActor
struct TodayThemeOfTheDay: View {
    let topic: Topic
    let dependencies: AppDependencies
    let appState: AppState

    var body: some View {
        NavigationLink {
            TopicDetailView(topic: topic, dependencies: dependencies, appState: appState)
        } label: {
            ThemeOfTheDayCard(topic: topic, language: appState.settings.language)
        }
        .buttonStyle(DIPressableStyle())
        .accessibilityIdentifier("today-theme-of-the-day")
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
