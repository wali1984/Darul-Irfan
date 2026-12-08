import SwiftUI

// The Topics on Today (owner, 2026-12-08: "Remove Topics from the menu and
// move it to Today main page"). They left Discover's switch for a section of
// their own at the foot of Today: the theme of the day, the first themes and
// the rest one tap away, drawn with the Topics page's own pieces
// (`TopicsSection`). The Topics page stays where it was besides: in All
// tools, on the Qur'an's topics card and in search; a link that asks for the
// topics opens it over Today.

/// The rules of the Topics on Today.
enum TodayTopics {
    /// How many themes Today lists before "All themes": three rows of two.
    static let previewCount = 6

    /// Whether a link is Today's to open as the Topics page. It was
    /// Discover's while the Topics were a section there.
    static func opens(_ route: AppRoute?) -> Bool {
        route == AppRoute.topics
    }
}

/// Today's last section: its title, then the theme of the day and the
/// themes. Each opens its verses, hadith, books and bayans, as on the Topics
/// page.
@MainActor
struct TodayTopicsSection: View {
    let dependencies: AppDependencies
    let appState: AppState
    @State private var viewModel = TopicsBrowseViewModel()

    var body: some View {
        VStack(alignment: .leading, spacing: DISpacing.md) {
            TodaySectionTitle(titleKey: "Topics", systemImage: "lightbulb")
                .accessibilityIdentifier("today-topics")
            TopicsSection(
                viewModel: viewModel,
                dependencies: dependencies,
                appState: appState,
                previewCount: TodayTopics.previewCount
            )
        }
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
