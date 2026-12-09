import SwiftUI

/// The commentary on one ayah, opened from its card: either tafsir, in either
/// language, whatever the reader is showing under the ayat at the time.
///
/// Under it is the printed volume that holds the ayah, opened at the ayah's
/// own page (`TafsirAyahPage`); where a work has no verse-by-verse text for
/// this ayah in the chosen language (Asrar-at-Tanzil in Urdu is kept as
/// printed pages), that volume is the commentary. The last work and language
/// chosen are remembered, so a reader who studies one tafsir lands on it each
/// time; until one is chosen, the sheet opens in the language being read.
@MainActor
struct AyahTafsirSheet: View {
    let ayah: QuranAyah
    let viewModel: SurahReaderViewModel
    let dependencies: AppDependencies
    let fontScale: Double

    @Environment(\.dismiss) private var dismiss
    /// Empty until the reader chooses; then the choice is kept.
    @AppStorage("ayahTafsir.work") private var storedWork = ""
    @AppStorage("ayahTafsir.language") private var storedLanguage = ""
    @ScaledMetric(relativeTo: .body) private var bodyBaseSize: CGFloat = 17
    /// The volume that holds the ayah, opened at the ayah's page, by the id
    /// of the volume as listed (at the surah's start). Kept while the sheet
    /// is open, so going back to a work or language finds it at once.
    @State private var placed: [String: TafsirVolume] = [:]

    private static let works: [QuranContentMode] = [.akramTafaseer, .asrarTanzil]

    /// The language chosen here, or the one the reader is reading in.
    private var language: String {
        storedLanguage.isEmpty ? viewModel.readingLanguage : storedLanguage
    }

    /// The work chosen here; at first the one with verse-by-verse text in
    /// the reader's language (Akram-ut-Tafaseer is Urdu, Asrar-at-Tanzil's
    /// per-ayah commentary English).
    private var work: QuranContentMode {
        if let chosen = QuranContentMode(rawValue: storedWork), chosen.isTafsir { return chosen }
        return language == "en" ? .asrarTanzil : .akramTafaseer
    }

    private var workBinding: Binding<String> {
        Binding(get: { work.rawValue }, set: { storedWork = $0 })
    }

    private var languageBinding: Binding<String> {
        Binding(get: { language }, set: { storedLanguage = $0 })
    }

    private func entries(language: String) -> [QuranTafsir] {
        guard let prefix = work.tafsirEditionPrefix else { return [] }
        return viewModel.allTafsir(for: ayah.ayahNumber).filter {
            $0.editionID.hasPrefix(prefix) && viewModel.edition(id: $0.editionID)?.language == language
        }
    }

    private var volumes: [TafsirVolume] {
        guard let prefix = work.tafsirEditionPrefix else { return [] }
        return TafsirVolumeProvider.shared.volumes(surah: ayah.surahNumber, editionPrefix: prefix, language: language)
    }

    /// The one of `volumes` that holds this ayah.
    private var holdingVolume: TafsirVolume? {
        TafsirAyahPage.holdingVolume(volumes, surah: ayah.surahNumber, ayah: ayah.ayahNumber)
    }

    /// The volume buttons: the one volume that holds the ayah, at the ayah's
    /// page, or nil while that page is being found. Where no volume holds
    /// it, every volume of the surah, where the surah begins, as before.
    private var shownVolumes: [TafsirVolume]? {
        guard let holding = holdingVolume else { return volumes }
        return placed[holding.id].map { [$0] }
    }

    private var otherLanguage: String { language == "ur" ? "en" : "ur" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DISpacing.md) {
                DISegmentedControl(items: Self.works.map { $0.rawValue }, title: { value in
                    LocalizedStringKey(Self.works.first { $0.rawValue == value }?.shortTitle ?? value)
                }, selection: workBinding)
                .accessibilityLabel(Text("Tafsir"))
                DISegmentedControl(items: ["ur", "en"], title: { $0 == "ur" ? "اردو" : "English" }, selection: languageBinding)
                .accessibilityLabel(Text("Language"))

                Text.ayah(verbatim: ayah.textArabic, scale: 0.85 * fontScale)
                    .foregroundStyle(DIColor.scripture)
                    .multilineTextAlignment(.center)
                    .lineSpacing(6)
                    .frame(maxWidth: .infinity)
                    .padding(DISpacing.md)
                    .background(
                        RoundedRectangle(cornerRadius: DIRadius.md, style: .continuous)
                            .fill(DIColor.primary.opacity(0.07))
                    )
                    .environment(\.layoutDirection, .rightToLeft)

                let found = entries(language: language)
                if found.isEmpty {
                    emptyNote
                } else {
                    ForEach(found) { entry in entryView(entry) }
                }
                volumeLinks
            }
            .padding(DISpacing.md)
        }
        .diScreenBackground()
        .navigationTitle(Text("Tafsir of \(ayah.surahNumber):\(ayah.ayahNumber)"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .task(id: holdingVolume?.id) { await placeVolume() }
    }

    /// Finds the ayah's page in the volume that holds it. The first time,
    /// that reads the bundled verse links, so it runs off the main thread,
    /// as the book reader reads them.
    private func placeVolume() async {
        let all = volumes
        let surah = ayah.surahNumber
        let number = ayah.ayahNumber
        guard let holding = TafsirAyahPage.holdingVolume(all, surah: surah, ayah: number),
              placed[holding.id] == nil else { return }
        let next = TafsirVolumeProvider.shared.nextSurahStart(after: surah, bookID: holding.bookID)
        let found = await Task.detached(priority: .userInitiated) {
            TafsirAyahPage.place(
                surah: surah, ayah: number, volumes: all, volume: holding,
                nextSurahStart: next, links: BookLinkProvider.shared.links(bookID: holding.bookID)
            )
        }.value
        var opened = holding
        opened.page = found.page
        placed[holding.id] = opened
    }

    @ViewBuilder
    private func entryView(_ entry: QuranTafsir) -> some View {
        VStack(alignment: .leading, spacing: DISpacing.sm) {
            if entry.ayahStart != entry.ayahEnd {
                Text("Commentary on ayat \(entry.ayahStart)–\(entry.ayahEnd)")
                    .diInterfaceFont(.caption, weight: .semibold)
                    .foregroundStyle(DIColor.textMuted)
            }
            if language == "ur" {
                FormattedBookPage(page: viewModel.formattedTafsir(entry), scale: fontScale, place: .quranReader)
            } else {
                Text(verbatim: entry.text)
                    .font(.system(size: bodyBaseSize * fontScale))
                    .lineSpacing(CGFloat(4 * fontScale))
                    .foregroundStyle(DIColor.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .environment(\.layoutDirection, .leftToRight)
            }
        }
    }

    @ViewBuilder
    private var emptyNote: some View {
        let otherWork: QuranContentMode = work == .akramTafaseer ? .asrarTanzil : .akramTafaseer
        DICard(background: DIColor.sandstone) {
            VStack(alignment: .leading, spacing: DISpacing.sm) {
                Group {
                    if volumes.isEmpty {
                        Text("This tafsir has no commentary on this ayah in this language.")
                    } else {
                        Text("This tafsir has no verse-by-verse commentary on this ayah in this language. The printed volume is below, opened at this ayah.")
                    }
                }
                .diInterfaceFont(.subheadline)
                .foregroundStyle(DIColor.textPrimary)
                if !entries(language: otherLanguage).isEmpty {
                    Button {
                        storedLanguage = otherLanguage
                    } label: {
                        Label(otherLanguage == "ur" ? "Read it in Urdu" : "Read it in English", systemImage: "character.bubble")
                    }
                    .buttonStyle(.bordered)
                }
                if hasEntries(of: otherWork) || !TafsirVolumeProvider.shared.volumes(
                    surah: ayah.surahNumber, editionPrefix: otherWork.tafsirEditionPrefix ?? "", language: language
                ).isEmpty {
                    Button {
                        storedWork = otherWork.rawValue
                    } label: {
                        Label {
                            Text("Read \(otherWork.localizedTitle)")
                        } icon: {
                            Image(systemName: "text.book.closed")
                        }
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    /// Whether another work has commentary on this ayah in this language.
    private func hasEntries(of other: QuranContentMode) -> Bool {
        guard let prefix = other.tafsirEditionPrefix else { return false }
        return viewModel.allTafsir(for: ayah.ayahNumber).contains {
            $0.editionID.hasPrefix(prefix) && viewModel.edition(id: $0.editionID)?.language == language
        }
    }

    @ViewBuilder
    private var volumeLinks: some View {
        if !volumes.isEmpty {
            VStack(alignment: .leading, spacing: DISpacing.sm) {
                Text("The full printed volume")
                    .diInterfaceFont(.footnote, weight: .semibold)
                    .foregroundStyle(DIColor.textMuted)
                if let shown = shownVolumes {
                    ForEach(shown) { volume in
                        NavigationLink {
                            TafsirVolumeDestination(volume: volume, dependencies: dependencies, fontScale: fontScale)
                        } label: {
                            Label {
                                Text("Open at page \(volume.page)")
                            } icon: {
                                Image(systemName: "text.book.closed")
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.bordered)
                    }
                } else {
                    // The ayah's page is still being found.
                    ProgressView()
                        .tint(DIColor.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}
