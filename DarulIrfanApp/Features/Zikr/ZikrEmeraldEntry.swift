import SwiftUI

/// The Zikr tab's emerald entries: Your Daily Personal Zikr, and under the
/// Chain of Transmission, Self-accountability (Muhasba) (owner's list of
/// 9 December 2026, item 5: "Copy the same theme as of Your Daily Personal
/// Zikr card and add a new one below Chain of Transmission, name it as
/// Self-accountability (Muhasba) and redirect it to My Day page when
/// tapped"). Both are this one view, so the two cannot drift apart.
///
/// The Silsila's living seal, the title in gold, a line under it when there
/// is one, and a chevron, on the emerald gradient. It opens its page in the
/// tab's own stack. VoiceOver reads it as one button with its lines; the
/// seal and the chevron are hidden from it.
@MainActor
struct ZikrEmeraldEntry<Destination: View>: View {
    let titleKey: LocalizedStringKey
    var subtitleKey: LocalizedStringKey?
    let identifier: String
    @ViewBuilder let destination: () -> Destination

    var body: some View {
        NavigationLink {
            destination()
        } label: {
            ZikrEmeraldEntryFace(titleKey: titleKey, subtitleKey: subtitleKey)
        }
        .buttonStyle(DIPressableStyle())
        .accessibilityIdentifier(identifier)
    }
}

/// The face of an emerald entry.
struct ZikrEmeraldEntryFace: View {
    let titleKey: LocalizedStringKey
    var subtitleKey: LocalizedStringKey?

    private static let gold = Color(hex: 0xFFE3A0)

    var body: some View {
        HStack(spacing: 14) {
            DILivingSealMark(diameter: 42)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(titleKey)
                    .diInterfaceFont(.headline)
                    .foregroundStyle(Self.gold)
                if let subtitleKey {
                    Text(subtitleKey)
                        .diInterfaceFont(.caption)
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            Image(systemName: "chevron.forward")
                .foregroundStyle(Self.gold)
                .accessibilityHidden(true)
        }
        .padding(18)
        .frame(maxWidth: .infinity)
        .background(
            LinearGradient(
                colors: [Color(hex: 0x0B7250), Color(hex: 0x064B34)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 22)
        )
    }
}

/// Self-accountability (Muhasba): My Day, from the Zikr tab. It opens in the
/// tab's own stack; a practice card there that leads to the Zikr tab's own
/// live card (Online Zikr) brings the tab back to its top, as from Today.
@MainActor
struct MuhasbaLink: View {
    let dependencies: AppDependencies
    let appState: AppState

    var body: some View {
        ZikrEmeraldEntry(
            titleKey: "Self-accountability (Muhasba)",
            subtitleKey: "Your practices · Your goals · Your day",
            identifier: "muhasba-entry"
        ) {
            MyDayView(dependencies: dependencies, appState: appState)
        }
    }
}
