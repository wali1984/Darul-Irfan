import Foundation

/// What handing the times to the Watch needs of the connection to it.
/// `WCSession` is the one in the app; the tests put their own in its place.
protocol WatchLink: AnyObject {
    /// Whether the connection is up and the paired Watch has the app on it.
    var watchAppIsThere: Bool { get }
    /// Leaves the latest state for the Watch app; throws when there is no
    /// Watch app to leave it for, or the connection is not up yet.
    func updateApplicationContext(_ applicationContext: [String: Any]) throws
}

/// Hands the prayer snapshot to the Watch and keeps count of whether the
/// Watch has it.
///
/// The hand-over used to be made once and its failure dropped: times sent
/// before the connection was up, or while the Watch app was still being put
/// on the Watch, never arrived, and the Watch went on saying "Open Darul
/// Irfan" until the iPhone app next made new times. Now a hand-over that
/// could not be made stays owed, and is made when the connection or the
/// Watch changes, when the app comes to the front, or with the next times,
/// whichever comes first. A Watch app that has just appeared holds nothing,
/// so it is handed the times whatever went before it.
@MainActor
final class WatchHandOver {
    /// The key the Watch app reads the snapshot from.
    static let snapshotKey = "prayerSnapshot"
    /// When the hand-over was made. The Watch app does not read it: it makes
    /// every hand-over a new state, which the system delivers, where it would
    /// keep back one that equals the last.
    static let handedOverAtKey = "handedOverAt"
    /// The key the Watch app reads Our Sheikh's Zikr from (`WatchLiveZikr`),
    /// beside the times. Left out while the app has heard nothing of it.
    static let liveZikrKey = "liveZikr"

    private let link: any WatchLink
    /// The snapshot the app last saved: what is handed over when a hand-over
    /// is made again (nothing once the place has been taken away).
    private let stored: () -> PrayerWidgetSnapshot?
    private let now: () -> Date
    private var watchAppWasThere = false
    /// Our Sheikh's Zikr as the app last heard it; it goes with every
    /// hand-over, so new times never take it from the Watch.
    private var liveZikr: WatchLiveZikr?

    /// Whether the Watch is still owed the times.
    private(set) var isOwed = false

    init(
        link: any WatchLink,
        stored: @escaping () -> PrayerWidgetSnapshot? = { PrayerWidgetSnapshot.load() },
        now: @escaping () -> Date = Date.init
    ) {
        self.link = link
        self.stored = stored
        self.now = now
    }

    /// New times: handed over now if the Watch can take them, owed if not.
    func send(_ snapshot: PrayerWidgetSnapshot) {
        watchAppWasThere = link.watchAppIsThere
        isOwed = true
        handOver(snapshot)
    }

    /// Our Sheikh's Zikr as the app just heard it: handed over beside the
    /// times the app last saved. Before there are times nothing is handed
    /// over, as the Watch app shows nothing without them; the word is kept
    /// for the hand-over that brings them.
    func sendLive(_ live: WatchLiveZikr?) {
        liveZikr = live
        guard let snapshot = stored() else { return }
        watchAppWasThere = link.watchAppIsThere
        isOwed = true
        handOver(snapshot)
    }

    /// The connection came up, something about the Watch changed, or the app
    /// came to the front: what is owed is handed over, and a Watch app that
    /// was not there at the last look is handed the times it has never had.
    func connectionChanged() {
        let isThere = link.watchAppIsThere
        if isThere && !watchAppWasThere { isOwed = true }
        watchAppWasThere = isThere
        guard isOwed, isThere, let snapshot = stored() else { return }
        handOver(snapshot)
    }

    private func handOver(_ snapshot: PrayerWidgetSnapshot) {
        // The Watch shows no Ayah of the Day: its text stays on the iPhone,
        // keeping the transfer small.
        var payload = snapshot
        payload.dailyAyahs = nil
        guard let data = try? JSONEncoder().encode(payload) else { return }
        var context: [String: Any] = [
            Self.snapshotKey: data,
            Self.handedOverAtKey: now().timeIntervalSinceReferenceDate
        ]
        if let liveZikr, let live = try? JSONEncoder().encode(liveZikr) {
            context[Self.liveZikrKey] = live
        }
        do {
            try link.updateApplicationContext(context)
            isOwed = false
        } catch {
            // Still owed: `connectionChanged` makes it good.
        }
    }
}
