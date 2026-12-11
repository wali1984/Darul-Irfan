import SwiftUI

/// The Zikr tab's own heading in the Markaz look (owner, 11 December 2026),
/// where an empty bar stood: "Zikr" large, today's date and the Hijri date
/// under it in the accent colour, and Search as a round glass button.
@MainActor
struct ZikrTabHeading: View {
    let dependencies: AppDependencies
    let appState: AppState
    let onSearch: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.locale) private var locale
    @ScaledMetric(relativeTo: .largeTitle) private var titleSize: CGFloat = 32
    @ScaledMetric(relativeTo: .footnote) private var dateSize: CGFloat = 13

    private var urdu: Bool { DIBrand.readsUrdu(locale) }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: urdu ? 0 : 2) {
                    Text("Zikr")
                        .diInterfaceFont(.largeTitle, weight: .heavy, scaledSize: urdu ? nil : titleSize)
                        .foregroundStyle(DIColor.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    Text(verbatim: Self.dateLine(at: AppClock.shifted(context.date), appState: appState,
                                                 hijri: dependencies.hijri))
                        .diInterfaceFont(.footnote, weight: .semibold, scaledSize: urdu ? nil : dateSize)
                        .foregroundStyle(TodayPalette.goldText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button(action: onSearch) {
                    TodayGlassCircle(ink: TodaySceneInk(colorScheme), size: 42) {
                        Image(systemName: "magnifyingglass")
                    }
                }
                .buttonStyle(DIPressableStyle())
                .accessibilityLabel(Text("Search"))
            }
        }
    }

    /// "Thursday, 10 December · 1 Rajab 1448", in the app's language, for
    /// the place's day, with the Hijri correction the person set.
    static func dateLine(at now: Date, appState: AppState, hijri: any HijriCalendarServicing) -> String {
        let settings = appState.settings
        let locale = LanguageManager.locale(for: settings.language)
        let zone = appState.activePlace?.timeZone ?? .current
        let day = now.formatted(Date.FormatStyle(timeZone: zone).weekday(.wide).day().month(.wide).locale(locale))
        let hijriText = hijri.hijriDateText(for: now, offsetDays: settings.hijri.dayOffset, locale: locale, timeZone: zone)
        return "\(day) \u{00B7} \(hijriText)"
    }
}
