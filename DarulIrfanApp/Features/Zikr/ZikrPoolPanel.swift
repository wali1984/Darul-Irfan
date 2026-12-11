import SwiftUI

/// The head of the Zikr tab (owner, 2026-12-05): the day's ayah, hadith and
/// saying on Zikr from the pool the Markaz keeps, on the panel where Qur'an
/// 13:28 stood. The page's ayah is Qur'an 7:205 (owner, 2026-12-08), which
/// is the Qur'an face whenever the pool gives this reader no ayah. In Phase 1
/// the panel is that ayah and its translation alone, with no labels over it
/// (`ZikrPoolPanelModel` finds no other face); the full app has all three.
@MainActor
struct ZikrHeadPanel: View {
    let shown: ZikrPoolPanelModel.Shown
    /// The face asked for; the panel shows it when it has an item.
    @Binding var face: ZikrPoolFace
    /// Opens the narration in its collection's reader.
    let openHadith: (ZikrPoolHadith) -> Void
    /// Plays a video in the app's own player: its id, and a title.
    let playVideo: (String, String) -> Void

    /// The seal is on the panel only while the day's items are found; with
    /// the ayah shown it has left (the emblem is in the Our Sheikh card).
    static func showsSeal(for shown: ZikrPoolPanelModel.Shown) -> Bool {
        if case .finding = shown { return true }
        return false
    }

    var body: some View {
        switch shown {
        case .finding:
            // Only for the moment the day's items take to find.
            ZikrPanelSurface(showsSeal: Self.showsSeal(for: shown)) {
                Color.clear.frame(height: 96)
            }
            .accessibilityHidden(true)
        case .faces(let faces):
            ZikrPoolPanel(faces: faces, face: $face, openHadith: openHadith, playVideo: playVideo)
        }
    }
}

/// The day's items of pool `zikr` on the head panel: up to three faces,
/// Qur'an, Hadith and Aqwal-e-Sheikh, each named on a small label under the
/// seal with the one showing marked. A tap on a label, or a swipe across the
/// panel, changes the face. With one kind only there are no labels.
@MainActor
struct ZikrPoolPanel: View {
    let faces: ZikrPoolFaces
    @Binding var face: ZikrPoolFace
    let openHadith: (ZikrPoolHadith) -> Void
    let playVideo: (String, String) -> Void

    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let kinds = faces.kinds
        let showing = faces.shown(asked: face)
        return ZikrPanelSurface(showsSeal: false) {
            if kinds.count > 1, let showing {
                ZikrPoolFaceLabels(kinds: kinds, showing: showing) { kind in show(kind) }
            }
            // One over the other while they change, so the panel does not
            // grow to hold both.
            ZStack(alignment: .top) {
                if let showing {
                    content(of: showing)
                        .id(showing)
                        .transition(reduceMotion ? .identity : .opacity)
                }
            }
        }
        // Beside the page's own scrolling, never in its place.
        .simultaneousGesture(swipe(from: showing))
    }

    @ViewBuilder
    private func content(of showing: ZikrPoolFace) -> some View {
        switch showing {
        case .quran:
            if let ayah = faces.ayah {
                ZikrPoolAyahFace(ayah: ayah)
            }
        case .hadith:
            if let hadith = faces.hadith {
                ZikrPoolHadithFace(hadith: hadith) { openHadith(hadith) }
            }
        case .saying:
            if let saying = faces.saying {
                ZikrPoolSayingFace(saying: saying, playVideo: playVideo)
            }
        }
    }

    private func show(_ next: ZikrPoolFace) {
        guard next != face else { return }
        DIHaptics.soft()
        if reduceMotion {
            face = next
        } else {
            withAnimation(.easeOut(duration: 0.3)) { face = next }
        }
    }

    private func swipe(from showing: ZikrPoolFace?) -> some Gesture {
        DragGesture(minimumDistance: 30)
            .onEnded { value in
                guard let showing,
                      let step = ZikrPoolRules.swipeStep(value.translation, rightToLeft: layoutDirection == .rightToLeft),
                      let next = faces.face(from: showing, by: step) else { return }
                show(next)
            }
    }
}

// MARK: - Labels

/// The faces' names under the seal. The one showing is gold.
@MainActor
private struct ZikrPoolFaceLabels: View {
    let kinds: [ZikrPoolFace]
    let showing: ZikrPoolFace
    let choose: (ZikrPoolFace) -> Void

    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 6) {
            ForEach(kinds) { kind in
                label(kind)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func label(_ kind: ZikrPoolFace) -> some View {
        let selected = kind == showing
        let quiet = colorScheme == .dark ? DIColor.accent : Color(hex: 0x7A5A14)
        return Button {
            choose(kind)
        } label: {
            Text(LocalizedStringKey(kind.titleKey))
                .diInterfaceFont(.caption, weight: .heavy)
                .tracking(DIBrand.readsUrdu(locale) ? 0 : 0.6)
                .lineLimit(1)
                .foregroundStyle(selected ? Color(hex: 0x064B34) : quiet)
                .padding(.horizontal, 12)
                .frame(minHeight: 30)
                .background {
                    if selected {
                        Capsule().fill(
                            LinearGradient(
                                colors: [Color(hex: 0xFFE9A8), Color(hex: 0xE0B75F)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    } else {
                        Capsule().stroke(quiet.opacity(0.45), lineWidth: 1)
                    }
                }
                // The label is small; the place to tap is not.
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Qur'an

/// The day's ayah: the Arabic as 13:28 stands on this panel (a little smaller
/// when it is long), Akram-ut-Tarajum under it, and the reference. A tap opens
/// the Qur'an reader at the ayah.
///
/// The Arabic is never cut inside an ayah: a run too long for the panel shows
/// its first ayah, and "Open in the Quran" shows the rest. A translation
/// beyond about ten lines is cut, and "Read more" shows the whole in place.
@MainActor
private struct ZikrPoolAyahFace: View {
    let ayah: ZikrPoolAyah

    @State private var showsWhole = false
    @State private var isCut = false

    var body: some View {
        let count = ZikrPoolRules.ayatShown(of: ayah.arabic)
        let arabic = ZikrPoolRules.arabic(of: ayah, first: count)
        let scale = ZikrPoolRules.arabicScale(letters: ZikrPoolRules.letters(in: arabic))
        VStack(spacing: 10) {
            Button {
                open()
            } label: {
                VStack(spacing: 10) {
                    ZikrPanelArabic(text: Text.ayah(verbatim: arabic, scale: scale))
                        .fixedSize(horizontal: false, vertical: true)
                    ZikrPoolMeasuredText(lines: ZikrPoolRules.cutLines, showsWhole: showsWhole, isCut: $isCut) {
                        ZikrPanelTranslation(
                            text: ZikrPoolRules.translation(of: ayah, first: count), urdu: ayah.isUrdu
                        )
                    }
                    .diAppear(delay: 0.3)
                    ZikrPanelReference(text: ZikrPoolRules.isolatingNumbers(ayah.reference))
                        .diAppear(delay: 0.7)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(DIPressableStyle())
            .accessibilityElement(children: .combine)
            .accessibilityHint(Text("Open in the Quran"))
            if isCut || showsWhole {
                ZikrPoolMoreButton(showsWhole: $showsWhole)
            }
            if count < ayah.arabic.count {
                Button {
                    open()
                } label: {
                    TodayPill(titleKey: "Open in the Quran", systemImage: "book.closed", kind: .emerald)
                }
                .buttonStyle(DIPressableStyle())
            }
        }
    }

    /// The Qur'an reader, at the first ayah of the run.
    private func open() {
        DIHaptics.soft()
        DeepLinkRouter.shared.open(.quranAyah(surah: ayah.surah, ayah: ayah.from))
    }
}

// MARK: - Hadith

/// The day's narration with the fields Today's Hadith of the Day shows: its
/// text in the reading language, cut at about ten lines, three lines of its
/// Arabic, its collection and number, and Read in full. A tap opens it in the
/// Hadith reader.
@MainActor
private struct ZikrPoolHadithFace: View {
    let hadith: ZikrPoolHadith
    let open: () -> Void

    var body: some View {
        Button {
            DIHaptics.soft()
            open()
        } label: {
            VStack(spacing: 10) {
                ZikrPoolWords(text: hadith.translation, urdu: hadith.isUrdu)
                    .lineLimit(ZikrPoolRules.cutLines)
                    .padding(.top, 6)
                if let arabic = hadith.arabic {
                    Text.mushaf(verbatim: arabic, scale: 0.7)
                        .foregroundStyle(DIColor.scripture)
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                        .frame(maxWidth: 300)
                        .environment(\.layoutDirection, .rightToLeft)
                }
                ZikrPanelReference(text: hadith.reference, keepsCase: true)
                    .multilineTextAlignment(.center)
                TodayPill(titleKey: "Read in full", kind: .emerald)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(DIPressableStyle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Aqwal-e-Sheikh

/// The day's saying as Today's Aqwal-e-Sheikh card sets one: the opening
/// mark, the words in the reading language, and whose they are and where
/// from. Words beyond about ten lines are cut, and "Read more" shows the
/// whole in place. When the Markaz gave a link, the attribution opens it.
@MainActor
private struct ZikrPoolSayingFace: View {
    let saying: ZikrPoolSaying
    let playVideo: (String, String) -> Void

    @State private var showsWhole = false
    @State private var isCut = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 10) {
            Text(verbatim: "\u{201C}")
                .font(.system(size: 64, weight: .regular, design: .serif))
                .foregroundStyle(DIColor.accent)
                .diGoldGlow(radius: 10, opacity: 0.6)
                .frame(height: 36, alignment: .top)
                .accessibilityHidden(true)
            ZikrPoolMeasuredText(lines: ZikrPoolRules.cutLines, showsWhole: showsWhole, isCut: $isCut) {
                ZikrPoolWords(text: saying.words, urdu: saying.isUrdu, saying: true)
            }
            if isCut || showsWhole {
                ZikrPoolMoreButton(showsWhole: $showsWhole)
            }
            source
                .diAppear(delay: 0.3)
        }
    }

    /// Whose words they are; with a link, the way to where they are from.
    @ViewBuilder
    private var source: some View {
        if let link = saying.link {
            Button {
                DIHaptics.soft()
                open(link)
            } label: {
                HStack(spacing: 6) {
                    if let attribution = saying.attribution {
                        attributionText(attribution)
                    } else {
                        Text("Open")
                            .diInterfaceFont(.footnote, weight: .semibold)
                    }
                    Image(systemName: "arrow.up.forward")
                        .diInterfaceFont(.caption2, weight: .bold)
                        .accessibilityHidden(true)
                }
                .foregroundStyle(DIColor.actionForeground)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(DIPressableStyle())
        } else if let attribution = saying.attribution {
            attributionText(attribution)
                .foregroundStyle(DIColor.textMuted)
        }
    }

    private func attributionText(_ attribution: String) -> some View {
        Text(verbatim: attribution)
            .diInterfaceFont(.footnote, weight: .semibold)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 300)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// A video plays in the app's own player. A link to a moment of one (it
    /// carries a start time, which that player does not take) and any other
    /// address open as the system opens one, so the saying is heard where it
    /// was said.
    private func open(_ link: URL) {
        let items = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let startsAtAMoment = items.contains { item in
            (item.name == "t" || item.name == "start") && !(item.value ?? "").isEmpty
        }
        if !startsAtAMoment, let videoID = VideoLink.id(from: link.absoluteString) {
            playVideo(videoID, String(localized: "Aqwal-e-Sheikh"))
        } else {
            openURL(link)
        }
    }
}

// MARK: - Pieces

/// A narration's text or a saying on the panel, centred: Urdu right to left
/// in the Urdu face; English in the interface's, or for a saying in the
/// serif italic Today's card gives one.
private struct ZikrPoolWords: View {
    let text: String
    let urdu: Bool
    var saying = false

    var body: some View {
        if urdu {
            Text(verbatim: text)
                .font(DIFont.urduBody(scale: saying ? 1.0 : 0.95))
                .diWholeInk()
                .foregroundStyle(DIColor.textPrimary)
                .multilineTextAlignment(.center)
                .lineSpacing(6)
                .environment(\.layoutDirection, .rightToLeft)
                .frame(maxWidth: 300)
                .fixedSize(horizontal: false, vertical: true)
        } else if saying {
            Text(verbatim: text)
                .font(.system(.title3, design: .serif))
                .italic()
                .foregroundStyle(DIColor.textPrimary)
                .multilineTextAlignment(.center)
                .environment(\.layoutDirection, .leftToRight)
                .frame(maxWidth: 300)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text(verbatim: text)
                .diInterfaceFont(.subheadline, weight: .medium)
                .foregroundStyle(DIColor.textPrimary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .environment(\.layoutDirection, .leftToRight)
                .frame(maxWidth: 300)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Words held to `lines` lines until `showsWhole`. `isCut` says whether the
/// lines hold less than the whole, so "Read more" is offered only then: the
/// same words are laid out whole behind them, unseen, and the two heights
/// compared. While the whole is shown `isCut` keeps what it said.
@MainActor
private struct ZikrPoolMeasuredText<Words: View>: View {
    let lines: Int
    let showsWhole: Bool
    @Binding var isCut: Bool
    @ViewBuilder var words: () -> Words

    @State private var shownHeight: CGFloat = 0
    @State private var wholeHeight: CGFloat = 0

    var body: some View {
        words()
            .lineLimit(showsWhole ? nil : lines)
            .background {
                GeometryReader { proxy in
                    Color.clear
                        .onAppear { noteShown(proxy.size.height) }
                        .onChange(of: proxy.size.height) { _, height in noteShown(height) }
                }
            }
            .background(alignment: .top) {
                words()
                    .lineLimit(nil)
                    .fixedSize(horizontal: false, vertical: true)
                    .hidden()
                    .accessibilityHidden(true)
                    .background {
                        GeometryReader { proxy in
                            Color.clear
                                .onAppear { noteWhole(proxy.size.height) }
                                .onChange(of: proxy.size.height) { _, height in noteWhole(height) }
                        }
                    }
            }
    }

    private func noteShown(_ height: CGFloat) {
        shownHeight = height
        compare(shown: height, whole: wholeHeight)
    }

    private func noteWhole(_ height: CGFloat) {
        wholeHeight = height
        compare(shown: shownHeight, whole: height)
    }

    /// Compares the two heights once both are known, and only while the
    /// lines are held: with the whole shown they are the same height.
    private func compare(shown: CGFloat, whole: CGFloat) {
        guard !showsWhole, shown > 0, whole > 0 else { return }
        let cut = whole > shown + 1
        if cut != isCut { isCut = cut }
    }
}

/// "Read more" under cut words, and "Show less" once the whole is shown.
@MainActor
private struct ZikrPoolMoreButton: View {
    @Binding var showsWhole: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(showsWhole ? "Show less" : "Read more") {
            if reduceMotion {
                showsWhole.toggle()
            } else {
                withAnimation { showsWhole.toggle() }
            }
        }
        .diInterfaceFont(.caption, weight: .semibold)
        .buttonStyle(DICompactButtonStyle())
        .tint(DIColor.actionForeground)
    }
}
