import SwiftUI

/// More > Name (owner, 2026-12-09): a name and a gender the person may give,
/// both optional. Kept in the settings on this phone only
/// (`PersonalProfile`): never sent anywhere, never the signed-in account's
/// name (the Halqah account's own "Your name" row edits that one), and not
/// cleared by signing out. My Day's main card shows the name above the date.
/// The page says nothing about why gender is asked (owner).
@MainActor
struct PersonalNameSettingsView: View {
    let appState: AppState

    @State private var draftName = ""
    @State private var draftGender: PersonalGender?
    @State private var initialized = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    /// Not set first: nothing is chosen until the person chooses.
    static let genderChoices: [PersonalGender?] = [nil, .male, .female]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DISpacing.md) {
                TextField("Your name", text: $draftName, prompt: Text("Your name").foregroundStyle(DIColor.textMuted))
                    .diInterfaceFont(.body)
                    .textFieldStyle(DIFormFieldStyle())
                    .textContentType(.name)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    // The name runs the way its own letters read, whatever
                    // the app's language.
                    .environment(\.layoutDirection, nameReadsRightToLeft ? .rightToLeft : .leftToRight)
                    .accessibilityIdentifier("personal-name-field")
                    .onChange(of: draftName) { _, typed in
                        if typed.count > PersonalProfile.nameLimit {
                            draftName = String(typed.prefix(PersonalProfile.nameLimit))
                        }
                    }
                VStack(alignment: .leading, spacing: DISpacing.sm) {
                    Text("Gender")
                        .diInterfaceFont(.subheadline, weight: .semibold)
                        .foregroundStyle(DIColor.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    DISegmentedControl(
                        items: Self.genderChoices,
                        title: { Self.genderTitle($0) },
                        selection: $draftGender,
                        wrapsForLargeText: true,
                        identifier: { "personal-gender-" + ($0?.rawValue ?? "none") }
                    )
                }
                Button("Save", action: save)
                    .buttonStyle(DIPrimaryButtonStyle())
                    .disabled(!hasChanges)
                    .accessibilityIdentifier("personal-name-save")
            }
            .padding(DISpacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .diGlassPanel(cornerRadius: 24)
            .padding(DISpacing.md)
            .diResponsiveWidth()
        }
        .diScreenBackground()
        .navigationTitle("Name")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !initialized else { return }
            draftName = appState.settings.profile.shownName ?? ""
            draftGender = appState.settings.profile.gender
            initialized = true
        }
    }

    /// Each choice's words, as catalogue keys. "Gender not set" reads
    /// "Not set" in English; it is a key of its own because the Location
    /// row's "Not set" has other Urdu.
    nonisolated static func genderTitle(_ gender: PersonalGender?) -> LocalizedStringKey {
        switch gender {
        case nil: return "Gender not set"
        case .male: return "Male"
        case .female: return "Female"
        }
    }

    /// The name as it would be kept.
    private var cleanedDraft: String? { PersonalProfile.cleanName(draftName) }

    private var hasChanges: Bool {
        let kept = appState.settings.profile
        return cleanedDraft != kept.shownName || draftGender != kept.gender
    }

    /// With no letters typed yet, the app's own language decides.
    private var nameReadsRightToLeft: Bool {
        ScriptDirection.isRightToLeft(draftName, fallbackLanguage: locale.language.languageCode?.identifier)
    }

    private func save() {
        guard hasChanges else { return }
        let profile = PersonalProfile(name: cleanedDraft, gender: draftGender)
        Task {
            await appState.updateSettings { $0.profile = profile }
            DIHaptics.success()
            dismiss()
        }
    }
}
