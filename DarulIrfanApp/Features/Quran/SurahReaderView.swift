import SwiftUI

/// Ayah-by-ayah reader for one surah. Shows the mushaf Arabic, tinting the
/// word the reciter is sounding, the Akram-ut-Tarajum translation, and an
/// expandable tafsir (Asrar-at-Tanzil / Akram-ut-Tafaseer) selected from a
/// segmented control.
struct SurahReaderView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    private let appState: AppState
    private let onRequestNextSurah: () -> Void
    private let initialFocusAyah: Int?
    /// Set when the reader was opened from an Akram-ut-Tarajum volume.
    private let tarajumReading: Binding<TarajumReading>?
    @State private var hasAppliedInitialFocus = false
    /// Needed to turn a linked bayan into something playable: the index stores
    /// only the media id, so the catalogue stays the one description of a
    /// lecture.
    private let mediaRepository: any MediaRepositoryProtocol
    private let audioPlayer: any AudioPlayerServicing
    private let dependencies: AppDependencies
    @State private var viewModel: SurahReaderViewModel
    @State private var player = QuranListenPlayer.shared
    @State private var speaker = TranslationSpeaker()
    @AppStorage("quranListenContent") private var listenContent: QuranListenContent = .arabic
    @AppStorage("quranListenScope") private var listenScope: QuranListenScope = .surah
    @State private var hasAutoAdvanced = false
    @State private var bayanError: String?
    @State private var startingBayan = false
    @State private var showsBayanList = false
    /// The ayah at the top of the screen; it is where the reader is.
    @State private var topAyah: Int?
    /// Set once the reader has scrolled into the surah, so reaching its end
    /// can open the next one; a surah that fits on the screen never fires.
    @State private var hasScrolledIntoSurah = false
    /// Set once the surah's end has been told to the person's goals, for
    /// each time the reader is shown (`PracticeAutoMarker.readingReachedEnd`).
    @State private var hasToldEnd = false
    /// Only the reader on screen follows the recitation. A reader further
    /// back in the stack, or one being left, must not scroll or push.
    @State private var isOnScreen = false
    /// Set just before a juz is handed on to the next surah's reader, so
    /// leaving this one does not stop the recitation.
    @State private var isHandingOnJuz = false
    @State private var showsGoToAyah = false
    @State private var goToAyahText = ""
    @State private var pendingScrollAyah: Int?
    /// The ayah the reader itself last scrolled to (the place it was opened
    /// at, Go to ayah, the ayah playing), until the person scrolls: that
    /// ayah at the top of the screen is not the person's own place until
    /// then, and is counted when the person's scroll begins with it still
    /// at the top (`ReaderJump`).
    @State private var jumpTarget: Int?

    init(
        surah: QuranSurah,
        focusAyah: Int?,
        dependencies: AppDependencies,
        appState: AppState,
        tarajumReading: Binding<TarajumReading>? = nil,
        onRequestNextSurah: @escaping () -> Void
    ) {
        self.appState = appState
        self.tarajumReading = tarajumReading
        self.onRequestNextSurah = onRequestNextSurah
        self.mediaRepository = dependencies.mediaRepository
        self.audioPlayer = dependencies.audioPlayer
        self.dependencies = dependencies
        self.initialFocusAyah = focusAyah
        // Apply the destination once the loaded reader has installed its targets.
        // An initial binding value can be cleared during the loading/layout transition.
        _topAyah = State(initialValue: nil)
        let langCode = SurahReaderViewModel.initialReadingLanguage(
            appLanguage: appState.settings.language.contentLanguageCode
        )
        _viewModel = State(initialValue: SurahReaderViewModel(
            surah: surah,
            repository: dependencies.quranRepository,
            devotionalMetrics: dependencies.devotionalMetrics,
            preferredLanguageCode: tarajumReading?.wrappedValue.language ?? langCode
        ))
    }

    var body: some View {
        content
            .diScreenBackground()
            .navigationTitle(appState.settings.language.contentLanguageCode == "ur" ? viewModel.surah.nameArabic : viewModel.surah.nameTransliterated)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // The surah's Arabic name in the mushaf's face, never the Urdu one.
                if appState.settings.language.contentLanguageCode == "ur" {
                    ToolbarItem(placement: .principal) {
                        Text.mushaf(verbatim: viewModel.surah.nameArabic, scale: 0.85)
                            .foregroundStyle(DIColor.textPrimary)
                            .accessibilityAddTraits(.isHeader)
                    }
                }
            }
            .toolbarBackground(DIColor.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(colorScheme, for: .navigationBar)
            .safeAreaInset(edge: .top, spacing: 0) {
                if viewModel.phase == .ready {
                    readerControls
                }
            }
            .alert("Go to ayah", isPresented: $showsGoToAyah) {
                TextField("Ayah number", text: $goToAyahText)
                    .keyboardType(.numberPad)
                Button("Go") { goToTypedAyah() }
                Button("Cancel", role: .cancel) { goToAyahText = "" }
            } message: {
                Text("1 to \(viewModel.surah.ayahCount)")
            }
            .sheet(isPresented: $showsBayanList) {
                NavigationStack {
                    BayanListSheet(links: viewModel.bayans) { play($0) }
                }
            }
            .task {
                // Notes are counted on each ayah card; read them once here
                // rather than during a card's render.
                MyDayStore.shared.loadIfNeeded()
                await viewModel.load()
                await NarrationCatalog.shared.load()
            }
            .task {
                #if DEBUG
                await recordReaderResponsivenessIfRequested()
                #endif
            }
            .onChange(of: viewModel.readingLanguage) { _, code in
                if let tarajumReading { tarajumReading.wrappedValue.language = code }
            }
            .onAppear {
                isOnScreen = true
                isHandingOnJuz = false
                hasToldEnd = false
            }
            .onDisappear {
                isOnScreen = false
                // The recitation stops with the reader that started it. Only a
                // juz being handed on to the next surah's reader carries on;
                // anything else would keep sounding with no control in reach.
                if !isHandingOnJuz { player.stop() }
                speaker.stop()
                let readerViewModel = viewModel
                Task { await readerViewModel.flushLastRead() }
            }
    }

    #if DEBUG
    /// Opt-in CI evidence: records main-actor scheduling gaps without Quran text,
    /// user notes, identifiers, or production telemetry.
    @MainActor private func recordReaderResponsivenessIfRequested() async {
        guard ProcessInfo.processInfo.arguments.contains("--uitesting-reader-diagnostics") else { return }
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("reader-audit-\(viewModel.surah.id)-\(initialFocusAyah ?? 0)-\(UUID().uuidString).jsonl")
        var output = Data()
        var previous = ProcessInfo.processInfo.systemUptime
        for _ in 0..<600 {
            guard !Task.isCancelled else { return }
            let now = ProcessInfo.processInfo.systemUptime
            let sample: [String: Any] = [
                "timestamp": Date().timeIntervalSince1970,
                "mainActorGapSeconds": now - previous,
                "loadedAyahs": viewModel.ayahs.count,
                "requestedAyah": initialFocusAyah ?? 0,
                "topAyah": topAyah ?? 0,
                "visible": isOnScreen,
                "ready": viewModel.phase == .ready,
            ]
            if let line = try? JSONSerialization.data(withJSONObject: sample, options: [.sortedKeys]) {
                output.append(line); output.append(0x0a)
                try? output.write(to: url, options: .atomic)
            }
            previous = now
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
        }
    }
    #endif

    /// Persistent quick actions have their own surface so long surah titles stay readable.
    private var readerControls: some View {
        DICard(padding: DISpacing.xs) {
            HStack(spacing: DISpacing.sm) {
                if viewModel.availableReadingLanguages.count > 1 {
                    readingLanguageMenu
                        .frame(maxWidth: .infinity)
                }
                if !viewModel.bayans.isEmpty {
                    Button {
                        showsBayanList = true
                    } label: {
                        Image(systemName: "waveform.circle")
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(Text("Bayans on this surah"))
                }
                if viewModel.recitation != nil {
                    NavigationLink {
                        HifzView(surah: viewModel.surah, dependencies: dependencies)
                    } label: {
                        Image(systemName: "brain.head.profile")
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Memorise this surah")
                }
                readerOptionsMenu
                    .frame(maxWidth: .infinity)
            }
            .tint(DIColor.actionForeground)
        }
        .padding(.horizontal, DISpacing.md)
        .padding(.vertical, DISpacing.xs)
        .background {
            ZStack {
                DIColor.background
                DIPatternTexture(tint: DIColor.accent, opacity: 0.04)
            }
        }
    }

    // MARK: - Phases

    @ViewBuilder
    private var content: some View {
        switch viewModel.phase {
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .textUnavailable:
            textUnavailableView
        case .failed:
            VStack(spacing: DISpacing.md) {
                DIEmptyState(
                    systemImage: "book.closed",
                    titleKey: "This surah could not be opened",
                    messageKey: "Something went wrong while loading. Please go back and try again."
                )
                Button("Try Again") {
                    Task { await viewModel.load() }
                }
                .buttonStyle(DISecondaryButtonStyle())
                .padding(.horizontal, DISpacing.xl)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .ready:
            readerScroll
        }
    }

    private var textUnavailableView: some View {
        ScrollView {
            VStack(spacing: DISpacing.md) {
                DIEmptyState(
                    systemImage: "arrow.down.circle",
                    titleKey: "This surah's text is not on your device yet",
                    messageKey: "Updating or reinstalling the app restores the bundled Qur'an text."
                )
            }
            .padding(.vertical, DISpacing.xl)
        }
    }

    // MARK: - Reader

    private var readerScroll: some View {
        ScrollViewReader { proxy in
        ScrollView {
            // Ayahs have very different Arabic/translation heights. Lazy estimates
            // moved distant destinations after scrollTo (142 landed at 148).
            // Measure this chapter's cards before resolving an exact ayah anchor.
            VStack(spacing: DISpacing.md) {
                surahHeader
                if showsBismillahHeader {
                    bismillahHeader
                }
                if viewModel.recitation != nil || canPlayTranslation {
                    listenBar
                }
                if displayMode.showsTranslation {
                    contentModeSelector
                }
                if displayMode.showsTranslation
                    && viewModel.contentMode.isTafsir
                    && !viewModel.hasTafsirForMode {
                    // No verse-by-verse commentary in this language: the
                    // full printed volume comes first, then the other
                    // language if it has the per-verse text.
                    if !viewModel.fullVolumes.isEmpty {
                        tafsirVolumesCard(isPrimary: true)
                    }
                    if !viewModel.readingLanguagesWithTafsirForMode.isEmpty {
                        otherLanguageTafsirCard
                    } else if viewModel.fullVolumes.isEmpty {
                        tafsirMissingCard
                    }
                }
                ForEach(viewModel.ayahs, id: \.ayahNumber) { ayah in
                    AyahCardView(
                        ayah: ayah,
                        viewModel: viewModel,
                        dependencies: dependencies,
                        player: player,
                        speaker: speaker,
                        listen: { start(from: $0) },
                        fontScale: appState.settings.readerFontScale.rawValue,
                        displayMode: displayMode,
                        playBayan: { play($0) },
                        scrollToAyah: { pendingScrollAyah = $0 }
                    )
                    .id(ayah.ayahNumber)
                }
                if displayMode.showsTranslation
                    && viewModel.contentMode.isTafsir
                    && viewModel.hasTafsirForMode
                    && !viewModel.fullVolumes.isEmpty {
                    tafsirVolumesCard(isPrimary: false)
                }
                readerEndMarker
            }
            .scrollTargetLayout()
            .padding(.horizontal, DISpacing.md)
            .padding(.top, DISpacing.sm)
            .padding(.bottom, DISpacing.xl)
        }
        .background {
            GeometryReader { geometry in
                Color.clear.preference(key: ReaderVisibleFrames.self, value: ["viewport": geometry.frame(in: .global)])
            }
        }
        .onPreferenceChange(ReaderVisibleFrames.self) { frames in
            guard isOnScreen, scenePhase == .active, hasScrolledIntoSurah,
                  let viewport = frames["viewport"], let end = frames["end"],
                  ReaderVisibleFrames.endIsVisible(end, in: viewport) else { return }
            tellEndReached()
            guard appState.settings.quranAutoAdvanceSurah else { return }
            advanceToNextSurah()
        }
        .scrollPosition(id: $topAyah, anchor: .top)
        // The person's own scroll ends the reader's jump, and counts its
        // ayah if that is still at the top.
        .modifier(ReaderScrolledByHand { handMovedReader() })
        .alert("Bayan", isPresented: Binding(get: { bayanError != nil }, set: { if !$0 { bayanError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(bayanError ?? "")
        }
        .onChange(of: topAyah) { _, ayah in
            guard let ayah else { return }
            // The ayah the reader jumped to is not read, nor the surah
            // entered, until the person has scrolled.
            jumpTarget = ReaderJump.target(jumpTarget, afterTopChangedTo: ayah, scrollPhaseTells: ReaderJump.scrollPhaseTells)
            guard ReaderJump.counts(ayah, target: jumpTarget) else { return }
            if ayah > 1 { hasScrolledIntoSurah = true }
            viewModel.topAyahChanged(ayah)
        }
        .task {
            guard !hasAppliedInitialFocus else { return }
            let target: Int?
            if let current = player.current, current.surah == viewModel.surah.id, player.isPlaying {
                target = current.ayah
            } else {
                target = initialFocusAyah
            }
            // Let the ready-state ScrollView install its target layout before requesting a jump.
            await Task.yield()
            guard !Task.isCancelled else { return }
            hasAppliedInitialFocus = true
            if let target, target > 1 {
                jumpTarget = target
                proxy.scrollTo(target, anchor: .top)
            }
        }
        .onChange(of: pendingScrollAyah) { _, ayah in
            guard let ayah else { return }
            jumpTarget = ayah
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) {
                proxy.scrollTo(ayah, anchor: .top)
            }
            pendingScrollAyah = nil
        }
        // The reader follows what is playing: each ayah is brought into
        // view as it starts, and a juz turns to the next surah.
        .onChange(of: player.current) { _, _ in followPlayingAyah() }
        .onChange(of: player.isPlaying) { _, playing in
            if playing { followPlayingAyah() }
        }
        .onChange(of: isOnScreen) { _, visible in
            if visible { followPlayingAyah() }
        }
        .onChange(of: scenePhase) { _, phase in
            // Background audio can advance while SwiftUI is not laying out
            // the reader. Catch up even if the ayah has not changed again.
            if phase == .active { followPlayingAyah() }
        }
        }
    }

    /// The person moved the reader by hand: the reader's jump is over. Its
    /// ayah, if still at the top, is the person's own place from now, and
    /// is counted here, since the top has not changed (a long ayah read by
    /// scrolling through it, such as Ayat al-Kursi opened from its goal).
    private func handMovedReader() {
        guard let target = jumpTarget else { return }
        jumpTarget = nil
        guard let ayah = ReaderJump.ayahToCount(whenHandEnds: target, top: topAyah) else { return }
        if ayah > 1 { hasScrolledIntoSurah = true }
        viewModel.topAyahChanged(ayah)
    }

    /// Resume and returning to the reader may keep the same ayah identity.
    /// Follow those transitions too, rather than waiting for the next verse.
    private func followPlayingAyah() {
        guard isOnScreen, scenePhase == .active,
              let current = player.current, player.isPlaying else { return }
        if current.surah == viewModel.surah.id {
            // A scroll request is separate from the observed reading position.
            // Reissuing the same ayah after resume must still move the viewport.
            pendingScrollAyah = current.ayah
        } else if current.surah == viewModel.surah.id + 1,
                  player.scope == .juz, !isHandingOnJuz {
            isHandingOnJuz = true
            onRequestNextSurah()
        }
    }

    /// "Go to ayah": the number typed, on any keyboard (Urdu and Arabic
    /// digits are read as well).
    private func goToTypedAyah() {
        let digits = SearchNormalizer.normalize(goToAyahText).trimmingCharacters(in: .whitespaces)
        goToAyahText = ""
        guard let number = Int(digits), (1...viewModel.surah.ayahCount).contains(number) else { return }
        pendingScrollAyah = number
    }

    /// The end of the surah: the next one opens on its own when the reader
    /// has scrolled here with "Automatically open next surah" on, and can
    /// always be opened from here.
    @ViewBuilder
    private var readerEndMarker: some View {
        if viewModel.surah.id < 114 {
            Button {
                advanceToNextSurah()
            } label: {
                Label("Next surah", systemImage: "arrow.forward.circle")
                    .diInterfaceFont(.subheadline, weight: .semibold)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(DISecondaryButtonStyle())
            .padding(.vertical, DISpacing.md)
            .background {
                GeometryReader { geometry in
                    Color.clear.preference(key: ReaderVisibleFrames.self, value: ["end": geometry.frame(in: .global)])
                }
            }
        } else {
            Label("Quran reading complete", systemImage: "checkmark.seal.fill")
                .diInterfaceFont(.subheadline, weight: .semibold)
                .foregroundStyle(DIColor.actionForeground)
                .frame(maxWidth: .infinity)
                .padding(.vertical, DISpacing.md)
        }
    }

    private func advanceToNextSurah() {
        guard viewModel.surah.id < 114, !hasAutoAdvanced else { return }
        hasAutoAdvanced = true
        onRequestNextSurah()
    }

    /// The surah's end came onto the screen after the reader had scrolled
    /// into the surah: a goal of reciting a passage that closes it is ticked
    /// for the day. Told once each time the reader is shown.
    private func tellEndReached() {
        guard !hasToldEnd else { return }
        hasToldEnd = true
        PracticeAutoMarker.shared.readingReachedEnd(ofSurah: viewModel.surah.id, ayahCount: viewModel.surah.ayahCount)
    }

    private var surahHeader: some View {
        ReadGlassCard {
            VStack(spacing: DISpacing.sm) {
                Text(viewModel.surah.nameArabic)
                    .font(DIFont.quranArabic(scale: 1.15))
                    .foregroundStyle(DIColor.scripture)
                    .diGoldGlow(radius: 7, opacity: 0.28)
                Text(surahMeaning)
                    .font(viewModel.readingLanguage == "ur" ? DIFont.urduBody() : DIFont.subheading)
                    .foregroundStyle(DIColor.textPrimary)
                    .diWholeInk()
                HStack(spacing: DISpacing.sm) {
                    RevelationPlaceMark(place: viewModel.surah.revelationPlace)
                    Text("\(viewModel.surah.ayahCount) ayahs")
                        .diInterfaceFont(.caption)
                        .foregroundStyle(DIColor.textMuted)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .accessibilityElement(children: .combine)
    }

    /// The surah's meaning in the language being read, as the surah list
    /// shows it.
    private var surahMeaning: String {
        if viewModel.readingLanguage == "ur", let urdu = viewModel.surah.nameUrdu, !urdu.isEmpty { return urdu }
        return viewModel.surah.nameEnglish
    }

    /// Whether to print the Basmala above the first ayah.
    ///
    /// Every surah opens with it except **at-Tawbah (9)**, which alone has no
    /// Basmala. **Al-Fatihah (1)** is excluded for the opposite reason: there the
    /// Basmala is ayah 1 itself in the Kufan numbering this mushaf follows, so a
    /// header would print it twice. (An-Naml (27) also carries a Basmala inside
    /// ayah 30, within Sulayman's letter — that is part of the verse text and is
    /// unaffected by this header.)
    private var showsBismillahHeader: Bool {
        viewModel.surah.id != 1 && viewModel.surah.id != 9
    }

    /// The Basmala line. The text is not hardcoded: it is taken from the mushaf
    /// the app ships (Al-Fatihah 1:1), so it always matches the bundled
    /// orthography — IndoPak here — instead of drifting from it.
    @ViewBuilder
    private var bismillahHeader: some View {
        if let text = viewModel.bismillahText {
            ReadGlassCard {
                Text(verbatim: text)
                    .font(DIFont.quranArabic(scale: appState.settings.readerFontScale.rawValue))
                    .foregroundStyle(DIColor.scripture)
                    .diGoldGlow(radius: 6, opacity: 0.25)
                    .multilineTextAlignment(.center)
                    .environment(\.layoutDirection, .rightToLeft)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel(Text("Bismillah ir-Rahman ir-Raheem"))
            }
        }
    }


    // MARK: - Listen

    /// The translation on screen, when its narration exists (in the Asrar tab,
    /// Asrar's own: never Akram-ut-Tarajum's).
    private var narratedTranslationEdition: String? {
        viewModel.narratedTranslationEditionID(showsTranslation: displayMode.showsTranslation)
    }

    private var canPlayTranslation: Bool { narratedTranslationEdition != nil }

    /// What can be chosen here: the recitation needs the reciter's timings,
    /// the translation its narration.
    private var listenContents: [QuranListenContent] {
        QuranListenContent.allCases.filter { content in
            switch content {
            case .arabic: return viewModel.recitation != nil
            case .translation: return canPlayTranslation
            case .both: return viewModel.recitation != nil && canPlayTranslation
            }
        }
    }

    private var effectiveContent: QuranListenContent {
        listenContents.contains(listenContent) ? listenContent : (listenContents.first ?? .arabic)
    }

    /// Starts playback at an ayah in the chosen mode and range.
    private func start(from ayahNumber: Int) {
        speaker.stop()
        player.start(from: ListenAyah(surah: viewModel.surah.id, ayah: ayahNumber), content: effectiveContent,
                     scope: listenScope, translationEdition: narratedTranslationEdition)
    }

    /// Recitation, translation, or both ayah by ayah - over an ayah, ruku,
    /// surah or juz (para) - from the top, or from any ayah's play button.
    /// A deep emerald player with a gold play control, so it stands out from
    /// the text cards around it.
    /// The listen card's controls are drawn for the dark glass at night and
    /// the cream glass by day.
    private var listenOnDark: Bool { colorScheme == .dark }

    private var listenBar: some View {
        let isHere = player.isActive(inSurah: viewModel.surah.id)
        let isPlaying = player.isPlaying && isHere
        return VStack(alignment: .leading, spacing: DISpacing.md) {
            HStack(spacing: DISpacing.md) {
                Button {
                    if isPlaying {
                        player.pause()
                    } else if isHere {
                        speaker.stop()
                        player.resume()
                    } else {
                        start(from: 1)
                    }
                } label: {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(DIColor.primaryDeep)
                        .frame(width: 56, height: 56)
                        .background(Circle().fill(DIGradient.goldSheen))
                        .overlay(Circle().stroke(DIColor.onPrimary.opacity(0.6), lineWidth: 1))
                        .diGoldGlow(radius: isPlaying ? 14 : 8, opacity: isPlaying ? 0.6 : 0.4)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isPlaying ? Text("Pause") : Text("Play"))
                .accessibilityIdentifier("quran-listen-toggle")
                VStack(alignment: .leading, spacing: 2) {
                    Text("Listen")
                        .diInterfaceFont(.headline)
                        .foregroundStyle(DIColor.textPrimary)
                    Text(listenSubtitle)
                        .diInterfaceFont(.caption)
                        .foregroundStyle(DIColor.textMuted)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if isHere {
                    if isPlaying {
                        Image(systemName: "waveform")
                            .diInterfaceFont(.title3)
                            .foregroundStyle(ReadPalette.goldLine)
                            .symbolEffect(.variableColor.iterative, isActive: !reduceMotion)
                    }
                    Button {
                        player.stop()
                    } label: {
                        Image(systemName: "stop.fill")
                            .diInterfaceFont(.footnote, weight: .bold)
                            .foregroundStyle(DIColor.textPrimary)
                            .frame(width: 48, height: 48)
                            .background(Circle().fill(DIColor.textPrimary.opacity(0.10)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Stop"))
                }
            }
            if listenContents.count > 1 {
                DISegmentedControl(
                    items: listenContents,
                    title: { content in
                        switch content {
                        case .arabic: return "Recitation"
                        case .translation: return "Translation"
                        case .both: return "Both"
                        }
                    },
                    icon: { content in
                        switch content {
                        case .arabic: return "music.mic"
                        case .translation: return "text.bubble"
                        case .both: return "square.stack.3d.up"
                        }
                    },
                    selection: Binding(get: { effectiveContent }, set: { listenContent = $0 }),
                    onDark: listenOnDark
                )
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Play to the end of")
                    .diInterfaceFont(.caption, weight: .semibold)
                    .foregroundStyle(DIColor.textMuted)
                DISegmentedControl(
                    items: QuranListenScope.allCases,
                    title: { scope in
                        switch scope {
                        case .ayah: return "Ayah"
                        case .ruku: return "Ruku"
                        case .surah: return "Surah"
                        case .juz: return "Juz (Para)"
                        }
                    },
                    selection: $listenScope,
                    onDark: listenOnDark
                )
            }
        }
        .padding(DISpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        // The glass of the Hadith and Books cards (owner, 11 December 2026).
        .readGlassList(cornerRadius: DIRadius.lg)
        .onChange(of: listenContent) { if isHere { player.stop() } }
        .onChange(of: listenScope) { if isHere { player.stop() } }
        // Another tab, language or display shows another translation: a
        // narration of the one before must not go on under it. The recitation
        // alone plays on.
        .onChange(of: narratedTranslationEdition) { before, _ in
            if before != nil && isHere && player.content != .arabic { player.stop() }
        }
    }

    /// What is heard: the recitation, the translation, or both. The reciter
    /// is not named to readers.
    private var listenSubtitle: String {
        switch effectiveContent {
        case .arabic: return String(localized: "Recitation")
        case .translation:
            // What plays is named: in the Asrar tab, Asrar's own translation (NarratedTranslation).
            let asrar = narratedTranslationEdition?.hasPrefix("asrar-at-tanzil-") == true
            let title = asrar ? QuranContentMode.asrarTanzil.title : viewModel.translationEdition?.title
            return String(localized: String.LocalizationValue(title ?? "Translation"))
        case .both: return String(localized: "Recitation, then translation, ayah by ayah")
        }
    }

    /// The three works as tiles: the translation, and the two commentaries
    /// shown under it. The chosen one is lit in emerald with a gold edge.
    private var contentModeSelector: some View {
        HStack(spacing: DISpacing.sm) {
            ForEach(QuranContentMode.allCases) { mode in
                contentModeTile(mode)
            }
        }
    }

    private func contentModeTile(_ mode: QuranContentMode) -> some View {
        let selected = viewModel.contentMode == mode
        let shape = RoundedRectangle(cornerRadius: DIRadius.md, style: .continuous)
        return Button {
            DIHaptics.soft()
            withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) { viewModel.contentMode = mode }
        } label: {
            VStack(spacing: 6) {
                Image(systemName: Self.symbol(for: mode))
                    .diInterfaceFont(.title3, weight: .semibold)
                    .foregroundStyle(selected ? DIColor.goldGlow : DIColor.actionForeground)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(selected ? Color.white.opacity(0.14) : DIColor.primary.opacity(0.10)))
                Text(LocalizedStringKey(mode.shortTitle))
                    .diInterfaceFont(.footnote, weight: .bold, wholeInkEvenWhenShrinking: true)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(selected ? DIColor.onPrimary : DIColor.textPrimary)
                Text(mode.isTafsir ? LocalizedStringKey("Tafsir") : LocalizedStringKey("Translation"))
                    .diInterfaceFont(.caption2, weight: .medium)
                    .foregroundStyle(selected ? DIColor.onPrimary.opacity(0.8) : DIColor.textMuted)
            }
            .frame(maxWidth: .infinity, minHeight: 112)
            .padding(.vertical, DISpacing.sm)
            .padding(.horizontal, 6)
            .background(shape.fill(selected ? AnyShapeStyle(DIGradient.emerald) : AnyShapeStyle(DIColor.surface)))
            .overlay(shape.stroke(selected ? AnyShapeStyle(DIGradient.goldSheen) : AnyShapeStyle(DIColor.primary.opacity(0.25)),
                                  lineWidth: selected ? 1.5 : 1))
            .shadow(color: selected ? DIColor.primaryDeep.opacity(0.35) : .clear, radius: 10, x: 0, y: 5)
            .scaleEffect(selected ? 1 : 0.97)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private static func symbol(for mode: QuranContentMode) -> String {
        switch mode {
        case .tarajum: return "character.book.closed"
        case .asrarTanzil: return "sparkles"
        case .akramTafaseer: return "books.vertical"
        }
    }

    /// Resolves the linked lecture in the media catalogue and hands it to the
    /// shared player, so it keeps playing with the mini player and Lock Screen
    /// controls the rest of the app already uses. The recitation and any
    /// narration stop first: one recording at a time.
    private func play(_ link: AyahBayanLink) {
        guard !startingBayan else { return }
        startingBayan = true
        let repository = mediaRepository
        let bayanPlayer = audioPlayer
        Task {
            defer { startingBayan = false }
            do {
                guard let item = try await repository.item(id: link.mediaID) else {
                    bayanError = String(localized: "This bayan is not in the offline catalogue yet.")
                    return
                }
                let assets = try await dependencies.downloadsRepository.allAssets()
                try Task.checkCancellation()
                guard let playable = MediaPlayback.playableItem(for: item,
                    asset: assets.first { $0.mediaItemID == item.id }, downloadManager: dependencies.downloadManager) else {
                    bayanError = String(localized: "This bayan has no playable audio source.")
                    return
                }
                // Do not interrupt recitation until the requested recording resolves.
                player.stop()
                speaker.stop()
                bayanError = nil
                bayanPlayer.play(playable, queue: [])
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                bayanError = String(localized: "Could not complete action")
            }
        }
    }

    /// Shown when this commentary exists for the surah, but not in the language
    /// being read. It offers the switch rather than substituting the other
    /// language, which would hand an Urdu reader English prose or the reverse.
    private var otherLanguageTafsirCard: some View {
        DICard {
            VStack(alignment: .leading, spacing: DISpacing.sm) {
                if viewModel.fullVolumes.isEmpty {
                    Text("\(viewModel.contentMode.localizedTitle) is not in this language")
                        .diInterfaceFont(.headline)
                    Text("This commentary is not in the language you are reading. It is available in:")
                        .diInterfaceFont(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Verse by verse, this commentary is available in:")
                        .diInterfaceFont(.subheadline)
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: DISpacing.sm) {
                    ForEach(viewModel.readingLanguagesWithTafsirForMode, id: \.self) { code in
                        Button(Self.readingLanguageName(code)) {
                            DIHaptics.light()
                            let readerViewModel = viewModel
                            Task { await readerViewModel.setReadingLanguage(code) }
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
        }
    }

    /// The whole printed commentary on this surah, opened at the page where
    /// the surah begins. Primary when there is no verse-by-verse text in the
    /// language being read (Asrar-at-Tanzil in Urdu); otherwise offered at the
    /// end for anyone who wants to keep reading the book itself.
    private func tafsirVolumesCard(isPrimary: Bool) -> some View {
        DICard {
            VStack(alignment: .leading, spacing: DISpacing.sm) {
                Text(isPrimary ? "Read the full commentary" : "Continue in the full volume")
                    .diInterfaceFont(.headline)
                Text(isPrimary
                     ? "Verse-by-verse commentary is not available for this surah in this language. The complete printed text is available below, opened where this surah begins."
                     : "The complete printed commentary, opened where this surah begins.")
                    .diInterfaceFont(.subheadline)
                    .foregroundStyle(.secondary)
                ForEach(viewModel.fullVolumes) { volume in
                    volumeLink(volume, title: volumeTitle(volume))
                }
            }
        }
    }

    private func volumeLink(_ volume: TafsirVolume, title: String) -> some View {
        NavigationLink {
            TafsirVolumeDestination(
                volume: volume,
                dependencies: dependencies,
                fontScale: appState.settings.readerFontScale.rawValue,
                appState: appState
            )
        } label: {
            Label {
                Text(title)
                    .diInterfaceFont(.subheadline, weight: .medium)
                    .multilineTextAlignment(.leading)
            } icon: {
                Image(systemName: "text.book.closed")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.bordered)
    }

    private func volumeTitle(_ volume: TafsirVolume) -> String {
        volumeTitle(volume, workTitle: viewModel.contentMode.localizedTitle)
    }

    private func volumeTitle(_ volume: TafsirVolume, workTitle: String) -> String {
        let prefix = "tafaseer-parah-"
        if volume.bookID.hasPrefix(prefix) {
            let name = volume.bookID.dropFirst(prefix.count)
            if let parah = Int(name) {
                return String(localized: "\(workTitle), Parah \(parah), from page \(volume.page)")
            }
            // Parah 30 is printed in two volumes; the second is
            // "tafaseer-parah-30-part-2".
            let parts = name.components(separatedBy: "-part-")
            if parts.count == 2, let parah = Int(parts[0]), parts[1] == "2" {
                return String(localized: "\(workTitle), Parah \(parah) (part 2), from page \(volume.page)")
            }
        }
        return String(localized: "\(workTitle): Surah \(viewModel.surah.nameTransliterated)")
    }

    /// This work has nothing for the surah in the app, in either language.
    /// Says so plainly - nothing is on its way by itself - and points to the
    /// Silsila's other tafsir, which the app does have.
    private var tafsirMissingCard: some View {
        let otherWork: QuranContentMode = viewModel.contentMode == .akramTafaseer ? .asrarTanzil : .akramTafaseer
        let otherVolumes = viewModel.fullVolumes(for: otherWork)
        let otherHasVerses = viewModel.hasTafsir(for: otherWork)
        return DICard {
            VStack(alignment: .leading, spacing: DISpacing.sm) {
                Text("Tafsir availability")
                    .diInterfaceFont(.headline, design: .serif)
                    .foregroundStyle(DIColor.textPrimary)
                Text("This commentary is not in the app for this surah.")
                    .diInterfaceFont(.subheadline)
                    .foregroundStyle(DIColor.textMuted)
                if otherHasVerses || !otherVolumes.isEmpty {
                    Text("The Silsila's other tafsir is available:")
                        .diInterfaceFont(.subheadline)
                        .foregroundStyle(DIColor.textMuted)
                    if otherHasVerses {
                        Button {
                            DIHaptics.light()
                            viewModel.contentMode = otherWork
                        } label: {
                            Text("Read \(otherWork.localizedTitle)")
                                .diInterfaceFont(.subheadline, weight: .medium)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.bordered)
                    }
                    ForEach(otherVolumes) { volume in
                        volumeLink(volume, title: volumeTitle(volume, workTitle: otherWork.localizedTitle))
                    }
                }
            }
        }
    }

    // MARK: - Toolbar

    /// Always-visible language switch. Shows the language being read and moves
    /// both the translation and the commentary when it changes, so the two never
    /// disagree about which language the reader asked for.
    private var readingLanguageMenu: some View {
        Menu {
            Picker("Reading language", selection: readingLanguageBinding) {
                ForEach(viewModel.availableReadingLanguages, id: \.self) { code in
                    Text(Self.readingLanguageName(code)).tag(code)
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "character.book.closed")
                Text(Self.readingLanguageShortName(viewModel.readingLanguage))
                    .diInterfaceFont(.footnote, weight: .semibold)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Reading language")
        .accessibilityValue(Self.readingLanguageName(viewModel.readingLanguage))
    }

    private var readingLanguageBinding: Binding<String> {
        Binding(
            get: { viewModel.readingLanguage },
            set: { code in
                DIHaptics.light()
                let readerViewModel = viewModel
                Task { await readerViewModel.setReadingLanguage(code) }
            }
        )
    }

    /// Each language in its own script, which is how a reader recognises it.
    static func readingLanguageName(_ code: String) -> String {
        switch code {
        case "en": "English"
        case "ur": "اردو"
        case "ar": "العربية"
        default: code.uppercased()
        }
    }

    static func readingLanguageShortName(_ code: String) -> String {
        switch code {
        case "en": "EN"
        case "ur": "اردو"
        case "ar": "ع"
        default: code.uppercased()
        }
    }

    private var readerOptionsMenu: some View {
        Menu {
            Button {
                showsGoToAyah = true
            } label: {
                Label("Go to ayah", systemImage: "arrow.down.to.line")
            }
            Picker("Text Size", selection: fontScaleBinding) {
                ForEach(ReaderFontScale.allCases) { scale in
                    Text(LocalizedStringKey(scale.readerDisplayName)).tag(scale)
                }
            }
            Picker("Reading display", selection: displayModeBinding) {
                ForEach(QuranReaderDisplayMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            Toggle("Automatically open next surah", isOn: autoAdvanceBinding)
            if displayMode.showsTranslation,
               viewModel.availableTranslationEditions.count > 1 {
                Picker("Translation", selection: editionBinding) {
                    ForEach(viewModel.availableTranslationEditions) { edition in
                        Text(edition.title).tag(edition.id)
                    }
                }
            }
        } label: {
            Image(systemName: "textformat.size")
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Reader options")
    }

    private var fontScaleBinding: Binding<ReaderFontScale> {
        Binding(
            get: { appState.settings.readerFontScale },
            set: { newValue in
                Task { await appState.updateSettings { $0.readerFontScale = newValue } }
            }
        )
    }

    private var editionBinding: Binding<String> {
        Binding(
            get: { viewModel.translationEdition?.id ?? "" },
            set: { newID in Task { await viewModel.selectEdition(newID) } }
        )
    }

    /// What each ayah shows: the reader's setting, except that a volume of
    /// the translation shows it until another display is chosen here.
    private var displayMode: QuranReaderDisplayMode {
        let chosen = appState.settings.quranReaderDisplayMode
        guard let tarajumReading, tarajumReading.wrappedValue.showsTranslation,
              !chosen.showsTranslation else { return chosen }
        return .arabicAndTranslation
    }

    private var displayModeBinding: Binding<QuranReaderDisplayMode> {
        Binding(
            get: { displayMode },
            set: { newValue in
                Task { @MainActor in
                    // In one turn with the setting: dropped before it, the
                    // translation could leave every ayah for a frame and the
                    // reader's place move with it.
                    if let tarajumReading { tarajumReading.wrappedValue.showsTranslation = false }
                    await appState.updateSettings { $0.quranReaderDisplayMode = newValue }
                }
            }
        )
    }

    private var autoAdvanceBinding: Binding<Bool> {
        Binding(
            get: { appState.settings.quranAutoAdvanceSurah },
            set: { newValue in
                Task { await appState.updateSettings { $0.quranAutoAdvanceSurah = newValue } }
            }
        )
    }
}

// MARK: - Tafsir volume

/// Opens a tafsir volume's text at a page. The library row gives the title;
/// if the library has not imported it, a minimal item still opens the pages,
/// which is all the text reader needs. A volume with no stored pages opens
/// as its printed pages; one with neither says it could not be opened.
struct TafsirVolumeDestination: View {
    let volume: TafsirVolume
    let dependencies: AppDependencies
    /// The reader's text size, carried into the book text.
    var fontScale: Double = 1
    /// Lets a reference in the book's text open over the page.
    var appState: AppState? = nil
    @State private var item: ContentItem?
    @State private var cannotOpen = false
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        Group {
            if let item {
                BookTextReaderView(item: item, dependencies: dependencies, startPage: volume.page, fontScale: fontScale, appState: appState)
                    .id(volume.id)
            } else if failed {
                VStack(spacing: DISpacing.sm) {
                    Text("The action could not be completed. Check your connection and try again.")
                        .diInterfaceFont(.callout)
                        .foregroundStyle(DIColor.textPrimary)
                    Button("Retry") { attempt += 1 }
                        .buttonStyle(DICompactButtonStyle())
                }.padding(DISpacing.md)
            } else if cannotOpen {
                DIEmptyState(systemImage: "text.book.closed", titleKey: "This work could not be opened")
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .diScreenBackground()
        .task(id: "\(volume.id)|\(attempt)") { await load() }
    }

    @MainActor
    private func load() async {
        item = nil
        cannotOpen = false
        failed = false
        do {
            let pageCount = try await dependencies.contentRepository.bookPageCount(bookID: volume.bookID)
            try Task.checkCancellation()
            let stored = try? await dependencies.contentRepository.item(id: volume.bookID)
            try Task.checkCancellation()
            let hasPrintedPages = stored.map { BookReadingHistory.hasPDF($0) } ?? false
            guard pageCount > 0 || hasPrintedPages else {
                cannotOpen = true
                return
            }
            item = stored ?? ContentItem(
                id: volume.bookID,
                sourceUrl: "",
                type: .book,
                title: String(localized: "Book"),
                titleUrdu: nil,
                language: volume.language,
                author: nil,
                category: .quranTafsir,
                bodyHtml: nil,
                bodyPlainText: nil,
                excerpt: nil,
                publishedAt: nil,
                updatedAt: nil,
                mediaUrls: [],
                downloadUrls: [],
                checksum: nil,
                rightsStatus: .permissionConfirmed
            )
        } catch is CancellationError {
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}

// MARK: - Ayah card

private struct AyahCardView: View {
    let ayah: QuranAyah
    let viewModel: SurahReaderViewModel
    let dependencies: AppDependencies
    let player: QuranListenPlayer
    let speaker: TranslationSpeaker
    let listen: (Int) -> Void
    let fontScale: Double
    let displayMode: QuranReaderDisplayMode
    let playBayan: (AyahBayanLink) -> Void
    let scrollToAyah: (Int) -> Void

    @ScaledMetric(relativeTo: .body) private var bodyBaseSize: CGFloat = 17
    @State private var tafsirExpanded = true
    @State private var isWritingNote = false
    @State private var showsTafsir = false
    /// The sheikh whose note was tapped where no bayan of his is linked yet.
    @State private var bayanNotYet: BayanSheikh?

    private var isSounding: Bool {
        player.isSounding(surah: ayah.surahNumber, ayah: ayah.ayahNumber)
    }


    var body: some View {
        DICard(
            background: DIColor.primary.opacity(0.055),
            borderColor: DIColor.primary.opacity(0.45),
            borderWidth: 1.5
        ) {
            VStack(alignment: .leading, spacing: DISpacing.md) {
                header
                if displayMode.showsArabic {
                    arabicText
                }
                if displayMode.showsTranslation,
                   let translation = viewModel.translation(for: ayah.ayahNumber) {
                    if displayMode.showsArabic { Divider() }
                    translationView(translation)
                } else if displayMode.showsTranslation, viewModel.isAsrarTranslationWithheld(ayah.ayahNumber) {
                    if displayMode.showsArabic { Divider() }
                    Text("Asrar-at-Tanzil's translation of this ayah is not included.")
                        .diInterfaceFont(.footnote)
                        .italic()
                        .foregroundStyle(DIColor.textMuted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if displayMode.showsTranslation,
                   viewModel.contentMode.isTafsir,
                   let entry = viewModel.tafsirEntry(startingAt: ayah.ayahNumber) {
                    Divider()
                    tafsirDisclosure(entry)
                } else if displayMode.showsTranslation,
                          viewModel.contentMode.isTafsir,
                          let covering = viewModel.tafsirEntry(covering: ayah.ayahNumber) {
                    // Explained with the passage it belongs to: say where.
                    Divider()
                    Button {
                        scrollToAyah(covering.ayahStart)
                    } label: {
                        Label("Commentary with ayat \(covering.ayahStart)–\(covering.ayahEnd)", systemImage: "arrow.up.doc")
                            .diInterfaceFont(.footnote, weight: .semibold)
                            .foregroundStyle(DIColor.actionForeground)
                    }
                    .buttonStyle(.plain)
                }
                Divider()
                shellsRow
            }
        }
        // Keep an ayah's text and actions together without merging or hiding controls.
        // A flat eager surah otherwise makes accessibility sort thousands of siblings.
        .accessibilityElement(children: .contain)
        // Pictures only: `--uitesting-tafsir-ayah N` opens ayah N's tafsir sheet.
        .onAppear {
            let arguments = ProcessInfo.processInfo.arguments
            if let at = arguments.firstIndex(of: "--uitesting-tafsir-ayah"), at + 1 < arguments.count,
               Int(arguments[at + 1]) == ayah.ayahNumber {
                showsTafsir = true
            }
        }
        .sheet(isPresented: $showsTafsir) {
            NavigationStack {
                AyahTafsirSheet(ayah: ayah, viewModel: viewModel, dependencies: dependencies, fontScale: fontScale)
            }
        }
        .alert(Text(LocalizedStringKey(bayanNotYet?.tafsirTitle ?? "Bayan")),
               isPresented: Binding(get: { bayanNotYet != nil }, set: { if !$0 { bayanNotYet = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("A bayan on this ayah is not in the app yet.")
        }
        .overlay(alignment: .leading) {
            if isSounding {
                RoundedRectangle(cornerRadius: 2)
                    .fill(DIColor.accent)
                    .frame(width: 3)
                    .padding(.vertical, 6)
            }
        }
    }

    // MARK: Header (per-ayah toolbar)

    private var header: some View {
        VStack(alignment: .leading, spacing: DISpacing.sm) {
            HStack(spacing: DISpacing.sm) {
                ayahNumberBadge
                if let para = QuranDivisions.juzStarting(surah: ayah.surahNumber, ayah: ayah.ayahNumber) {
                    DIPillBadge(text: String(localized: "Parah \(para)"), color: DIColor.accent, foreground: DIColor.textPrimary)
                }
            }
            AyahToolbarLayout { toolbarActions }
            .font(.system(size: 22))
            .buttonStyle(AyahToolbarButtonStyle())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var toolbarActions: some View {
        playButton
        // Either tafsir, in either language, for this ayah alone.
        Button {
            showsTafsir = true
        } label: {
            Label("Tafsir", systemImage: "text.book.closed")
                .diInterfaceFont(.caption, weight: .semibold)
                .padding(.horizontal, DISpacing.sm)
                .foregroundStyle(DIColor.actionForeground)
        }
        .accessibilityLabel(Text("Tafsir of Ayah \(ayah.ayahNumber)"))
        Button {
            Task { await viewModel.toggleBookmark(ayahNumber: ayah.ayahNumber) }
        } label: {
            Image(systemName: viewModel.isBookmarked(ayah.ayahNumber) ? "bookmark.fill" : "bookmark")
                .foregroundStyle(DIColor.actionForeground)
        }
        .buttonStyle(AyahToolbarButtonStyle(isSelected: viewModel.isBookmarked(ayah.ayahNumber)))
        .accessibilityAddTraits(viewModel.isBookmarked(ayah.ayahNumber) ? .isSelected : [])
        .accessibilityLabel(
            viewModel.isBookmarked(ayah.ayahNumber)
                ? Text("Remove bookmark from Ayah \(ayah.ayahNumber)")
                : Text("Bookmark Ayah \(ayah.ayahNumber)")
        )

        ShareLink(item: viewModel.shareReference(for: ayah.ayahNumber)) {
            Image(systemName: "square.and.arrow.up")
                .foregroundStyle(DIColor.textMuted)
        }
        .accessibilityLabel(Text("Share reference to Ayah \(ayah.ayahNumber)"))
    }

    @ViewBuilder
    private var playButton: some View {
        if viewModel.recitation != nil
            || viewModel.narratedTranslationEditionID(showsTranslation: displayMode.showsTranslation) != nil {
            Button {
                if isSounding {
                    player.pause()
                } else {
                    listen(ayah.ayahNumber)
                }
            } label: {
                Image(systemName: isSounding ? "pause.circle.fill" : "play.circle")
                    .foregroundStyle(isSounding ? DIColor.accent : DIColor.actionForeground)
            }
            .accessibilityLabel(isSounding ? Text("Pause") : Text("Play Ayah \(ayah.ayahNumber)"))
            .accessibilityIdentifier("quran-ayah-play-\(ayah.ayahNumber)")
        }
    }

    private var ayahNumberBadge: some View {
        Text("\(ayah.ayahNumber)")
            .font(.caption.weight(.bold).monospacedDigit())
            .foregroundStyle(DIColor.primaryDeep)
            .frame(minWidth: 30, minHeight: 30)
            .background(
                Circle()
                    .fill(DIGradient.goldSheen)
                    .overlay(Circle().stroke(DIColor.accent.opacity(0.6), lineWidth: 1))
            )
            .diGoldGlow(radius: 4, opacity: 0.25)
            .accessibilityLabel(Text("Ayah \(ayah.ayahNumber)"))
    }

    // MARK: Arabic (word-by-word highlight)

    private var arabicText: some View {
        Text.ayah(arabicAttributedText, scale: fontScale * 1.15)
            .lineSpacing(CGFloat(18 * fontScale))
            .foregroundStyle(DIColor.scripture)
            .diGoldGlow(radius: 5, opacity: 0.18)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.layoutDirection, .rightToLeft)
    }

    /// Always the mushaf text (quran_ayahs.json), never the reciter's word
    /// list: that follows the recitation, repeats and all. The timings only
    /// choose which word of the mushaf to tint while it sounds; an ayah whose
    /// timings do not spell the mushaf is shown untinted.
    private var arabicAttributedText: AttributedString {
        let text = ayah.textArabic
        guard isSounding, player.part == .arabic, let position = player.currentWordPosition,
              let pieces = viewModel.wordMap(forAyah: ayah.ayahNumber)?.pieces(of: text, position: position) else {
            return AttributedString(text)
        }
        var word = AttributedString(pieces.word)
        word.backgroundColor = DIColor.accent.opacity(0.30)
        word.foregroundColor = DIColor.scripture
        var result = AttributedString(pieces.before)
        result += word
        result += AttributedString(pieces.after)
        return result
    }

    // MARK: Translation

    private func translationView(_ translation: QuranTranslation) -> some View {
        // No per-ayah edition caption — the work is already named in the
        // content-mode selector above, so repeating it under every ayah is noise.
        VStack(alignment: .leading, spacing: DISpacing.xs) {
            bodyText(
                translation.text,
                languageCode: viewModel.edition(id: translation.editionID)?.language
            )
        }
    }

    // MARK: Tafsir (expandable, expanded by default)

    private func tafsirDisclosure(_ entry: QuranTafsir) -> some View {
        let edition = viewModel.edition(id: entry.editionID)
        return DisclosureGroup(isExpanded: $tafsirExpanded) {
            VStack(alignment: .leading, spacing: DISpacing.xs) {
                if edition?.language == "ur" && !entry.text.isEmpty {
                    // Urdu tafsir quotes the Qur'an inside its prose; set
                    // the quotations apart as the book pages do. Laid out
                    // once by the view model, not on every redraw.
                    FormattedBookPage(page: viewModel.formattedTafsir(entry), scale: fontScale, place: .quranReader)
                } else if !entry.text.isEmpty {
                    bodyText(entry.text, languageCode: edition?.language)
                }
            }
            .padding(.top, DISpacing.xs)
        } label: {
            Text(LocalizedStringKey(edition?.title ?? "Tafsir"))
                .diInterfaceFont(.footnote, weight: .semibold)
                .foregroundStyle(DIColor.actionForeground)
        }
        .tint(DIColor.actionForeground)
    }

    // MARK: Listen and note

    private var shellsRow: some View {
        VStack(alignment: .leading, spacing: DISpacing.xs) {
            HStack(spacing: DISpacing.sm) {
                if let passage = narratedTafsirPassage {
                    Button {
                        player.stop()
                        speaker.toggle(edition: passage.editionID, kind: "tafsir", surah: passage.surahNumber,
                                       ayah: passage.ayahStart, end: passage.ayahEnd, lastAyah: viewModel.surah.ayahCount)
                    } label: {
                        shellChip(
                            isReadingTafsir ? "Stop" : "Listen to tafsir",
                            isReadingTafsir ? "stop.fill" : "text.bubble",
                            enabled: true
                        )
                    }
                    .accessibilityLabel(
                        isReadingTafsir
                            ? Text("Stop the tafsir narration")
                            : Text("Listen to the tafsir of Ayah \(ayah.ayahNumber)")
                    )
                }
                // A private note on this ayah, kept in My Day on this phone;
                // at the far side of the row.
                Spacer(minLength: 0)
                Button {
                    isWritingNote = true
                } label: {
                    shellChip(noteCount > 0 ? String(localized: "Notes (\(noteCount))") : String(localized: "Note"), "square.and.pencil", enabled: true)
                }
                .accessibilityLabel(Text("Write a note on Ayah \(ayah.ayahNumber)"))
            }
            .buttonStyle(AyahToolbarButtonStyle())
            // The sheikhs' bayans on this ayah, one note each. Not in
            // Arabic-only reading, which is the mushaf alone.
            if displayMode.showsTranslation {
                ForEach(bayanGroups) { group in
                    bayanNote(group)
                }
            }
        }
        .sheet(isPresented: $isWritingNote) {
            NavigationStack {
                NoteEditorView(note: nil, reference: noteReference)
            }
        }
    }

    private var noteReference: NoteReference {
        NoteReference(
            kind: .ayah,
            itemID: "\(ayah.surahNumber):\(ayah.ayahNumber)",
            label: "\(viewModel.surah.nameTransliterated) \(ayah.surahNumber):\(ayah.ayahNumber)"
        )
    }

    private var noteCount: Int {
        MyDayStore.shared.notes(about: noteReference).count
    }

    /// The tafsir passage beginning at this ayah, when it has a narration.
    private var narratedTafsirPassage: QuranTafsir? {
        guard let passage = viewModel.tafsirEntry(startingAt: ayah.ayahNumber),
              NarrationCatalog.shared.has(edition: passage.editionID, kind: "tafsir", surah: passage.surahNumber,
                                          start: passage.ayahStart, end: passage.ayahEnd)
        else { return nil }
        return passage
    }

    private var isReadingTafsir: Bool {
        speaker.currentKind == "tafsir" && speaker.isSounding(surah: ayah.surahNumber, ayah: ayah.ayahNumber)
    }

    /// The notes beside an ayah with bayans: Hazrat Ameer Akram Awan (RA)'s
    /// where his cover it, and Hazrat Ameer Abdul Qadeer Awan (MZA)'s below it
    /// always (owner, 29 October 2026), playing his where one covers the ayah.
    private var bayanGroups: [BayanGroup] {
        let links = AyahBayanLinkProvider.shared.links(surah: ayah.surahNumber, ayah: ayah.ayahNumber)
        guard !links.isEmpty else { return [] }
        return BayanSheikh.allCases.compactMap { sheikh in
            let own = links.filter { $0.sheikh == sheikh }
            return own.isEmpty && sheikh != .abdulQadeerAwan ? nil : BayanGroup(sheikh: sheikh, links: own)
        }
    }

    /// One bayan plays at a tap; several open a short list to choose from;
    /// none yet says so.
    @ViewBuilder
    private func bayanNote(_ group: BayanGroup) -> some View {
        if group.links.isEmpty {
            Button {
                bayanNotYet = group.sheikh
            } label: {
                bayanNoteLabel(group)
            }
            .buttonStyle(.plain)
        } else if group.links.count == 1, let link = group.links.first {
            Button {
                DIHaptics.light()
                playBayan(link)
            } label: {
                bayanNoteLabel(group)
            }
            .buttonStyle(.plain)
        } else {
            Menu {
                ForEach(group.links) { link in
                    Button {
                        playBayan(link)
                    } label: {
                        Text(verbatim: "\(link.title) · \(link.reference)")
                    }
                }
            } label: {
                bayanNoteLabel(group)
            }
        }
    }

    private func bayanNoteLabel(_ group: BayanGroup) -> some View {
        let available = !group.links.isEmpty
        return HStack(spacing: 6) {
            Image(systemName: "note.text")
                .diInterfaceFont(.caption, weight: .semibold)
                .foregroundStyle(available ? DIColor.accent : DIColor.textMuted)
            Text(LocalizedStringKey(group.sheikh.tafsirTitle))
                .diInterfaceFont(.caption, weight: .semibold, wholeInkEvenWhenShrinking: true)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            if group.links.count > 1 {
                Text(verbatim: "\(group.links.count)")
                    .diInterfaceFont(.caption2, weight: .bold)
                    .padding(.horizontal, 5)
                    .background(Capsule().fill(DIColor.accent.opacity(0.3)))
            }
            if available {
                Image(systemName: "play.fill")
                    .diInterfaceFont(.caption2)
                    .foregroundStyle(DIColor.accent)
            }
        }
        .foregroundStyle(available ? DIColor.textPrimary : DIColor.textMuted)
        .padding(.horizontal, DISpacing.sm)
        .padding(.vertical, 6)
        .background(Capsule().fill(available ? DIColor.accent.opacity(0.14) : DIColor.sandstone.opacity(0.45)))
        .overlay(Capsule().stroke(available ? DIColor.accent.opacity(0.55) : DIColor.textMuted.opacity(0.25), lineWidth: 1))
    }

    private func shellChip(_ label: String, _ icon: String, enabled: Bool) -> some View {
        Label(LocalizedStringKey(label), systemImage: icon)
            .diInterfaceFont(.caption, weight: .semibold)
            .padding(.vertical, 8)
            .foregroundStyle(enabled ? DIColor.actionForeground : DIColor.textMuted)
    }

    // MARK: Language-aware body text

    /// Direction comes from the text's own language, never from the app's
    /// layout. Without the explicit left-to-right, English inherited the
    /// right-to-left environment whenever the app was in Urdu and read
    /// right-aligned like Urdu.
    @ViewBuilder
    private func bodyText(_ text: String, languageCode: String?) -> some View {
        if languageCode == "ur" || languageCode == "ar" {
            // The letters that open a surah ("حٰمٓ") in the mushaf's face, never the Urdu one.
            BookPageFormatter.mushafSignRuns(text).reduce(Text(verbatim: "")) { drawn, run in
                drawn + (run.isArabic ? Text.mushaf(verbatim: run.text, scale: 0.8 * fontScale) : Text(verbatim: run.text))
            }
                .font(DIFont.urduBody(scale: fontScale))
                .lineSpacing(CGFloat(8 * fontScale))
                .foregroundStyle(DIColor.textPrimary)
                .multilineTextAlignment(.leading)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .environment(\.layoutDirection, .rightToLeft)
                .diWholeInk()
        } else {
            Text(verbatim: text)
                .font(.system(size: bodyBaseSize * CGFloat(fontScale)))
                .lineSpacing(CGFloat(4 * fontScale))
                .foregroundStyle(DIColor.textPrimary)
                .multilineTextAlignment(.leading)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .environment(\.layoutDirection, .leftToRight)
        }
    }
}

// MARK: - Bayans

/// The bayans of one sheikh on an ayah.
private struct BayanGroup: Identifiable {
    let sheikh: BayanSheikh
    let links: [AyahBayanLink]
    var id: BayanSheikh { sheikh }
}

/// Every bayan on the surah, by sheikh, for a reader who would rather choose
/// one than follow the notes on the ayat. Opened from the reader's toolbar,
/// so the surah itself opens on its text.
private struct BayanListSheet: View {
    let links: [AyahBayanLink]
    let play: (AyahBayanLink) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            ForEach(BayanSheikh.allCases, id: \.self) { sheikh in
                let own = links.filter { $0.sheikh == sheikh }
                if !own.isEmpty {
                    Section {
                        ForEach(own) { link in
                            Button {
                                DIHaptics.light()
                                play(link)
                                dismiss()
                            } label: {
                                HStack(spacing: DISpacing.sm) {
                                    Image(systemName: "play.circle.fill")
                                        .foregroundStyle(DIColor.actionForeground)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(verbatim: link.title)
                                            .diInterfaceFont(.subheadline, weight: .medium)
                                            .foregroundStyle(DIColor.textPrimary)
                                            .multilineTextAlignment(.leading)
                                        Text(LocalizedStringKey("Ayat \(link.ayahStart)-\(link.ayahEnd)"))
                                            .diInterfaceFont(.caption)
                                            .foregroundStyle(DIColor.textMuted)
                                    }
                                }
                            }
                        }
                    } header: {
                        Text(LocalizedStringKey(sheikh.tafsirTitle))
                    }
                }
            }
        }
        .navigationTitle(Text("Bayans on this surah"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
    }
}

// MARK: - Font scale display names

private extension ReaderFontScale {
    var readerDisplayName: String {
        switch self {
        case .small: return "Small"
        case .standard: return "Standard"
        case .large: return "Large"
        case .extraLarge: return "Extra Large"
        }
    }
}

/// Keep a single control/accessibility tree per ayah, including at large text
/// sizes. ViewThatFits previously constructed both copies for every verse.
private struct AyahToolbarLayout: Layout {
    private func arrangement(proposal: ProposedViewSize, subviews: Subviews) -> AnyLayout {
        let width = subviews.reduce(CGFloat.zero) { $0 + $1.sizeThatFits(.unspecified).width }
            + CGFloat(max(0, subviews.count - 1)) * DISpacing.sm
        if width <= (proposal.width ?? .infinity) {
            return AnyLayout(HStackLayout(spacing: DISpacing.sm))
        }
        return AnyLayout(VStackLayout(alignment: .leading, spacing: DISpacing.sm))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let layout = arrangement(proposal: proposal, subviews: subviews)
        var layoutCache = layout.makeCache(subviews: subviews)
        return layout.sizeThatFits(proposal: proposal, subviews: subviews, cache: &layoutCache)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let resolved = ProposedViewSize(width: bounds.width, height: proposal.height)
        let layout = arrangement(proposal: resolved, subviews: subviews)
        var layoutCache = layout.makeCache(subviews: subviews)
        layout.placeSubviews(in: bounds, proposal: resolved, subviews: subviews, cache: &layoutCache)
    }
}

private struct AyahToolbarButtonStyle: ButtonStyle {
    var isSelected = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 10)
            .frame(minWidth: 48, minHeight: 48)
            .background(LinearGradient(colors: [DIColor.surface,
                isSelected ? DIColor.accent.opacity(0.28) : DIColor.sandstone],
                startPoint: .top, endPoint: .bottom), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(isSelected ? DIColor.accent : DIColor.border, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 14))
            .opacity(configuration.isPressed ? 0.78 : 1)
            .shadow(color: DIColor.primaryDeep.opacity(0.14), radius: configuration.isPressed ? 1 : 3, y: 2)
            .scaleEffect(!reduceMotion && configuration.isPressed ? 0.96 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
    }
}


/// Layout creation is not visibility: a measured VStack creates its end marker immediately.
struct ReaderVisibleFrames: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
    static func endIsVisible(_ end: CGRect, in viewport: CGRect) -> Bool {
        guard !end.isEmpty, !viewport.isEmpty else { return false }
        let overlap = viewport.intersection(end)
        return !overlap.isNull && overlap.height >= min(44, end.height)
    }
}

/// The reader's own jumps are not the person's reading. When the reader
/// scrolls by itself (to the ayah it was opened at, the one typed in Go to
/// ayah, the ayah playing), that ayah reaching the top of the screen neither
/// keeps the person's place nor enters the surah (so it ticks no goal and
/// opens no next surah) until the person has scrolled since. iOS 18 and
/// later say when a hand moves the reader (`onScrollPhaseChange`); iOS 17
/// hears a drag on the reader, and there the top moving off the jump's
/// ayah ends the jump as well. A hand that ends a jump whose ayah is still
/// at the top counts that ayah then (`ayahToCount(whenHandEnds:top:)`).
enum ReaderJump {
    /// Whether the ayah now at the top is the person's own place: any ayah
    /// but the one the reader jumped to while the person has not scrolled.
    static func counts(_ ayah: Int, target: Int?) -> Bool {
        ayah != target
    }

    /// The jump's ayah after the top of the screen changed to `ayah`: kept
    /// where the scroll phase tells a hand on the screen, and while the top
    /// is that ayah; forgotten once the top has moved off it otherwise.
    static func target(_ target: Int?, afterTopChangedTo ayah: Int, scrollPhaseTells: Bool) -> Int? {
        scrollPhaseTells || ayah == target ? target : nil
    }

    /// The ayah to count when the person's hand ends the reader's jump to
    /// `target`: the jump's own ayah if it is still at the top, which no
    /// change of the top would count (a long ayah read by scrolling through
    /// it); nothing when there was no jump, or the top is another ayah,
    /// which counted when it came there.
    static func ayahToCount(whenHandEnds target: Int?, top: Int?) -> Int? {
        guard let target, top == target else { return nil }
        return target
    }

    /// Whether a drag on the reader (iOS 17's sign of the hand) scrolls it:
    /// more up or down than across. A swipe across, such as back to the
    /// surah list, is not reading.
    static func dragScrolls(_ translation: CGSize) -> Bool {
        abs(translation.height) > abs(translation.width)
    }

    /// Whether this iOS's scroll phase tells when a hand moves a scroll view
    /// (iOS 18 and later): there the hand alone ends a jump. A drag heard on
    /// iOS 17 may miss a scroll, so the top moving off the jump's ayah ends
    /// it there too.
    static var scrollPhaseTells: Bool {
        if #available(iOS 18.0, *) { return true }
        return false
    }
}

/// Calls `action` when the person moves the reader by hand: iOS 18 and later
/// say so (`onScrollPhaseChange`, `.interacting`); on iOS 17 a drag up or
/// down the reader, heard beside its own scrolling, stands for it (a swipe
/// across, such as back to the list, is not reading). It may be called more
/// than once in one scroll.
private struct ReaderScrolledByHand: ViewModifier {
    let action: () -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollPhaseChange { _, phase in
                if phase == .interacting { action() }
            }
        } else {
            content.simultaneousGesture(
                DragGesture(minimumDistance: 10).onChanged { drag in
                    if ReaderJump.dragScrolls(drag.translation) { action() }
                }
            )
        }
    }
}
