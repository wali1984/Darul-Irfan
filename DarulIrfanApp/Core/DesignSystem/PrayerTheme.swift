import SwiftUI

/// The prayer the app's look follows (owner, 10 and 11 December 2026: "the
/// whole app follows the prayer"). Fajr, Maghrib and Isha are the Night
/// theme; from sunrise (Fajr's end, the app's own sunrise time) through Dhuhr
/// and Asr it is the Day theme, with a sixth painting, Morning, from sunrise
/// to Dhuhr (owner, 11 December 2026). After midnight, before Fajr, it is
/// still Isha.
///
/// The times are the app's own for the person's place, with the same
/// calculation settings Today uses. Without a place, or on a day the times
/// cannot be worked out (the poles in summer), `scheme` keeps the solar rule
/// the Auto appearance had before (`PrayerCalculationService.solarNight`).
enum PrayerTheme {
    /// The period a moment belongs to: its painting and its tone.
    enum Period: String, CaseIterable, Equatable, Sendable {
        case fajr, morning, dhuhr, asr, maghrib, isha

        /// Night (Fajr, Maghrib, Isha) or Day (Dhuhr, Asr).
        var isNight: Bool { self == .fajr || self == .maghrib || self == .isha }

        /// The painting's name in the asset catalogue (`Markaz<Period>`).
        var paintingName: String {
            switch self {
            case .fajr: return "MarkazFajr"
            case .morning: return "MarkazMorning"
            case .dhuhr: return "MarkazDhuhr"
            case .asr: return "MarkazAsr"
            case .maghrib: return "MarkazMaghrib"
            case .isha: return "MarkazIsha"
            }
        }

        /// Without prayer times: the night painting in the dark appearance,
        /// the daylight one otherwise.
        static func fallback(dark: Bool) -> Period { dark ? .isha : .dhuhr }
    }

    /// The period of the most recently begun of Fajr, sunrise, Dhuhr, Asr,
    /// Maghrib and Isha among `times` at `now`; sunrise begins the Morning
    /// period. Nil when none of them has begun.
    static func period(at now: Date, times: [(prayer: Prayer, time: Date)]) -> Period? {
        guard let latest = times.filter({ $0.time <= now }).max(by: { $0.time < $1.time }) else { return nil }
        switch latest.prayer {
        case .fajr: return .fajr
        case .sunrise: return .morning
        case .dhuhr: return .dhuhr
        case .asr: return .asr
        case .maghrib: return .maghrib
        case .isha: return .isha
        }
    }

    /// The period at `now` at `place`, from yesterday's and today's times
    /// (yesterday's Isha runs on after midnight until Fajr).
    static func period(
        at now: Date,
        place: PlaceCoordinate,
        preferences: PrayerCalculationPreferences,
        calculator: any PrayerCalculationServicing
    ) -> Period? {
        let days = calculator.schedules(
            forDaysStarting: now.addingTimeInterval(-86_400),
            days: 2,
            at: place,
            preferences: preferences
        )
        return period(at: now, times: days.flatMap(\.orderedTimes))
    }

    /// The Auto appearance: dark in Fajr, Maghrib and Isha, light from
    /// sunrise to Maghrib; the solar rule without prayer times; nil (the
    /// phone's own) without a place or solar times either.
    static func automaticScheme(
        at now: Date,
        place: PlaceCoordinate?,
        preferences: PrayerCalculationPreferences,
        calculator: any PrayerCalculationServicing = PrayerCalculationService()
    ) -> ColorScheme? {
        guard let place else { return nil }
        if let period = period(at: now, place: place, preferences: preferences, calculator: calculator) {
            return period.isNight ? .dark : .light
        }
        guard let night = PrayerCalculationService.solarNight(at: now, place: place) else { return nil }
        return night ? .dark : .light
    }

    /// The scheme a theme choice gives at `now`: Auto follows the prayer,
    /// System the phone, Light and Dark stay as chosen.
    static func scheme(
        for theme: AppTheme,
        at now: Date,
        place: PlaceCoordinate?,
        preferences: PrayerCalculationPreferences,
        calculator: any PrayerCalculationServicing = PrayerCalculationService()
    ) -> ColorScheme? {
        theme == .automatic
            ? automaticScheme(at: now, place: place, preferences: preferences, calculator: calculator)
            : theme.colorScheme
    }
}
