import SwiftUI

/// Today (board Main, and TodayDark while Daily Zikr is live): the app's
/// first screen. The large title with the Gregorian and Hijri dates under
/// it; a live strip only while a session is on air; the prayer card (the
/// prayer whose time it is or the next, its countdown, the five prayers to
/// mark, and the way to every time and alert); the tool orbs, My Day first;
/// Today's Light, the six daily cards in one place; the Theme of the day,
/// alone, in Today's own look and just below Today's Light (owner, 8
/// December 2026: the Topics section left Today; 9 December, item 7: the
/// card redesigned; 10 December: "Move Today "Theme of the day" card below
/// Today's light"); and where reading and listening left off. The
/// Topics page is in All tools, on the Qur'an's topics card and in search.
/// The times list, the bells, the method, the Ramadan card and the tracker
/// for earlier days are on the Prayer times page the prayer card opens.
struct PrayerTabView: View {
    private let dependencies: AppDependencies
    private let appState: AppState
    @State private var viewModel: PrayerViewModel
    @State private var liveModel: TodayLiveModel
    @State private var isSearchPresented = false
    @State private var isRefreshing = false
    @State private var dailyModel: TodayDailyViewModel
    /// The themes, for the Theme of the day below Today's Light.
    @State private var topics = TopicsBrowseViewModel()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(dependencies: AppDependencies, appState: AppState) {
        self.dependencies = dependencies
        self.appState = appState
        _dailyModel = State(initialValue: TodayDailyViewModel(appState: appState, quranRepository: dependencies.quranRepository, hadithRepository: dependencies.hadithRepository))
        _viewModel = State(initialValue: PrayerViewModel(dependencies: dependencies, appState: appState))
        _liveModel = State(initialValue: TodayLiveModel(platform: dependencies.officialPlatform))
    }

    /// The page's width, for two columns on iPad.
    @State private var pageWidth: CGFloat = 0
    /// From this width Today stands in two columns (iPad, both ways round).
    static let twoColumnWidth: CGFloat = 760

    /// Only while Our Sheikh's Daily Zikr or Tahajjud zikr is live.
    @ViewBuilder private var liveStrip: some View {
        if let strip = liveModel.strip {
            TodayOfficialSection(strip: strip)
                .transition(.opacity)
        }
    }

    /// The prayer card, what is coming, and the tools.
    @ViewBuilder private var prayerColumn: some View {
        // The language menu and Search sit in its header, as round glass
        // buttons (the Markaz look): one tap from the first screen, as before.
        TodayHeroView(
            viewModel: viewModel,
            dependencies: dependencies,
            appState: appState,
            language: languageBinding,
            onSearch: { isSearchPresented = true }
        )
        .diAppear()
        TodayUpcomingCard(dependencies: dependencies, appState: appState, liveShown: liveModel.strip != nil)
        TodayQuickTools(dependencies: dependencies, appState: appState)
            .diAppear(delay: 0.05)
        // Offered once: how to put the widgets on the Lock and Home Screens.
        TodayWidgetOffer(hasPlace: appState.activePlace != nil)
    }

    /// Today's Light and, just below it in its look (owner, 10 December
    /// 2026), the Theme of the day; nothing while the themes cannot be read.
    @ViewBuilder private var lightColumn: some View {
        TodayDailySection(appState: appState, dependencies: dependencies, viewModel: dailyModel)
            .diAppear(delay: 0.10)
        if let theme = ThemeOfTheDay.topic(from: topics.topics) {
            TodayThemeOfTheDay(topic: theme, dependencies: dependencies, appState: appState)
                .diAppear(delay: 0.12)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                Group {
                    if pageWidth >= Self.twoColumnWidth {
                        // iPad: the prayer and the tools on the left, Today's
                        // Light and the Theme of the day beside them.
                        HStack(alignment: .top, spacing: DISpacing.lg) {
                            VStack(alignment: .leading, spacing: DISpacing.md) {
                                liveStrip
                                prayerColumn
                                TodayContinueCard(dependencies: dependencies)
                            }
                            .frame(maxWidth: .infinity)
                            VStack(alignment: .leading, spacing: DISpacing.md) {
                                lightColumn
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .frame(maxWidth: 1180)
                        .frame(maxWidth: .infinity)
                    } else {
                        VStack(alignment: .leading, spacing: DISpacing.md) {
                            liveStrip
                            prayerColumn
                            lightColumn
                            TodayContinueCard(dependencies: dependencies)
                        }
                        .diResponsiveWidth()
                    }
                }
                .padding(DISpacing.md)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: liveModel.strip)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { pageWidth = $0 }
            // The Markaz look: the Day or Night ground with its aurora,
            // pattern and turning octagram; the painting's own colours run
            // behind Today's top (TodayHeroView).
            .background {
                if AppLookStore.shared.look == .fullPicture {
                    ZStack {
                        TodayMarkazGround()
                        TodayPageGlow()
                    }
                } else {
                    TodayLookGround(look: AppLookStore.shared.look)
                }
            }
            .diScreenBackground()
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            // No bar on Today's first page: its top is the scene's header.
            // Pages it opens keep their own bars.
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $isSearchPresented) {
                GlobalSearchView(dependencies: dependencies, appState: appState)
            }
            // A link that asks for the topics opens their page here.
            .modifier(TodayTopicsLink(dependencies: dependencies, appState: appState))
            .task {
                if !topics.loaded { topics.load() }
                await viewModel.refresh()
            }
            // The live strip follows the live state while Today is on
            // screen and the app is in front.
            .task(id: scenePhase == .active) {
                guard scenePhase == .active else { return }
                await liveModel.follow()
            }
            .refreshable {
                guard !isRefreshing else { return }
                isRefreshing = true
                defer { isRefreshing = false }
                await viewModel.refresh()
                await dailyModel.loadMedia()
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .active {
                    Task { await viewModel.refresh() }
                }
            }
            .onChange(of: appState.settings) {
                Task { await viewModel.refresh() }
            }
            // A mark written elsewhere (a notice's button, My Day): the
            // prayer card and the tracker read the marks again. The view
            // model's own are on screen already.
            .onReceive(NotificationCenter.default.publisher(for: .devotionalMarksChanged)) { notification in
                guard !DevotionalMarks.isOwn(notification, of: viewModel) else { return }
                Task {
                    await viewModel.refresh()
                    await viewModel.reloadTrackerWeek()
                }
            }
        }
    }

    private var languageBinding: Binding<AppLanguage> {
        Binding(
            get: { appState.settings.language },
            set: { language in Task { await appState.updateSettings { $0.language = language } } }
        )
    }
}
