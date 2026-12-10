import SwiftUI

/// What a Halqah's page shows. Every Halqah has the full page; one the server
/// marks `simplePage` (owner 2026-11-19: "remove everything including stage,
/// all buttons except for People, Add a zikr time") shows only the header,
/// the live session's player on the page, its zikr times, and the People and
/// Add a zikr time tiles for its admins. The keep-awake and the presence
/// check-in follow the session on both.
struct HalqahPageLayout: Equatable {
    let isSimple: Bool

    init(simplePage: Bool) { isSimple = simplePage }
    init(_ detail: GroupDetail?) { isSimple = detail?.hasSimplePage == true }

    /// The admin tiles a simple page keeps.
    static let simpleAdminTiles: Set<String> = ["people", "zikr", "reports"]

    var showsMethodOfZikr: Bool { !isSimple }
    /// The live stage: its entry card, opening by itself when a session
    /// starts, and opening from a Join or a notification.
    var showsStage: Bool { !isSimple }
    /// Our Sheikh's live banner.
    var showsSheikhLive: Bool { !isSimple }
    /// The whole session card (notice, dua, listeners, controls, End, Join);
    /// otherwise only the session's player.
    var showsSessionCard: Bool { !isSimple }
    var showsNextZikr: Bool { !isSimple }
    var showsMeetings: Bool { !isSimple }
    var showsPosts: Bool { !isSimple }
    /// "Return to session" for a room the member is in.
    var showsRoomResume: Bool { !isSimple }
    var showsGoLive: Bool { !isSimple }
    /// A simple page's one start tile, which opens the simple start sheet
    /// (owner 2026-11-19, addendum 2). Hidden while a session is live: End
    /// session under the player is the admins' control then (as desktop).
    func showsStartTile(isLive: Bool) -> Bool { isSimple && !isLive }
    /// The Markaz cards and drafts in the admin section.
    var showsAdminExtras: Bool { !isSimple }

    func showsAdminTile(_ id: String) -> Bool { !isSimple || Self.simpleAdminTiles.contains(id) }

    /// The Reports tile, after Add a zikr time: the Halqah's own daily and
    /// monthly reports (owner 2026-11-19, addendum 5). A simple page only.
    var showsReports: Bool { isSimple }

    /// End session under a simple page's player, for its admins only
    /// (addendum 3). The full page has it on the session card instead.
    func showsPageEndSession(canManage: Bool) -> Bool { isSimple && canManage }
}

/// One community group: what is live now, its zikr times, its meetings, and
/// what its admins have published. Everything is watched and joined inside
/// the app.
///
/// Members read, watch and join; nothing here was written by another member.
/// The group's admins (and the super admin) also see the Admin section, where
/// they publish, approve forwarded drafts, start a community zikr and arrange
/// meetings - from the phone, without the admin page.
///
/// The page opens on the Halqah's command centre: a glass header with its
/// name, the viewer's role and whether it is live; then the live session,
/// or a countdown to the next zikr; then, for its admins, the tiles they run
/// it from.
@MainActor
struct GroupDetailView: View {
    let group: MemberGroup
    let service: MemberGroupService
    let dependencies: AppDependencies?
    /// Opened by a Join (Our Sheikh's Daily Zikr or Tahajjud zikr): while its
    /// Zikr is live the stage opens at once, with the app's live sound on.
    var joinLive = false

    @State private var detail: GroupDetail?
    @State private var posts: [MemberGroupPost] = []
    @State private var drafts: [MemberGroupPost] = []
    @State private var draftsFailed = false
    @State private var isLoading = true
    @State private var loadGeneration = 0
    @State private var detailGeneration = 0
    @State private var failure: String?
    @State private var actionFailure: String?
    @State private var postToRemove: MemberGroupPost?
    /// A post a member asked to report.
    @State private var reportTarget: CommunityReportTarget?
    @State private var removingPost = false
    private struct ScheduleRemoval {
        let id: String
        let title: String
        let isMeeting: Bool
        var action: LocalizedStringKey { isMeeting ? "Cancel meeting" : "Remove this time" }
    }
    @State private var scheduleToRemove: ScheduleRemoval?
    @State private var removingSchedule = false
    /// Only one video plays at a time: a tapped video expands in place rather
    /// than every card loading a player at once.
    @State private var playingVideoID: String?
    @State private var room: GroupRoomPass?
    /// The Halqah's live Zikr stage, full screen (every Halqah, owner 2026-11-04).
    @State private var stageOpen = false
    /// The stage opens with the live sound playing (Our Sheikh, from a Join).
    @State private var stageListens = false
    /// The Join has been answered once on this page.
    @State private var joinedLive = false
    /// Sessions whose stage opened by itself once in this run of the app.
    @MainActor private static var stageOpenedFor: Set<String> = []
    @State private var joining = false
    @State private var joinError: String?
    @State private var sheet: AdminSheet?
    /// The zikr time an admin is changing (video clips only).
    @State private var editingZikr: ZikrSession?
    /// A simple page's End session (its admins): asking, which session, and
    /// the request under way.
    @State private var confirmEnd = false
    @State private var endingSessionID: String?
    @State private var endingSession = false
    /// Our Sheikh's own live Zikr, shown in every other Halqah while it is
    /// live and joined on its stage (owner, 2026-11-06).
    @State private var sheikhLive: SheikhLiveZikr?
    /// For the Silsila Markaz: whether this officer sees its reports.
    @State private var markazAccess: MarkazAccess?
    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var colorScheme

    /// What the session follow runs for: the live session, while the app is
    /// in front or the member listens to the session with the phone locked.
    private struct Following: Equatable {
        let sessionID: String?
        let running: Bool
    }

    /// The member is listening to this Halqah's session in the app's player.
    private var listeningHere: Bool {
        dependencies?.audioPlayer.nowPlaying?.id.hasPrefix("group-recording:") == true
    }

    enum AdminSheet: String, Identifiable {
        case people, post, live, meeting, zikr, duas, history, reports
        var id: String { rawValue }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DISpacing.lg) {
                HalqahCommandHeader(
                    name: group.name,
                    description: group.description,
                    role: myRole,
                    liveIsMeeting: liveIsMeeting,
                    facts: headerFacts
                )
                .diAppear()
                if layout.showsMethodOfZikr {
                    MethodOfZikrLink(compact: true)
                }
                if layout.showsRoomResume, let activePass = NativeHalqaSession.shared.resumePass(groupID: group.id) {
                    Button("Return to session") { room = activePass }
                        .buttonStyle(DIPrimaryButtonStyle())
                }
                if isLoading && detail != nil {
                    ProgressView().frame(maxWidth: .infinity)
                }
                if isLoading && detail == nil {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, DISpacing.lg)
                } else if let failure {
                    DICard {
                        VStack(alignment: .leading, spacing: DISpacing.sm) {
                            Text(verbatim: failure).diInterfaceFont(.subheadline)
                                .accessibilityIdentifier("halqah-detail-error")
                            Button("Try again") { Task { await load() } }
                                .buttonStyle(DISecondaryButtonStyle())
                                .accessibilityIdentifier("halqah-detail-retry")
                        }
                    }
                } else {
                    // Stage announcements belong to the live Zikr: shown on its
                    // stage and in its room only, never on the page once it ends
                    // (owner, 2026-11-04). Every Halqah's live Zikr has its stage,
                    // led in a room, on a live video or played from a recording.
                    if layout.showsStage && detail?.live?.kind == "zikr" {
                        StageEntryCard(hasChat: HalqahStage.hasChat(group.id)) { stageOpen = true }
                    }
                    if layout.showsSheikhLive { officialLiveSection }
                    liveSection
                    if layout.showsNextZikr { nextZikrSection }
                    if detail?.canManage == true { adminSection }
                    zikrSection
                    if layout.showsMeetings { meetingsSection }
                    if layout.showsPosts {
                        postsSection
                            .accessibilityIdentifier("halqah-detail-posts")
                    }
                }
            }
            .padding(DISpacing.md)
            .diResponsiveWidth()
        }
        .diScreenBackground()
        .diPageHeading(LocalizedStringKey(group.name))
        // The glass header carries the name; the bar keeps it small.
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(DIColor.background, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(colorScheme, for: .navigationBar)
        .task { await load() }
        // The phone stays on while this Halqah's session is live, for admins
        // and members alike (owner 2026-11-18): a sleeping phone stopped the
        // video and dropped the member from the session.
        .keepsScreenAwake("halqah-page:" + group.id, while: detail?.live != nil)
        // Back in the app: the session at once, so the players rejoin the
        // group's place instead of waiting for the next quarter minute.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, detail?.live != nil { Task { await refreshQuietly() } }
        }
        // Not while the app is in the background with other audio playing:
        // that was a request every 15 seconds for nothing.
        .task(id: Following(sessionID: detail?.live?.sessionID, running: scenePhase == .active || listeningHere)) {
            guard scenePhase == .active || listeningHere else { return }
            await followSession()
        }
        // Its own task: SwiftUI cancels the refresh gesture's task when the
        // page redraws mid-load, and the load must still finish.
        .refreshable { await Task { await load() }.value }
        .alert("Remove this announcement?", isPresented: Binding(
            get: { postToRemove != nil }, set: { if !$0 { postToRemove = nil } }
        )) {
            if let post = postToRemove {
                Button("Remove", role: .destructive) {
                    guard !removingPost, detail?.canManage == true else { return }
                    removingPost = true
                    postToRemove = nil
                    Task {
                        defer { removingPost = false }
                        await performChange { try await service.removePost(post.id, in: group.id) }
                    }
                }
            }
            Button("Cancel", role: .cancel) { postToRemove = nil }
        } message: {
            Text("This removes the announcement from the Halqah. This cannot be undone.")
        }
        .alert(scheduleToRemove?.action ?? "Remove this time", isPresented: Binding(
            get: { scheduleToRemove != nil }, set: { if !$0 { scheduleToRemove = nil } }
        )) {
            if let target = scheduleToRemove {
                Button(target.action, role: .destructive) {
                    guard !removingSchedule, detail?.canManage == true else { return }
                    removingSchedule = true
                    scheduleToRemove = nil
                    Task {
                        defer { removingSchedule = false }
                        await performChange {
                            if target.isMeeting {
                                try await service.cancelMeeting(target.id, in: group.id)
                            } else {
                                try await service.removeZikrSession(target.id, in: group.id)
                                HalqahReminderState.shared.remove(groupID: group.id, sessionID: target.id)
                                let key = HalqahReminderState.key(groupID: group.id, sessionID: target.id)
                                UserDefaults.standard.removeObject(forKey: key)
                                await dependencies?.notifications.cancelReminder(id: key)
                            }
                        }
                    }
                }
            }
            Button("Cancel", role: .cancel) { scheduleToRemove = nil }
        } message: {
            Text(verbatim: scheduleToRemove?.title ?? "")
        }
        .alert("Could not complete action", isPresented: Binding(
            get: { actionFailure != nil }, set: { if !$0 { actionFailure = nil } }
        )) {
            Button("OK", role: .cancel) { actionFailure = nil }
        } message: { Text(verbatim: actionFailure ?? "") }
        .fullScreenCover(isPresented: $stageOpen, onDismiss: { stageListens = false }) {
            ZikrStageView(groupID: group.id, groupName: group.name, service: service,
                          listenOnOpen: stageListens && HalqahStage.isOurSheikh(group.id),
                          session: detail?.live, audioPlayer: dependencies?.audioPlayer)
        }
        // Going live, or opening a Halqah while its Zikr is live, opens the
        // stage once per session; closing it leaves the page and its card.
        // A Join opens it whenever the Zikr is live, with the live sound.
        .onChange(of: detail?.live?.sessionID) { _, sessionID in
            // A simple page never opens the stage, also from a Join or a
            // notification: its session plays on the page.
            guard layout.showsStage else { return }
            guard detail?.live?.kind == "zikr", let sessionID, room == nil else { return }
            if joinLive && !joinedLive {
                joinedLive = true
                Self.stageOpenedFor.insert(sessionID)
                stageListens = true
                stageOpen = true
                return
            }
            guard !Self.stageOpenedFor.contains(sessionID) else { return }
            Self.stageOpenedFor.insert(sessionID)
            stageOpen = true
        }
        .fullScreenCover(item: $room) { pass in
            if pass.roomID?.isEmpty == false {
                NativeMeetingRoomView(pass: pass, groupID: group.id, service: service,
                                      isLiveZikr: detail?.live?.kind == "zikr", prepareAudio: {
                    QuranListenPlayer.shared.stop()
                    HifzPlayer.active?.stop()
                    NotificationCenter.default.post(name: .bayanAudioWillStart, object: nil)
                    dependencies?.audioPlayer.stop()
                })
            } else { MeetingRoomView(pass: pass) }
        }
        .sheet(item: $sheet, onDismiss: { Task { await load() } }) { sheet in
            NavigationStack {
                switch sheet {
                case .people: GroupPeopleView(groupID: group.id, groupName: group.name, service: service)
                case .post: GroupPostComposer(groupID: group.id, service: service)
                case .live: GroupLiveStarter(groupID: group.id, service: service, videoClips: videoClips,
                                             form: HalqahStartForm(simple: layout.isSimple, startTitle: detail?.group.startTitle,
                                                                   zikrSessions: detail?.zikrSessions ?? [],
                                                                   meetingsReady: meetingsReady))
                case .meeting: GroupMeetingScheduler(groupID: group.id, service: service, meetingsReady: meetingsReady)
                case .zikr: GroupZikrEditor(groupID: group.id, service: service, videoClips: videoClips)
                case .duas: GroupDuaRequestsView(groupID: group.id, service: service)
                case .history: GroupSessionHistoryView(groupID: group.id, service: service)
                case .reports: HalqahReportsView(groupID: group.id, service: service)
                }
            }
        }
        // A zikr time's Change video (video clips only): the editor filled
        // with that time, saved under the same id.
        .sheet(item: $editingZikr, onDismiss: { Task { await load() } }) { session in
            NavigationStack {
                GroupZikrEditor(groupID: group.id, service: service, videoClips: true, editing: session)
            }
        }
    }

    private func performChange(_ change: () async throws -> Void) async {
        do {
            try await change()
            await load()
        } catch is CancellationError {
            return
        } catch {
            if let groupError = error as? MemberGroupError,
               case .requestFailed = groupError {
                actionFailure = String(localized: "The action could not be completed. Check your connection and try again.")
            } else if error is MemberGroupError {
                actionFailure = error.localizedDescription
            } else {
                actionFailure = String(localized: "The action could not be completed. Check your connection and try again.")
            }
        }
    }

    /// Whether rooms can open; an older server that does not say is taken as ready.
    private var meetingsReady: Bool { detail?.integrations?.meetings ?? true }
    /// Only a Halqah the server marks with video clips (owner 2026-11-19).
    private var videoClips: Bool { detail?.hasVideoClips == true }
    /// The full page, or the simple one the server marks.
    private var layout: HalqahPageLayout { HalqahPageLayout(detail) }

    // MARK: Header

    /// The viewer's role here. An older server sends no role; one who may
    /// manage the Halqah is then taken as an Admin, as the Halqah list does.
    private var myRole: GroupRole {
        if let role = group.myRole { return role }
        return (detail?.canManage ?? group.canManage ?? false) ? .admin : .member
    }

    /// A meeting (true) or a zikr (false) is live; nil when nothing is. Until
    /// the page has loaded, what the Halqah list said.
    private var liveIsMeeting: Bool? {
        if let detail { return detail.live?.isMeeting }
        return group.isLive == true ? group.liveKind == "meeting" : nil
    }

    /// Facts the page already holds; nothing is asked of the server for them.
    /// The number of people always; then, while live, who is listening, and
    /// otherwise its zikr times and meetings.
    private var headerFacts: [HalqahFact] {
        var facts: [HalqahFact] = []
        if let memberCount = detail?.memberCount {
            facts.append(HalqahFact(id: "members", systemImage: "person.3.fill", text: Text("Members: \(memberCount)")))
        }
        if let live = detail?.live {
            if let listenerCount = live.listeners, listenerCount > 0 {
                facts.append(HalqahFact(id: "listeners", systemImage: "person.2.fill", text: Text("\(listenerCount) listening")))
            }
            return facts
        }
        if let zikrCount = detail?.zikrSessions.count, zikrCount > 0 {
            facts.append(HalqahFact(id: "zikr", systemImage: "clock", text: Text("Zikr times: \(zikrCount)")))
        }
        if let meetingCount = detail?.meetings.count, meetingCount > 0 {
            facts.append(HalqahFact(id: "meetings", systemImage: "calendar", text: Text("Meetings: \(meetingCount)")))
        }
        return facts
    }

    // MARK: Live

    @ViewBuilder
    private var officialLiveSection: some View {
        if sheikhLive != nil, !HalqahStage.isOurSheikh(group.id) {
            SheikhLiveJoinCard()
        }
    }

    @ViewBuilder
    private var liveSection: some View {
        if let live = detail?.live, !layout.showsSessionCard {
            // A simple page: the session's video or recording, played with
            // the group as on the card, and for its admins the card's own
            // End session (addendum 3); nothing else of the session.
            let media = GroupSessionMedia.shows(live, groupID: group.id)
            let canEnd = layout.showsPageEndSession(canManage: detail?.canManage == true)
            if media || canEnd {
                VStack(alignment: .leading, spacing: DISpacing.sm) {
                    if media {
                        GroupSessionMedia(live: live, groupName: group.name, audioPlayer: dependencies?.audioPlayer)
                    }
                    if canEnd {
                        Button(role: .destructive) {
                            endingSessionID = live.sessionID
                            confirmEnd = true
                        } label: {
                            Label("End session", systemImage: "stop.circle")
                                .frame(maxWidth: .infinity, minHeight: 36)
                        }
                        .buttonStyle(DISecondaryButtonStyle(destructive: true))
                        .disabled(endingSession)
                        .accessibilityIdentifier("halqah-simple-end")
                    }
                }
                .halqahCard()
                .confirmationDialog("End the session for everyone?", isPresented: $confirmEnd, titleVisibility: .visible) {
                    Button("End session", role: .destructive) {
                        guard !endingSession else { return }
                        let sessionID = endingSessionID
                        endingSession = true
                        Task {
                            defer { endingSession = false }
                            await performChange { try await service.endLive(in: group.id, sessionID: sessionID) }
                        }
                    }
                }
            }
        } else if let live = detail?.live {
            GroupSessionCard(
                live: live, group: group, service: service, canManage: detail?.canManage == true,
                meetingsReady: meetingsReady, audioPlayer: dependencies?.audioPlayer,
                joining: joining, joinError: joinError,
                onJoinRoom: { Task { await join(meetingID: nil) } },
                onChange: { await refreshQuietly() },
                showsMedia: !stageOpen,
                videoClips: videoClips
            )
        }
    }

    /// While a session is live: follow the group's clock and the admin's
    /// changes every 15 seconds, and check in each minute so the admins see
    /// who is listening.
    private func followSession() async {
        guard detail?.live?.sessionID != nil else { return }
        var tick = 0
        while !Task.isCancelled {
            if tick % 4 == 0 { await service.checkIn(in: group.id) }
            // Every 5 s while the stage shows the session's video or recording, so
            // an admin's pause or move reaches it as quickly as the stage itself.
            let media = stageOpen && GroupSessionMedia.shows(detail?.live, groupID: group.id)
            try? await Task.sleep(for: .seconds(media ? 5 : 15))
            if Task.isCancelled { break }
            await refreshQuietly()
            tick += 1
        }
    }

    // MARK: Next zikr

    /// While nothing is live: the Halqah's next zikr, counting down, with
    /// the Join button that lights once a session begins. It reads the clock
    /// again every half minute, so the ring keeps filling and moves on to the
    /// following zikr when one is over.
    @ViewBuilder
    private var nextZikrSection: some View {
        if detail?.live == nil, let sessions = detail?.zikrSessions, !sessions.isEmpty {
            TimelineView(.periodic(from: .now, by: 30)) { timeline in
                if let upcoming = HalqahSchedule.nextZikr(in: sessions, at: timeline.date, calculator: dependencies?.prayerCalculation) {
                    HalqahNextZikrCard(
                        upcoming: upcoming, now: timeline.date, groupID: group.id, service: service,
                        onChange: { await refreshQuietly() }
                    )
                }
            }
            .diAppear(delay: 0.05)
        }
    }

    // MARK: Zikr times

    @ViewBuilder
    private var zikrSection: some View {
        if let sessions = detail?.zikrSessions, !sessions.isEmpty {
            VStack(alignment: .leading, spacing: DISpacing.sm) {
                DISectionHeader(titleKey: "Halqah Zikr", systemImage: "sparkles")
                ForEach(sessions) { session in
                    GroupZikrRow(session: session, groupID: group.id, dependencies: dependencies,
                                 canManage: detail?.canManage == true, removing: removingSchedule,
                                 onRemove: {
                                     scheduleToRemove = ScheduleRemoval(id: session.id,
                                         title: session.displayTitle(urdu: DIBrand.readsUrdu(locale)), isMeeting: false)
                                 },
                                 onEdit: detail?.canManage == true && videoClips ? { editingZikr = session } : nil)
                    .diScrollReveal()
                }
            }
        }
    }

    // MARK: Meetings

    @ViewBuilder
    private var meetingsSection: some View {
        if let meetings = detail?.meetings, !meetings.isEmpty {
            VStack(alignment: .leading, spacing: DISpacing.sm) {
                DISectionHeader(titleKey: "Meetings", systemImage: "person.2.wave.2")
                ForEach(meetings) { meeting in
                    meetingCard(meeting)
                        .diScrollReveal()
                }
            }
        }
    }

    /// A meeting: its day, its time in the phone's own time, and Join, lit
    /// while its room is open. With no rooms there is no Join, and nothing is
    /// said of a room opening.
    private func meetingCard(_ meeting: GroupMeeting) -> some View {
        let roomOpen = meetingsReady && meeting.isOpen()
        let hasActions = meetingsReady || detail?.canManage == true
        let layout = typeSize.halqahRowLayout(alignment: .top)
        return VStack(alignment: .leading, spacing: DISpacing.sm) {
            layout {
                HalqahDateTile(date: meeting.startsAt)
                VStack(alignment: .leading, spacing: DISpacing.xs) {
                    Text(verbatim: meeting.title).diInterfaceFont(.headline)
                    Text("Your time: \(ZikrScheduleMath.localTimeText(meeting.startsAt))")
                        .diInterfaceFont(.subheadline, weight: .semibold)
                        .foregroundStyle(DIColor.primary)
                    Text(meeting.startsAt, style: .relative)
                        .diInterfaceFont(.caption)
                        .foregroundStyle(DIColor.textMuted)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            if hasActions {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: DISpacing.sm) { meetingActions(meeting, roomOpen: roomOpen) }
                    VStack(spacing: DISpacing.sm) { meetingActions(meeting, roomOpen: roomOpen) }
                }
            }
            if meetingsReady && !meeting.isOpen() {
                Text("The room opens ten minutes before the meeting starts.")
                    .diInterfaceFont(.caption)
                    .foregroundStyle(DIColor.textMuted)
            }
        }
        .halqahCard(tint: roomOpen ? DIColor.primary : DIColor.accent)
    }

    @ViewBuilder
    private func meetingActions(_ meeting: GroupMeeting, roomOpen: Bool) -> some View {
        if meetingsReady {
            Button {
                Task { await join(meetingID: meeting.id) }
            } label: {
                Label("Join the meeting", systemImage: "video.fill")
            }
            .buttonStyle(HalqahLiveButtonStyle(isLive: roomOpen))
            .disabled(joining || removingSchedule || !(meeting.isOpen() || detail?.canManage == true))
        }
        if detail?.canManage == true {
            Button("Cancel meeting", role: .destructive) {
                scheduleToRemove = ScheduleRemoval(id: meeting.id, title: meeting.title, isMeeting: true)
            }
            .buttonStyle(DISecondaryButtonStyle(destructive: true))
            .disabled(removingSchedule)
        }
    }

    // MARK: Admin

    /// The Halqah's command centre, for its admins: going live, then a tile
    /// for each thing they run, each saying what waits in it.
    private var adminSection: some View {
        VStack(alignment: .leading, spacing: DISpacing.sm) {
            DISectionHeader(titleKey: "Halqah admin", systemImage: "person.badge.key")
            if layout.showsAdminExtras, group.isMarkaz, let markazAccess, markazAccess.canReport {
                MarkazEntryCards(service: service, access: markazAccess)
                    .diAppear(delay: 0.04)
            }
            if layout.showsGoLive {
                Button {
                    sheet = .live
                } label: {
                    HalqahHeroTileLabel(
                        titleKey: "Go live",
                        subtitle: goLiveLine,
                        systemImage: "dot.radiowaves.left.and.right",
                        isLive: detail?.live != nil
                    )
                }
                .buttonStyle(HalqahTileButtonStyle())
                .halqahTileAccessibility(titleKey: "Go live", value: goLiveLine, hintKey: goLiveHint)
                .diAppear(delay: 0.08)
            }
            if layout.showsStartTile(isLive: detail?.live != nil) {
                startTile
                    .diAppear(delay: 0.08)
            }
            HalqahTileGrid(items: adminTiles.filter { layout.showsAdminTile($0.id) })
                .diAppear(delay: 0.12)
            if layout.showsAdminExtras {
                adminExtras
            }
        }
        .task(id: group.id) {
            guard group.isMarkaz else { return }
            markazAccess = await MarkazAccessCache.access(using: service)
        }
    }

    /// A simple page's start tile: the server's own words ("Start Daily North
    /// America Nightly Zikr"), or Go live without them. It opens the simple
    /// start sheet.
    private var startTile: some View {
        let start = HalqahStartForm(simple: true, startTitle: detail?.group.startTitle)
        return Button {
            sheet = .live
        } label: {
            HalqahHeroTileLabel(
                titleKey: "Go live",
                subtitle: goLiveLine,
                systemImage: "dot.radiowaves.left.and.right",
                isLive: detail?.live != nil,
                verbatimTitle: start.heading
            )
        }
        .buttonStyle(HalqahTileButtonStyle())
        .accessibilityLabel(start.heading.map { Text(verbatim: $0) } ?? Text("Go live"))
        .accessibilityValue(goLiveLine)
        .accessibilityHint(Text("Starts the Zikr for the whole Halqah."))
        .accessibilityIdentifier("halqah-simple-start")
    }

    /// The drafts waiting for approval.
    @ViewBuilder
    private var adminExtras: some View {
        if draftsFailed {
            DICard {
                VStack(alignment: .leading, spacing: DISpacing.sm) {
                    Text("Drafts could not be loaded. Try again to see posts waiting for approval.")
                        .diInterfaceFont(.subheadline)
                        .foregroundStyle(DIColor.textPrimary)
                    Button("Try again") { Task { await load() } }
                        .buttonStyle(DISecondaryButtonStyle())
                }
            }
        }
        if !draftsFailed && !drafts.isEmpty {
            DISectionHeader(titleKey: "Waiting for approval", systemImage: "tray.full")
            ForEach(drafts) { draft in
                GroupDraftCard(draft: draft) { title, body in
                    await performChange { try await service.publishDraft(draft.id, in: group.id, title: title, body: body) }
                } onDiscard: {
                    await performChange { try await service.removePost(draft.id, in: group.id) }
                }
            }
        }
    }

    /// What the Go live tile says: what is live now, or what it starts. It
    /// names no meeting while no room can open.
    private var goLiveLine: Text {
        if let live = detail?.live {
            let title = live.title ?? (live.isMeeting ? String(localized: "Group meeting") : String(localized: "Halqah Zikr"))
            return Text("Live now: \(title)")
        }
        guard meetingsReady else { return Text("Start now and notify the group") }
        return Text("Start Halqah zikr or meeting now")
    }

    /// What VoiceOver says the Go live tile does.
    private var goLiveHint: LocalizedStringKey {
        meetingsReady ? "Starts a zikr or meeting for the whole Halqah." : "Starts the Zikr for the whole Halqah."
    }

    /// The admin tiles. Each opens the sheet its button always opened; the
    /// line beneath comes from what the page has already loaded.
    private var adminTiles: [HalqahTileItem] {
        let unreadCount = detail?.unreadDuaRequests ?? 0
        let draftCount = draftsFailed ? 0 : drafts.count
        let postLine: Text = draftCount > 0 ? Text("Drafts waiting: \(draftCount)") : Text("Pictures, videos and messages")
        let duaLine: Text = unreadCount > 0 ? Text("\(unreadCount) new") : Text("No new requests")
        var tiles: [HalqahTileItem] = []
        tiles.append(HalqahTileItem(
            id: "people", titleKey: "People", subtitle: Text("Members, admins and invitations"),
            systemImage: "person.2.badge.gearshape", hintKey: "Opens the members, admins and invitations."
        ) { sheet = .people })
        tiles.append(HalqahTileItem(
            id: "post", titleKey: "New post", subtitle: postLine,
            systemImage: "square.and.pencil", badge: draftCount > 0 ? draftCount : nil, isAlive: draftCount > 0,
            hintKey: "Opens a new post for this Halqah."
        ) { sheet = .post })
        tiles.append(HalqahTileItem(
            id: "meeting", titleKey: "Schedule a meeting", subtitle: nextMeetingLine,
            systemImage: "calendar.badge.plus", tint: DIColor.accent, hintKey: "Opens the meeting planner."
        ) { sheet = .meeting })
        tiles.append(HalqahTileItem(
            id: "zikr", titleKey: "Add a zikr time", subtitle: zikrTimesLine,
            systemImage: "clock.badge", hintKey: "Adds a regular zikr time to this Halqah."
        ) { sheet = .zikr })
        tiles.append(HalqahTileItem(
            id: "duas", titleKey: "Dua requests", subtitle: duaLine,
            systemImage: "hands.sparkles", tint: DIColor.accent, badge: unreadCount > 0 ? unreadCount : nil,
            isAlive: unreadCount > 0, hintKey: "Opens the dua requests sent to the admins."
        ) { sheet = .duas })
        tiles.append(HalqahTileItem(
            id: "history", titleKey: "Past sessions", subtitle: Text("Attendance of each session"),
            systemImage: "list.bullet.clipboard", hintKey: "Opens past sessions and who attended them."
        ) { sheet = .history })
        if layout.showsReports {
            tiles.append(HalqahTileItem(
                id: "reports", titleKey: "Reports", subtitle: Text("Daily and monthly"),
                systemImage: "chart.bar.doc.horizontal", tint: DIColor.accent,
                hintKey: "Opens this Halqah's daily and monthly reports."
            ) { sheet = .reports })
        }
        return tiles
    }

    /// The next meeting not yet over, in the phone's own time.
    private var nextMeetingLine: Text {
        let now = Date()
        let upcoming = detail?.meetings.first { meeting in
            meeting.startsAt.addingTimeInterval(TimeInterval(meeting.durationMinutes * 60)) > now
        }
        if let upcoming {
            return Text("Next meeting: \(ZikrScheduleMath.localTimeText(upcoming.startsAt))")
        }
        return Text("No meeting planned")
    }

    /// The next zikr time, in the phone's own time.
    private var zikrTimesLine: Text {
        guard let sessions = detail?.zikrSessions, !sessions.isEmpty else { return Text("No zikr times yet") }
        if let upcoming = HalqahSchedule.nextZikr(in: sessions, at: Date(), calculator: dependencies?.prayerCalculation) {
            return Text("Next zikr: \(ZikrScheduleMath.localTimeText(upcoming.start))")
        }
        let zikrCount = sessions.count
        return Text("Zikr times: \(zikrCount)")
    }

    // MARK: Posts

    @ViewBuilder
    private var postsSection: some View {
        VStack(alignment: .leading, spacing: DISpacing.sm) {
            DISectionHeader(titleKey: "Announcements", systemImage: "megaphone")
            if posts.isEmpty {
                DICard {
                    Text("Nothing has been posted to this group yet.")
                        .diInterfaceFont(.subheadline)
                        .foregroundStyle(DIColor.textMuted)
                }
            }
            ForEach(posts) { post in
                postCard(post)
                    .contextMenu { postMenu(post) }
            }
        }
        .sheet(item: $reportTarget) { (target: CommunityReportTarget) in
            CommunityReportSheet(target: target, service: service)
        }
    }

    /// Report, in the post's context menu (press and hold).
    @ViewBuilder
    private func postMenu(_ post: MemberGroupPost) -> some View {
        Button {
            reportTarget = CommunityReportTarget(groupID: group.id, kind: .post, targetID: post.id)
        } label: {
            Label("Report", systemImage: "flag")
        }
    }

    private func postCard(_ post: MemberGroupPost) -> some View {
        DICard {
            VStack(alignment: .leading, spacing: DISpacing.sm) {
                HStack(spacing: DISpacing.sm) {
                    Image(systemName: post.kind == .zikr ? "waveform" : "megaphone")
                        .foregroundStyle(DIColor.accent)
                    // A post of pictures alone may have no title.
                    if !post.title.isEmpty {
                        Text(verbatim: post.title)
                            .diInterfaceFont(.headline)
                    }
                    Spacer(minLength: 0)
                }
                Text(post.publishedAt, format: .dateTime.day().month(.wide).year())
                    .diInterfaceFont(.caption)
                    .foregroundStyle(.secondary)
                if let media = post.media, !media.isEmpty {
                    PostMediaView(media: media, audioPlayer: dependencies?.audioPlayer, title: post.title.isEmpty ? String(localized: "Play the video") : post.title)
                }
                if let imageURL = post.imageURL {
                    GroupPostImage(url: imageURL)
                }
                if let body = post.body, body != post.title {
                    Text(verbatim: body)
                        .diInterfaceFont(.subheadline)
                }
                if let videoID = post.youtubeVideoID {
                    if playingVideoID == videoID {
                        YouTubePlayerView(videoID: videoID)
                            .frame(height: 210)
                            .clipShape(RoundedRectangle(cornerRadius: DIRadius.md, style: .continuous))
                    } else {
                        Button {
                            playingVideoID = videoID
                            DIHaptics.light()
                        } label: {
                            Label(post.kind == .zikr ? "Play the recorded zikr" : "Play the video", systemImage: "play.circle.fill")
                        }
                        .buttonStyle(DISecondaryButtonStyle())
                    }
                }
                if let linkURL = post.linkURL {
                    DIExternalResourceLink(
                        destination: linkURL,
                        title: String(localized: "Open link"),
                        systemImage: "arrow.up.right.square",
                        accessibilityTitle: "Open link"
                    )
                }
                if detail?.canManage == true {
                    Button(removingPost ? LocalizedStringKey("Removing") : LocalizedStringKey("Remove"), role: .destructive) {
                        postToRemove = post
                    }
                    .buttonStyle(DISecondaryButtonStyle(destructive: true))
                    .disabled(removingPost)
                }
            }
        }
    }

    // MARK: Behaviour

    private func load() async {
        loadGeneration += 1
        let generation = loadGeneration
        // A full refresh supersedes any in-flight quiet session poll.
        detailGeneration += 1
        isLoading = true
        failure = nil
        draftsFailed = false
        defer { if generation == loadGeneration { isLoading = false } }
        do {
            var loaded = try await service.detail(of: group.id)
            // The group's clock counts from when the answer arrived here, so a
            // phone whose clock is wrong still plays in step.
            loaded.live?.playback?.at = Date()
            let loadedPosts = try await service.posts(in: group.id)
            try Task.checkCancellation()
            guard generation == loadGeneration else { return }
            // Do not publish an empty announcement list while it is unresolved.
            if let notifications = dependencies?.notifications {
                await HalqahReminderState.shared.reconcile(groupID: group.id,
                    sessionIDs: Set(loaded.zikrSessions.map(\.id)), notifications: notifications)
            }
            guard generation == loadGeneration, !Task.isCancelled else { return }
            detail = loaded
            posts = loadedPosts
            if loaded.canManage {
                do {
                    let loadedDrafts = try await service.posts(in: group.id, drafts: true)
                    try Task.checkCancellation()
                    guard generation == loadGeneration else { return }
                    drafts = loadedDrafts
                } catch is CancellationError {
                    return
                } catch {
                    guard generation == loadGeneration else { return }
                    draftsFailed = true
                }
            } else {
                drafts = []
            }
            let loadedSheikh = await dependencies?.officialPlatform.sheikhLiveZikr()
            guard generation == loadGeneration, !Task.isCancelled else { return }
            sheikhLive = loadedSheikh
        } catch is CancellationError {
            return
        } catch {
            guard generation == loadGeneration else { return }
            failure = error.localizedDescription
        }
    }

    /// A refresh that never replaces the page with an error, for the
    /// session's own updates.
    private func refreshQuietly() async {
        guard !isLoading else { return }
        detailGeneration += 1
        let generation = detailGeneration
        guard var loaded = try? await service.detail(of: group.id),
              generation == detailGeneration, !Task.isCancelled else { return }
        loaded.live?.playback?.at = Date()
        if let notifications = dependencies?.notifications {
            await HalqahReminderState.shared.reconcile(groupID: group.id,
                sessionIDs: Set(loaded.zikrSessions.map(\.id)), notifications: notifications)
        }
        guard generation == detailGeneration, !Task.isCancelled else { return }
        detail = loaded
    }

    private func join(meetingID: String?) async {
        if NativeHalqaSession.shared.lifecycle.transport != nil {
            joinError = String(localized: "Return to your current session or leave it before joining another.")
            return
        }
        joining = true
        joinError = nil
        defer { joining = false }
        do {
            room = try await service.join(groupID: group.id, meetingID: meetingID)
        } catch {
            joinError = error.localizedDescription
        }
    }
}

extension GroupRoomPass: Identifiable {
    var id: String { authToken }
}

// MARK: - Next zikr card

/// The member's own card while nothing is live: the next zikr counting down
/// in a ring, its time in the phone's own time, and Join - quiet now, lit in
/// the session card the moment the Halqah goes live. A dua request can be
/// sent from here too; the server takes one at any time.
private struct HalqahNextZikrCard: View {
    let upcoming: HalqahSchedule.Upcoming
    let now: Date
    let groupID: String
    let service: MemberGroupService
    /// Reloads the page after a request is sent, so the admins' count of
    /// new requests is current, as the live card does.
    let onChange: () async -> Void

    @State private var composingDua = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.locale) private var locale

    var body: some View {
        let underway = upcoming.start <= now
        let layout = typeSize.halqahRowLayout()
        VStack(alignment: .leading, spacing: DISpacing.md) {
            layout {
                HalqahCountdownRing(start: upcoming.start, since: upcoming.since, now: now)
                VStack(alignment: .leading, spacing: DISpacing.xs) {
                    Text(underway ? "The zikr time has begun" : "Next zikr")
                        .diInterfaceFont(.caption, weight: .semibold)
                        .foregroundStyle(DIColor.accent)
                    Text(verbatim: upcoming.session.displayTitle(urdu: DIBrand.readsUrdu(locale)))
                        .diInterfaceFont(.headline)
                        .foregroundStyle(DIColor.textPrimary)
                    Text("Your time: \(ZikrScheduleMath.localTimeText(upcoming.start))")
                        .diInterfaceFont(.subheadline, weight: .semibold)
                        .foregroundStyle(DIColor.primary)
                    scheduleLine
                        .diInterfaceFont(.caption)
                        .foregroundStyle(DIColor.textMuted)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            // Join opens nothing until the Halqah goes live; the session
            // card then shows it, lit, in its place.
            Button {} label: {
                Label("Join", systemImage: "person.3.fill")
            }
            .buttonStyle(HalqahLiveButtonStyle(isLive: false))
            .disabled(true)
            .accessibilityHint(Text("Opens here when the Halqah goes live."))
            Text("Opens here when the Halqah goes live.")
                .diInterfaceFont(.caption)
                .foregroundStyle(DIColor.textMuted)
                .accessibilityHidden(true)
            HalqahTile(item: duaTile, axis: .horizontal)
        }
        .halqahCard(tint: DIColor.accent)
        // The same composer, and the same request, as on the live card.
        .sheet(isPresented: $composingDua, onDismiss: { Task { await onChange() } }) {
            NavigationStack {
                GroupDuaComposer(groupID: groupID, service: service)
            }
        }
    }

    private var duaTile: HalqahTileItem {
        HalqahTileItem(
            id: "dua", titleKey: "Send a dua request",
            subtitle: Text("Only the group's admins see it, and remember it in the dua at the end of the zikr."),
            systemImage: "hands.sparkles", tint: DIColor.accent,
            hintKey: "Sends a dua request to the Halqah's admins."
        ) { composingDua = true }
    }

    /// How the time is set: against a prayer at Dar-ul-Irfan, daily, or on
    /// some days - as its row says.
    @ViewBuilder
    private var scheduleLine: some View {
        if let announcement = ZikrAnchorResolver.announcement(for: upcoming.session) {
            Text(verbatim: announcement)
        } else if ZikrScheduleMath.isDaily(upcoming.session.weekdays) {
            Text("Daily")
        } else {
            Text(verbatim: ZikrScheduleMath.shortWeekdaySymbols(for: upcoming.session.weekdays).joined(separator: " · "))
        }
    }
}

// MARK: - Zikr row

/// One of the group's zikr times, in the phone's own time, with a reminder.
private struct GroupZikrRow: View {
    let session: ZikrSession
    let groupID: String
    let dependencies: AppDependencies?
    let canManage: Bool
    let removing: Bool
    let onRemove: () -> Void
    /// Change video: what the time plays (admins of a Halqah with video
    /// clips only; nil everywhere else).
    let onEdit: (() -> Void)?

    @State private var reminderOn = false
    @State private var reminderBlocked = false
    @State private var reminderWorking = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.locale) private var locale
    @ScaledMetric(relativeTo: .title3) private var iconBox: CGFloat = 40

    private var resolved: ZikrSession {
        guard let calculator = dependencies?.prayerCalculation else { return session }
        return ZikrAnchorResolver.resolved(session, at: Date(), calculator: calculator)
    }

    private var reminderKey: String { "groupZikrReminder.\(groupID).\(session.id)" }

    /// What the time plays by itself; a clip's part follows its title.
    private var autoplayLine: String? {
        guard let title = session.autoplayTitle else { return nil }
        guard let item = session.autoplay?.first, item.isVideo, item.startSeconds != nil || item.endSeconds != nil else { return title }
        let start = ClipTime.text(item.startSeconds ?? 0)
        let end = item.endSeconds.map { ClipTime.text($0) } ?? ""
        return "\(title) · \(start) - \(end)"
    }

    var body: some View {
        let current = resolved
        let layout = typeSize.halqahRowLayout(alignment: .top)
        layout {
            Image(systemName: session.zikrAnchor == nil ? "clock.fill" : "moon.stars.fill")
                .diInterfaceFont(.headline)
                .foregroundStyle(DIColor.primary)
                .frame(width: iconBox, height: iconBox)
                .background(Circle().fill(DIColor.primary.opacity(0.12)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: DISpacing.xs) {
                Text(verbatim: session.displayTitle(urdu: DIBrand.readsUrdu(locale))).diInterfaceFont(.headline)
                if let start = ZikrScheduleMath.currentOrNextOccurrence(of: current, at: Date()) {
                    Text("Your time: \(ZikrScheduleMath.localTimeText(start))")
                        .diInterfaceFont(.subheadline, weight: .semibold)
                        .foregroundStyle(DIColor.primary)
                }
                if let announcement = ZikrAnchorResolver.announcement(for: session) {
                    Text(verbatim: announcement).diInterfaceFont(.caption).foregroundStyle(DIColor.textMuted)
                } else if ZikrScheduleMath.isDaily(session.weekdays) {
                    Text("Daily").diInterfaceFont(.caption).foregroundStyle(DIColor.textMuted)
                } else {
                    Text(verbatim: ZikrScheduleMath.shortWeekdaySymbols(for: session.weekdays).joined(separator: " · "))
                        .diInterfaceFont(.caption).foregroundStyle(DIColor.textMuted)
                }
                if let autoplay = autoplayLine {
                    Label("Plays by itself: \(autoplay)", systemImage: "play.circle")
                        .diInterfaceFont(.caption)
                        .foregroundStyle(DIColor.textMuted)
                }
                Toggle("Remind me", isOn: Binding(
                    get: { reminderOn },
                    set: { on in Task { await setReminder(on) } }
                ))
                    .tint(DIColor.primary)
                    .disabled(reminderWorking)
                if reminderBlocked {
                    Text("Notifications are off for Darul Irfan. Allow them in iOS Settings to receive Halqah notifications.")
                        .diInterfaceFont(.footnote).foregroundStyle(DIColor.textMuted)
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                    .buttonStyle(DICompactButtonStyle())
                }
                if canManage, let onEdit {
                    Button(action: onEdit) {
                        Label("Change video", systemImage: "play.rectangle")
                    }
                    .buttonStyle(DISecondaryButtonStyle())
                    .disabled(removing)
                    .accessibilityIdentifier("zikr-time-change-video")
                }
                if canManage {
                    Button("Remove this time", role: .destructive, action: onRemove)
                        .buttonStyle(DISecondaryButtonStyle(destructive: true))
                        .disabled(removing)
                }
            }
        }
        .halqahCard()
        .task(id: reminderKey) { await refreshReminder() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await refreshReminder() } }
        }
    }

    /// A week of reminders, set again each time this row appears: one
    /// reminder used to fire once and then stay silent until the page was
    /// opened again.
    private func refreshReminder() async {
        guard !reminderWorking else { return }
        if let notifications = dependencies?.notifications, await notifications.notificationsAllowed() {
            reminderBlocked = false
        }
        await setReminder(UserDefaults.standard.bool(forKey: reminderKey), clearBlocked: false)
    }

    private func setReminder(_ on: Bool, clearBlocked: Bool = true) async {
        guard !reminderWorking else { return }
        reminderWorking = true
        defer { reminderWorking = false }
        if clearBlocked { reminderBlocked = false }
        guard let notifications = dependencies?.notifications else { return }
        if on, await notifications.requestPermission(),
           HalqahReminderState.shared.permits(groupID: groupID, sessionID: session.id) {
            await ZikrReminders.schedule(
                session,
                id: reminderKey,
                body: String(localized: "Halqah zikr begins soon. Open Darul Irfan to join it."),
                notifications: notifications,
                calculator: dependencies?.prayerCalculation
            )
            // Permission and scheduling suspend; a successful delete/refresh may
            // have invalidated this row while either operation was in flight.
            reminderOn = HalqahReminderState.shared.permits(groupID: groupID, sessionID: session.id)
            if !reminderOn { await notifications.cancelReminder(id: reminderKey) }
        } else {
            if on { reminderBlocked = true }
            reminderOn = false
            await notifications.cancelReminder(id: reminderKey)
        }
        if HalqahReminderState.shared.permits(groupID: groupID, sessionID: session.id) {
            UserDefaults.standard.set(reminderOn, forKey: reminderKey)
        } else {
            UserDefaults.standard.removeObject(forKey: reminderKey)
        }
    }
}

// MARK: - Draft card

/// A forwarded or saved draft, which an admin may tidy before publishing.
private struct GroupDraftCard: View {
    let draft: MemberGroupPost
    let onPublish: (String, String?) async -> Void
    let onDiscard: () async -> Void

    @State private var title: String
    @State private var bodyText: String
    @State private var working = false

    init(draft: MemberGroupPost, onPublish: @escaping (String, String?) async -> Void, onDiscard: @escaping () async -> Void) {
        self.draft = draft
        self.onPublish = onPublish
        self.onDiscard = onDiscard
        _title = State(initialValue: draft.title)
        _bodyText = State(initialValue: draft.body ?? "")
    }

    var body: some View {
        DICard {
            VStack(alignment: .leading, spacing: DISpacing.sm) {
                Label(draft.source == "whatsapp" ? "Forwarded from WhatsApp" : (draft.source == "feed" ? "From the official feed" : "Saved draft"),
                      systemImage: "tray")
                    .diInterfaceFont(.caption, weight: .semibold)
                    .foregroundStyle(DIColor.accent)
                if let imageURL = draft.imageURL {
                    GroupPostImage(url: imageURL)
                }
                TextField("Title", text: $title, axis: .vertical)
                    .diInterfaceFont(.headline)
                    .disabled(working)
                TextField("Message", text: $bodyText, axis: .vertical)
                    .diInterfaceFont(.subheadline)
                    .lineLimit(2...10)
                    .disabled(working)
                VStack(alignment: .leading, spacing: DISpacing.sm) { draftActions }
            }
        }
    }

    @ViewBuilder
    private var draftActions: some View {
        Button {
            working = true
            Task {
                defer { working = false }
                // Always sent: an emptied message is cleared, not
                // left out (which kept the forwarded text).
                await onPublish(title, bodyText)
            }
        } label: {
            Label("Publish to the group", systemImage: "paperplane.fill")
        }
        .buttonStyle(DIPrimaryButtonStyle())
        .disabled(working || title.trimmingCharacters(in: .whitespaces).isEmpty)
        Button("Discard", role: .destructive) {
            working = true
            Task { defer { working = false }; await onDiscard() }
        }
        .buttonStyle(DISecondaryButtonStyle(destructive: true))
        .disabled(working)
    }
}
