import SwiftUI
import Observation
import WatchKit
import UserNotifications

// What the Watch app's screens share: where the app is sent from outside
// (a complication, a notice, the iPhone's sound), the app's own language,
// and the clock the screens draw by.

/// Where the Watch app stands. A complication's tap, a tapped notice and the
/// iPhone's sound starting all go through it.
@Observable
@MainActor
final class WatchRouter {
    static let shared = WatchRouter()

    var path: [WatchDestination] = []

    func open(_ destination: WatchDestination) {
        // One page deep: the same page asked for twice is not stacked twice.
        if path != [destination] { path = [destination] }
    }

    func open(_ url: URL) {
        if let destination = WatchDestination(path: url.absoluteString) { open(destination) }
    }
}

/// The Watch app's delegate: it hears the two things only a delegate is told.
final class WatchAppDelegate: NSObject, WKApplicationDelegate, UNUserNotificationCenterDelegate {
    func applicationDidFinishLaunching() {
        UNUserNotificationCenter.current().delegate = self
    }

    /// watchOS brought the app to the front because sound began in Darul
    /// Irfan on the iPhone (the person's own setting, "Auto-Launch Audio
    /// Apps"). When that sound is the Zikr, the stage is what they came for;
    /// for any other sound the app stays where it is.
    func handleRemoteNowPlayingActivity() {
        Task { @MainActor in
            guard let snapshot = PrayerWidgetSnapshot.load() else { return }
            switch snapshot.zikrState(at: WatchClock.now()) {
            case .live, .scheduledNow:
                WatchRouter.shared.open(.stage)
            case .next, .none:
                break
            }
        }
    }

    /// A notice that arrives while the app is open is still shown.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    /// A tapped notice opens the page it speaks of: "Daily Zikr has started"
    /// (sent to the iPhone, shown on the Watch) opens the stage, a prayer
    /// alert the day's times.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let request = response.notification.request
        let path = request.content.userInfo["path"] as? String
        let isPrayerAlert = request.identifier.hasPrefix("watch.prayer.")
        Task { @MainActor in
            if let path, let destination = WatchDestination(path: path) {
                WatchRouter.shared.open(destination)
            } else if isPrayerAlert {
                WatchRouter.shared.open(.prayers)
            }
        }
        completionHandler()
    }
}

/// The app's own language on the Watch, as the complications already speak
/// it: the language chosen in the iPhone app, with Western digits.
private struct WatchLanguage: ViewModifier {
    let snapshot: PrayerWidgetSnapshot?

    func body(content: Content) -> some View {
        content.transformEnvironment(\.locale) { locale in
            if let chosen = snapshot?.displayLocale { locale = chosen }
        }
    }
}

/// Urdu read from the right. For a page's own content, never for the bar
/// above it: the Watch keeps its clock and its back button where its own
/// language puts them, and a bar turned round set the back button on the
/// clock.
private struct WatchReads: ViewModifier {
    let snapshot: PrayerWidgetSnapshot?

    func body(content: Content) -> some View {
        content.transformEnvironment(\.layoutDirection) { direction in
            if let rtl = snapshot?.readsRightToLeft { direction = rtl ? .rightToLeft : .leftToRight }
        }
    }
}

extension View {
    /// The app's language for everything inside, the bar's titles included.
    func watchLanguage(_ snapshot: PrayerWidgetSnapshot?) -> some View {
        modifier(WatchLanguage(snapshot: snapshot))
    }

    /// The app's reading direction for a page's content.
    func watchReads(_ snapshot: PrayerWidgetSnapshot?) -> some View {
        modifier(WatchReads(snapshot: snapshot))
    }

    /// A clock's hands and a ring that fills clockwise are drawn the same
    /// in every language: SwiftUI would mirror them for Urdu.
    func watchDrawnAsIs() -> some View {
        environment(\.layoutDirection, .leftToRight)
    }
}

/// The moment the Watch's screens draw: the true time, except in a picture
/// made for the App Store or a review (`WatchFixture`, debug builds only).
enum WatchClock {
    static func now(_ date: Date = Date()) -> Date {
        #if DEBUG
        if let base = WatchFixture.baseDate {
            return base.addingTimeInterval(date.timeIntervalSince(WatchFixture.launchedAt))
        }
        #endif
        return date
    }

    /// Where a countdown stands still: nowhere, except in a picture, whose
    /// made-up moment the true clock would run away from.
    static func pause(at moment: Date) -> Date? {
        #if DEBUG
        if WatchFixture.baseDate != nil { return moment }
        #endif
        return nil
    }
}

#if DEBUG
/// A made-up day for pictures on a simulator that is paired with no iPhone:
/// `DI_WATCH_FIXTURE=next|live|ended|now` in the app's environment, with
/// `-ur` after it for Urdu. Debug builds only; a release build holds none
/// of this.
enum WatchFixture {
    static let launchedAt = Date()

    private static let request: String? = ProcessInfo.processInfo.environment["DI_WATCH_FIXTURE"]
    private static var kind: String? { request.map { $0.replacingOccurrences(of: "-ur", with: "") } }
    private static var inUrdu: Bool { request?.hasSuffix("-ur") ?? false }
    private static let zone = TimeZone(identifier: "America/New_York") ?? .current

    /// The page the picture is of: `DI_WATCH_PAGE=stage|prayers`.
    static var page: WatchDestination? {
        ProcessInfo.processInfo.environment["DI_WATCH_PAGE"].flatMap(WatchDestination.init(rawValue:))
    }

    private static func at(_ hour: Int, _ minute: Int, day: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let start = calendar.startOfDay(for: launchedAt)
        let dayStart = calendar.date(byAdding: .day, value: day, to: start) ?? start
        return calendar.date(bySettingHour: hour, minute: minute, second: 30, of: dayStart) ?? dayStart
    }

    /// The moment the picture shows.
    static var baseDate: Date? {
        switch kind {
        case "next": return at(10, 9)
        case "now": return at(12, 20)
        case "live": return at(23, 24)
        case "ended": return at(23, 52)
        default: return nil
        }
    }

    private static func word(_ key: String) -> String {
        guard inUrdu,
              let path = Bundle.main.path(forResource: "ur", ofType: "lproj"),
              let bundle = Bundle(path: path) else { return key }
        return bundle.localizedString(forKey: key, value: key, table: nil)
    }

    static var snapshot: PrayerWidgetSnapshot? {
        guard let base = baseDate, let kind else { return nil }
        var times: [WidgetPrayerTime] = []
        var hijri: [String: String] = [:]
        for day in -1...2 {
            let key = PrayerWidgetSnapshot.dayKey(for: at(12, 0, day: day), in: zone)
            hijri[key] = "\(28 + day) \(word("Jumada al-Thani")) 1448"
            let plan: [(String, String, Int, Int, Bool)] = [
                ("fajr", "Fajr", 5, 40, true), ("sunrise", "Sunrise", 7, 8, false),
                ("dhuhr", "Dhuhr", 12, 5, true), ("asr", "Asr", 14, 28, true),
                ("maghrib", "Maghrib", 16, 31, true), ("isha", "Isha", 18, 1, true)
            ]
            for (prayerKey, name, hour, minute, obligatory) in plan {
                times.append(WidgetPrayerTime(
                    prayerKey: prayerKey, displayName: word(name), time: at(hour, minute, day: day),
                    isObligatory: obligatory, dayKey: key
                ))
            }
        }
        let today = PrayerWidgetSnapshot.dayKey(for: base, in: zone)
        var marks: [String: String] = ["fajr": "jamaat"]
        if kind != "next" && kind != "now" {
            marks = ["fajr": "jamaat", "dhuhr": "prayed", "asr": "prayed", "maghrib": "jamaat", "isha": "prayed"]
        }
        let sessions = (-1...2).flatMap { day in
            [
                WidgetZikrSession(id: "tahajjud-\(day)", title: word("Tahajjud Zikr"),
                                  startsAt: at(4, 30, day: day), endsAt: at(5, 15, day: day)),
                // Named as the iPhone names it on the Watch: "Daily Online Zikr".
                WidgetZikrSession(id: "daily-\(day)", title: word("Daily Online Zikr"),
                                  startsAt: at(23, 15, day: day), endsAt: at(23, 59, day: day))
            ]
        }
        var live: WatchLiveZikr?
        if kind == "live" {
            live = WatchLiveZikr(isLive: true, startedAt: at(23, 15), stageTitle: "3rd Latifa",
                                 stageTitleUr: word("3rd Latifa"), stageID: "latifa-3", endedAt: nil, heardAt: base)
        } else if kind == "ended" {
            live = WatchLiveZikr(isLive: false, startedAt: nil, stageTitle: nil, stageTitleUr: nil,
                                 stageID: nil, endedAt: at(23, 50), heardAt: base)
        }
        return PrayerWidgetSnapshot(
            generatedAt: base,
            placeName: word("New York"),
            upcomingTimes: times,
            hijriDateText: hijri[today] ?? "",
            suhoorEndsAt: nil,
            iftarAt: nil,
            zikrSessions: sessions,
            devotionalMetrics: WidgetDevotionalMetrics(
                prayersCompleted: marks.count, prayerGoal: 5, prayerStreakDays: 12, prayerCompletionRate: 0.9,
                quranSurahNumber: 18, quranAyahNumber: 10, tasbihTitle: nil, tasbihCount: 66, tasbihTarget: 100,
                zikrCompletionsToday: 1, updatedAt: launchedAt, prayerMarks: [today: marks]
            ),
            timeZoneIdentifier: zone.identifier,
            hijriDates: hijri,
            languageCode: inUrdu ? "ur" : "en",
            liveZikr: live
        )
    }
}
#endif
