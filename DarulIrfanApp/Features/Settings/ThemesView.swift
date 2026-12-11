import SwiftUI

/// More > Themes (owner, 11 December 2026): the app's themes, each with a
/// small picture of it in light and dark. The one tapped is used at once.
struct ThemesView: View {
    private var store: AppLookStore { .shared }

    var body: some View {
        ScrollView {
            VStack(spacing: DISpacing.md) {
                ForEach(AppLook.allCases) { look in row(look) }
                Text("Choose Light, Dark or Auto in Appearance.")
                    .diInterfaceFont(.footnote)
                    .foregroundStyle(DIColor.textMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 6)
            }
            .padding(DISpacing.md)
            .diResponsiveWidth()
        }
        .diScreenBackground()
        .navigationTitle("Themes")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ look: AppLook) -> some View {
        let chosen = store.look == look
        return Button {
            DIHaptics.light()
            store.look = look
        } label: {
            HStack(spacing: DISpacing.md) {
                HStack(spacing: 8) {
                    LookPreview(look: look, dark: false)
                    LookPreview(look: look, dark: true)
                }
                Text(LocalizedStringKey(look.title))
                    .diInterfaceFont(.headline, weight: .semibold)
                    .foregroundStyle(DIColor.textPrimary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 24))
                    .foregroundStyle(chosen ? DIColor.accent : DIColor.textMuted.opacity(0.6))
                    .accessibilityHidden(true)
            }
            .padding(14)
            .diGlassPanel(cornerRadius: 24)
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(DIColor.accent, lineWidth: chosen ? 2 : 0))
            .contentShape(Rectangle())
        }
        .buttonStyle(DIPressableStyle())
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityIdentifier("theme-" + look.rawValue)
    }
}

/// A small still picture of Today in a theme.
private struct LookPreview: View {
    let look: AppLook
    let dark: Bool

    private var ink: TodaySceneInk { TodaySceneInk(dark ? .dark : .light) }

    var body: some View {
        ZStack {
            ground
            page
                .padding(6)
                .background { if look.hasCard { card } }
                .padding(look.hasCard ? 5 : 2)
        }
        .frame(width: 80, height: 124)
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(Color(hex: 0xC6A253).opacity(0.5), lineWidth: 0.8))
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
    }

    private var page: some View {
        VStack(spacing: 5) {
            HStack(spacing: 4) {
                Circle().fill(Color(hex: 0x0B7250)).frame(width: 10, height: 10)
                Capsule().fill(ink.word).frame(width: 24, height: 3)
                Spacer(minLength: 0)
            }
            top
            Capsule().fill(ink.ink).frame(width: 30, height: 5)
            Capsule().fill(ink.ink.opacity(0.8)).frame(width: 44, height: 8)
            Capsule().fill(dark ? Color(hex: 0xE9CE86) : Color(hex: 0x0B7250)).frame(width: 32, height: 9)
            Spacer(minLength: 0)
            HStack(spacing: 5) {
                ForEach(0..<5, id: \.self) { _ in Circle().fill(ink.gold).frame(width: 5, height: 5) }
            }
        }
    }

    @ViewBuilder private var top: some View {
        switch look {
        case .markazCard, .fullPicture:
            Image(PrayerTheme.Period.fallback(dark: dark).paintingName)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .padding(.horizontal, -6)
        case .emeraldVerse:
            Capsule().fill(ink.word).frame(width: 46, height: 4).padding(.vertical, 4)
        case .plainCard, .emerald:
            Rectangle().fill(ink.gold).frame(width: 46, height: 1).padding(.vertical, 4)
        }
    }

    private var card: some View {
        RoundedRectangle(cornerRadius: 9)
            .fill(LinearGradient(
                colors: dark ? [Color(hex: 0x2B5034), Color(hex: 0x033B2E)] : [Color(hex: 0xFCF4E8), Color(hex: 0xF9ECDD)],
                startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color(hex: 0xC6A253), lineWidth: 0.8))
    }

    private var ground: LinearGradient {
        let colors: [Color]
        if look.hasCard {
            colors = dark ? [Color(hex: 0x04392E), .black] : [Color(hex: 0xCDB48F), Color(hex: 0xDFCCAC)]
        } else if look == .fullPicture {
            colors = dark ? [Color(hex: 0x012F2C), Color(hex: 0x05302A)] : [Color(hex: 0xF8ECD4), Color(hex: 0xF4EEE0)]
        } else {
            colors = dark ? [Color(hex: 0x5A5626), Color(hex: 0x064A38), .black]
                : [Color(hex: 0xF3D9A4), Color(hex: 0xFAF3E6), Color(hex: 0xEFE3CF)]
        }
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottom)
    }
}
