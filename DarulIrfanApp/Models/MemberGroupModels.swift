import Foundation
import SwiftUI

/// Whether the private regional groups are reachable in this build.
///
/// Signing in needs the `com.apple.developer.applesignin` entitlement, and
/// under manual signing the distribution profile must already carry it, which
/// it can only once Sign in with Apple is enabled on the App ID. Build 47 of
/// `ios-testflight` failed at the archive step for exactly that reason, while
/// `ios-verify` passed - an unsigned build needs no profile, so it can never
/// catch this. The capability was enabled on 2026-10-27 and the entitlement
/// restored with it; `project.yml` carries the same note.
enum MemberGroupsFeature {
    /// On, because joining no longer depends on Apple. An administrator issues
    /// a single-use invitation code and the member redeems it, which needs no
    /// entitlement, no App ID capability and no change to signing - the three
    /// things that failed build 47.
    static let isEnabled = true

    /// Sign in with Apple: the entitlement is in project.yml and the
    /// capability is on the App ID (enabled 2026-10-27). A member whose Apple
    /// email is one of the server's super-admin emails becomes super admin.
    static let appleSignInAvailable = true
}

/// A private regional group of the silsila, as its own members see it.
///
/// The catalogue of groups is itself private: the backend only ever returns the
/// groups the signed-in member belongs to, so this is never a directory of
/// every group that exists.
struct MemberGroup: Codable, Sendable, Identifiable, Equatable, Hashable {
    var id: String
    var name: String
    var description: String?
    /// An optional outside link an administrator may still set. Meetings and
    /// community zikr are joined inside the app; this is only a fallback.
    var meetingURL: URL?
    var meetingNote: String?
    /// Whether the signed-in member may publish and run sessions here.
    var canManage: Bool? = nil
    /// Whether a zikr or meeting is live in this group right now.
    var isLive: Bool? = nil
    var liveKind: String? = nil
    /// The live session is an admin's test: only the Halqah's admins see it
    /// and nobody was notified. Absent from an older server.
    var liveIsTest: Bool? = nil
    /// The signed-in member's role here; absent from an older server.
    var myRole: GroupRole? = nil
    /// "halqah", or "markaz" for the Silsila Markaz (the officers' group);
    /// absent from an older server.
    var kind: String? = nil

    var isMarkaz: Bool { kind == "markaz" || id == "silsila-markaz" }
}

/// A member's role in the groups. Admins run their own groups; the super
/// admin runs every group.
/// The member's highest role. Super admin is only the configured addresses.
enum MemberRole: String, Codable, Sendable {
    case member
    case admin
    case administrator
    case superadmin

    /// A role this build does not know reads as member rather than failing
    /// the whole list.
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = MemberRole(rawValue: raw) ?? .member
    }
}

/// What is live in a group: a zikr or a meeting, watched and joined in the app.
struct GroupLive: Codable, Sendable, Equatable {
    var kind: String
    var title: String?
    /// A live video of the session.
    var videoID: String?
    /// Whether there is a room to join together.
    var hasRoom: Bool
    var startedAt: Date?
    /// The rest is absent from an older server.
    var sessionID: String?
    /// Recordings and past videos played to the group, one after another.
    var recorded: Bool?
    var queue: [GroupQueueItem]?
    /// One clock for everyone: the same item at the same place.
    var playback: GroupPlayback?
    /// A short message from the admin.
    var notice: GroupNotice?
    /// How many have the session open now.
    var listeners: Int?
    /// Who has joined this session; admins only.
    var attendance: [GroupAttendee]?
    /// The room is being recorded; everyone in the session is told.
    var roomRecording: Bool?
    /// A test session: only the Halqah's admins see it, nobody is notified.
    var isTest: Bool? = nil

    var isMeeting: Bool { kind == "meeting" }
    var isRecorded: Bool { recorded == true && !(queue ?? []).isEmpty }

    /// What the group is playing now.
    var currentItem: GroupQueueItem? {
        guard let playback, let queue, queue.indices.contains(playback.index) else { return nil }
        return queue[playback.index]
    }
}

/// One recording or past video in a session.
struct GroupQueueItem: Codable, Sendable, Equatable, Identifiable {
    /// "recording" (uploaded to the group) or "video" (a past YouTube zikr).
    var kind: String
    var id: String
    var title: String
    var durationSeconds: Int?
    /// A recording's private link and type.
    var url: URL?
    var contentType: String?
    var videoID: String?
    /// Part of a YouTube video, in a Halqah with video clips (owner
    /// 2026-11-19): where in the video the clip starts (absent: from the
    /// start) and ends. `durationSeconds` is then the clip's own length, and
    /// the group's place counts from the clip's start. Recordings never
    /// carry them.
    var startSeconds: Double? = nil
    var endSeconds: Double? = nil

    var isYouTube: Bool { kind == "video" }
    var isVideoFile: Bool { contentType?.hasPrefix("video/") == true }

    /// Only part of the YouTube video plays.
    var isClip: Bool { isYouTube && (startSeconds != nil || endSeconds != nil) }
    /// Where in the YouTube video the group's place 0 is: 0 for a whole video.
    var clipStart: Double { isYouTube ? max(0, startSeconds ?? 0) : 0 }
    /// Where in the YouTube video a clip is over: its start plus its length.
    /// Nil for a whole video, which ends where it ends.
    var clipEnd: Double? {
        guard isClip else { return nil }
        if let durationSeconds, durationSeconds > 0 { return clipStart + Double(durationSeconds) }
        return endSeconds
    }
    /// Where in the YouTube video the player is when the group is at
    /// `position` of this item.
    func videoTime(atGroupPosition position: Double) -> Double { clipStart + position }
    /// The times "The group is at … of …" shows: a clip's in the video's own
    /// times (owner 2026-11-19: "0:51 of 40:21" read as if the clip began at
    /// 0:00), e.g. "4:12 of 44:02"; anything else as the group's place in
    /// the item and its length. The progress and the controls stay counted
    /// from the clip's start.
    func shownTimes(atGroupPosition position: Double) -> (elapsed: Double, total: Double?) {
        if isClip { return (videoTime(atGroupPosition: position), clipEnd) }
        return (position, durationSeconds.map(Double.init))
    }
    /// "3:41 - 44:02", shown after a clip's title.
    var clipRangeText: String? {
        guard isClip, let clipEnd else { return nil }
        return ClipTime.range(start: clipStart, end: clipEnd)
    }
}

/// Times an admin types for a clip: "3:41", "44:02", "1:02:03", or plain
/// seconds "221".
enum ClipTime {
    /// Whole seconds, or nil when the text is empty or not a time.
    static func seconds(from text: String) -> Int? {
        // Typed with an Urdu or Arabic keyboard too.
        let folded = text.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.map { scalar -> String in
            switch scalar.value {
            case 0x0660...0x0669: return String(scalar.value - 0x0660)
            case 0x06F0...0x06F9: return String(scalar.value - 0x06F0)
            default: return String(scalar)
            }
        }.joined()
        guard !folded.isEmpty else { return nil }
        let parts = folded.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard (1...3).contains(parts.count) else { return nil }
        var total = 0
        for (index, part) in parts.enumerated() {
            guard !part.isEmpty, part.count <= 6, part.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let value = Int(part) else { return nil }
            // Minutes and seconds after the first part are two digits under 60.
            if index > 0 { guard part.count == 2, value < 60 else { return nil } }
            total = total * 60 + value
        }
        return total
    }

    /// "3:41" or "1:02:03".
    static func text(_ seconds: Int) -> String {
        let value = max(0, seconds)
        let hours = value / 3_600, minutes = (value % 3_600) / 60, rest = value % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, rest)
            : String(format: "%d:%02d", minutes, rest)
    }

    static func text(_ seconds: Double) -> String {
        text(seconds.isFinite ? Int(seconds.rounded()) : 0)
    }

    /// "3:41 - 44:02".
    static func range(start: Double, end: Double) -> String {
        "\(text(start)) - \(text(end))"
    }
}

/// The "Start at" and "End at" an admin gave a pasted YouTube link, in
/// whole seconds into the video; either may be left empty.
struct VideoClipTimes: Equatable, Hashable, Sendable {
    var start: Int? = nil
    var end: Int? = nil

    var isEmpty: Bool { start == nil && end == nil }

    enum Problem: Error, Equatable {
        /// A field that is not a time.
        case unreadable
        case endNotAfterStart
    }

    /// The two fields as typed. A start of 0 is the same as no start.
    static func read(start: String, end: String) -> Result<VideoClipTimes, Problem> {
        let startText = start.trimmingCharacters(in: .whitespacesAndNewlines)
        let endText = end.trimmingCharacters(in: .whitespacesAndNewlines)
        var times = VideoClipTimes()
        if !startText.isEmpty {
            guard let value = ClipTime.seconds(from: startText) else { return .failure(.unreadable) }
            times.start = value
        }
        if !endText.isEmpty {
            guard let value = ClipTime.seconds(from: endText) else { return .failure(.unreadable) }
            times.end = value
        }
        if let end = times.end, end <= (times.start ?? 0) { return .failure(.endNotAfterStart) }
        if times.start == 0 { times.start = nil }
        return .success(times)
    }

    static func problem(start: String, end: String) -> Problem? {
        if case .failure(let problem) = read(start: start, end: end) { return problem }
        return nil
    }
}

/// Where the group is: item `index`, `positionSeconds` into it at `at`.
struct GroupPlayback: Codable, Sendable, Equatable {
    var index: Int
    var positionSeconds: Double
    var paused: Bool
    /// Everything has played; the session stays open until an admin ends it.
    var finished: Bool
    /// The server's moment. The app replaces it with the moment the answer
    /// arrived, so a phone whose clock is wrong still plays in step.
    var at: Date

    func position(at date: Date = Date()) -> Double {
        paused || finished ? positionSeconds : positionSeconds + max(0, date.timeIntervalSince(at))
    }
}

struct GroupNotice: Codable, Sendable, Equatable {
    var text: String
    var postedAt: Date?
}

struct GroupAttendee: Codable, Sendable, Equatable, Identifiable {
    var name: String
    var firstSeenAt: Date
    var lastSeenAt: Date
    /// Has the session open now (checked in within the last few minutes).
    var isHere: Bool?

    var id: String { "\(name)|\(firstSeenAt.timeIntervalSince1970)" }
}

/// Something to play in a session, as the admin picks it.
enum GroupQueueEntry: Hashable, Sendable {
    case recording(String)
    case video(String)
    /// Part of a YouTube video, in a Halqah with video clips: seconds into
    /// the video where it starts and ends; either may be absent.
    case clip(String, start: Int?, end: Int?)

    /// A pasted YouTube video: the whole of it, or the part the admin gave.
    static func youTube(_ videoID: String, times: VideoClipTimes) -> GroupQueueEntry {
        times.isEmpty ? .video(videoID) : .clip(videoID, start: times.start, end: times.end)
    }

    /// A clip as the admin's lists show it: the video and its part.
    static func clipTitle(_ videoID: String, start: Int?, end: Int?) -> String {
        guard let end else { return start.map { "\(videoID) · \(ClipTime.text($0)) -" } ?? videoID }
        return "\(videoID) · \(ClipTime.range(start: Double(start ?? 0), end: Double(end)))"
    }

    /// The recording's or the video's id.
    var itemID: String {
        switch self {
        case .recording(let id): return id
        case .video(let id): return id
        case .clip(let id, _, _): return id
        }
    }

    /// As the server takes it: a clip's times are numbers.
    var payload: [String: Any] {
        switch self {
        case .recording(let id):
            return ["recordingID": id]
        case .video(let id):
            return ["videoID": id]
        case .clip(let id, let start, let end):
            var body: [String: Any] = ["videoID": id]
            if let start { body["startSeconds"] = start }
            if let end { body["endSeconds"] = end }
            return body
        }
    }
}

struct GroupDuaRequest: Codable, Sendable, Identifiable, Equatable {
    var id: String
    var text: String
    var createdAt: Date
    var isRead: Bool
    /// Absent when the member asked without their name.
    var name: String?
}

struct GroupDuaRequestList: Codable, Sendable {
    var requests: [GroupDuaRequest]
}

/// A session that has ended.
struct GroupSessionRecord: Codable, Sendable, Identifiable, Equatable {
    var id: String
    var kind: String
    var title: String?
    var startedAt: Date
    var endedAt: Date
    var attendees: Int
    /// An admin's test session; absent from an older server.
    var isTest: Bool? = nil
}

struct GroupSessionHistory: Codable, Sendable {
    var sessions: [GroupSessionRecord]
    /// The Super admin may remove a past session from the record.
    var canDelete: Bool?
}

struct GroupSessionAttendees: Codable, Sendable {
    var attendees: [GroupAttendee]
}

/// What a group admin can play to the group instead of leading the zikr live.
struct GroupRecordingLibrary: Codable, Sendable {
    var recordings: [GroupRecording]
    /// Past zikr from the official channel, newest first.
    var pastVideos: [PastZikrVideo]
    var maxUploadBytes: Int
}

struct GroupRecording: Codable, Sendable, Identifiable, Equatable {
    var id: String
    var title: String
    var contentType: String
    var byteSize: Int
    var durationSeconds: Int?
    var createdAt: Date
}

struct PastZikrVideo: Codable, Sendable, Identifiable, Equatable {
    var videoID: String
    var title: String
    var publishedAt: Date
    var durationSeconds: Int?

    var id: String { videoID }
}

/// A scheduled group meeting, joined in the app.
struct GroupMeeting: Codable, Sendable, Identifiable, Equatable {
    var id: String
    var title: String
    var startsAt: Date
    var durationMinutes: Int

    /// The room opens ten minutes before the start and stays open half an
    /// hour past the planned end.
    func isOpen(at date: Date = Date()) -> Bool {
        date >= startsAt.addingTimeInterval(-600)
            && date <= startsAt.addingTimeInterval(TimeInterval(durationMinutes * 60 + 1_800))
    }
}

/// One group's page: its live session, zikr times and meetings.
struct GroupDetail: Codable, Sendable {
    struct Summary: Codable, Sendable {
        var id: String?
        var name: String?
        var description: String?
        /// Its admins may play part of a YouTube video, from a start time to
        /// an end time (owner 2026-11-19). Absent for every other Halqah.
        var videoClips: Bool? = nil
        /// Its page shows only the header, the session's player, the zikr
        /// times and the People and Add a zikr time tiles: no stage (owner
        /// 2026-11-19). Absent for every other Halqah.
        var simplePage: Bool? = nil
        /// A simple page's start tile and sheet heading, shown as the server
        /// wrote it, e.g. "Start Daily North America Nightly Zikr".
        var startTitle: String? = nil
    }

    var group: Summary
    var canManage: Bool
    var live: GroupLive?
    /// The group's own zikr times, in the same shape as the public schedule,
    /// so the same countdown, local-time and reminder code serves both.
    var zikrSessions: [ZikrSession]
    var meetings: [GroupMeeting]
    /// Which outside services are connected yet; absent from an older server.
    var integrations: GroupIntegrations?
    /// Dua requests no admin has read yet; admins only.
    var unreadDuaRequests: Int?
    /// How many people the Halqah has, as its People list counts them: a
    /// number, never who. Absent from an older server.
    var memberCount: Int?

    /// The Halqah's admins see Start at and End at for a YouTube link.
    var hasVideoClips: Bool { group.videoClips == true }
    /// The Halqah's page is the simple one (`HalqahPageLayout`).
    var hasSimplePage: Bool { group.simplePage == true }
}

/// Services a group feature depends on. While one is off the app leaves out
/// what depends on it, with no notice; the server flips these as each
/// service's keys are set, with no app update.
struct GroupIntegrations: Codable, Sendable, Equatable {
    var meetings: Bool
    var whatsappForwarding: Bool
    var liveBroadcast: Bool
}

/// A participant's place in a room, and the in-app page that holds it.
struct GroupRoomPass: Codable, Sendable {
    var authToken: String
    var pageURL: URL
    /// Absent on older servers. Native session reuse must never use the token
    /// or group title as a substitute for this stable authorized room identity.
    var roomID: String? = nil
}

struct MemberProfile: Codable, Sendable {
    var memberID: String
    var role: MemberRole
    var displayName: String?
    /// Joined Our Sheikh publicly, with no Apple or Google identity: offered
    /// sign-in for the invitation-only Halqahs (older server: absent).
    var isVisitor: Bool?
    /// This account is offered the full app: one of the app's admins, or on
    /// the Markaz console's list (older server: absent). See `AppPhase`.
    var fullApp: Bool?
}

enum MemberGroupPostKind: String, Codable, Sendable {
    case announcement
    /// A recorded zikr an admin chose for this group.
    case zikr
}

/// Something a group admin published to one group - written in the app,
/// forwarded from WhatsApp, or shared from the official feed. Members read;
/// nothing here was written by another member.
struct MemberGroupPost: Codable, Sendable, Identifiable, Equatable {
    var id: String
    var kind: MemberGroupPostKind
    var title: String
    var body: String?
    var youtubeVideoID: String?
    var linkURL: URL?
    /// A picture forwarded with the post, by an expiring private link.
    var imageURL: URL? = nil
    /// Pictures and videos an admin attached from the phone, in order.
    var media: [PostAttachment]? = nil
    var publishedAt: Date
    /// Drafts are visible to the group's admins only, until published.
    var isDraft: Bool? = nil
    /// "admin", "whatsapp" or "feed": where a draft came from.
    var source: String? = nil
}

struct MemberGroupList: Codable, Sendable {
    var role: MemberRole? = nil
    var groups: [MemberGroup]
    /// Everyone who has signed in; sent to the Super admin only, for their
    /// dashboard. Absent for everyone else and from an older server.
    var signedIn: Int? = nil
}

struct MemberGroupPostList: Codable, Sendable {
    var groupID: String
    var posts: [MemberGroupPost]
}

struct MemberSession: Codable, Sendable {
    var token: String
    var expiresAt: Date
    var memberID: String
}

// MARK: - A group's people (admins only)

/// A member's place in a group. A role this build does not know reads as
/// member, so a new server role never fails the whole list.
/// A role in one Halqah, lowest first; `superadmin` marks the Super admin.
enum GroupRole: String, Codable, Sendable, Hashable {
    case member, admin, administrator, superadmin

    var title: LocalizedStringKey {
        switch self {
        case .member: "Member"
        case .admin: "Admin"
        case .administrator: "Administrator"
        case .superadmin: "Super admin"
        }
    }

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = GroupRole(rawValue: raw) ?? .member
    }
}

struct GroupPeople: Decodable, Sendable, Equatable {
    /// Whether the viewer may make, change or remove Administrators.
    var canAppointAdministrators: Bool?
    var members: [GroupPerson]
    var invitations: [GroupInvitation]
}

/// A picture or video on a post, by an expiring private link.
struct PostAttachment: Codable, Sendable, Identifiable, Equatable {
    var url: URL
    /// "image" or "video".
    var kind: String
    var contentType: String?

    var id: String { url.path }
}

/// Everyone who has signed in, for the Super admin.
struct MemberDirectory: Decodable, Sendable {
    var members: [DirectoryPerson]
}

struct DirectoryPerson: Decodable, Sendable, Identifiable, Equatable, Hashable {
    struct Place: Decodable, Sendable, Equatable, Hashable {
        var groupID: String
        var groupName: String
        var role: GroupRole
    }

    var id: String
    var name: String?
    var email: String?
    var lastSeenAt: Date?
    var isSuperAdmin: Bool
    var isYou: Bool
    var halqahs: [Place]

    var displayName: String { name ?? email ?? String(localized: "Member") }
}

struct GroupPerson: Decodable, Sendable, Identifiable, Equatable {
    var id: String
    var name: String?
    var email: String?
    var role: GroupRole
    var addedAt: Date?
    var isYou: Bool

    var displayName: String { name ?? email ?? String(localized: "Member") }
    /// Nobody changes themselves or a Super admin, and only those who may
    /// appoint Administrators change one; the server enforces the same rule.
    func isChangeable(byAppointer appointer: Bool) -> Bool {
        !isYou && role != .superadmin && (role != .administrator || appointer)
    }
}

/// An email added ahead of sign-in, or a code not yet used.
struct GroupInvitation: Decodable, Sendable, Identifiable, Equatable {
    var id: String
    /// "email" or "code".
    var kind: String
    var label: String?
    var role: GroupRole
    var createdAt: Date?
    var expiresAt: Date?
}

/// What adding someone did: "added" at once, "pending" until they sign in
/// with that email, or "code" made to be sent.
struct AddPersonResult: Decodable, Sendable, Equatable {
    var result: String
    var name: String?
    var code: String?
    var expiresAt: Date?
    var phone: String?
    var role: GroupRole
}


struct HalqaZikrStage: Codable, Sendable, Identifiable, Equatable {
    let id: String
    let title: String
    let titleUr: String?
    let isCustom: Bool
}
struct HalqaZikrStages: Codable, Sendable {
    let canBroadcast: Bool
    let stages: [HalqaZikrStage]
    /// The Method of Zikr's opening recitations, in order (older server: none).
    var recitations: [HalqaRecitation]? = nil
    /// The stage chat's ready-made messages.
    var presets: [HalqaStagePreset]? = nil
}
struct HalqaRecitation: Codable, Sendable, Identifiable, Equatable {
    let id: String
    let title: String
    let titleUr: String
    let arabic: String
}
struct HalqaStagePreset: Codable, Sendable, Identifiable, Equatable {
    let id: String
    let title: String
    let titleUr: String
}
/// One poll of the live stage: what changed after the phone's cursors.
struct HalqaStageUpdate: Codable, Sendable {
    struct Live: Codable, Sendable, Equatable {
        let title: String?
        let videoID: String?
        let startedAt: Date?
        /// An admin's test Zikr, seen only by the Halqah's admins.
        var isTest: Bool? = nil
        /// The session shown, so a new one in its place clears the stage.
        /// Absent from an older server.
        var sessionID: String? = nil
        /// Who leads the Zikr, once the relay knows: absent while nobody is
        /// named, and from an older server.
        var leader: ZikrLeaderField? = nil
    }
    let live: Live?
    let pictureURL: URL?
    let pictureHDURL: URL?
    let canLead: Bool
    let cues: [HalqaZikrCue]
    let nextCue: Int64
    let messages: [HalqaStageMessage]
    let nextChat: Int64
    let hidden: [String]
    /// Admins and the Super admin may take anything off the stage, live or
    /// not. Absent from an older server, where only the leader could.
    var canModerate: Bool? = nil
    /// Stage announcements an admin removed since the phone's cursor.
    var hiddenCues: [String]? = nil
}
struct HalqaStageMessage: Codable, Sendable, Identifiable, Equatable {
    let sequence: Int64
    let id: String
    let authorID: String
    let authorName: String
    let city: String?
    let presetID: String?
    let text: String
    let textUr: String?
    let createdAt: Date
}
struct HalqaStageMessageResult: Codable, Sendable { let message: HalqaStageMessage }

/// Who leads the live Zikr, in the platform's own words: a small heading
/// over a larger name, with the name's small letters after it where it has
/// them (owner 2026-12-08). The words come from the platform as they are to
/// be shown; nothing is shown rather than a guess.
struct ZikrLeader: Codable, Sendable, Equatable {
    var key: String
    var heading: String
    var name: String
    var suffix: String? = nil

    /// A leader with a key, a heading and a name to show; nil otherwise.
    var shown: ZikrLeader? {
        let trimmed = ZikrLeader(
            key: key.trimmingCharacters(in: .whitespacesAndNewlines),
            heading: heading.trimmingCharacters(in: .whitespacesAndNewlines),
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            suffix: suffix?.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        guard !trimmed.key.isEmpty, !trimmed.heading.isEmpty, !trimmed.name.isEmpty else { return nil }
        return trimmed.suffix?.isEmpty == true
            ? ZikrLeader(key: trimmed.key, heading: trimmed.heading, name: trimmed.name)
            : trimmed
    }
}

/// `live.leader` as read: a leader this build cannot read leaves the rest of
/// the stage's answer standing, with no leader.
struct ZikrLeaderField: Codable, Sendable, Equatable {
    let value: ZikrLeader?

    init(_ value: ZikrLeader?) {
        self.value = value
    }

    init(from decoder: Decoder) throws {
        value = (try? ZikrLeader(from: decoder))?.shown
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(value)
    }
}
struct HalqaZikrCue: Codable, Sendable, Identifiable, Equatable {
    let sequence: Int64
    let id: String
    let stageID: String
    let title: String
    let titleUr: String?
    let authorID: String
    let createdAt: Date
    let notificationState: String
    /// A recitation's Arabic, shown while Hazrat ji recites it.
    var arabic: String? = nil
}
struct HalqaZikrCuePage: Codable, Sendable {
    let cues: [HalqaZikrCue]
    let nextSequence: Int64
}
struct HalqaZikrCueResult: Codable, Sendable { let cue: HalqaZikrCue }
