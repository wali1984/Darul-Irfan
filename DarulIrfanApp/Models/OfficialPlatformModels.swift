import Foundation

enum OfficialFeedSource: String, Codable, Sendable, CaseIterable {
    case youtube
    case facebook
    case website
    case announcement
    case event
    /// The Sheikh's X account. The platform sends its posts only to a build
    /// that names it (`askedByName`); builds before this one never see them.
    case x

    /// The sources this build names in the feed's `also`: those the platform
    /// added after the first five, which it sends only to a build that says
    /// it reads them (pw/POSTS_FEED_CONTRACT.md).
    static let askedByName = "x"
}

enum OfficialFeedKind: String, Codable, Sendable {
    case post
    case video
    case announcement
    case event
}

struct OfficialFeedItem: Codable, Sendable, Identifiable, Equatable {
    var id: String
    var source: OfficialFeedSource
    var kind: OfficialFeedKind
    var title: String
    var body: String?
    var sourceURL: URL
    var imageURL: URL?
    var videoID: String?
    /// A website item: its id in the app's library, where its text is read.
    /// Nil from an older server; `libraryItemID` reads either.
    var libraryID: String? = nil
    /// A programme: its id among the app's events. Nil from an older
    /// server; `programmeID` reads either.
    var eventID: String? = nil
    var publishedAt: Date
    var isFeatured: Bool

    /// A post of the Sheikh's own account, on Facebook or on X: words
    /// without a headline, listed under Updates > Posts.
    var isPost: Bool { source == .facebook || source == .x }
}

struct OfficialFeedPage: Codable, Sendable, Equatable {
    var items: [OfficialFeedItem]
    var nextCursor: String?
    /// Local transport metadata; the public API does not need to send it.
    var isFromCache: Bool

    init(items: [OfficialFeedItem], nextCursor: String?, isFromCache: Bool = false) {
        self.items = items
        self.nextCursor = nextCursor
        self.isFromCache = isFromCache
    }

    private enum CodingKeys: String, CodingKey { case items, nextCursor }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Item by item: one this build cannot read (a source or a kind the
        // platform added later, a date in a form it does not know) is left
        // out and the rest of the page is shown. Read as a whole, one such
        // item lost the page.
        items = try container.decode([ReadItem].self, forKey: .items).compactMap(\.item)
        nextCursor = try container.decodeIfPresent(String.self, forKey: .nextCursor)
        isFromCache = false
    }

    /// One item of a page, or nothing when it cannot be read.
    private struct ReadItem: Decodable {
        let item: OfficialFeedItem?

        init(from decoder: Decoder) throws {
            item = try? OfficialFeedItem(from: decoder)
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(items, forKey: .items)
        try container.encodeIfPresent(nextCursor, forKey: .nextCursor)
    }
}

enum LiveBroadcastState: String, Codable, Sendable {
    case offline
    case scheduled
    case live
    case ended
}

enum LiveSourceKind: String, Codable, Sendable {
    case youtube
    case paltalk
    case ownedStream
}

struct LiveSource: Codable, Sendable, Identifiable, Equatable {
    var kind: LiveSourceKind
    var url: URL
    var videoID: String?
    var supportsBackgroundAudio: Bool

    var id: String { "\(kind.rawValue)|\(url.absoluteString)" }
}

struct LiveBroadcast: Codable, Sendable, Identifiable, Equatable {
    var id: String
    var state: LiveBroadcastState
    var title: String
    var details: String?
    var scheduledStart: Date?
    var startedAt: Date?
    var endedAt: Date?
    var sources: [LiveSource]
    var updatedAt: Date
    /// False until the automatic broadcast is connected; nil from an older server.
    var automaticBroadcast: Bool? = nil
    /// The host's last cue in the room this session ("1st Latifa", "Ahdiat"),
    /// exactly as written there.
    var cue: LiveCue? = nil
    /// The Silsila's Paltalk room while it is open, from Paltalk's directory.
    var room: LiveRoom? = nil

    /// Only sources the app plays itself. An external chat room (the
    /// `.paltalk` kind the server may still send) is never offered: zikr is
    /// watched inside Darul Irfan. Daily Zikr follows the channel's live video
    /// (the owner's decision, 2026-10-28), so the video comes first; a stream
    /// staff set by hand is played only when there is no video.
    var preferredSource: LiveSource? {
        sources.first(where: { $0.kind == .youtube && $0.videoID != nil })
            ?? sources.first(where: { $0.kind == .ownedStream })
    }

    static let offline = LiveBroadcast(
        id: "official-live",
        state: .offline,
        title: "Daily Zikr",
        sources: [],
        updatedAt: .distantPast
    )
}

/// The zikr room on Paltalk while it is open: how many are in it, since when,
/// and its link (the Tahajjud zikr is joined there).
struct LiveRoom: Codable, Sendable, Equatable {
    var platform: String
    var listeners: Int
    var since: Date?
    var url: URL?
}

/// A latifa or muraqaba change the room's host announced.
struct LiveCue: Codable, Sendable, Equatable {
    var text: String
    var sender: String?
    var at: Date
}

struct RemoteZikrSchedule: Codable, Sendable, Identifiable, Equatable {
    var id: String
    var title: String
    var weekdays: [Int]
    var startHour: Int
    var startMinute: Int
    var durationMinutes: Int
    var timeZoneIdentifier: String
    var joinURL: URL?
    var instructions: String?
    var availabilityNote: String?
}

struct RemoteFeatureFlags: Codable, Sendable, Equatable {
    var officialFeed = false
    var liveHub = false
    var pushRegistration = false
    var diagnostics = false

    init(
        officialFeed: Bool = false,
        liveHub: Bool = false,
        pushRegistration: Bool = false,
        diagnostics: Bool = false
    ) {
        self.officialFeed = officialFeed
        self.liveHub = liveHub
        self.pushRegistration = pushRegistration
        self.diagnostics = diagnostics
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        officialFeed = try container.decodeIfPresent(Bool.self, forKey: .officialFeed) ?? false
        liveHub = try container.decodeIfPresent(Bool.self, forKey: .liveHub) ?? false
        pushRegistration = try container.decodeIfPresent(Bool.self, forKey: .pushRegistration) ?? false
        diagnostics = try container.decodeIfPresent(Bool.self, forKey: .diagnostics) ?? false
    }
}

struct AppBootstrap: Codable, Sendable, Equatable {
    var schemaVersion: Int
    var generatedAt: Date
    var minimumSupportedVersion: String
    var featureFlags: RemoteFeatureFlags
    var officialLinks: [String: URL]
    var schedules: [RemoteZikrSchedule]
    var live: LiveBroadcast
    var contentVersions: [String: Int]

    static let offline = AppBootstrap(
        schemaVersion: 1,
        generatedAt: .distantPast,
        minimumSupportedVersion: "1.2.1",
        featureFlags: RemoteFeatureFlags(),
        officialLinks: [
            "website": URL(string: "https://www.naqshbandiaowaisiah.org/") ?? URL(fileURLWithPath: "/"),
            "youtube": URL(string: "https://www.youtube.com/channel/UCefP_tP1ROXmqu2miDVCtCg") ?? URL(fileURLWithPath: "/"),
            "facebook": URL(string: "https://www.facebook.com/oursheikh.official") ?? URL(fileURLWithPath: "/"),
        ],
        schedules: [],
        live: .offline,
        contentVersions: [:]
    )
}

enum PushTopic: String, Codable, Sendable, CaseIterable, Identifiable {
    case liveZikr
    case broadcasts
    case announcements
    case events

    var id: String { rawValue }
}

struct PushPreferences: Codable, Sendable, Equatable {
    // Official server-managed alerts are separate from local prayer reminders
    // and remain off until the user makes an explicit consented choice.
    static let currentConsentVersion = 1

    var isEnabled: Bool
    var topics: Set<PushTopic>
    var consentVersion: Int

    init(
        isEnabled: Bool = false,
        topics: Set<PushTopic> = [.liveZikr, .announcements, .events],
        consentVersion: Int = 0
    ) {
        self.isEnabled = isEnabled
        self.topics = topics
        self.consentVersion = consentVersion
    }

    private enum CodingKeys: String, CodingKey {
        case isEnabled, topics, consentVersion
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        topics = try values.decodeIfPresent(Set<PushTopic>.self, forKey: .topics)
            ?? [.liveZikr, .announcements, .events]
        consentVersion = try values.decodeIfPresent(Int.self, forKey: .consentVersion) ?? 0
        // Older builds stored an enabled value without recording a distinct
        // official-alert choice. Require a fresh, explicit opt-in.
        isEnabled = consentVersion > 0
            ? (try values.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false)
            : false
    }
}

enum DiagnosticsConsent: String, Codable, Sendable, CaseIterable, Identifiable {
    case notAsked
    case declined
    case granted

    var id: String { rawValue }
}

struct DeviceRegistration: Codable, Sendable {
    var installationID: UUID
    var apnsToken: String
    var locale: String
    var timeZone: String
    var topics: [PushTopic]
    var environment: String
    var appVersion: String
    /// Registers the phone for its member's Halqah notices without touching
    /// the official alert topics it may already have (nil is left out).
    var keepTopics: Bool? = nil
}

// MARK: - Server dates

/// Reads the dates in the Darul Irfan server's JSON.
///
/// The Worker wrote JavaScript's toISOString(), which always carries
/// milliseconds ("2026-10-28T17:15:16.645Z"). The stock `.iso8601` strategy
/// rejects those, so the live state, the bootstrap and every feed page holding
/// a website article failed to decode: the Daily Zikr card stayed off air and
/// Updates stopped after the first videos. The server now sends whole seconds;
/// both forms are read, so neither an older deployment nor a cached answer can
/// blank those screens again.
enum ServerDate {
    private nonisolated(unsafe) static let fractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private nonisolated(unsafe) static let whole: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    /// "2026-10-28T17:15:16.645Z" or "2026-10-28T17:15:16Z".
    static func date(from text: String) -> Date? {
        fractional.date(from: text) ?? whole.date(from: text)
    }

    /// Whole seconds, as the server reads them back.
    static func string(from date: Date) -> String {
        whole.string(from: date)
    }

    static var decodingStrategy: JSONDecoder.DateDecodingStrategy {
        .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            if let date = ServerDate.date(from: text) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unreadable date \(text)"))
        }
    }
}

extension JSONDecoder {
    /// A decoder for the Darul Irfan server's JSON: see `ServerDate`.
    static func darulIrfanServer() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = ServerDate.decodingStrategy
        return decoder
    }
}
