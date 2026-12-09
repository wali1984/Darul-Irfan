import Foundation

// MARK: - App-wide settings

/// App display language, switchable independently of the system language.
enum AppLanguage: String, Codable, Sendable, CaseIterable, Identifiable {
    case system
    case english = "en"
    case urdu = "ur"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system: return "System"
        case .english: return "English"
        case .urdu: return "اردو"
        }
    }

    /// Locale identifier to force, or nil to follow the system.
    var forcedLocaleIdentifier: String? {
        switch self {
        case .system: return nil
        case .english: return "en"
        case .urdu: return "ur"
        }
    }

    var isRightToLeft: Bool { self == .urdu }

    /// The language content (translation, tafsir, books) should open in.
    ///
    /// "System" follows the device's own preferred languages rather than
    /// defaulting to English, so a phone set to Urdu opens the Quran in Urdu
    /// even when the in-app setting was never touched. Only the two languages
    /// the content exists in are ever returned.
    var contentLanguageCode: String {
        if let forced = forcedLocaleIdentifier { return forced }
        for preferred in Locale.preferredLanguages {
            let code = Locale(identifier: preferred).language.languageCode?.identifier ?? preferred
            if code == "ur" { return "ur" }
            if code == "en" { return "en" }
        }
        return "en"
    }
}

enum AppTheme: String, Codable, Sendable, CaseIterable, Identifiable {
    case automatic
    case system
    case light
    case dark

    var id: String { rawValue }
    var localizationKey: String { "settings.theme.\(rawValue)" }
}

/// Reader font scale applied on top of Dynamic Type in Quran/Library readers.
enum ReaderFontScale: Double, Codable, Sendable, CaseIterable, Identifiable {
    case small = 0.85
    case standard = 1.0
    case large = 1.2
    case extraLarge = 1.45

    var id: Double { rawValue }
}

/// Controls which primary Quran text is visible in every surah reader.
/// Kept in app settings so the reader opens in the user's last chosen mode.
enum QuranReaderDisplayMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case arabicAndTranslation
    case arabicOnly
    case translationOnly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .arabicAndTranslation: return String(localized: "Arabic and translation")
        case .arabicOnly: return String(localized: "Arabic only")
        case .translationOnly: return String(localized: "Translation only")
        }
    }

    var showsArabic: Bool { self != .translationOnly }
    var showsTranslation: Bool { self != .arabicOnly }
}

// MARK: - Name and gender (on this phone only)

/// The gender a person may give under More > Name. The raw values are what
/// is saved, so they never change.
enum PersonalGender: String, Codable, Sendable, CaseIterable, Identifiable {
    case male
    case female

    var id: String { rawValue }
}

/// The name and gender a person may give under More > Name, both optional
/// and unset at first. Kept in the settings on this phone only: never sent
/// anywhere (not to the account, the Our Sheikh visitor profile or the
/// Halqah), and not cleared by signing out.
struct PersonalProfile: Codable, Sendable, Equatable {
    /// The longest name kept, in characters.
    static let nameLimit = 80

    var name: String?
    var gender: PersonalGender?

    /// The name to show (Settings, My Day): nil when none is kept.
    var shownName: String? { name.flatMap(Self.cleanName) }

    init(name: String? = nil, gender: PersonalGender? = nil) {
        self.name = name
        self.gender = gender
    }

    private enum CodingKeys: String, CodingKey {
        case name, gender
    }

    /// Reads leniently: a value this build cannot read is left unset, so it
    /// never costs the rest of the settings.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        name = try? values.decodeIfPresent(String.self, forKey: .name)
        gender = (try? values.decodeIfPresent(String.self, forKey: .gender))
            .flatMap(PersonalGender.init(rawValue:))
    }

    /// The name as it is kept: line breaks become spaces, spaces at either
    /// end go, and at most `nameLimit` characters stay. Nil when nothing is
    /// left.
    static func cleanName(_ raw: String) -> String? {
        let oneLine = raw.components(separatedBy: .newlines).joined(separator: " ")
        let trimmed = oneLine.trimmingCharacters(in: .whitespacesAndNewlines)
        let kept = String(trimmed.prefix(nameLimit)).trimmingCharacters(in: .whitespacesAndNewlines)
        return kept.isEmpty ? nil : kept
    }
}

/// Root user settings persisted locally. Everything here is on-device only.
struct AppSettings: Codable, Sendable, Equatable {
    // Identity & appearance
    var language: AppLanguage = .system
    var theme: AppTheme = .automatic
    var themeScheduleVersion: Int = 1
    var readerFontScale: ReaderFontScale = .standard
    var quranReaderDisplayMode: QuranReaderDisplayMode = .arabicAndTranslation
    var quranAutoAdvanceSurah = false

    // Location
    var locationMode: LocationMode = .device
    /// Persisted only when `locationMode == .manual`.
    var manualPlace: PlaceCoordinate?
    /// Last place used for calculations, kept so prayer times work offline
    /// at launch. City-level named place, not a location history.
    var lastKnownPlace: PlaceCoordinate?

    // Prayer calculation
    var calculation = PrayerCalculationPreferences()

    // Notifications
    var prayerNotifications = PrayerNotificationPreferences.default

    // Hijri
    var hijri = HijriPreferences()

    // Onboarding
    var hasCompletedOnboarding = false

    // Content
    /// No longer offered: there are no content packs to fetch, and the switch
    /// did nothing. Kept so settings saved by earlier builds round-trip.
    var autoDownloadOnWifi = false

    // Official platform services. No account or personal profile is created.
    var push = PushPreferences()
    var diagnosticsConsent: DiagnosticsConsent = .notAsked
    var liveActivitiesEnabled = false

    // Check-ins and words of appreciation (Settings > Notifications).
    var encouragement = EncouragementPreferences()

    // The name and gender given under More > Name. On this phone only: never
    // sent anywhere, and not cleared by signing out.
    var profile = PersonalProfile()

    static let `default` = AppSettings()

    private enum CodingKeys: String, CodingKey {
        case themeScheduleVersion
        case language, theme, readerFontScale, quranReaderDisplayMode, quranAutoAdvanceSurah, locationMode, manualPlace
        case lastKnownPlace, calculation, prayerNotifications, hijri
        case hasCompletedOnboarding, autoDownloadOnWifi, push, diagnosticsConsent, liveActivitiesEnabled
        case encouragement
        case profile
    }

    init() {}

    /// Decode additively so installing a new release never resets settings
    /// written by schema-v1 builds that predate push and diagnostics choices.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        language = try values.decodeIfPresent(AppLanguage.self, forKey: .language) ?? .system
        theme = try values.decodeIfPresent(AppTheme.self, forKey: .theme) ?? .automatic
        let previousThemeVersion = try values.decodeIfPresent(Int.self, forKey: .themeScheduleVersion) ?? 0
        if previousThemeVersion == 0 && theme == .system { theme = .automatic }
        themeScheduleVersion = 1
        readerFontScale = try values.decodeIfPresent(ReaderFontScale.self, forKey: .readerFontScale) ?? .standard
        quranReaderDisplayMode = try values.decodeIfPresent(QuranReaderDisplayMode.self, forKey: .quranReaderDisplayMode) ?? .arabicAndTranslation
        quranAutoAdvanceSurah = try values.decodeIfPresent(Bool.self, forKey: .quranAutoAdvanceSurah) ?? false
        locationMode = try values.decodeIfPresent(LocationMode.self, forKey: .locationMode) ?? .device
        manualPlace = try values.decodeIfPresent(PlaceCoordinate.self, forKey: .manualPlace)
        lastKnownPlace = try values.decodeIfPresent(PlaceCoordinate.self, forKey: .lastKnownPlace)
        calculation = try values.decodeIfPresent(PrayerCalculationPreferences.self, forKey: .calculation) ?? PrayerCalculationPreferences()
        prayerNotifications = try values.decodeIfPresent(PrayerNotificationPreferences.self, forKey: .prayerNotifications) ?? .default
        hijri = try values.decodeIfPresent(HijriPreferences.self, forKey: .hijri) ?? HijriPreferences()
        hasCompletedOnboarding = try values.decodeIfPresent(Bool.self, forKey: .hasCompletedOnboarding) ?? false
        autoDownloadOnWifi = try values.decodeIfPresent(Bool.self, forKey: .autoDownloadOnWifi) ?? false
        push = try values.decodeIfPresent(PushPreferences.self, forKey: .push) ?? PushPreferences()
        diagnosticsConsent = try values.decodeIfPresent(DiagnosticsConsent.self, forKey: .diagnosticsConsent) ?? .notAsked
        liveActivitiesEnabled = try values.decodeIfPresent(Bool.self, forKey: .liveActivitiesEnabled) ?? false
        encouragement = try values.decodeIfPresent(EncouragementPreferences.self, forKey: .encouragement)
            ?? EncouragementPreferences()
        // Leniently: a profile this build cannot read is left unset rather
        // than costing every other setting.
        profile = (try? values.decodeIfPresent(PersonalProfile.self, forKey: .profile)) ?? PersonalProfile()
    }
}

// MARK: - Search

/// Domains searchable from the global search screen, in the order their
/// filter chips and result sections appear.
enum SearchDomain: String, Codable, Sendable, CaseIterable, Identifiable {
    case quran
    /// The hadith collections. Searched in their own index (`hadith_fts`),
    /// the one the Hadith tab uses, not in `search_fts`.
    case hadith
    case library
    case media
    case events

    var id: String { rawValue }
    var localizationKey: String { "search.domain.\(rawValue)" }
}

/// One global-search hit.
struct SearchResult: Sendable, Identifiable, Equatable {
    var id: String { "\(domain.rawValue)|\(itemID)" }
    var domain: SearchDomain
    /// ID within the domain (ayah "1:5", a narration's canonical ID, content
    /// item ID, media item ID, event ID).
    var itemID: String
    var title: String
    /// Snippet with the match, for display.
    var snippet: String?
    var language: String?
    /// True only for a snippet selected from the original Quran ayah.
    var isQuranArabic: Bool = false
}
