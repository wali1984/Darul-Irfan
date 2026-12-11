import SwiftUI

/// Root shell shown once dependencies are ready: gates on onboarding, then
/// hosts the five-tab navigation with the shared mini audio player bar.
///
/// The fifth tab is More in Phase 1 and Halqah in the full app (`AppPhase`):
/// the same tab and the same page, which shows My Halqahs only in the full
/// app. A link or a notice that names a Halqah lands on that tab's root in
/// Phase 1, or opens the Halqah, as in the full app, for an admin of the
/// Halqah section; Our Sheikh's, which is open to everyone, goes to its live
/// stage on the Zikr tab (`PhaseOneRoutes`). A Halqah opened that way in
/// Phase 1 closes by itself once the phone no longer holds such an admin
/// (`PhaseOneRoutes.keepsLinkedGroup`).
///
/// Five is a hard ceiling, not a preference. iPhone shows at most five tab-bar
/// items and folds everything after that into a system "More" list — with six
/// tabs, Explore vanished from the bar and ended up inside a More within our
/// own More. Quran and Hadith are therefore paired under Read as equals rather
/// than given a tab each; see `ReadTabView`.
@MainActor
struct RootView: View {
    private enum AppTab: String, Hashable { case today, read, zikr, explore, more }
    let dependencies: AppDependencies
    let appState: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Scene storage, not `@State`: changing the language rebuilds this view
    /// with a new identity (`.id(language)` in `ReadyRootView`), and the tab
    /// the person was on must survive that.
    @SceneStorage("root.selectedTab") private var selectedTab: AppTab = .today
    /// Whether the Read tab has been built: from then on it hears the older
    /// notifications itself.
    @State private var readTabShown = false
    /// Changed to bring the Zikr tab back to its own screen, from wherever it
    /// had been taken, when a notification or a link asks for it.
    @State private var zikrStack = UUID()
    /// Changed to bring the Halqah tab back to its root, with the member's
    /// Halqahs at the top, when a notification or a link asks for them.
    @State private var halqahStack = UUID()
    /// A Halqah a notification opened, shown over the Halqah tab. In Phase 1
    /// it closes once the phone no longer holds an admin of the Halqah
    /// section (`PhaseOneRoutes.keepsLinkedGroup`).
    @State private var linkedGroup: LinkedGroup?
    /// A Halqah a link asked for in Phase 1 before the phone knew this
    /// account is an admin of the Halqah section (a link that opened the app,
    /// before `AppPhase.refresh` answered), kept with the account signed in
    /// when it came: it landed on More, and opens once the phone learns that
    /// same account is an admin, while the person is still on More and has
    /// asked for nothing else. Any sign-out drops it
    /// (`PhaseOneRoutes.awaitedGroup`).
    @State private var groupAwaitingAdmin: PhaseOneRoutes.AwaitedGroup?
    /// A Markaz report the officers' digest opened, over the Halqah tab.
    @State private var linkedReport: LinkedMarkazReport?
    /// A desktop computer's QR, scanned with the phone's camera: Approve a computer, over the Halqah tab.
    @State private var linkedComputer: LinkedComputer?

    private var router: DeepLinkRouter { .shared }
    /// Phase 1, or the full app for the people offered it.
    private var appPhase: AppPhase { .shared }
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        if appState.settings.hasCompletedOnboarding {
            tabShell
        } else {
            // The flow flips `hasCompletedOnboarding` via
            // `appState.updateSettings` when it finishes; observation of that
            // flag re-evaluates this body, so no extra work is needed here.
            OnboardingFlowView(dependencies: dependencies, appState: appState, onComplete: {})
        }
    }

    /// The five places of the app. On iPad (iPadOS 18 and later) they are a
    /// sidebar the person can show or hide, with the tabs along the top when
    /// it is hidden; on iPhone they stay the tab bar at the foot.
    @ViewBuilder private var tabs: some View {
        if #available(iOS 18.0, *) {
            TabView(selection: $selectedTab) {
                Tab("Today", systemImage: "moon.stars", value: AppTab.today) { todayTab }
                Tab("Read", systemImage: "books.vertical", value: AppTab.read) { readTab }
                Tab("Zikr", systemImage: "sparkles", value: AppTab.zikr) { zikrTab }
                Tab("Discover", systemImage: "safari", value: AppTab.explore) { exploreTab }
                Tab(LocalizedStringKey(appPhase.showsFullApp ? "Halqah" : "More"),
                    systemImage: appPhase.showsFullApp ? "person.3" : "ellipsis.circle",
                    value: AppTab.more) { moreTab }
            }
            .tabViewStyle(.sidebarAdaptable)
        } else {
            TabView(selection: $selectedTab) {
                todayTab
                    .tabItem { Label("Today", systemImage: "moon.stars") }
                    .tag(AppTab.today)
                readTab
                    .tabItem { Label("Read", systemImage: "books.vertical") }
                    .tag(AppTab.read)
                zikrTab
                    .tabItem { Label("Zikr", systemImage: "sparkles") }
                    .tag(AppTab.zikr)
                exploreTab
                    .tabItem { Label("Discover", systemImage: "safari") }
                    .tag(AppTab.explore)
                moreTab
                    .tabItem {
                        if appPhase.showsFullApp {
                            Label("Halqah", systemImage: "person.3")
                        } else {
                            Label("More", systemImage: "ellipsis.circle")
                        }
                    }
                    .tag(AppTab.more)
            }
        }
    }

    private var todayTab: some View {
        PrayerTabView(dependencies: dependencies, appState: appState)
    }

    // Quran and Hadith live here as peers: distinct bodies of knowledge, two
    // equally weighted destinations, neither nested inside the other.
    private var readTab: some View {
        ReadTabView(dependencies: dependencies, appState: appState)
            .onAppear { readTabShown = true }
    }

    private var zikrTab: some View {
        NavigationStack {
            ZikrHomeView(dependencies: dependencies, appState: appState)
        }
        .id(zikrStack)
    }

    private var exploreTab: some View {
        ExploreTabView(dependencies: dependencies, appState: appState)
    }

    private var moreTab: some View {
        MoreTabView(dependencies: dependencies, appState: appState)
            .id(halqahStack)
    }

    private var tabShell: some View {
        tabs
        .tint(DIColor.actionForeground)
        .environment(\.methodGuideReaderScale, appState.settings.readerFontScale.rawValue)
        // A newer build, while one is out, over every tab (owner 2026-11-19);
        // nothing takes room while there is none.
        .safeAreaInset(edge: .top, spacing: 0) {
            AppUpdateBannerBar()
        }
        // `safeAreaInset` adapts to compact/regular tab bars, iPad and future
        // system tab-bar sizes instead of relying on a fixed 49-point offset.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
            if let groupID = NativeHalqaSession.shared.activeGroupID {
                Button {
                    openFromScreen(.group(id: groupID))
                } label: {
                    Label("Meeting room", systemImage: "headphones")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(DIPrimaryButtonStyle())
                .padding(.horizontal)
                .padding(.vertical, DISpacing.xs)
            }
            if dependencies.audioPlayer.nowPlaying != nil {
                MiniPlayerBar(audioPlayer: dependencies.audioPlayer)
                    .environment(\.diMediaRepository, dependencies.mediaRepository)
                    .transition(reduceMotion ? .identity : .move(edge: .bottom).combined(with: .opacity))
            }
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: dependencies.audioPlayer.nowPlaying)
        // Notifications, widgets and links go through DeepLinkRouter, which
        // keeps a request made during the splash or onboarding for this.
        .onAppear(perform: followRouter)
        // Pictures on the simulators: "--uitesting-tab read" opens that place.
        .onAppear {
            let arguments = ProcessInfo.processInfo.arguments
            if let index = arguments.firstIndex(of: "--uitesting-tab"), index + 1 < arguments.count,
               let tab = AppTab(rawValue: arguments[index + 1]) {
                selectedTab = tab
            }
            // "--uitesting-open quran/2" opens a place as a link would.
            if let index = arguments.firstIndex(of: "--uitesting-open"), index + 1 < arguments.count {
                _ = router.open(path: arguments[index + 1])
            }
        }
        .onChange(of: router.requestCount) { _, _ in followRouter() }
        // Screens that still ask for a place by notification (Today's
        // buttons) become requests like any other.
        .onReceive(NotificationCenter.default.publisher(for: .didReceiveAppDeepLink)) { notification in
            guard let path = notification.object as? String else { return }
            openFromScreen(AppRoute(path: path))
        }
        .onReceive(NotificationCenter.default.publisher(for: .openQuranAyah)) { notification in
            guard let link = notification.object as? QuranAyahLink else { return }
            openFromScreen(.quranAyah(surah: link.surah, ayah: link.ayah))
        }
        .onOpenURL { url in router.open(url: url) }
        // Whether this account is offered the full app: asked when the app
        // opens and each time it comes back to the front.
        .task(id: scenePhase == .active) {
            guard scenePhase == .active else { return }
            await appPhase.refresh()
        }
        // The phone no longer holds an admin of the Halqah section (signed
        // out, the account deleted, a refused session, nobody signed in, or
        // the groups list says the account runs nothing): in Phase 1 a Halqah
        // a link opened closes first. Then a Halqah link that landed on More
        // before the phone knew this account runs Halqahs opens now that it
        // does.
        .onChange(of: appPhase.isHalqahAdmin) { _, admin in
            if !PhaseOneRoutes.keepsLinkedGroup(fullApp: appPhase.showsFullApp, halqahAdmin: admin) {
                linkedGroup = nil
            }
            let waiting = groupAwaitingAdmin
            groupAwaitingAdmin = nil
            guard selectedTab == .more,
                  let id = PhaseOneRoutes.awaitedGroup(
                      waiting, memberID: MemberGroupService.savedMemberID, signOuts: appPhase.signOuts,
                      fullApp: appPhase.showsFullApp, halqahAdmin: admin
                  ) else { return }
            linkedGroup = LinkedGroup(id: id)
        }
        // The same when the full app goes (signing out forgets it): an
        // account of the full app that runs no Halqah keeps no Halqah open
        // in Phase 1.
        .onChange(of: appPhase.showsFullApp) { _, fullApp in
            if !PhaseOneRoutes.keepsLinkedGroup(fullApp: fullApp, halqahAdmin: appPhase.isHalqahAdmin) {
                linkedGroup = nil
            }
        }
        // Any sign-out drops a Halqah link left waiting on More: it never
        // opens for the next account.
        .onChange(of: appPhase.signOuts) { _, _ in
            groupAwaitingAdmin = nil
        }
        .onChange(of: selectedTab) { _, tab in
            if tab != .more { groupAwaitingAdmin = nil }
        }
        .sheet(item: $linkedGroup) { group in
            NavigationStack {
                GroupLinkView(groupID: group.id, dependencies: dependencies)
            }
        }
        .sheet(item: $linkedReport) { report in
            NavigationStack {
                MarkazReportLinkView(monthly: report.monthly)
            }
        }
        .sheet(item: $linkedComputer) { link in
            NavigationStack {
                ApproveComputerLinkView(code: link.code)
            }
        }
    }

    /// A request one of the app's own screens posted. A Read tab that exists
    /// heard the same notification itself, so only the tab bar moves; one not
    /// built yet takes the request from the router when it appears. (Once no
    /// screen posts these notifications, this and the observers above go.)
    private func openFromScreen(_ route: AppRoute?) {
        guard let route else { return }
        router.open(route)
        if readTabShown, route.isRead { router.clear(route) }
    }

    /// Goes where the newest request goes, once per request.
    private func followRouter() {
        if let route = router.takeTabRequest() { show(route) }
    }

    /// Selects the tab a route belongs to. The screen it names takes the
    /// rest: the Read tab the reader and ayah, the Zikr screen the session,
    /// Discover the section, and so on.
    private func show(_ route: AppRoute) {
        // A newer request replaces a Halqah link still waiting on More.
        groupAwaitingAdmin = nil
        switch route {
        case .today:
            selectedTab = .today
            router.clear(route)
        case .quran, .hadith, .library:
            selectedTab = .read
        case .zikr, .live, .sheikhStage, .personalZikr, .tasbih:
            // A fresh Zikr screen, which shows the session asked for.
            zikrStack = UUID()
            selectedTab = .zikr
        case .groups:
            // A fresh Halqah tab: its root, with My Halqahs at the top, not
            // whatever screen it had been taken to.
            halqahStack = UUID()
            selectedTab = .more
            router.clear(route)
        case .group(let id):
            router.clear(route)
            switch PhaseOneRoutes.destination(forGroup: id, fullApp: appPhase.showsFullApp, halqahAdmin: appPhase.isHalqahAdmin) {
            case .halqah:
                selectedTab = .more
                linkedGroup = LinkedGroup(id: id)
            case .sheikhStage:
                // Left for the Zikr screen, which opens the stage; the tab
                // bar moves here and now.
                router.open(.sheikhStage)
                _ = router.takeTabRequest()
                zikrStack = UUID()
                selectedTab = .zikr
            case .moreTab:
                halqahStack = UUID()
                selectedTab = .more
                // Opened after all if the phone learns this account runs
                // Halqahs (`AppPhase.refresh`), for this account only.
                groupAwaitingAdmin = PhaseOneRoutes.AwaitedGroup(
                    id: id, memberID: MemberGroupService.savedMemberID, signOuts: appPhase.signOuts
                )
            }
        case .markazReport(let monthly):
            selectedTab = .more
            router.clear(route)
            linkedReport = LinkedMarkazReport(monthly: monthly)
        case .approveComputer(let code):
            selectedTab = .more
            router.clear(route)
            linkedComputer = LinkedComputer(code: code)
        case .topics:
            // The Topics moved from Discover to Today, which opens their
            // page over itself (`TodayTopicsLink`).
            selectedTab = .today
        case .updates, .events, .media:
            selectedTab = .explore
        }
    }
}

/// A Halqah opened by a notification.
private struct LinkedGroup: Identifiable {
    let id: String
}

/// Where a link to a Halqah goes ("groups/usa", a Halqah's notice, the
/// Meeting room bar). The full app opens the Halqah, as it always has. Phase 1
/// shows no Halqah but Our Sheikh's, which is open to everyone and is joined
/// on the Zikr tab's live stage; any other lands on the More tab's root,
/// except for an admin of the Halqah section (`AppPhase.isHalqahAdmin`),
/// whose Halqahs Phase 1 keeps: theirs opens the Halqah, as the full app does.
enum PhaseOneRoutes {
    enum GroupDestination: Equatable {
        case halqah
        case sheikhStage
        case moreTab
    }

    static func destination(forGroup id: String, fullApp: Bool, halqahAdmin: Bool = false) -> GroupDestination {
        if fullApp { return .halqah }
        if id == HalqahStage.ourSheikhID { return .sheikhStage }
        return halqahAdmin ? .halqah : .moreTab
    }

    /// A link to a Halqah that landed on More while the phone did not yet
    /// know this account is an admin of the Halqah section, with the account
    /// it came to.
    struct AwaitedGroup: Equatable {
        let id: String
        /// The member signed in on the phone when the link came; nil for
        /// nobody (`MemberGroupService.savedMemberID`).
        let memberID: String?
        /// How many sign-outs the phone had counted then (`AppPhase.signOuts`).
        let signOuts: Int
    }

    /// The Halqah to open of a link that landed on More while the phone did
    /// not yet know this account is an admin of the Halqah section, now that
    /// the phone has heard again: the Halqah once it opens for this account
    /// (`destination` is `.halqah`), and nothing for anyone else. Only for
    /// the account the link came to, still signed in (`memberID`), with no
    /// sign-out since (`signOuts`), so a link a member left waiting never
    /// opens for the next account, nor for one that came with nobody signed
    /// in.
    static func awaitedGroup(_ waiting: AwaitedGroup?, memberID: String?, signOuts: Int, fullApp: Bool, halqahAdmin: Bool) -> String? {
        guard let waiting, let memberID, waiting.memberID == memberID, waiting.signOuts == signOuts,
              destination(forGroup: waiting.id, fullApp: fullApp, halqahAdmin: halqahAdmin) == .halqah else { return nil }
        return waiting.id
    }

    /// Whether a Halqah a link opened (the root's sheet) stays open: in the
    /// full app, as it always has, and in Phase 1 only while the phone holds
    /// an admin of the Halqah section (owner, 9 December 2026, 21:05: gone
    /// by itself after signing out). Once it does not (signed out, the
    /// account deleted, a refused session, nobody signed in, or the groups
    /// list says the account runs nothing), the sheet closes, so its
    /// Members-only sign-in leads nobody to My Halqahs in Phase 1.
    static func keepsLinkedGroup(fullApp: Bool, halqahAdmin: Bool) -> Bool {
        fullApp || halqahAdmin
    }

    /// The Halqahs the Zikr tab lists under "Halqah Zikr live now": every one
    /// of the member's that is live in the full app; in Phase 1 Our Sheikh's
    /// alone, the others being part of the Halqah section.
    static func liveHalqahs(_ groups: [MemberGroup], fullApp: Bool) -> [MemberGroup] {
        fullApp ? groups : groups.filter { $0.id == HalqahStage.ourSheikhID }
    }

    /// A recording of the daily online Zikr on the channel: a video with the
    /// title the channel gives every one of them.
    @MainActor
    static func isRecordedZikr(_ item: OfficialFeedItem) -> Bool {
        item.videoID != nil && ZikrHomeViewModel.isZikrRecording(item)
    }

    /// The official updates a person is listed. The recorded Zikr is for the
    /// Silsila's admins (owner, 2026-12-08: "general public shouldnt have
    /// access to recorded zikr"): the full app lists the recordings as it
    /// always has, and Phase 1 leaves them out of every list, on the Zikr
    /// page and in Discover alike.
    @MainActor
    static func updates(_ items: [OfficialFeedItem], fullApp: Bool) -> [OfficialFeedItem] {
        fullApp ? items : items.filter { !isRecordedZikr($0) }
    }
}

/// A computer's code, from the QR the desktop app shows. Each scan is a new
/// sheet, even of the same code.
private struct LinkedComputer: Identifiable {
    let id = UUID()
    let code: String?
}

/// A Markaz report opened by the officers' digest.
private struct LinkedMarkazReport: Identifiable {
    let monthly: Bool
    var id: String { monthly ? "monthly" : "daily" }
}
