import Foundation

/// Tells the Watch whether Our Sheikh's Zikr is on, and its stage, so the
/// Watch app can show the stage while the Zikr is heard on the iPhone.
///
/// The Watch asks no server itself: this asks the same public question every
/// Join in the app follows (`OfficialPlatformService.sheikhLiveState`), and
/// hands the answer over beside the prayer times. It asks only while a Watch
/// with the app on it is there, and tells the Watch only what is new: the
/// Zikr going on, each stage, its end; and, while the Zikr is on, that it
/// still is, once a minute, because the Watch stops calling it live when the
/// iPhone has been quiet for three (`WatchLiveZikr.trust`). A server that
/// cannot be reached tells the Watch nothing, and so ends nothing.
@MainActor
final class WatchLiveZikrFeed {
    /// How often the server is asked while the Zikr is on, and otherwise.
    static let liveInterval: Duration = .seconds(20)
    static let idleInterval: Duration = .seconds(60)
    /// While the Zikr is on, the Watch is told so again this often.
    static let repeatAfter: TimeInterval = 60

    private let platform: OfficialPlatformService
    private weak var watchSync: WatchSyncService?
    private var memory = SheikhLiveMemory()
    private var lastSent: WatchLiveZikr?
    private var task: Task<Void, Never>?

    init(platform: OfficialPlatformService, watchSync: WatchSyncService) {
        self.platform = platform
        self.watchSync = watchSync
    }

    /// Starts asking; a second call changes nothing. The asking stops by
    /// itself when the app is suspended and goes on when it runs again.
    func start() {
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                guard let wait = await self?.step() else { return }
                try? await Task.sleep(for: wait)
            }
        }
    }

    /// One question and, where there is news, one word to the Watch; returns
    /// how long to wait before the next.
    private func step() async -> Duration? {
        guard let watchSync else { return nil }
        guard watchSync.watchAppIsThere else { return Self.idleInterval }
        let answer = await platform.sheikhLiveState()
        let now = Date()
        memory.hear(answer, at: now)
        if let message = Self.message(answer: answer, memory: memory, lastSent: lastSent, at: now) {
            watchSync.sendLiveZikr(message)
            lastSent = message
        }
        return memory.live != nil ? Self.liveInterval : Self.idleInterval
    }

    /// What to tell the Watch after one answer; nil when there is nothing
    /// new to tell.
    static func message(
        answer: SheikhLiveAnswer,
        memory: SheikhLiveMemory,
        lastSent: WatchLiveZikr?,
        at now: Date
    ) -> WatchLiveZikr? {
        // No answer says nothing either way.
        if case .unknown = answer { return nil }
        let live = memory.live
        let message = WatchLiveZikr(
            isLive: live != nil,
            startedAt: live?.startedAt,
            stageTitle: live?.stageTitle,
            stageTitleUr: live?.stageTitleUr,
            stageID: live?.stageID,
            endedAt: memory.endedAt,
            heardAt: now
        )
        guard let lastSent else {
            // The first word is worth sending when the Zikr is on, or ended
            // a short while ago; "nothing is on" is what the Watch assumes.
            return message.isLive || message.recentEnd(at: now) != nil ? message : nil
        }
        var unchanged = message
        unchanged.heardAt = lastSent.heardAt
        if unchanged != lastSent { return message }
        if message.isLive, now.timeIntervalSince(lastSent.heardAt) >= repeatAfter { return message }
        return nil
    }
}
