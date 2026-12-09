import ActivityKit
import Foundation

@MainActor
final class PrayerLiveActivityCoordinator {
    func update(snapshot: PrayerWidgetSnapshot, enabled: Bool) async {
        guard enabled, ActivityAuthorizationInfo().areActivitiesEnabled,
              let planned = Self.content(for: snapshot, at: Date()) else {
            await endAll()
            return
        }
        let attributes = PrayerActivityAttributes(
            placeName: snapshot.placeName,
            timeZoneIdentifier: snapshot.timeZoneIdentifier,
            languageCode: snapshot.languageCode
        )
        // iOS cannot schedule a local state mutation at a boundary. The
        // activity goes stale exactly then (the half point of the current
        // prayer's window, or the next prayer's time) and shows what follows
        // it until the app or a future APNs update runs.
        let content = ActivityContent(state: planned.state, staleDate: planned.staleDate)
        // An activity's attributes are fixed when it starts, so after a move
        // to another place it would keep the old place's name and clock, and
        // after a change of language the old language: end it and start one
        // for the new place or language.
        if let activity = Activity<PrayerActivityAttributes>.activities.first,
           activity.attributes.placeName == attributes.placeName,
           activity.attributes.timeZoneIdentifier == attributes.timeZoneIdentifier,
           activity.attributes.languageCode == attributes.languageCode {
            await activity.update(content)
        } else {
            await endAll()
            _ = try? Activity.request(
                attributes: attributes,
                content: content,
                pushType: nil
            )
        }
    }

    /// The marks changed (Today's card, the tracker, a notice's button): a
    /// running activity shows what the card shows now.
    func marksChanged(in snapshot: PrayerWidgetSnapshot) async {
        guard let activity = Activity<PrayerActivityAttributes>.activities.first,
              activity.attributes.placeName == snapshot.placeName,
              activity.attributes.timeZoneIdentifier == snapshot.timeZoneIdentifier,
              activity.attributes.languageCode == snapshot.languageCode,
              let planned = Self.content(for: snapshot, at: Date()) else { return }
        await activity.update(ActivityContent(state: planned.state, staleDate: planned.staleDate))
    }

    /// What the activity shows at `now` (`PrayerFocusRule`, by the marks in
    /// the snapshot), and when it next changes with no mark made.
    static func content(
        for snapshot: PrayerWidgetSnapshot,
        at now: Date
    ) -> (state: PrayerActivityAttributes.ContentState, staleDate: Date)? {
        guard let focus = snapshot.focus(at: now), let next = snapshot.nextPrayer(after: now) else { return nil }
        let following = snapshot.nextPrayer(after: next.time)
        var state = PrayerActivityAttributes.ContentState(
            prayerName: next.displayName,
            prayerTime: next.time,
            followingPrayerName: following?.displayName,
            followingPrayerTime: following?.time
        )
        switch focus.kind {
        case .now:
            state.currentPrayerName = focus.prayer.displayName
            state.currentPrayerTime = focus.prayer.time
            state.currentPrayerEnds = focus.windowEnd
            // Past the half point it shows the next prayer, with this one,
            // not marked, as the last.
            state.lastPrayerName = focus.prayer.displayName
            state.lastPrayerTime = focus.prayer.time
            state.lastPrayerMark = WidgetPrayerMark.unmarked.rawValue
            return (state, focus.halfway ?? next.time)
        case .next:
            if let last = focus.last {
                state.lastPrayerName = last.displayName
                state.lastPrayerTime = last.time
                state.lastPrayerMark = snapshot.mark(of: last)?.rawValue
            }
            return (state, next.time)
        }
    }

    func endAll() async {
        let final = PrayerActivityAttributes.ContentState(
            prayerName: "Open Darul Irfan",
            prayerTime: Date(),
            followingPrayerName: nil,
            followingPrayerTime: nil
        )
        for activity in Activity<PrayerActivityAttributes>.activities {
            await activity.end(ActivityContent(state: final, staleDate: Date()), dismissalPolicy: .immediate)
        }
    }
}
