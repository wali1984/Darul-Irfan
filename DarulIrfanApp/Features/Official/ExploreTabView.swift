import Observation
import SwiftUI
import UIKit

// MARK: - Sections

/// The Discover tab's three sections, in the order of its switch (owner,
/// 2026-12-08): Silsila, which is the Events section renamed and moved to
/// the left, with the Silsila's pages from the fifth tab; then Bayans and
/// Updates. The Topics moved to Today. The Library moved to Read › Books; the
/// Daily Zikr live card is on the Zikr tab.
enum DiscoverSection: String, CaseIterable, Identifiable, Hashable {
    case silsila
    case bayans
    case updates

    var id: String { rawValue }

    /// The section Discover opens on each time the app is started (owner,
    /// 10 December 2026: "under discover when open bayans tab should be
    /// default open page"). A section chosen while the app is open stays
    /// chosen until it is started again (`DiscoverChoice`); nothing is kept
    /// across launches.
    static let atStart: DiscoverSection = .bayans

    var titleKey: LocalizedStringKey {
        switch self {
        case .silsila: return "Silsila"
        case .bayans: return "Bayans"
        case .updates: return "Updates"
        }
    }
}

extension DiscoverSection {
    /// The section a route opens, when it is one of Discover's. A link to
    /// the events, or to one of them, opens Silsila, where the programmes
    /// are. A library route is not Discover's (the books moved to Read), nor
    /// is a topics route (the Topics moved to Today, which opens their page).
    init?(route: AppRoute) {
        switch route {
        case .media: self = .bayans
        case .updates: self = .updates
        case .events: self = .silsila
        default: return nil
        }
    }
}

/// The Discover section chosen while the app is open: Bayans at each start
/// (`DiscoverSection.atStart`), then the last one chosen, on the switch or by
/// a link or notification that names a section. Held for this run only,
/// outside the views, so another tab and back, or a change of language
/// (which rebuilds the tabs), keeps it, and the next start opens on Bayans
/// again. Nothing about it is stored.
@MainActor
@Observable
final class DiscoverChoice {
    static let shared = DiscoverChoice()

    private(set) var section: DiscoverSection = DiscoverSection.atStart
    /// The link request last followed (`follow`), so each one chooses its
    /// section once.
    @ObservationIgnored private var followedRequest = -1

    func choose(_ section: DiscoverSection) {
        guard section != self.section else { return }
        self.section = section
    }

    /// A link or notification, the router's request number `request`, asked
    /// for `section`: it becomes the choice once per request. A section
    /// picked after it stays picked when Discover is shown again while the
    /// request still waits for the update or programme it names (one
    /// removed, no connection, or left before it loaded), also after a
    /// change of language. True for a request not followed before, for which
    /// Discover goes back to its first page.
    func follow(_ section: DiscoverSection, request: Int) -> Bool {
        guard request != followedRequest else { return false }
        followedRequest = request
        choose(section)
        return true
    }
}

// MARK: - Discover

/// The Discover tab: one large title with Search, and one switch for
/// Silsila, Bayans and Updates (boards/Discover.dc.html, in the owner's
/// order of 2026-12-08).
@MainActor
struct ExploreTabView: View {
    @Environment(\.colorScheme) private var colorScheme
    let dependencies: AppDependencies
    let appState: AppState

    /// The section chosen while the app is open; Bayans at each start.
    private var choice: DiscoverChoice { .shared }
    @State private var showsSearch = false
    /// Changed to bring Discover back to its first page when a link asks
    /// for one of its sections.
    @State private var stackID = UUID()
    // Each section's state lives here, so a look at another section neither
    // loads it again nor forgets the updates read so far.
    @State private var media: MediaViewModel
    @State private var bayanVideos: BayansFeedModel
    @State private var feed: OfficialPlatformViewModel
    @State private var news: UpdatesNewsModel
    @State private var updatesFilter: UpdatesFilter = .all
    @State private var events: EventsHomeViewModel
    /// The Silsila's pages: their favourites and their lists.
    @State private var library: LibraryViewModel

    init(dependencies: AppDependencies, appState: AppState) {
        self.dependencies = dependencies
        self.appState = appState
        _media = State(initialValue: MediaViewModel(
            mediaRepository: dependencies.mediaRepository,
            downloadsRepository: dependencies.downloadsRepository,
            downloadManager: dependencies.downloadManager,
            audioPlayer: dependencies.audioPlayer
        ))
        _bayanVideos = State(initialValue: BayansFeedModel(feed: dependencies.officialPlatform))
        _feed = State(initialValue: OfficialPlatformViewModel(
            feedService: dependencies.officialPlatform,
            liveService: dependencies.officialPlatform
        ))
        _news = State(initialValue: UpdatesNewsModel(
            contentRepository: dependencies.contentRepository,
            eventsRepository: dependencies.eventsRepository
        ))
        _events = State(initialValue: EventsHomeViewModel(eventsRepository: dependencies.eventsRepository))
        _library = State(initialValue: LibraryViewModel(contentRepository: dependencies.contentRepository))
    }

    private var section: DiscoverSection {
        choice.section
    }

    private var sectionBinding: Binding<DiscoverSection> {
        Binding(
            get: { section },
            set: { choice.choose($0) }
        )
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DISpacing.md) {
                    // At the top, where an empty bar stood (the Markaz
                    // look): the sections, with Search beside them.
                    HStack(alignment: .center, spacing: 10) {
                        DISegmentedControl(
                            items: DiscoverSection.allCases,
                            title: { $0.titleKey },
                            selection: sectionBinding,
                            wrapsForLargeText: true
                        )
                        .frame(minHeight: 46)
                        .diGlassPanel(cornerRadius: 24)
                        Button {
                            showsSearch = true
                        } label: {
                            TodayGlassCircle(ink: TodaySceneInk(colorScheme), size: 44) {
                                Image(systemName: "magnifyingglass")
                            }
                        }
                        .buttonStyle(DIPressableStyle())
                        .accessibilityLabel(Text("Search"))
                    }

                    sectionContent
                }
                .padding(DISpacing.md)
                .diResponsiveWidth()
            }
            .diScreenBackground()
            .navigationTitle("").navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showsSearch) {
                GlobalSearchView(dependencies: dependencies, appState: appState)
            }
            .refreshable { await refresh() }
        }
        .id(stackID)
        .onAppear(perform: followRoute)
        .onChange(of: DeepLinkRouter.shared.requestCount) { _, _ in followRoute() }
    }

    @ViewBuilder
    private var sectionContent: some View {
        switch section {
        case .silsila:
            // The centre first, then the Silsila's pages, then the programmes.
            DarulIrfanCentreCard(viewModel: events, appState: appState)
            SilsilaSection(dependencies: dependencies, appState: appState, library: library)
                .diAppear(delay: 0.05)
            EventsSection(viewModel: events, dependencies: dependencies, appState: appState, followsLinks: true)
        case .bayans:
            BayansSection(media: media, feed: bayanVideos, dependencies: dependencies)
        case .updates:
            UpdatesSection(
                feed: feed,
                news: news,
                filter: $updatesFilter,
                dependencies: dependencies,
                appState: appState,
                followsLinks: true
            )
        }
    }

    /// Pull to refresh: the section on screen.
    private func refresh() async {
        switch section {
        case .silsila:
            await events.load()
        case .bayans:
            await media.load()
            await bayanVideos.load(forceRefresh: true)
        case .updates:
            await news.load()
            await feed.load(forceRefresh: true)
        }
    }

    /// A notification or a link asked for one of Discover's sections. Once
    /// per request (`DiscoverChoice.follow`), the tab goes back to its first
    /// page and the section asked for becomes the one chosen while the app is
    /// open; a section picked after that stays picked, though the request may
    /// still wait. An event or an update it names is opened by that section.
    private func followRoute() {
        let router = DeepLinkRouter.shared
        guard let route = router.pending, let target = DiscoverSection(route: route) else { return }
        if choice.follow(target, request: router.requestCount) {
            stackID = UUID()
        }
        if route.eventID == nil && route.updateID == nil { router.clear(route) }
    }
}

// MARK: - Shared pieces

/// Colours the sections share, from the board
/// (parity-spec/redesign/boards/Discover.dc.html).
enum DiscoverStyle {
    /// Small gold text on the ground: #7A5A14 on cream and #E0B75F on the
    /// dark ground, for 4.5:1 contrast.
    static let goldInk = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 224.0 / 255.0, green: 183.0 / 255.0, blue: 95.0 / 255.0, alpha: 1)
            : UIColor(red: 122.0 / 255.0, green: 90.0 / 255.0, blue: 20.0 / 255.0, alpha: 1)
    })

    /// Small gold text on emerald (#FFE3A0).
    static let goldOnEmerald = Color(hex: 0xFFE3A0)

    /// The gold of the board's key buttons.
    static let goldButton = LinearGradient(
        colors: [Color(hex: 0xFFE9A8), Color(hex: 0xE0B75F)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    /// A glossy orb's fill, emerald or gold, lit from the upper left.
    static func orb(gold: Bool) -> RadialGradient {
        RadialGradient(
            colors: gold
                ? [Color(hex: 0xFFE9A8), Color(hex: 0xE0B75F), Color(hex: 0xB48A2C)]
                : [Color(hex: 0x34B98A), Color(hex: 0x0B7250), Color(hex: 0x064B34)],
            center: UnitPoint(x: 0.32, y: 0.26),
            startRadius: 0,
            endRadius: 40
        )
    }

    /// The glyph on an orb.
    static func orbInk(gold: Bool) -> Color {
        gold ? Color(hex: 0x064B34) : Color.white
    }

    /// Letter spacing for small capitals. None in Urdu, whose letters join.
    static func tracking(_ value: CGFloat, in locale: Locale) -> CGFloat {
        locale.language.languageCode?.identifier == "ur" ? 0 : value
    }
}

/// A small gold capital caption on a hero card, such as "CONTINUE LISTENING".
struct DiscoverCaption: View {
    let key: LocalizedStringKey
    var color: Color = DiscoverStyle.goldOnEmerald
    @Environment(\.locale) private var locale

    var body: some View {
        Text(key)
            .diInterfaceFont(.caption2, weight: .heavy)
            .tracking(DiscoverStyle.tracking(1.6, in: locale))
            .textCase(.uppercase)
            .foregroundStyle(color)
    }
}

/// A section's small muted capital heading, such as "REGULAR PROGRAMMES".
struct DiscoverSectionLabel: View {
    let key: LocalizedStringKey
    @Environment(\.locale) private var locale

    var body: some View {
        Text(key)
            .diInterfaceFont(.footnote, weight: .heavy)
            .tracking(DiscoverStyle.tracking(1.2, in: locale))
            .textCase(.uppercase)
            .foregroundStyle(DIColor.textMuted)
            .padding(.horizontal, DISpacing.xs)
            .padding(.top, DISpacing.xs)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A glass row that opens a page: a gold glyph, a title with a line under
/// it, and a chevron ("Browse by year", "Past programmes").
struct DiscoverLinkRow: View {
    let systemImage: String
    let title: Text
    var subtitle: Text?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .diInterfaceFont(.title3, weight: .semibold)
                .foregroundStyle(DIColor.accent)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                title
                    .diInterfaceFont(.subheadline, weight: .bold)
                    .foregroundStyle(DIColor.textPrimary)
                    .multilineTextAlignment(.leading)
                if let subtitle {
                    subtitle
                        .diInterfaceFont(.caption, weight: .medium)
                        .foregroundStyle(DIColor.textMuted)
                        .multilineTextAlignment(.leading)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.forward")
                .diInterfaceFont(.footnote, weight: .bold)
                .foregroundStyle(DIColor.textMuted)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, DISpacing.md)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .diGlassPanel(cornerRadius: 22)
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
