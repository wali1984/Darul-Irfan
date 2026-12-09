import Foundation
import UIKit
import WatchConnectivity

extension WCSession: WatchLink {
    var watchAppIsThere: Bool {
        activationState == .activated && isPaired && isWatchAppInstalled
    }
}

@MainActor
final class WatchSyncService: NSObject, WCSessionDelegate {
    /// Occurrences shown per session: covers the nine days of prayer times
    /// the snapshot carries.
    static let zikrOccurrencesPerSession = 9

    /// Resolves sessions announced against a prayer time day by day. Set by
    /// `AppState`; without it they keep the time they were resolved to.
    var prayerCalculation: (any PrayerCalculationServicing)?

    /// Keeps count of whether the Watch has the times, and hands them over
    /// again when it could not take them the first time. Nil where the
    /// device has no Watch connection at all.
    private var handOver: WatchHandOver?
    /// Asks the server whether Our Sheikh's Zikr is on, for the Watch's
    /// stage, while a Watch with the app on it is there.
    private var liveZikrFeed: WatchLiveZikrFeed?

    override init() {
        super.init()
        guard WCSession.isSupported() else { return }
        handOver = WatchHandOver(link: WCSession.default)
        WCSession.default.delegate = self
        WCSession.default.activate()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(appCameToTheFront),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
    }

    func send(_ snapshot: PrayerWidgetSnapshot) {
        handOver?.send(snapshot)
    }

    /// Our Sheikh's Zikr as the app just heard it, for the Watch's stage.
    func sendLiveZikr(_ live: WatchLiveZikr?) {
        handOver?.sendLive(live)
    }

    /// Whether a Watch with the app on it is there to be told anything.
    var watchAppIsThere: Bool {
        handOver != nil && WCSession.default.watchAppIsThere
    }

    /// Starts telling the Watch whether Our Sheikh's Zikr is on. Set going
    /// once by `AppState`; a device that can have no Watch asks nothing.
    func followLiveZikr(platform: OfficialPlatformService) {
        guard handOver != nil, liveZikrFeed == nil else { return }
        let feed = WatchLiveZikrFeed(platform: platform, watchSync: self)
        liveZikrFeed = feed
        feed.start()
    }

    /// An app left in the background hears of nothing: what happened to the
    /// Watch meanwhile is looked at when it comes back.
    @objc private func appCameToTheFront() {
        handOver?.connectionChanged()
    }

    /// Takes the official zikr schedule the Zikr tab loaded, remembers it for
    /// the reminders and Today, resolves concrete occurrences into the prayer
    /// snapshot, and transfers one atomic payload.
    func updateZikrSessions(_ sessions: [ZikrSession], reference: Date = Date()) {
        OfficialZikrSchedule.remember(sessions)
        guard var snapshot = PrayerWidgetSnapshot.load() else { return }
        snapshot.zikrSessions = ZikrOccurrences.widgetSessions(
            for: sessions,
            reference: reference,
            perSession: Self.zikrOccurrencesPerSession,
            calculator: prayerCalculation
        )
        snapshot.save()
        send(snapshot)
    }

    /// The connection is up: times sent before it was are handed over now.
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in self.handOver?.connectionChanged() }
    }

    /// A Watch was paired, or the Watch app was put on it or taken off.
    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in self.handOver?.connectionChanged() }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }
}
