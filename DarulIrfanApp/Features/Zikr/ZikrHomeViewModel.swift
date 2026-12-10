import Foundation
import Observation

/// State for the Zikr home screen: the online zikr schedule (from bundled
/// seed data, remotely updatable via the content manifest), per-session
/// reminder toggles persisted in UserDefaults, the live broadcast, the
/// recorded zikr, and the Tasbih tile's last counter.
@Observable
@MainActor
final class ZikrHomeViewModel {
    private let notifications: any NotificationScheduling
    private let platform: OfficialPlatformService
    private let watchSync: WatchSyncService
    private let prayerCalculation: any PrayerCalculationServicing
    /// The personal counters, for the Tasbih tile; nil shows no count.
    private let trackerRepository: (any TrackerRepositoryProtocol)?
    /// Whether this person is shown the full app; nil asks `AppPhase`.
    private let fullAppOverride: Bool?
    /// The full app's recordings: the member's own list on the platform
    /// (`GET /v1/members/recorded-zikr`), which answers only the people
    /// offered the full app. The public feed has none since 8 December.
    private let readRecordings: @Sendable () async throws -> [OfficialFeedItem]
    private var showsFullApp: Bool { fullAppOverride ?? AppPhase.shared.showsFullApp }

    private(set) var sessions: [ZikrSession] = []
    private(set) var nextOccurrences: [String: Date] = [:]
    private(set) var reminderEnabled: [String: Bool] = [:]
    private(set) var isLoaded = false
    private(set) var live: LiveBroadcast = .offline
    /// Our Sheikh's Zikr from one answer of the server to the next.
    private var sheikhMemory = SheikhLiveMemory()
    /// Our Sheikh's own live Zikr (nil while it is not live): what Daily
    /// Zikr's and the Tahajjud zikr's Join follow (owner, 2026-11-06).
    var sheikhLive: SheikhLiveZikr? { sheikhMemory.live }
    /// When Our Sheikh's Zikr last ended, as far as this phone knows. From
    /// then on the Our Sheikh card counts to the next session, whatever is
    /// left of the ended one's scheduled time (owner, 2026-12-08).
    var sheikhEndedAt: Date? { sheikhMemory.endedAt }
    /// The channel's recordings of the daily online zikr, newest first,
    /// listed under the Our Sheikh card's Join in the full app. The recorded
    /// Zikr is for the Silsila's admins (owner, 2026-12-08): Phase 1 neither
    /// reads nor keeps them, and the list is empty there.
    private(set) var recordedZikr: [OfficialFeedItem] = []
    /// The signed-in member's groups where zikr (or a meeting) is live now.
    private(set) var liveGroups: [MemberGroup] = []
    /// The counter used last, shown on the Tasbih tile.
    private(set) var practice: ZikrPracticeSummary?
    var showPermissionAlert = false

    init(
        notifications: any NotificationScheduling,
        platform: OfficialPlatformService,
        watchSync: WatchSyncService,
        prayerCalculation: any PrayerCalculationServicing,
        trackerRepository: (any TrackerRepositoryProtocol)? = nil,
        fullApp: Bool? = nil,
        recordings: (@Sendable () async throws -> [OfficialFeedItem])? = nil
    ) {
        self.notifications = notifications
        self.platform = platform
        self.watchSync = watchSync
        self.prayerCalculation = prayerCalculation
        self.trackerRepository = trackerRepository
        self.fullAppOverride = fullApp
        self.readRecordings = recordings ?? { try await MemberGroupService().recordedZikr() }
    }

    /// Daily Zikr's session, shown on the Our Sheikh card. It stays in
    /// `sessions`, which the reminders, widgets and Today follow.
    var dailySession: ZikrSession? { ZikrSessionRoles.dailySession(in: sessions) }

    /// The Tahajjud zikr's session, shown on the same card.
    var tahajjudSession: ZikrSession? { ZikrSessionRoles.tahajjudSession(in: sessions) }

    /// The sessions with a panel of their own: any the administrators
    /// publish that is neither of those two.
    var otherSessions: [ZikrSession] { ZikrSessionRoles.otherSessions(in: sessions) }

    /// How many recordings the card lists.
    private static let recordingsListed = 10

    /// A recording of the daily online zikr, which the channel uploads every
    /// day; Discover's Bayans list everything else.
    static func isZikrRecording(_ item: OfficialFeedItem) -> Bool {
        item.title.localizedCaseInsensitiveContains("online zikr")
    }

    /// The recordings for the card, in the full app only, from the member's
    /// own list on the platform: the public feed has left them out since 8
    /// December. When the list cannot be read, the card keeps what it
    /// showed. In Phase 1 nothing is read and nothing is kept.
    func loadRecordedZikr(forceRefresh: Bool = false) async {
        guard showsFullApp else {
            if !recordedZikr.isEmpty { recordedZikr = [] }
            return
        }
        let recordings = try? await readRecordings()
        // The switch may have been turned off while the list was read.
        guard showsFullApp else {
            if !recordedZikr.isEmpty { recordedZikr = [] }
            return
        }
        if let recordings { recordedZikr = Self.listed(recordings) }
    }

    /// What the card lists of the recordings it is given: the daily Zikr's
    /// alone, newest first, ten at most.
    static func listed(_ items: [OfficialFeedItem]) -> [OfficialFeedItem] {
        Array(items.filter { PhaseOneRoutes.isRecordedZikr($0) }
            .sorted { $0.publishedAt > $1.publishedAt }
            .prefix(recordingsListed))
    }

    func load(forceRefresh: Bool = false) async {
        let bootstrap = await platform.bootstrap(forceRefresh: forceRefresh)
        live = await platform.currentLiveBroadcast(forceRefresh: forceRefresh)
        sheikhMemory.hear(await platform.sheikhLiveState(), at: Date())
        await loadRecordedZikr(forceRefresh: forceRefresh)
        let remote = bootstrap.schedules.map { schedule in
            ZikrSession(
                id: schedule.id,
                title: schedule.title,
                weekdays: schedule.weekdays,
                startHour: schedule.startHour,
                startMinute: schedule.startMinute,
                durationMinutes: schedule.durationMinutes,
                timeZoneIdentifier: schedule.timeZoneIdentifier,
                joinUrl: schedule.joinURL?.absoluteString,
                instructions: schedule.instructions,
                availabilityNote: schedule.availabilityNote,
                sourceUrl: nil
            )
        }
        // A schedule the administrators publish wins. Without one, the
        // bundled sessions are the official schedule itself - "After Isha and
        // Tahajjud (Pakistan Time)", from naqshbandiaowaisiah.org - computed
        // at Dar-ul-Irfan for today rather than a fixed guess. (A reachable
        // control plane with no schedule used to blank the section; it has
        // published none, so every tester saw "Schedule not available".)
        let now = Date()
        let source = remote.isEmpty ? SeedBundle.zikrSessions() : remote
        let loaded = source.map { ZikrAnchorResolver.resolved($0, at: now, calculator: prayerCalculation) }
        sessions = loaded
        watchSync.updateZikrSessions(loaded)

        var occurrences: [String: Date] = [:]
        for session in loaded {
            occurrences[session.id] = ZikrScheduleMath.nextOccurrence(of: session, after: now)
        }
        nextOccurrences = occurrences

        for session in loaded {
            let enabled = UserDefaults.standard.bool(forKey: reminderKey(session.id))
            reminderEnabled[session.id] = enabled
            if enabled {
                // Each reminder is a one-off notification: refresh the coming
                // week of them every time the screen loads.
                await scheduleReminder(for: session)
            }
        }
        isLoaded = true
    }

    /// Keeps the live state current while the screen is open, so a session's
    /// Join turns on when Our Sheikh's Zikr (or a video) goes live: every 10
    /// seconds during the broadcast, so the host's cue shows promptly, and
    /// every 30 otherwise.
    func followLive() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(sheikhLive != nil || live.state == .live ? 10 : 30))
            if Task.isCancelled { break }
            live = await platform.currentLiveBroadcast(forceRefresh: true)
            sheikhMemory.hear(await platform.sheikhLiveState(), at: Date())
        }
    }

    /// Keeps the live halqahs current while the screen is open.
    func followLiveGroups(service: MemberGroupService) async {
        while !Task.isCancelled {
            await refreshLiveGroups(service: service)
            try? await Task.sleep(for: .seconds(30))
        }
    }

    /// Re-reads the counters, so the Tasbih tile shows the count left on
    /// returning from them.
    func refreshPractice() async {
        guard let trackerRepository else {
            practice = nil
            return
        }
        let counters = (try? await trackerRepository.tasbihCounters()) ?? []
        practice = ZikrPracticeSummary.latest(from: counters)
    }

    func refreshLiveGroups(service: MemberGroupService) async {
        guard await service.isSignedIn, let list = try? await service.groups() else {
            liveGroups = []
            return
        }
        liveGroups = list.groups.filter { $0.isLive == true }
    }

    func isReminderEnabled(_ sessionID: String) -> Bool {
        reminderEnabled[sessionID] ?? false
    }

    func nextOccurrence(forSessionID sessionID: String) -> Date? {
        nextOccurrences[sessionID]
    }

    func setReminder(_ enabled: Bool, for session: ZikrSession) async {
        if enabled {
            let granted = await notifications.requestPermission()
            guard granted else {
                reminderEnabled[session.id] = false
                UserDefaults.standard.set(false, forKey: reminderKey(session.id))
                showPermissionAlert = true
                return
            }
            reminderEnabled[session.id] = true
            UserDefaults.standard.set(true, forKey: reminderKey(session.id))
            await scheduleReminder(for: session)
        } else {
            reminderEnabled[session.id] = false
            UserDefaults.standard.set(false, forKey: reminderKey(session.id))
            await notifications.cancelReminder(id: reminderKey(session.id))
        }
    }

    // MARK: - Private

    private func reminderKey(_ sessionID: String) -> String {
        "zikrReminder.\(sessionID)"
    }

    /// The coming week of reminders for one session. A single reminder fired
    /// once and then stayed silent until this screen was opened again; the
    /// app now also refreshes them with the prayer alerts (ZikrReminders).
    /// The Tahajjud zikr's says it is joined live in Darul Irfan; Daily
    /// Zikr's is titled "Daily Online Zikr", as the card names it.
    private func scheduleReminder(for session: ZikrSession) async {
        // Always recompute: the occurrence cached at load() may have passed
        // while the screen stayed open.
        let now = Date()
        let current = ZikrAnchorResolver.resolved(session, at: now, calculator: prayerCalculation)
        if let next = ZikrScheduleMath.nextOccurrence(of: current, after: now) {
            nextOccurrences[session.id] = next
        }
        await ZikrReminders.schedule(
            session,
            id: reminderKey(session.id),
            title: ZikrReminders.title(for: session),
            body: ZikrReminders.body(for: session),
            notifications: notifications,
            calculator: prayerCalculation,
            now: now
        )
    }
}
