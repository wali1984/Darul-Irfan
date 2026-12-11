import SwiftUI

/// Every setting, in one list. About Darul Irfan App is first (owner,
/// 2026-12-08: it left the Silsila's rows for the top of Settings; its page
/// ends with Admin sign-in). Name follows it (owner, 2026-12-09): the name
/// and gender kept on this phone, in both phases, never the signed-in
/// account's name. Then the order the redesign lists them in: Language,
/// Location, Prayer calculation and Notifications (one screen for every
/// alert and reminder); then Appearance, Widgets (how to place them), the
/// Hijri calendar, Content and storage, and Privacy.
enum SettingsEntry: String, CaseIterable, Identifiable {
    /// The Markaz: opens Discover › Silsila (owner, 11 December 2026).
    case aboutCentre
    case about
    case name
    case language
    case location
    case prayerCalculation
    case notifications
    /// The app's themes (owner, 11 December 2026).
    case themes
    case appearance
    case widgets
    case hijriCalendar
    case contentStorage
    case privacy

    var id: String { rawValue }

    /// The row's name: an English key the string catalogue translates.
    var title: String {
        switch self {
        case .aboutCentre: return "About Darul Irfan Center"
        case .about: return "About Darul Irfan App"
        case .name: return "Name"
        case .language: return "Language"
        case .location: return "Location"
        case .prayerCalculation: return "Prayer calculation"
        case .notifications: return "Notifications"
        case .themes: return "Themes"
        case .appearance: return "Appearance"
        case .widgets: return "Widgets"
        case .hijriCalendar: return "Hijri Calendar"
        case .contentStorage: return "Content & Storage"
        case .privacy: return "Privacy"
        }
    }

    var systemImage: String {
        switch self {
        case .aboutCentre: return "building.columns.fill"
        case .about: return "info.circle.fill"
        // Not the account row's person.fill, so the two never look alike.
        case .name: return "person.crop.circle.fill"
        case .language: return "globe"
        case .location: return "location.fill"
        case .prayerCalculation: return "clock.fill"
        case .notifications: return "bell.fill"
        case .themes: return "paintpalette.fill"
        case .appearance: return "circle.lefthalf.filled"
        case .widgets: return "square.grid.2x2.fill"
        case .hijriCalendar: return "moon.stars.fill"
        case .contentStorage: return "internaldrive.fill"
        case .privacy: return "lock.shield.fill"
        }
    }

    /// Notifications, which gathers every alert, is the gold row.
    var isGold: Bool { self == .notifications }
}

/// The one place for settings: the Halqah tab shows this list at its root,
/// and `SettingsHomeView` on a page of its own. Each row glances at its
/// current value where that helps. An account that is offered the full app
/// (`AppPhase`) finds its switch as the last row; nobody else is shown it.
@MainActor
struct SettingsList: View {
    let dependencies: AppDependencies
    let appState: AppState
    /// The Halqah tab's own Halqah notices switch, so a change made in
    /// Notifications shows on the tab at once. Nil makes Notifications use
    /// one of its own.
    var halqahNotices: HalqahNoticesModel? = nil

    var body: some View {
        HalqahGlassList {
            ForEach(Array(SettingsEntry.allCases.enumerated()), id: \.element) { index, entry in
                if index > 0 {
                    HalqahRowDivider()
                }
                row(for: entry)
            }
            if AppPhase.shared.isOffered {
                HalqahRowDivider()
                FullAppSwitchRow()
            }
        }
    }

    @ViewBuilder
    private func row(for entry: SettingsEntry) -> some View {
        switch entry {
        case .aboutCentre:
            // Not a page of Settings: the Silsila section of Discover.
            Button {
                DIHaptics.soft()
                DeepLinkRouter.shared.open(.events(eventID: nil))
            } label: {
                HalqahListRowLabel(titleKey: LocalizedStringKey(entry.title), systemImage: entry.systemImage)
            }
            .buttonStyle(DIPressableStyle())
            .accessibilityIdentifier("settings-" + entry.id)
        case .about:
            // The app's own page; Admin sign-in is its last row.
            SettingsRowLink(entry: entry, value: nil) {
                AboutView(dependencies: dependencies)
            }
        case .name:
            // The name kept on this phone, as typed; nothing when none is.
            SettingsRowLink(entry: entry, value: appState.settings.profile.shownName.map { Text(verbatim: $0) }) {
                PersonalNameSettingsView(appState: appState)
            }
        case .language:
            languageRow
        case .location:
            SettingsRowLink(entry: entry, value: locationValue) {
                LocationSettingsView(dependencies: dependencies, appState: appState)
            }
        case .prayerCalculation:
            SettingsRowLink(entry: entry, value: Text(LocalizedStringKey(appState.settings.calculation.method.englishName))) {
                CalculationSettingsView(appState: appState)
            }
        case .notifications:
            SettingsRowLink(entry: entry, value: Text("All in one place")) {
                NotificationSettingsView(dependencies: dependencies, appState: appState, halqahNotices: halqahNotices)
            }
        case .themes:
            SettingsRowLink(entry: entry, value: Text(LocalizedStringKey(AppLookStore.shared.look.title))) {
                ThemesView()
            }
        case .appearance:
            SettingsRowLink(entry: entry, value: themeValue) {
                AppearanceSettingsView(appState: appState)
            }
        case .widgets:
            SettingsRowLink(entry: entry, value: Text("Lock Screen and Home Screen")) {
                WidgetGuideView()
            }
        case .hijriCalendar:
            SettingsRowLink(entry: entry, value: hijriValue) {
                HijriSettingsView(dependencies: dependencies, appState: appState)
            }
        case .contentStorage:
            SettingsRowLink(entry: entry, value: nil) {
                ContentStorageSettingsView(dependencies: dependencies, appState: appState)
            }
        case .privacy:
            // Official Alerts & Privacy and Privacy are one screen now: the
            // alerts went to Notifications, the Live Activity and the
            // diagnostics choice stayed with privacy.
            SettingsRowLink(entry: entry, value: nil) {
                PrivacySettingsView(appState: appState, dependencies: dependencies)
            }
        }
    }

    // MARK: - Language

    /// The app language, one tap away: a menu, as on Today. The whole app
    /// turns to the language chosen at once.
    private var languageRow: some View {
        Menu {
            Picker("Language", selection: languageBinding) {
                ForEach(AppLanguage.allCases) { language in
                    language.menuLabel.tag(language)
                }
            }
        } label: {
            HalqahListRowLabel(
                titleKey: LocalizedStringKey(SettingsEntry.language.title),
                systemImage: SettingsEntry.language.systemImage,
                value: appState.settings.language.menuLabel,
                chevronSymbol: "chevron.up.chevron.down"
            )
        }
    }

    private var languageBinding: Binding<AppLanguage> {
        Binding(
            get: { appState.settings.language },
            set: { newValue in
                DIHaptics.light()
                Task { await appState.updateSettings { $0.language = newValue } }
            }
        )
    }

    // MARK: - Value summaries

    private var locationValue: Text {
        if let place = appState.activePlace {
            return Text(place.name)
        }
        return Text("Not set")
    }

    private var themeValue: Text {
        switch appState.settings.theme {
        case .automatic: return Text("Auto")
        case .system: return Text("System")
        case .light: return Text("Light")
        case .dark: return Text("Dark")
        }
    }

    private var hijriValue: Text {
        let offset = appState.settings.hijri.dayOffset
        if offset == 0 {
            return Text("No offset")
        }
        let value = offset.formatted(.number.sign(strategy: .always(includingZero: false)))
        if abs(offset) == 1 {
            return Text("\(value) day")
        }
        return Text("\(value) days")
    }
}

/// One settings row that opens its screen.
private struct SettingsRowLink<Destination: View>: View {
    let entry: SettingsEntry
    let value: Text?
    @ViewBuilder var destination: () -> Destination

    var body: some View {
        NavigationLink {
            destination()
        } label: {
            HalqahListRowLabel(
                titleKey: LocalizedStringKey(entry.title),
                systemImage: entry.systemImage,
                value: value,
                tint: entry.isGold ? .gold : .green
            )
        }
        .buttonStyle(DIPressableStyle())
        .accessibilityIdentifier("settings-" + entry.id)
        .simultaneousGesture(TapGesture().onEnded { DIHaptics.soft() })
    }
}

/// The settings on a page of their own, for anything that links to
/// "Settings"; the Halqah tab shows the same list at its root.
@MainActor
struct SettingsHomeView: View {
    private let dependencies: AppDependencies
    private let appState: AppState

    init(dependencies: AppDependencies, appState: AppState) {
        self.dependencies = dependencies
        self.appState = appState
    }

    var body: some View {
        ScrollView {
            SettingsList(dependencies: dependencies, appState: appState)
                .padding(DISpacing.md)
                .diResponsiveWidth()
        }
        .diScreenBackground()
        .tint(DIColor.actionForeground)
        .toggleStyle(SwitchToggleStyle(tint: DIColor.primary))
        .navigationTitle("Settings")
    }
}

extension AppLanguage {
    /// The name in every language menu: each language in its own script
    /// ("English", "اردو") whatever the interface language, so a reader can
    /// always find their own. Only "System" is translated. Android:
    /// languageTitle in AppearanceSettings.kt.
    var menuLabel: Text {
        self == .system ? Text(LocalizedStringKey(displayName)) : Text(verbatim: displayName)
    }
}
