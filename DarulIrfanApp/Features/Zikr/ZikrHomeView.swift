import SwiftUI
import UIKit

/// The Zikr tab: practice, live sessions and the member's own zikr. At its
/// head the day's ayah, hadith and saying on Zikr from the pool the Markaz
/// keeps (Qur'an 13:28 while the pool has nothing to show); then the Our
/// Sheikh card, one card for Daily Zikr and the Tahajjud zikr, both joined on
/// Our Sheikh's live stage with the app's own live sound; Personal zikr;
/// the Shajra; Self-accountability (Muhasba), which opens My Day; any
/// halqah where zikr is live now; and the member's own practice (Tasbih and
/// the illustrated Method of Zikr).
@MainActor
struct ZikrHomeView: View {
    @State private var viewModel: ZikrHomeViewModel
    /// The day's items of pool `zikr`, for the panel at the head.
    @State private var poolModel: ZikrPoolPanelModel
    /// The face of that panel asked for. Qur'an whenever the page is opened.
    @State private var poolFace: ZikrPoolFace = .quran
    /// The narration the panel opened in its collection's reader.
    @State private var poolHadith: ZikrPoolHadith?
    @State private var showPoolHadith = false
    /// Set while the reader the panel opened is on top, so coming back from
    /// it finds the face that was left.
    @State private var keepsPoolFace = false
    @State private var presentedVideo: ZikrPresentedVideo?
    @State private var liveAlertsDenied = false
    @State private var isSearchPresented = false
    @State private var isRefreshing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// What a notification or a link asked this screen to show.
    @State private var focus: Focus?
    @State private var focusScrollTask: Task<Void, Never>?
    @State private var personalZikr = false
    @State private var showOurSheikh = false
    /// Our Sheikh's Halqah opens on its live stage with the live sound (a
    /// Join, or a live-zikr notification), not only on its page.
    @State private var joinSheikhLive = false
    @State private var linkedTasbihID: UUID?
    @State private var showLinkedTasbih = false
    @Environment(\.scenePhase) private var scenePhase
    private let dependencies: AppDependencies
    private let appState: AppState
    private let groupService = MemberGroupService()
    /// The copy of the Markaz's pools in use.
    private var pools: ContentPoolsLibrary { .shared }

    private enum Focus: Equatable {
        /// The Daily Zikr broadcast.
        case live
        /// An online zikr session, by its id or a word of it ("tahajjud").
        case session(String)
        /// The screen itself.
        case top
    }

    /// The Our Sheikh card, where a link to the broadcast, to Daily Zikr's
    /// session or to the Tahajjud zikr scrolls.
    private static let liveAnchor = "zikr.live"

    init(dependencies: AppDependencies, appState: AppState) {
        self.dependencies = dependencies
        self.appState = appState
        _viewModel = State(initialValue: ZikrHomeViewModel(
            notifications: dependencies.notifications,
            platform: dependencies.officialPlatform,
            watchSync: dependencies.watchSync,
            prayerCalculation: dependencies.prayerCalculation,
            trackerRepository: dependencies.trackerRepository
        ))
        _poolModel = State(initialValue: ZikrPoolPanelModel(
            quranRepository: dependencies.quranRepository,
            hadithRepository: dependencies.hadithRepository
        ))
    }

    /// Urdu content, including "System" on an Urdu phone, as the readers.
    private var readsUrdu: Bool { appState.settings.language.contentLanguageCode == "ur" }

    var body: some View {
        ScrollViewReader { proxy in
            page
                .onAppear {
                    if let asked = DeepLinkRouter.shared.take(Self.focus(for:)) { focus = asked }
                    scrollToFocus(proxy)
                    // Also on returning from the counters, so the tile shows
                    // the count left there.
                    Task { await viewModel.refreshPractice() }
                    poolPanelAppeared()
                }
                .onChange(of: viewModel.isLoaded) { _, _ in scrollToFocus(proxy) }
                .onDisappear {
                    focusScrollTask?.cancel()
                    focusScrollTask = nil
                }
        }
    }

    private static func focus(for route: AppRoute) -> Focus? {
        switch route {
        case .live: return .live
        case .zikr(let session): return session.map { .session($0) } ?? .top
        default: return nil
        }
    }

    /// Brings what was asked for into view. A session waits for the
    /// schedule, which arrives with the first load.
    private func scrollToFocus(_ proxy: ScrollViewProxy) {
        guard let focus else { return }
        focusScrollTask?.cancel()
        focusScrollTask = nil
        let target: String?
        switch focus {
        case .top:
            target = nil
        case .live:
            target = Self.liveAnchor
        case .session(let name):
            guard viewModel.isLoaded else { return }
            target = ZikrSessionRoles.scrollTarget(
                forSessionNamed: name,
                in: viewModel.sessions,
                cardTarget: Self.liveAnchor
            )
        }
        self.focus = nil
        guard let target else { return }
        focusScrollTask = Task { @MainActor in
            // Once the page is laid out.
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            if reduceMotion { proxy.scrollTo(target, anchor: .top) }
            else { withAnimation(.easeInOut) { proxy.scrollTo(target, anchor: .top) } }
        }
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DISpacing.md) {
                // The page's own heading, where an empty bar stood (the
                // Markaz look); Search moved into it from the bar.
                ZikrTabHeading(dependencies: dependencies, appState: appState) {
                    isSearchPresented = true
                }

                ZikrHeadPanel(
                    shown: poolModel.shown,
                    face: $poolFace,
                    openHadith: { hadith in
                        poolHadith = hadith
                        keepsPoolFace = true
                        showPoolHadith = true
                    },
                    playVideo: { videoID, title in
                        presentedVideo = ZikrPresentedVideo(id: videoID, title: title)
                    }
                )
                .diAppear()

                ourSheikhCard
                    .id(Self.liveAnchor)
                    .diAppear(delay: 0.06)

                if viewModel.isLoaded && viewModel.sessions.isEmpty {
                    scheduleUnavailable
                        .diAppear(delay: 0.1)
                }

                // A session the administrators publish that is neither Daily
                // Zikr nor the Tahajjud zikr keeps a panel of its own.
                ForEach(Array(viewModel.otherSessions.enumerated()), id: \.element.id) { index, session in
                    ZikrSessionPanel(
                        session: session,
                        live: viewModel.live,
                        reminder: reminderBinding(for: session),
                        playVideo: { videoID in playLiveVideo(videoID) }
                    )
                    .id(session.id)
                    .diAppear(delay: 0.1 + 0.04 * Double(index))
                }

                PersonalZikrLink()

                // Under Your Daily Personal Zikr (owner, 9 December 2026).
                ZikrShajraLink()
                    .diAppear(delay: 0.14)

                // Under the Chain of Transmission: My Day (owner's list of
                // 9 December 2026, item 5), in the Chain of Transmission's
                // look with a checklist on its orb (owner, 10 December).
                MuhasbaLink(dependencies: dependencies, appState: appState)
                    .diAppear(delay: 0.15)

                liveHalqahs

                DISectionHeader(titleKey: "Your practice", systemImage: "heart")
                    .padding(.top, DISpacing.xs)
                practiceTiles
                    .diAppear(delay: 0.16)
            }
            .padding(DISpacing.md)
            .diResponsiveWidth()
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $personalZikr) { PersonalZikrView() }
        .navigationDestination(isPresented: $showPoolHadith) {
            if let hadith = poolHadith {
                HadithBookView(
                    book: hadith.book,
                    repository: dependencies.hadithRepository,
                    appState: appState,
                    initialHadith: hadith.id
                )
            }
        }
        .navigationDestination(isPresented: $showOurSheikh) {
            OurSheikhEntryView(service: groupService, dependencies: dependencies, joinLive: joinSheikhLive)
        }
        .navigationDestination(isPresented: $showLinkedTasbih) {
            if let id = linkedTasbihID {
                SavedTasbihView(id: id, trackerRepository: dependencies.trackerRepository, devotionalMetrics: dependencies.devotionalMetrics)
            }
        }
        .onAppear {
            if case .tasbih(let id) = DeepLinkRouter.shared.pending {
                DeepLinkRouter.shared.clear(.tasbih(id: id))
                linkedTasbihID = id
                showLinkedTasbih = true
            }
            if DeepLinkRouter.shared.pending == .personalZikr {
                DeepLinkRouter.shared.clear(.personalZikr)
                personalZikr = true
            }
            if DeepLinkRouter.shared.pending == .sheikhStage {
                DeepLinkRouter.shared.clear(.sheikhStage)
                openSheikh(joinLive: true)
            }
        }
        .diScreenBackground()
        .toolbar(.hidden, for: .navigationBar)
        .task { await viewModel.load() }
        // The full app was switched on or off: the recorded Zikr, which only
        // the full app lists, is read or let go, and the head panel has its
        // three faces or the ayah alone.
        .onChange(of: AppPhase.shared.showsFullApp) { _, _ in
            Task { await viewModel.loadRecordedZikr() }
            poolFace = .quran
            loadPoolPanel()
        }
        // The pools' copy in use changed (the Markaz changed a pool): the
        // panel follows, with nothing said about it.
        .onChange(of: pools.document) { _, _ in loadPoolPanel() }
        // Back in front: a new day's items, when the day has changed.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { loadPoolPanel() }
        }
        // Followed while the app is in front only: in the background, with a
        // lecture playing, this screen kept asking the server for nothing.
        .task(id: scenePhase == .active) {
            guard scenePhase == .active else { return }
            await viewModel.followLiveGroups(service: groupService)
        }
        .task(id: scenePhase == .active) {
            guard scenePhase == .active else { return }
            await viewModel.followLive()
        }
        .refreshable {
            guard !isRefreshing else { return }
            isRefreshing = true
            defer { isRefreshing = false }
            await viewModel.load(forceRefresh: true)
            await viewModel.refreshLiveGroups(service: groupService)
        }
        .alert("Notifications are off", isPresented: $viewModel.showPermissionAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("To receive zikr reminders, please allow notifications for Darul Irfan in iOS Settings.")
        }
        .alert("Notifications are off", isPresented: $liveAlertsDenied) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("To be told when Daily Online Zikr goes live, please allow notifications for Darul Irfan in iOS Settings.")
        }
        .sheet(item: $presentedVideo) { video in
            YouTubePlayerSheet(videoID: video.id, title: video.title)
        }
        .sheet(isPresented: $isSearchPresented) {
            GlobalSearchView(dependencies: dependencies, appState: appState)
        }
    }

    // MARK: - The pool panel

    /// The page came into view: the panel opens on Qur'an, except on the way
    /// back from the reader it opened itself, and the day's items are found
    /// again when the day has changed since they were.
    private func poolPanelAppeared() {
        if keepsPoolFace {
            keepsPoolFace = false
        } else {
            poolFace = .quran
        }
        loadPoolPanel()
    }

    private func loadPoolPanel() {
        let document = pools.document
        let urdu = readsUrdu
        Task { await poolModel.load(document: document, urdu: urdu) }
    }

    // MARK: - Our Sheikh

    /// One card for Daily Zikr and the Tahajjud zikr: live whenever Our
    /// Sheikh's Zikr is, in either session's hours. The screen keeps the live
    /// state current itself (a further session's panel needs it too), so the
    /// card does not ask a second time.
    private var ourSheikhCard: some View {
        let daily = viewModel.dailySession
        let tahajjud = viewModel.tahajjudSession
        return DailyZikrCard(
            broadcast: viewModel.live,
            sheikhLive: viewModel.sheikhLive,
            dailySession: daily,
            tahajjudSession: tahajjud,
            recordings: AppPhase.shared.showsFullApp ? viewModel.recordedZikr : [],
            alertsWhenLive: liveAlertsBinding,
            reminderBeforeDaily: daily.map { reminderBinding(for: $0) },
            reminderBeforeTahajjud: tahajjud.map { reminderBinding(for: $0) },
            join: { openSheikh(joinLive: true) },
            playRecording: { item in
                if let videoID = item.videoID {
                    presentedVideo = ZikrPresentedVideo(id: videoID, title: item.title)
                }
            },
            openSheikh: { openSheikh(joinLive: false) },
            sheikhEndedAt: viewModel.sheikhEndedAt
        )
    }

    /// Our Sheikh's Halqah: with `joinLive`, straight onto its live stage
    /// with the app's own live sound, where Daily Zikr and the Tahajjud zikr
    /// are joined (never Paltalk or YouTube, owner 2026-11-06).
    private func openSheikh(joinLive: Bool) {
        joinSheikhLive = joinLive
        showOurSheikh = true
    }

    private func playLiveVideo(_ videoID: String) {
        presentedVideo = ZikrPresentedVideo(id: videoID, title: DailyZikrPresentation.headline(for: viewModel.live).title)
    }

    // MARK: - Reminders

    /// The official notification when the Zikr goes live, which covers Daily
    /// Zikr and the Tahajjud zikr. It is the same consented choice as
    /// Settings > Official Alerts, offered where it matters.
    private var liveAlertsBinding: Binding<Bool> {
        Binding(
            get: { appState.settings.push.isEnabled && appState.settings.push.topics.contains(.liveZikr) },
            set: { enabled in Task { await setLiveAlerts(enabled) } }
        )
    }

    /// The local reminder before each of a session's starts.
    private func reminderBinding(for session: ZikrSession) -> Binding<Bool> {
        Binding(
            get: { viewModel.isReminderEnabled(session.id) },
            set: { enabled in Task { await viewModel.setReminder(enabled, for: session) } }
        )
    }

    private func setLiveAlerts(_ enabled: Bool) async {
        if enabled {
            guard await dependencies.notifications.requestPermission() else { liveAlertsDenied = true; return }
            await appState.updateSettings {
                $0.push.isEnabled = true
                $0.push.topics.insert(.liveZikr)
                $0.push.consentVersion = PushPreferences.currentConsentVersion
            }
        } else {
            await appState.updateSettings {
                $0.push.topics.remove(.liveZikr)
                $0.push.consentVersion = PushPreferences.currentConsentVersion
            }
        }
        // Registration carries the topics, so a change is sent the same way.
        UIApplication.shared.registerForRemoteNotifications()
    }

    // MARK: - Sections

    private var scheduleUnavailable: some View {
        DIEmptyState(
            systemImage: "clock",
            titleKey: "Schedule not available",
            messageKey: "The online zikr schedule could not be loaded. Check your connection and pull down to try again."
        )
        .diOctagramWatermark(size: 200, opacity: 0.06)
        .frame(maxWidth: .infinity)
        .diGlassPanel(cornerRadius: 26)
    }

    /// Halqah zikr that admins have started in the member's groups, joined
    /// from here as well as from the group itself. Shown only while live; a
    /// session ends only when an admin ends it, never here.
    @ViewBuilder
    private var liveHalqahs: some View {
        let live = PhaseOneRoutes.liveHalqahs(viewModel.liveGroups, fullApp: AppPhase.shared.showsFullApp)
        if !live.isEmpty {
            DISectionHeader(titleKey: "Halqah Zikr live now", systemImage: "person.3.fill")
                .padding(.top, DISpacing.xs)
            ForEach(live) { group in
                NavigationLink {
                    GroupDetailView(group: group, service: groupService, dependencies: dependencies)
                } label: {
                    LiveHalqahRow(group: group)
                }
                .buttonStyle(DIPressableStyle())
            }
        }
    }

    /// Tasbih (the counters) and the illustrated Method of Zikr.
    private var practiceTiles: some View {
        VStack(spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                NavigationLink {
                    if let counter = viewModel.practice?.counter {
                        TasbihCounterView(counter: counter,
                            trackerRepository: dependencies.trackerRepository,
                            devotionalMetrics: dependencies.devotionalMetrics)
                    } else {
                        TasbihListView(
                            trackerRepository: dependencies.trackerRepository,
                            devotionalMetrics: dependencies.devotionalMetrics
                        )
                    }
                } label: {
                    ZikrTasbihTile(practice: viewModel.practice)
                }
                .buttonStyle(DIPressableStyle())
                .accessibilityIdentifier("zikr-tasbih")

                NavigationLink {
                    NativeMethodOfZikrView(readerFontScale: appState.settings.readerFontScale.rawValue)
                } label: {
                    ZikrMethodTile()
                }
                .buttonStyle(DIPressableStyle())
                .accessibilityIdentifier("zikr-method")
            }
            .fixedSize(horizontal: false, vertical: true)
            if viewModel.practice?.counter != nil {
                NavigationLink {
                    TasbihListView(trackerRepository: dependencies.trackerRepository,
                        devotionalMetrics: dependencies.devotionalMetrics)
                } label: { Text("Counters") }
                .buttonStyle(DICompactButtonStyle(minimumHeight: 48))
            }
        }
    }
}

// MARK: - Live halqah zikr

/// A group of the member's where an admin has started zikr; opens the group,
/// whose live card plays it and holds the room.
private struct LiveHalqahRow: View {
    let group: MemberGroup

    var body: some View {
        HStack(spacing: DISpacing.md) {
            DILivePulse(color: DIColor.primary, size: 9)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: group.name)
                    .diInterfaceFont(.headline, design: .serif)
                    .foregroundStyle(DIColor.textPrimary)
                Text("Zikr is live in this halqah. Tap to join.")
                    .diInterfaceFont(.subheadline)
                    .foregroundStyle(DIColor.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.forward")
                .diInterfaceFont(.footnote)
                .foregroundStyle(DIColor.textMuted)
                .accessibilityHidden(true)
        }
        .padding(DISpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .diGlassPanel(cornerRadius: 22)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Video sheet

private struct ZikrPresentedVideo: Identifiable {
    let id: String
    let title: String
}
