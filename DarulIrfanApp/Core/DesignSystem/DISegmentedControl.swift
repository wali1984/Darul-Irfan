import SwiftUI

/// An animated pill segmented control: the selected pill slides between
/// segments (`matchedGeometryEffect`), with optional icons, haptics, and a
/// spring. A modern, app-native replacement for `.pickerStyle(.segmented)`
/// (which reads like a web menu). Reduce-Motion falls back to an instant swap.
struct DISegmentedControl<Item: Hashable>: View {
    let items: [Item]
    let title: (Item) -> LocalizedStringKey
    var icon: (Item) -> String? = { _ in nil }
    @Binding var selection: Item
    /// On a dark (emerald) surface the track and labels turn light and the
    /// chosen pill gold, so the control reads against it.
    var onDark = false
    var wrapsForLargeText = false
    /// A segment's words when they are not a catalogue key (a date, say);
    /// nil keeps `title`.
    var label: (Item) -> Text? = { _ in nil }
    /// What the UI tests know each segment by.
    var identifier: (Item) -> String? = { _ in nil }

    @Namespace private var namespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let wrapped = wrapsForLargeText && items.count > 2 && dynamicTypeSize >= .xxLarge
        Group {
            if wrapped {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 4) {
                    ForEach(items, id: \.self) { item in segment(item) }
                }
            } else {
                HStack(spacing: 4) {
                    ForEach(items, id: \.self) { item in segment(item) }
                }
            }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: wrapped ? 24 : 1000).fill(onDark ? Color.white.opacity(0.10) : DIColor.sandstone.opacity(0.55)))
        .overlay(RoundedRectangle(cornerRadius: wrapped ? 24 : 1000).stroke(onDark ? Color.white.opacity(0.18) : DIColor.border, lineWidth: 1))
        // A caller's group label must not replace each option's own name.
        // Contain preserves separate actionable buttons and selected traits.
        .accessibilityElement(children: .contain)
    }

    private func labelColor(selected: Bool) -> Color {
        if onDark { return selected ? DIColor.primaryDeep : DIColor.onPrimary.opacity(0.8) }
        return selected ? DIColor.onPrimary : DIColor.textMuted
    }

    private func segment(_ item: Item) -> some View {
        let selected = item == selection
        return Button {
            DIHaptics.soft()
            if reduceMotion {
                selection = item
            } else {
                withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) { selection = item }
            }
        } label: {
            HStack(spacing: 6) {
                if let symbol = icon(item) {
                    Image(systemName: symbol).diInterfaceFont(.caption2, weight: .semibold)
                }
                (label(item) ?? Text(title(item)))
                    .diInterfaceFont(.footnote, weight: .semibold)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.center)
            }
            .foregroundStyle(labelColor(selected: selected))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .padding(.horizontal, 6)
            .frame(minHeight: 48)
            .background {
                if selected {
                    Capsule(style: .continuous)
                        .fill(onDark ? AnyShapeStyle(DIGradient.goldSheen) : AnyShapeStyle(DIColor.primary))
                        .matchedGeometryEffect(id: "di.segment.pill", in: namespace)
                        .shadow(color: onDark ? DIColor.goldGlow.opacity(0.45) : DIColor.primaryDeep.opacity(0.3),
                                radius: onDark ? 7 : 5, y: 2)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        // VoiceOver announces which segment is chosen, as for a system picker.
        .accessibilityAddTraits(selected ? .isSelected : [])
        .modifier(DISegmentIdentifier(identifier: identifier(item)))
    }
}

/// A segment's identifier for the UI tests, set only when there is one.
private struct DISegmentIdentifier: ViewModifier {
    let identifier: String?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let identifier {
            content.accessibilityIdentifier(identifier)
        } else {
            content
        }
    }
}
