import Foundation
import XCTest
@testable import DarulIrfan

/// Daily Zikr is "Daily Online Zikr" wherever the app names it, as on the Zikr
/// tab's card (owner, 2026-12-09: "also change "Daily Zikr" to "Daily Online
/// Zikr" in those other places (the join form inside Our Sheikh's Halqah,
/// Today's live card, My Halqahs, reminders and notifications"): the Join form
/// and its message, Today's live strip and Upcoming card, My Halqahs, the
/// Reminders menu and its line, the reminder itself, the live alerts' switch
/// and messages, Settings, the widgets and the Watch. Every Tahajjud wording
/// is as it was, and the old keys stay in the catalogue.
final class DailyOnlineZikrNameTests: XCTestCase {

    private let missing = "<missing>"

    /// The old keys the places read before. Each new key is the old English
    /// with "Daily Zikr" made "Daily Online Zikr", nothing else changed.
    private static let oldKeys = [
        "Join Daily Zikr",
        "Start Daily Zikr",
        "Daily Zikr",
        "Your session has expired. Sign in again, or tap Join Daily Zikr to continue as a guest.",
        "Available when Daily Zikr is live",
        "Daily Zikr appears here, live, when the session begins. Turn on a reminder below to be told when.",
        "Daily Zikr with Sheikh-ul-Mukarram Hazrat Abdul Qadeer Awan MZA",
        "Our Sheikh is open to everyone through Join Daily Zikr. Enter your name, city and country on your first visit. For a private regional Halqah, ask its administrator for an invitation code.",
        "Delete my account removes your account and its Halqah memberships. To rejoin a private Halqah, ask its administrator for a new invitation code. Our Sheikh remains available through Join Daily Zikr.",
        "%lld minutes before Daily Zikr",
        "Daily Zikr begins soon. Open Darul Irfan to join it live.",
        "To be told when Daily Zikr goes live, please allow notifications for Darul Irfan in iOS Settings.",
        "Notify me when Daily Zikr goes live",
    ]

    private static func newKey(_ old: String) -> String {
        old.replacingOccurrences(of: "Daily Zikr", with: "Daily Online Zikr")
    }

    private func bundle(_ language: String) throws -> Bundle {
        try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj").flatMap { Bundle(path: $0) }, language)
    }

    private func session(id: String, title: String, hour: Int, minute: Int, anchor: String? = nil) -> ZikrSession {
        ZikrSession(
            id: id,
            title: title,
            weekdays: Array(1...7),
            startHour: hour,
            startMinute: minute,
            durationMinutes: 30,
            timeZoneIdentifier: "Asia/Karachi",
            joinUrl: nil,
            instructions: nil,
            availabilityNote: nil,
            sourceUrl: nil,
            anchor: anchor,
            anchorOffsetMinutes: anchor == nil ? nil : 60
        )
    }

    /// Daily Zikr's session as the bundled schedule titles it.
    private var daily: ZikrSession {
        session(id: "zikr-after-isha", title: "Daily Zikr", hour: 21, minute: 15)
    }

    private var tahajjud: ZikrSession {
        session(id: "zikr-tahajjud", title: "Tahajjud Zikr", hour: 4, minute: 0, anchor: "beforeFajr")
    }

    // MARK: - The words in English and Urdu

    /// Each new key in English (the catalogue's key) and in Urdu: the old
    /// key's Urdu with «روزانہ ذکر» made «روزانہ آن لائن ذکر», nothing else
    /// changed. The old keys stay, with their Urdu as it was.
    func testTheNewWordsInEnglishAndUrdu() throws {
        let urdu = try bundle("ur")
        for old in Self.oldKeys {
            let new = Self.newKey(old)
            XCTAssertNotEqual(new, old, old)
            let oldUrdu = urdu.localizedString(forKey: old, value: missing, table: nil)
            let newUrdu = urdu.localizedString(forKey: new, value: missing, table: nil)
            XCTAssertNotEqual(oldUrdu, missing, "The old key stays: \(old)")
            XCTAssertTrue(oldUrdu.contains("روزانہ ذکر"), old)
            XCTAssertNotEqual(newUrdu, missing, new)
            XCTAssertEqual(newUrdu, oldUrdu.replacingOccurrences(of: "روزانہ ذکر", with: "روزانہ آن لائن ذکر"), new)
            XCTAssertFalse(newUrdu.contains("روزانہ ذکر"), new)
        }

        // The card's words, as given.
        XCTAssertEqual(urdu.localizedString(forKey: "Daily Online Zikr", value: missing, table: nil), "روزانہ آن لائن ذکر")
        XCTAssertEqual(urdu.localizedString(forKey: "Join Daily Online Zikr", value: missing, table: nil), "روزانہ آن لائن ذکر میں شامل ہوں")
        XCTAssertEqual(urdu.localizedString(forKey: "Start Daily Online Zikr", value: missing, table: nil), "روزانہ آن لائن ذکر شروع کریں")

        // The Reminders menu's count still fills in.
        let minutes = urdu.localizedString(forKey: "%lld minutes before Daily Online Zikr", value: missing, table: nil)
        let filled = String(format: minutes, ZikrReminders.leadMinutes)
        XCTAssertTrue(filled.hasPrefix("روزانہ آن لائن ذکر"), filled)
        XCTAssertTrue(filled.contains("\(ZikrReminders.leadMinutes)"), filled)

        // English is the catalogue's key. Where the English strings hold
        // their keys, as the old Join's shows, the new ones are there as well.
        if let english = Bundle.main.path(forResource: "en", ofType: "lproj").flatMap({ Bundle(path: $0) }),
           english.localizedString(forKey: "Join Daily Zikr", value: missing, table: nil) != missing {
            for old in Self.oldKeys {
                let new = Self.newKey(old)
                XCTAssertEqual(english.localizedString(forKey: new, value: missing, table: nil), new, new)
            }
        }
    }

    // MARK: - The places that work their words out

    /// Today's live strip and Upcoming card, the Join form's message, the
    /// Reminders menu's line and the reminder's words read the new keys.
    func testThePlacesThatWorkOutTheirWordsSayDailyOnlineZikr() {
        XCTAssertEqual(DailyZikrBanner.title, "Daily Online Zikr with Sheikh-ul-Mukarram Hazrat Abdul Qadeer Awan MZA")
        XCTAssertEqual(
            MemberGroupError.publicSessionExpired.errorDescription,
            String(localized: "Your session has expired. Sign in again, or tap Join Daily Online Zikr to continue as a guest.")
        )
        XCTAssertEqual(
            ZikrReminderSummary.text(beforeDaily: true, beforeTahajjud: false, whenLive: false),
            String(localized: "\(ZikrReminders.leadMinutes) minutes before Daily Online Zikr")
        )
        XCTAssertEqual(
            ZikrReminders.body(for: daily),
            String(localized: "Daily Online Zikr begins soon. Open Darul Irfan to join it live.")
        )
        // Whatever the schedule titles it.
        XCTAssertEqual(ZikrReminders.title(for: daily), String(localized: "Daily Online Zikr"))
        var published = daily
        published.title = "Zikr after Isha"
        XCTAssertEqual(ZikrReminders.title(for: published), String(localized: "Daily Online Zikr"))
    }

    /// Settings lists the reminder before Daily Zikr as "Daily Online Zikr"
    /// in either language; any other session as the schedule titles it.
    func testSettingsNamesTheDailyReminderAsTheCardDoes() {
        XCTAssertEqual(ZikrReminders.title(for: daily, urdu: false), String(localized: "Daily Online Zikr"))
        XCTAssertEqual(ZikrReminders.title(for: daily, urdu: true), String(localized: "Daily Online Zikr"))
        var titled = tahajjud
        titled.titleUrdu = "تہجد ذکر"
        XCTAssertEqual(ZikrReminders.title(for: titled, urdu: false), "Tahajjud Zikr")
        XCTAssertEqual(ZikrReminders.title(for: titled, urdu: true), "تہجد ذکر")
    }

    /// The reminder itself, switched on in Settings or on the Zikr tab: Daily
    /// Zikr's is titled "Daily Online Zikr" and says so; the Tahajjud zikr's
    /// is as it was; a Halqah's zikr keeps the title its admins gave it.
    @MainActor
    func testTheReminderItselfSaysDailyOnlineZikr() async {
        let suite = "DailyOnlineZikrNameTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { return XCTFail("No defaults") }
        defer { defaults.removePersistentDomain(forName: suite) }
        let notifications = WordingNotifications()
        let model = ZikrReminderSettingsModel(notifications: notifications, calculator: nil, defaults: defaults)
        model.load(sessions: [daily, tahajjud])

        await model.set(true, for: daily)
        await model.set(true, for: tahajjud)

        XCTAssertEqual(notifications.titles["zikrReminder.zikr-after-isha"], String(localized: "Daily Online Zikr"))
        XCTAssertEqual(
            notifications.bodies["zikrReminder.zikr-after-isha"],
            String(localized: "Daily Online Zikr begins soon. Open Darul Irfan to join it live.")
        )
        XCTAssertEqual(notifications.titles["zikrReminder.zikr-tahajjud"], "Tahajjud Zikr")
        XCTAssertEqual(
            notifications.bodies["zikrReminder.zikr-tahajjud"],
            String(localized: "Tahajjud Zikr begins soon. Join it live in Darul Irfan.")
        )

        let halqah = session(id: "halqah-isha", title: "Isha Zikr", hour: 20, minute: 0)
        await ZikrReminders.schedule(halqah, id: "halqah.isha", body: "Soon", notifications: notifications, calculator: nil)
        XCTAssertEqual(notifications.titles["halqah.isha"], "Isha Zikr")
    }

    /// The widgets and the Watch name Daily Zikr's session as its reminder
    /// does; the Tahajjud zikr's keeps its title in the schedule.
    func testTheWidgetsAndTheWatchNameItAsTheReminderDoes() {
        let noon = TestDates.make(year: 2026, month: 1, day: 15, hour: 12, minute: 0, timeZone: TestDates.karachi)
        let occurrences = ZikrOccurrences.widgetSessions(for: [daily, tahajjud], reference: noon, perSession: 2, calculator: nil)
        let dailyTitles = Set(occurrences.filter { $0.id.hasPrefix("zikr-after-isha|") }.map(\.title))
        let tahajjudTitles = Set(occurrences.filter { $0.id.hasPrefix("zikr-tahajjud|") }.map(\.title))
        XCTAssertEqual(dailyTitles, [String(localized: "Daily Online Zikr")])
        XCTAssertEqual(tahajjudTitles, ["Tahajjud Zikr"])
    }

    // MARK: - The places on screen

    /// Each place on screen reads the new key where the old one was, and the
    /// Tahajjud zikr's places read theirs as before. Read from the app's
    /// sources beside these tests.
    func testEachPlaceOnScreenReadsTheNewWords() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let places: [(file: String, reads: [String], never: [String])] = [
            ("DarulIrfanApp/Features/Groups/OurSheikhEntryView.swift",
             [#"Text("Join Daily Online Zikr")"#, #"Button("Join Daily Online Zikr")"#],
             [#""Join Daily Zikr""#]),
            ("DarulIrfanApp/Services/MemberGroupService.swift",
             [#"tap Join Daily Online Zikr to continue as a guest.")"#],
             ["tap Join Daily Zikr"]),
            ("DarulIrfanApp/Features/Groups/MyHalqahsSection.swift",
             [#"? "Start Daily Online Zikr" : "Join Daily Online Zikr")"#,
              #""Our Sheikh is open to everyone through Join Daily Online Zikr."#,
              #"Our Sheikh remains available through Join Daily Online Zikr.")"#],
             [#""Start Daily Zikr""#, #""Join Daily Zikr""#, "through Join Daily Zikr"]),
            ("DarulIrfanApp/Features/Official/LiveBroadcastCard.swift",
             [#"Label("Join Daily Online Zikr","#,
              #"Text("Available when Daily Online Zikr is live")"#,
              #"Text("Daily Online Zikr appears here, live, when the session begins."#],
             [#""Join Daily Zikr""#, "when Daily Zikr is live", #""Daily Zikr appears here"#]),
            ("DarulIrfanApp/Features/Today/DailyZikrBanner.swift",
             [#""Daily Online Zikr with Sheikh-ul-Mukarram Hazrat Abdul Qadeer Awan MZA""#],
             [#""Daily Zikr with Sheikh-ul-Mukarram"#]),
            ("DarulIrfanApp/Features/Official/TodayOfficialSection.swift",
             ["Text(LocalizedStringKey(DailyZikrBanner.title))", #"Text("Tahajjud Zikr")"#],
             []),
            ("DarulIrfanApp/Features/Today/TodayCompanionSections.swift",
             ["Text(LocalizedStringKey(DailyZikrBanner.title))"],
             []),
            ("DarulIrfanApp/Features/Zikr/DailyZikrCard.swift",
             [#"minutes before Daily Online Zikr", systemImage: "clock")"#,
              #"minutes before Tahajjud Zikr", systemImage: "moon")"#],
             [#"minutes before Daily Zikr""#]),
            ("DarulIrfanApp/Features/Zikr/ZikrTabModels.swift",
             [#"minutes before Daily Online Zikr"))"#, #"minutes before Tahajjud Zikr"))"#],
             [#"minutes before Daily Zikr""#]),
            ("DarulIrfanApp/Services/ZikrReminders.swift",
             [#""Daily Online Zikr begins soon. Open Darul Irfan to join it live.""#,
              #""Tahajjud Zikr begins soon. Join it live in Darul Irfan.""#,
              "title: ZikrReminders.title(for: session),",
              "title: title(for: session),"],
             [#""Daily Zikr begins soon"#]),
            ("DarulIrfanApp/Features/Zikr/ZikrHomeViewModel.swift",
             ["title: ZikrReminders.title(for: session),"],
             []),
            ("DarulIrfanApp/Features/Settings/NotificationCentre.swift",
             ["title: ZikrReminders.title(for: session),"],
             []),
            ("DarulIrfanApp/Features/Zikr/ZikrHomeView.swift",
             [#"Text("To be told when Daily Online Zikr goes live, please allow notifications for Darul Irfan in iOS Settings.")"#],
             ["when Daily Zikr goes live"]),
            ("DarulIrfanApp/Features/Settings/NotificationSettingsView.swift",
             [#"Text("To be told when Daily Online Zikr goes live, please allow notifications for Darul Irfan in iOS Settings.")"#,
              #"Text("Notify me when Daily Online Zikr goes live")"#,
              "Text(verbatim: ZikrReminders.title(for: session, urdu: DIBrand.readsUrdu(locale)))"],
             ["when Daily Zikr goes live"]),
            ("WatchApp/WatchSupport.swift",
             [#"word("Daily Online Zikr")"#, #"word("Tahajjud Zikr")"#],
             [#"word("Daily Zikr")"#]),
        ]
        guard FileManager.default.fileExists(atPath: root.appendingPathComponent("DarulIrfanApp").path) else {
            return XCTFail("The app's sources are not beside the tests: \(root.path)")
        }
        for place in places {
            let source = try String(contentsOf: root.appendingPathComponent(place.file), encoding: .utf8)
            for words in place.reads {
                XCTAssertTrue(source.contains(words), "\(place.file) should read \(words)")
            }
            for words in place.never {
                XCTAssertFalse(source.contains(words), "\(place.file) still reads \(words)")
            }
        }
    }

    // MARK: - The Tahajjud zikr

    /// Every Tahajjud wording is as it was: the card's, the Reminders menu's
    /// line, the reminder's, in English and in Urdu.
    func testTahajjudWordingIsUnchanged() throws {
        XCTAssertEqual(OurSheikhCard.nameKey(.tahajjud), "Tahajjud Zikr")
        XCTAssertEqual(OurSheikhCard.joinKey(.tahajjud, starts: false), "Join Tahajjud Zikr")
        XCTAssertEqual(OurSheikhCard.joinKey(.tahajjud, starts: true), "Start Tahajjud Zikr")
        XCTAssertEqual(
            ZikrReminderSummary.text(beforeDaily: false, beforeTahajjud: true, whenLive: false),
            String(localized: "\(ZikrReminders.leadMinutes) minutes before Tahajjud Zikr")
        )
        XCTAssertEqual(
            ZikrReminders.body(for: tahajjud),
            String(localized: "Tahajjud Zikr begins soon. Join it live in Darul Irfan.")
        )
        XCTAssertEqual(ZikrReminders.title(for: tahajjud), "Tahajjud Zikr")

        let urdu = try bundle("ur")
        let expected = [
            "Tahajjud Zikr": "تہجد ذکر",
            "Join Tahajjud Zikr": "تہجد ذکر میں شامل ہوں",
            "Start Tahajjud Zikr": "تہجد ذکر شروع کریں",
            "%lld minutes before Tahajjud Zikr": "تہجد ذکر سے %lld منٹ پہلے",
        ]
        for (key, value) in expected {
            XCTAssertEqual(urdu.localizedString(forKey: key, value: missing, table: nil), value, key)
        }
        let reminder = urdu.localizedString(forKey: "Tahajjud Zikr begins soon. Join it live in Darul Irfan.", value: missing, table: nil)
        XCTAssertTrue(reminder.hasPrefix("تہجد ذکر"), reminder)
        XCTAssertFalse(reminder.contains("آن لائن"), reminder)
    }
}

/// Keeps each reminder's title and words.
private final class WordingNotifications: NotificationScheduling, @unchecked Sendable {
    private(set) var titles: [String: String] = [:]
    private(set) var bodies: [String: String] = [:]

    func requestPermission() async -> Bool { true }

    func reschedulePrayerNotifications(
        schedules: [PrayerDaySchedule],
        preferences: PrayerNotificationPreferences
    ) async {}

    func scheduleReminder(id: String, title: String, body: String, at date: Date) async -> Bool {
        titles[id] = title
        bodies[id] = body
        return true
    }

    func scheduleReminders(id: String, title: String, body: String, at dates: [Date]) async {
        titles[id] = title
        bodies[id] = body
    }

    func cancelReminder(id: String) async {
        titles.removeValue(forKey: id)
        bodies.removeValue(forKey: id)
    }

    func notificationsAllowed() async -> Bool { true }

    func pendingCount() async -> Int { titles.count }

    func pendingReminderDate(id: String) async -> Date? { nil }
}
