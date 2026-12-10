import Observation
import SwiftUI

// MARK: - View model

@Observable
@MainActor
final class DuasViewModel {
    private(set) var duas: [Dua] = []
    private(set) var isLoaded = false
    private(set) var references: [String: DuaQuranReference] = [:]

    func load(force: Bool = false) {
        guard force || !isLoaded else { return }
        duas = SeedBundle.duas()
        let counts = Dictionary(SeedBundle.quranSurahs().map { ($0.id, $0.ayahCount) }, uniquingKeysWith: { first, _ in first })
        references = Dictionary(duas.compactMap { dua in
            DuaQuranReference.parse(dua.source, ayahCounts: counts).map { (dua.id, $0) }
        }, uniquingKeysWith: { first, _ in first })
        isLoaded = true
    }
}

// MARK: - Screen

/// Source-verified duas: a featured Dua of the Day, then elegant Arabic /
/// translation cards grouped by category, each with its citation line
/// (e.g. "Quran 2:201"). Content comes from bundled seed data only.
@MainActor
struct DuasView: View {
    @State private var viewModel: DuasViewModel
    @Environment(\.colorScheme) private var colorScheme

    init() {
        _viewModel = State(initialValue: DuasViewModel())
    }

    /// Category-ordered grouping that preserves first appearance and shows all
    /// duas — purely a display arrangement, no content is altered or dropped.
    private var groups: [DuaGroup] {
        var order: [String] = []
        var map: [String: [Dua]] = [:]
        for dua in viewModel.duas {
            let key = dua.category ?? "duas"
            if map[key] == nil { order.append(key) }
            map[key, default: []].append(dua)
        }
        return order.map { key in
            DuaGroup(id: key, title: map[key]?.first?.categoryTitle ?? "Duas", duas: map[key] ?? [])
        }
    }

    private var featuredDua: Dua? {
        // The same pick as the Today page's dua, for the phone's local day.
        DailySelector.pick(viewModel.duas, for: Date(), stream: .dua)
    }

    var body: some View {
        ScrollView {
            if !viewModel.isLoaded {
                ProgressView("Loading").padding(DISpacing.lg)
            } else if viewModel.duas.isEmpty {
                DIElevatedCard {
                    VStack(spacing: DISpacing.md) {
                        DIEmptyState(
                            systemImage: "hands.sparkles",
                            titleKey: "Duas not available"
                        )
                        .diOctagramWatermark(size: 220, opacity: 0.06)
                        Button("Retry") { viewModel.load(force: true) }.buttonStyle(DISecondaryButtonStyle())
                    }
                }
                .padding(DISpacing.md)
            } else {
                VStack(alignment: .leading, spacing: DISpacing.lg) {
                    if let featuredDua {
                        FeaturedDuaCard(dua: featuredDua, reference: viewModel.references[featuredDua.id])
                            .diAppear()
                    }
                    ForEach(groups) { group in
                        VStack(alignment: .leading, spacing: DISpacing.sm) {
                            DuaGroupHeader(title: group.title)
                            ForEach(Array(group.duas.enumerated()), id: \.element.id) { index, dua in
                                DuaCard(dua: dua, reference: viewModel.references[dua.id])
                                    .diAppear(delay: 0.04 * Double(index))
                            }
                        }
                    }
                }
                .padding(DISpacing.md)
            }
        }
        .navigationTitle("Duas")
        // Keep scrolling Arabic and translations from competing with the title.
        .toolbarBackground(DIColor.background, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(colorScheme, for: .navigationBar)
        .diScreenBackground()
        .task { viewModel.load() }
    }
}

// MARK: - Grouping

private struct DuaGroup: Identifiable {
    let id: String
    let title: String
    let duas: [Dua]
}

// MARK: - Group header

private struct DuaGroupHeader: View {
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: DISpacing.xs) {
            HStack(spacing: DISpacing.sm) {
                Image(systemName: "hands.sparkles")
                    .foregroundStyle(DIColor.accent)
                    .accessibilityHidden(true)
                Text(LocalizedStringKey(title))
                    .diInterfaceFont(.headline, design: .serif)
                    .foregroundStyle(DIColor.textPrimary)
                Spacer(minLength: 0)
            }
            RoundedRectangle(cornerRadius: 1, style: .continuous)
                .fill(DIGradient.goldSheen)
                .frame(width: 120, height: 1.5)
                .opacity(0.6)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, DISpacing.xs)
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Featured "Dua of the Day"

private struct FeaturedDuaCard: View {
    let dua: Dua
    let reference: DuaQuranReference?
    @Environment(\.locale) private var locale

    var body: some View {
        ZStack(alignment: .topLeading) {
            DIGradient.hero()
                .diPatternOverlay(tint: .white, opacity: 0.07)
                .overlay(alignment: .topTrailing) {
                    DIOctagram(innerRatio: 0.5)
                        .stroke(Color.white, lineWidth: 1.5)
                        .frame(width: 200, height: 200)
                        .opacity(0.06)
                        .offset(x: 60, y: -50)
                }

            VStack(alignment: .leading, spacing: DISpacing.sm) {
                Text("Dua of the Day")
                    .diInterfaceFont(.caption, weight: .semibold)
                    .foregroundStyle(.white)
                    .padding(.horizontal, DISpacing.sm)
                    .padding(.vertical, DISpacing.xs)
                    .background(Capsule().fill(Color.white.opacity(0.16)))

                Text(verbatim: dua.displayTitle(urdu: DIBrand.readsUrdu(locale)))
                    .diInterfaceFont(.headline, design: .serif)
                    .foregroundStyle(.white)

                Text.mushaf(verbatim: dua.arabic, scale: 1.0)
                    .foregroundStyle(.white)
                    .diGoldGlow(radius: 12, opacity: 0.5)
                    .lineSpacing(8)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .environment(\.layoutDirection, .rightToLeft)

                if let translation = DailyNoorText.translation(urdu: dua.translationUrdu, english: dua.translationEnglish, readsUrdu: DIBrand.readsUrdu(locale)) {
                    Text(verbatim: translation)
                        .font(DIBrand.readsUrdu(locale) ? DIFont.urduBody() : .subheadline)
                        .diWholeInk()
                        .foregroundStyle(.white.opacity(0.92))
                        .fixedSize(horizontal: false, vertical: true)
                }

                DuaSource(source: dua.source, reference: reference)
            }
            .padding(DISpacing.lg)
        }
        .clipShape(RoundedRectangle(cornerRadius: DIRadius.lg + 6, style: .continuous))
        .shadow(color: DIColor.primaryDeep.opacity(0.35), radius: 18, x: 0, y: 10)
    }
}

// MARK: - Dua card

private struct DuaCard: View {
    let dua: Dua
    let reference: DuaQuranReference?
    @Environment(\.locale) private var locale

    var body: some View {
        DIElevatedCard {
            VStack(alignment: .leading, spacing: DISpacing.sm) {
                Text(verbatim: dua.displayTitle(urdu: DIBrand.readsUrdu(locale)))
                    .diInterfaceFont(.headline, design: .serif)
                    .foregroundStyle(DIColor.textPrimary)

                Text.mushaf(verbatim: dua.arabic, scale: 1.0)
                    .foregroundStyle(DIColor.scripture)
                    .diGoldGlow(radius: 6, opacity: 0.22)
                    .lineSpacing(8)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .environment(\.layoutDirection, .rightToLeft)

                if dua.translationEnglish != nil || dua.translationUrdu != nil {
                    DIJaliDivider(height: 12, opacity: 0.35)
                        .padding(.vertical, DISpacing.xs)
                }

                if !DIBrand.readsUrdu(locale), let english = dua.translationEnglish {
                    Text(verbatim: english)
                        .diInterfaceFont(.body)
                        .foregroundStyle(DIColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let urdu = dua.translationUrdu {
                    Text(verbatim: urdu)
                        .font(DIFont.urduBody())
                        .diWholeInk()
                        .foregroundStyle(DIColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .environment(\.layoutDirection, .rightToLeft)
                }

                DuaSource(source: dua.source, reference: reference)
            }
        }
    }
}

/// Ranges retain their citation; the reader opens at their first ayah.
private struct DuaSource: View {
    let source: String
    let reference: DuaQuranReference?
    @Environment(\.locale) private var locale

    var body: some View {
        let citation = DailyNoorText.reference(source, urdu: DIBrand.readsUrdu(locale))
        if let reference {
            Button {
                DIHaptics.soft()
                DeepLinkRouter.shared.open(.quranAyah(surah: reference.surah, ayah: reference.firstAyah))
            } label: {
                Label {
                    Text("Open in the Quran") + Text(verbatim: " - " + citation)
                } icon: {
                    Image(systemName: "book.closed")
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .buttonStyle(DICompactButtonStyle(minimumHeight: 48))
        } else {
            DIPillBadge(text: citation, color: DIColor.accent)
        }
    }
}
