import ActivityKit
import Foundation

struct PrayerActivityAttributes: ActivityAttributes {
    /// What the activity shows: the prayer cards' rule (`PrayerFocusRule`).
    /// While a prayer's time is on, not marked and in the first half of its
    /// window, the `current…` fields hold it, and the activity goes stale at
    /// the half point, where it turns to the next prayer by itself (it
    /// cannot run the rule, nor read a mark made while the app is away; a
    /// mark made in the app or from a notice updates it). The fields added
    /// after the first build are nil in activities that build started.
    struct ContentState: Codable, Hashable {
        /// The next prayer and its time.
        var prayerName: String
        var prayerTime: Date
        var followingPrayerName: String?
        var followingPrayerTime: Date?
        /// The prayer whose time it is, its start and its window's end.
        var currentPrayerName: String? = nil
        var currentPrayerTime: Date? = nil
        var currentPrayerEnds: Date? = nil
        /// The last prayer before the next one, and its mark
        /// (`WidgetPrayerMark`'s raw value; nil when not known).
        var lastPrayerName: String? = nil
        var lastPrayerTime: Date? = nil
        var lastPrayerMark: String? = nil
    }

    var placeName: String
    /// Time zone of the place, so the activity shows times on that place's
    /// clock as the app does. Nil for activities started by earlier builds.
    var timeZoneIdentifier: String? = nil
    /// The app's language ("en" or "ur"), which the activity speaks as the
    /// app's widgets do. Nil for activities started by earlier builds: the
    /// phone's language.
    var languageCode: String? = nil

    /// The place's time zone (the phone's when none was recorded).
    var timeZone: TimeZone {
        timeZoneIdentifier.flatMap { TimeZone(identifier: $0) } ?? .current
    }

    /// The app's language with Western digits, as the widgets write it
    /// (`PrayerWidgetSnapshot.displayLocale`); nil for the phone's.
    var displayLocale: Locale? { PrayerWidgetSnapshot.displayLocale(for: languageCode) }

    /// True for Urdu, false for English, nil when none was recorded.
    var readsRightToLeft: Bool? { languageCode.map { $0 == "ur" } }
}
