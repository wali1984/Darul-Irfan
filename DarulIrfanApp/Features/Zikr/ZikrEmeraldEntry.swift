import SwiftUI

/// The Zikr tab's emerald entry: Your Daily Personal Zikr. Self-accountability
/// (Muhasba) shared it from the owner's list of 9 December 2026 (item 5)
/// until 10 December, when the owner gave it the Chain of Transmission's
/// look (`ZikrGoldEntry`).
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
