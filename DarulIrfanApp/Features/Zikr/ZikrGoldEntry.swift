import SwiftUI

/// The Zikr tab's gold glass entries: the Chain of Transmission, and under it
/// Self-accountability (Muhasba) (owner, 10 December 2026: "Change self
/// accountability icon to something else but animated and the card
/// background color and animations coloring scheme like chain of
/// transmission"). Both are this one view, so the two cannot drift apart;
/// each brings its own two lines, the glyph on its orb and the page it opens
/// in the tab's own stack.
///
/// A glass card with a faint gold wash: the glyph on a gold orb with a small
/// octagram turning behind it, the two lines, and a chevron; a gold edge that
/// breathes and a band of light sweeping across. Reduce Motion stills all of
/// it. VoiceOver reads it as one button with both lines; the orb and the
/// chevron are hidden from it.
@MainActor
struct ZikrGoldEntry<Glyph: View, Destination: View>: View {
    let titleKey: LocalizedStringKey
    let subtitleKey: LocalizedStringKey
    /// What the orb carries, in a 32 pt square: the Silsila's seal, or
    /// Self-accountability's checklist.
    @ViewBuilder let glyph: () -> Glyph
    @ViewBuilder let destination: () -> Destination

    var body: some View {
        NavigationLink {
            destination()
        } label: {
            ZikrGoldEntryFace(titleKey: titleKey, subtitleKey: subtitleKey, glyph: glyph())
        }
        .buttonStyle(DIPressableStyle())
    }
}

/// The face of a gold entry.
private struct ZikrGoldEntryFace<Glyph: View>: View {
    let titleKey: LocalizedStringKey
    let subtitleKey: LocalizedStringKey
    let glyph: Glyph
    @ScaledMetric(relativeTo: .body) private var minHeight: CGFloat = 64

    init(titleKey: LocalizedStringKey, subtitleKey: LocalizedStringKey, glyph: Glyph) {
        self.titleKey = titleKey
        self.subtitleKey = subtitleKey
        self.glyph = glyph
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        HStack(spacing: 14) {
            ZikrGoldOrb(glyph: glyph)
            VStack(alignment: .leading, spacing: 2) {
                Text(titleKey)
                    .diInterfaceFont(.headline, weight: .heavy)
                    .foregroundStyle(DIColor.textPrimary)
                Text(subtitleKey)
                    .diInterfaceFont(.subheadline, weight: .semibold)
                    .foregroundStyle(HalqahInk.goldText)
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: DISpacing.sm)
            Image(systemName: "chevron.forward")
                .diInterfaceFont(.footnote, weight: .bold)
                .foregroundStyle(HalqahInk.goldText)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
        .background {
            // Glass with a faint gold wash, and the band of light passing
            // across it, kept to the card's shape.
            shape
                .fill(.ultraThinMaterial)
                .overlay(shape.fill(goldWash))
                .diShimmer()
                .shadow(color: Color.black.opacity(0.08), radius: 14, y: 8)
        }
        .overlay(shape.stroke(Color.white.opacity(0.18), lineWidth: 1))
        .overlay(ZikrGoldEdge(cornerRadius: 22))
        .contentShape(shape)
        .accessibilityElement(children: .combine)
    }

    private var goldWash: LinearGradient {
        LinearGradient(
            colors: [Color(hex: 0xFFE9A8).opacity(0.22), Color(hex: 0xE0B75F).opacity(0.05)],
            startPoint: .leading,
            endPoint: .trailing
        )
    }
}

/// The card's gold edge (#E0B75F), breathing gently around half strength;
/// still under Reduce Motion.
private struct ZikrGoldEdge: View {
    let cornerRadius: CGFloat
    @State private var breathing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .strokeBorder(Color(hex: 0xE0B75F), lineWidth: 1.2)
            .opacity(reduceMotion ? 0.5 : (breathing ? 0.68 : 0.32))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 2.8).repeatForever(autoreverses: true)) {
                    breathing = true
                }
            }
    }
}

/// The glyph on a 40 pt gold orb, with a small octagram turning slowly
/// behind it.
private struct ZikrGoldOrb<Glyph: View>: View {
    let glyph: Glyph

    var body: some View {
        ZStack {
            ZikrGoldTurningStar()
                .frame(width: 54, height: 54)
            Circle()
                .fill(
                    RadialGradient(
                        colors: [Color(hex: 0xFFE9A8), Color(hex: 0xE0B75F), Color(hex: 0xB48A2C)],
                        center: UnitPoint(x: 0.32, y: 0.26),
                        startRadius: 0,
                        endRadius: 30
                    )
                )
                .frame(width: 40, height: 40)
                .overlay(Circle().stroke(Color.white.opacity(0.45), lineWidth: 0.5))
                .shadow(color: DIColor.goldGlow.opacity(0.45), radius: 7, y: 3)
            glyph
        }
        .frame(width: 40, height: 40)
        .accessibilityHidden(true)
    }
}

/// A small gold octagram turning slowly; still under Reduce Motion.
private struct ZikrGoldTurningStar: View {
    @State private var turning = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        DIOctagram(innerRatio: 0.5)
            .stroke(Color(hex: 0xE0B75F).opacity(0.7), lineWidth: 1)
            .rotationEffect(.degrees(turning ? 360 : 0))
            // SwiftUI turns a rotation the other way in a right-to-left
            // layout; the star turns the same way in Urdu.
            .environment(\.layoutDirection, .leftToRight)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.linear(duration: 40).repeatForever(autoreverses: false)) {
                    turning = true
                }
            }
    }
}
