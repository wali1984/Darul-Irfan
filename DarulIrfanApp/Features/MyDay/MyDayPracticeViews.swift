import SwiftUI

// Self-accountability (owner, 8 December 2026: "its too complicated and must
// be integrated with other app features"; "Dont like the My Day layout"; and
// then: "All items in Self accountability to be similar to current your
// personal Daily Zikr card with an option to either open or redirect to
// corrent places", "I shouold be able to see the last 7 days and 30 days
// summary").
//
// Each practice is a card in the look of Your Daily Personal Zikr's: emerald,
// its glyph on the leading side, its name in gold and one line under it. On
// today the card opens the practice's place (`PracticePlace`): the Tasbih
// counter, the prayer tracker, the Qur'an, the Zikr page, Your Daily Personal
// Zikr. Its own round tick marks the day by hand, or takes the mark off. A
// card with no place, and every card of a day before today, marks with one
// tap anywhere on it. A practice the app saw done is marked like any other,
// and its line says where the mark came from. Over the cards, a choice of
// the day itself or the last 7 or 30 days, each practice counted
// (`PracticeSummaryView`). What the list means and what the app marks by
// itself is one tap away, behind the card's info button. The same cards, and
// the same counts, on Self-accountability's own page.

extension PracticeAutoMarks.Source {
    /// Under a practice the app marked: where the mark came from.
    var hintKey: LocalizedStringKey {
        switch self {
        case .personalZikr: return "From Your Daily Personal Zikr"
        case .onlineZikr: return "From the live Zikr"
        case .tilawat: return "From your reading of the Qur'an"
        case .congregation: return "From the prayer tracker"
        case .istighfar, .durood: return "From your Tasbih counter"
        }
    }
}

/// The glyph each practice wears on its card and in the list's notes.
enum PracticeGlyph {
    static func systemImage(for practice: AccountabilityPractice) -> String {
        guard practice.isBuiltIn else { return "star" }
        switch practice.id {
        case "online-zikr": return "dot.radiowaves.left.and.right"
        case "tilawat": return "book"
        case "tahajjud": return "moon.stars"
        case "congregation": return "sun.max"
        case "istighfar": return "hands.sparkles"
        case "durood": return "heart"
        case "personal-zikr": return "timer"
        default: return "checkmark.seal"
        }
    }
}

/// What a practice's card needs to open its place.
@MainActor
struct PracticePlaceContext {
    let dependencies: AppDependencies
    let appState: AppState
    /// My Day's own prayer marks, so that what is changed on the tracker's
    /// page shows on My Day's prayer card at once; nil elsewhere.
    var prayers: MyDayPrayerModel? = nil
}

/// What a practice's card says under its name.
private enum PracticeCaption {
    /// Where the app's own mark came from.
    case hint(PracticeAutoMarks.Source)
    case text(Text)
}

/// What the list marks by itself, said once: in a line, or with each
/// practice's measure. The small gold star is the one beside a practice the
/// app marked.
struct PracticeAutoMarksNote: View {
    /// With each practice's measure.
    var detailed = true

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: "sparkle")
                .font(.caption2.weight(.bold))
                .foregroundStyle(TodayPalette.goldText)
                .accessibilityHidden(true)
            Group {
                if detailed {
                    // The practices by their names of 9 December 2026.
                    Text("What you do in the app is marked by itself: 30 minutes of Your Daily Personal Zikr, 10 minutes in the Daily Online Zikr with Sheikh-ul-Mukarram, 5 minutes of reciting the Qur'an, all five Farz prayers marked, alone or in congregation, and your number reached on the Tasbih counter for Astaghfar and for Durood Sharif.")
                } else {
                    Text("What you do in the app is marked by itself.")
                }
            }
            .diInterfaceFont(.caption)
            .foregroundStyle(DIColor.textMuted)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - The cards

/// A day's practices as cards, one under another. On today a card opens its
/// practice's place; on a day before it a card marks with one tap. A day
/// past the 90 that can be changed is shown and not changed.
@MainActor
struct PracticeCardList: View {
    let store: MyDayStore
    let day: Date
    /// Today: the cards lead to where each practice is done.
    let isToday: Bool
    /// Whether the day's marks can be changed by hand (`MyDayReach`).
    let editable: Bool
    /// The cards rise one after another (the page's first showing only).
    var rises = true
    let context: PracticePlaceContext
    let onSaveFailed: () -> Void

    /// Istighfar's and Durood Sharif's counters: their number and today's
    /// count, for their cards.
    @State private var counters: [String: TasbihCounter] = [:]

    var body: some View {
        // Laid out at once, not lazily: there are only a few, and every
        // card is there for VoiceOver.
        VStack(spacing: 10) {
            ForEach(Array(store.practices.enumerated()), id: \.element.id) { index, practice in
                card(practice)
                    .myDayArrive(delay: 0.08 + 0.04 * Double(index), rises: rises)
            }
        }
        // Again when the page comes back from a counter.
        .onAppear { Task { await loadCounters() } }
    }

    private func card(_ practice: AccountabilityPractice) -> some View {
        let marked = store.isMarked(practice.id, on: day)
        let byApp = marked && store.isMarkedByApp(practice.id, on: day)
        let place = isToday && editable && practice.isBuiltIn ? PracticePlace.of(practice.id) : nil
        return PracticeCard(
            practice: practice,
            marked: marked,
            byApp: byApp,
            caption: caption(practice, byApp: byApp),
            place: place,
            editable: editable,
            context: context,
            onToggle: { toggle(practice) }
        )
    }

    private func caption(_ practice: AccountabilityPractice, byApp: Bool) -> PracticeCaption? {
        if byApp, practice.isBuiltIn, let source = PracticeAutoMarks.source(of: practice.id) {
            return .hint(source)
        }
        if isToday, let counter = counters[practice.id], let target = counter.target {
            if PracticeCounters.countsToday(counter, now: Date()) {
                return .text(Text("\(counter.count) of \(target) today"))
            }
            return .text(Text("Your number: \(target)"))
        }
        if let detail = practice.detail {
            return .text(Text(LocalizedStringKey(detail)))
        }
        return nil
    }

    private func toggle(_ practice: AccountabilityPractice) {
        guard editable else { return }
        let total = store.practices.count
        let wasComplete = total > 0 && store.markedCount(on: day) >= total
        guard store.toggleMark(practice.id, on: day) else {
            onSaveFailed()
            return
        }
        if !wasComplete && total > 0 && store.markedCount(on: day) >= total {
            DIHaptics.success()
        } else {
            DIHaptics.light()
        }
    }

    private func loadCounters() async {
        guard isToday else { return }
        counters = await PracticeCounters.kept(repository: context.dependencies.trackerRepository)
    }
}

/// One practice as a card in Your Daily Personal Zikr's look: emerald, the
/// practice's glyph on the leading side, its name in gold, one line under
/// it. With a place to open, the card opens it and its round tick, a button
/// of its own, marks the day; without one, the whole card marks. Marked, the
/// glyph and the tick turn gold, a gold edge goes round the card and it
/// springs once (it simply shows under Reduce Motion).
private struct PracticeCard: View {
    let practice: AccountabilityPractice
    let marked: Bool
    let byApp: Bool
    let caption: PracticeCaption?
    /// Where the card leads; nil: the card marks.
    let place: PracticePlace?
    let editable: Bool
    let context: PracticePlaceContext
    let onToggle: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Your Daily Personal Zikr card's gold and its two emeralds.
    private static let gold = Color(hex: 0xFFE3A0)
    private static let paleGold = Color(hex: 0xFFE9A8)
    private static let gradient = LinearGradient(
        colors: [Color(hex: 0x0B7250), Color(hex: 0x064B34)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
    /// The tick's place at the trailing edge, and the chevron's after it.
    private static let tickSide: CGFloat = 44
    private static let chevronSide: CGFloat = 12
    private static let trailingPad: CGFloat = 12
    private static let spacing: CGFloat = 10

    var body: some View {
        let bounce: [CGFloat] = reduceMotion ? [1] : [1, 1.03, 1]
        Group {
            if let place {
                ZStack(alignment: .trailing) {
                    opener(place)
                        .buttonStyle(DIPressableStyle())
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(title)
                        .accessibilityValue(stateText)
                        .accessibilityHint(Text("Opens where this practice is done."))
                        .accessibilityAddTraits(.isButton)
                        .accessibilityIdentifier("practice-open-" + practice.id)
                    tick
                        .padding(.trailing, Self.trailingPad + Self.chevronSide + Self.spacing)
                }
                .accessibilityElement(children: .contain)
            } else {
                Button(action: onToggle) {
                    face(opens: false)
                }
                .buttonStyle(DIPressableStyle())
                .disabled(!editable)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(title)
                .accessibilityValue(stateText)
                .accessibilityAddTraits(marked ? [.isButton, .isSelected] : .isButton)
                .accessibilityIdentifier("practice-" + (practice.isBuiltIn ? practice.id : "own"))
            }
        }
        .phaseAnimator(bounce, trigger: marked) { content, scale in
            content.scaleEffect(scale)
        } animation: { _ in
            .spring(response: 0.28, dampingFraction: 0.55)
        }
        // A day that cannot be changed is shown a little faded.
        .opacity(editable ? 1 : 0.55)
        .animation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.78), value: marked)
    }

    /// The card's own way to the practice's place.
    @ViewBuilder
    private func opener(_ place: PracticePlace) -> some View {
        switch place {
        case .tab(let route):
            Button {
                DIHaptics.soft()
                DeepLinkRouter.shared.open(route)
            } label: {
                face(opens: true)
            }
        case .personalZikr:
            NavigationLink {
                PersonalZikrView()
            } label: {
                face(opens: true)
            }
        case .prayerTracker:
            NavigationLink {
                if let prayers = context.prayers {
                    PrayerYearTrackerView(model: prayers)
                } else {
                    PrayerYearTrackerView(dependencies: context.dependencies, appState: context.appState)
                }
            } label: {
                face(opens: true)
            }
        case .counter:
            NavigationLink {
                PracticeCounterPage(practice: practice, dependencies: context.dependencies)
            } label: {
                face(opens: true)
            }
        }
    }

    /// The round tick of a card that opens a place: one tap marks the day,
    /// another takes the mark off.
    private var tick: some View {
        Button(action: onToggle) {
            MyDayGoldCheck(marked: marked, size: 28, onDark: true)
                .frame(width: Self.tickSide, height: Self.tickSide)
                .contentShape(Rectangle())
        }
        .buttonStyle(DIPressableStyle())
        .disabled(!editable)
        .accessibilityLabel(title)
        .accessibilityValue(stateText)
        .accessibilityHint(Text("Marks this practice, or takes its mark off."))
        .accessibilityAddTraits(marked ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("practice-" + practice.id)
    }

    /// Glyph, name and line, then the tick (drawn here when the whole card
    /// marks, room kept for the tick's own button when it opens a place)
    /// and the chevron.
    private func face(opens: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return HStack(spacing: Self.spacing) {
            PracticeGlyphOrb(systemImage: PracticeGlyph.systemImage(for: practice), marked: marked)
            VStack(alignment: .leading, spacing: 3) {
                // A built-in name is words, and so is a name the person typed
                // with Arabic-script letters: drawn whole in Urdu even while
                // it shrinks. A typed name of Latin letters, digits or a sign
                // alone is left to SwiftUI's drawing (WholeInkText.swift).
                title
                    .diInterfaceFont(.headline,
                                     wholeInkEvenWhenShrinking: practice.isBuiltIn
                                         || ScriptDirection.hasArabicLetters(practice.title))
                    .foregroundStyle(Self.gold)
                    .multilineTextAlignment(.leading)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    .minimumScaleFactor(0.85)
                    .fixedSize(horizontal: false, vertical: true)
                if let caption {
                    captionLine(caption)
                }
            }
            Spacer(minLength: 4)
            if opens {
                Color.clear
                    .frame(width: Self.tickSide, height: Self.tickSide)
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(Self.gold)
                    .frame(width: Self.chevronSide)
            } else {
                MyDayGoldCheck(marked: marked, size: 28, onDark: true)
                    .frame(width: Self.tickSide, height: Self.tickSide)
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, opens ? Self.trailingPad : 6)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 70, alignment: .leading)
        .background(Self.gradient, in: shape)
        .overlay(
            shape.strokeBorder(marked ? Self.gold.opacity(0.85) : Color.white.opacity(0.10), lineWidth: marked ? 1.5 : 1)
        )
        .shadow(
            color: marked ? DIColor.goldGlow.opacity(0.4) : Color(hex: 0x064B34).opacity(0.18),
            radius: marked ? 10 : 6,
            y: 4
        )
        .contentShape(shape)
    }

    @ViewBuilder
    private func captionLine(_ caption: PracticeCaption) -> some View {
        switch caption {
        case .hint(let source):
            HStack(spacing: 4) {
                Image(systemName: "sparkle")
                    .font(.caption2.weight(.bold))
                    .accessibilityHidden(true)
                Text(source.hintKey)
                    .diInterfaceFont(.caption, weight: .semibold, wholeInkEvenWhenShrinking: true)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(Self.paleGold)
            .transition(.opacity)
        case .text(let text):
            // Words, with any number inside them.
            text
                .diInterfaceFont(.caption, wholeInkEvenWhenShrinking: true)
                .foregroundStyle(Color.white.opacity(0.85))
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                .minimumScaleFactor(0.8)
        }
    }

    private var title: Text {
        practice.isBuiltIn ? Text(LocalizedStringKey(practice.title)) : Text(verbatim: practice.title)
    }

    private var stateText: Text {
        if byApp { return Text("Marked by the app") }
        return marked ? Text("Done") : Text("Not marked")
    }
}

/// A practice's glyph on its card: pale gold on a clear disc, or emerald on
/// gold once the practice is marked.
private struct PracticeGlyphOrb: View {
    let systemImage: String
    let marked: Bool
    var diameter: CGFloat = 40

    var body: some View {
        Image(systemName: systemImage)
            .diInterfaceFont(.subheadline, weight: .bold)
            .foregroundStyle(marked ? TodayGradients.onGold : Color(hex: 0xFFE3A0))
            .frame(width: diameter, height: diameter)
            .background(
                Circle().fill(marked ? AnyShapeStyle(TodayGradients.brightGold) : AnyShapeStyle(Color.white.opacity(0.10)))
            )
            .overlay(Circle().strokeBorder(Color(hex: 0xFFE3A0).opacity(marked ? 0.9 : 0.35), lineWidth: 1))
            .accessibilityHidden(true)
    }
}

/// A practice's mark: an empty ring, or a gold disc whose check springs in
/// with one ring of light spreading from it. Under Reduce Motion it simply
/// shows.
struct MyDayGoldCheck: View {
    let marked: Bool
    var size: CGFloat = 26
    /// On an emerald card: the empty ring is light.
    var onDark = false

    @State private var ripples = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if ripples > 0 && !reduceMotion {
                MyDayGoldRipple()
                    .id(ripples)
            }
            Circle()
                .fill(marked ? AnyShapeStyle(TodayGradients.brightGold) : AnyShapeStyle(Color.clear))
            Circle()
                .strokeBorder(
                    marked ? Color(hex: 0xFFF4CF).opacity(0.9) : (onDark ? Color.white.opacity(0.6) : TodayPalette.dotOff),
                    lineWidth: onDark ? 1.8 : 1.5
                )
            Image(systemName: "checkmark")
                .font(.system(size: size * 0.48, weight: .heavy))
                .foregroundStyle(TodayGradients.onGold)
                .scaleEffect(marked ? 1 : 0.2)
                .opacity(marked ? 1 : 0)
        }
        .frame(width: size, height: size)
        .shadow(color: marked ? DIColor.goldGlow.opacity(0.6) : Color.clear, radius: 5)
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.55), value: marked)
        .onChange(of: marked) { _, isMarked in
            if isMarked { ripples += 1 }
        }
        .accessibilityHidden(true)
    }
}

/// One gold ring spreading out and fading, once.
private struct MyDayGoldRipple: View {
    @State private var grown = false

    var body: some View {
        Circle()
            .stroke(Color(hex: 0xFFE9A8), lineWidth: 1.5)
            .scaleEffect(grown ? 2.2 : 1)
            .opacity(grown ? 0 : 0.9)
            .onAppear {
                withAnimation(.easeOut(duration: 0.7)) { grown = true }
            }
            .allowsHitTesting(false)
    }
}

// MARK: - The counter

/// Istighfar's or Durood Sharif's own Tasbih counter, opened from its card
/// (`PracticeCounters`): made the first time with the practice's name, its
/// number asked for then and kept for next time, begun afresh on a new day.
/// Reaching the number marks the practice for the day.
@MainActor
struct PracticeCounterPage: View {
    let practice: AccountabilityPractice
    let dependencies: AppDependencies

    @State private var counter: TasbihCounter?
    @State private var failed = false

    var body: some View {
        Group {
            if let counter {
                TasbihCounterView(
                    counter: counter,
                    trackerRepository: dependencies.trackerRepository,
                    devotionalMetrics: dependencies.devotionalMetrics,
                    asksForTarget: true
                )
            } else if failed {
                VStack(spacing: DISpacing.sm) {
                    Text("Unable to load counters")
                        .diInterfaceFont(.headline)
                        .foregroundStyle(DIColor.textPrimary)
                    Button("Retry") { Task { await load() } }
                        .buttonStyle(DISecondaryButtonStyle())
                }
                .padding(DISpacing.md)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .diScreenBackground()
                .navigationTitle(Text(LocalizedStringKey(practice.title)))
                .navigationBarTitleDisplayMode(.inline)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .diScreenBackground()
                    .navigationTitle(Text(LocalizedStringKey(practice.title)))
                    .navigationBarTitleDisplayMode(.inline)
            }
        }
        .task {
            if counter == nil { await load() }
        }
    }

    private func load() async {
        failed = false
        do {
            counter = try await PracticeCounters.counter(
                for: practice.id,
                repository: dependencies.trackerRepository
            )
        } catch {
            failed = true
        }
    }
}

// MARK: - On My Day

/// Self-accountability on My Day: the chosen day's practices as cards, or
/// the last 7 or 30 days counted; how many are marked on the day; and the
/// card's three buttons: what it means, the month, the person's own list.
@MainActor
struct MyDayPracticeCard: View {
    /// What the card shows under its head.
    enum Span: Hashable, CaseIterable {
        case day
        case week
        case month

        var days: Int {
            switch self {
            case .day: return 1
            case .week: return 7
            case .month: return 30
            }
        }

        var identifier: String {
            switch self {
            case .day: return "practice-span-day"
            case .week: return "practice-span-7"
            case .month: return "practice-span-30"
            }
        }
    }

    let store: MyDayStore
    let day: Date
    let isToday: Bool
    let editable: Bool
    var rises = true
    let zoom: Namespace.ID
    let context: PracticePlaceContext
    let onSaveFailed: () -> Void

    @State private var span: Span = .day
    @State private var isEditingList = false
    @State private var showsInfo = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let practices = store.practices
        let done = store.markedCount(on: day)
        let complete = !practices.isEmpty && done >= practices.count
        VStack(alignment: .leading, spacing: 14) {
            MyDayCardHeader(
                titleKey: "Self-accountability",
                systemImage: "checkmark.seal",
                gold: complete,
                subtitle: practices.isEmpty ? nil : Text("\(done) of \(practices.count)"),
                value: done,
                subtitleIdentifier: "my-day-practice-count",
                info: MyDayCardInfo(identifier: "my-day-practice-info", open: { showsInfo = true })
            ) {
                NavigationLink {
                    SelfAccountabilityView(dependencies: context.dependencies, appState: context.appState, startDay: day)
                        .myDayZoomDestination("self-accountability", in: zoom)
                } label: {
                    MyDayRoundFace(systemImage: "calendar")
                }
                .buttonStyle(DIPressableStyle())
                .accessibilityLabel(Text("The whole month"))
                .accessibilityIdentifier("my-day-self-accountability")
                MyDayRoundButton(systemImage: "slider.horizontal.3", label: "Edit list", identifier: "my-day-edit-list") {
                    isEditingList = true
                }
            }
            if practices.isEmpty {
                Text("Your list is empty. Tap Edit list to add a practice.")
                    .diInterfaceFont(.subheadline)
                    .foregroundStyle(DIColor.textMuted)
            } else {
                DISegmentedControl(
                    items: Span.allCases,
                    title: { spanKey($0) },
                    selection: $span,
                    label: { item in
                        // A day before today is named by its date.
                        item == .day && !isToday ? Text(day, format: .dateTime.day().month(.abbreviated)) : nil
                    },
                    identifier: { $0.identifier }
                )
                .accessibilityLabel(Text("Show"))
                // A new identity for each choice, so it rises in afresh.
                spanContent(complete: complete)
                    .diAppear()
                    .id(span)
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.85), value: complete)
        .myDayCard(finished: complete)
        .myDayZoomSource("self-accountability", in: zoom)
        .sheet(isPresented: $isEditingList) {
            NavigationStack {
                SelfAccountabilityListEditor(store: store)
            }
        }
        .sheet(isPresented: $showsInfo) {
            NavigationStack {
                PracticeInfoSheet(store: store)
            }
            .presentationDetents([.medium, .large])
        }
    }

    private func spanKey(_ span: Span) -> LocalizedStringKey {
        switch span {
        case .day: return "Today"
        case .week: return "7 days"
        case .month: return "30 days"
        }
    }

    @ViewBuilder
    private func spanContent(complete: Bool) -> some View {
        switch span {
        case .day:
            VStack(alignment: .leading, spacing: 14) {
                PracticeCardList(
                    store: store,
                    day: day,
                    isToday: isToday,
                    editable: editable,
                    rises: rises,
                    context: context,
                    onSaveFailed: onSaveFailed
                )
                if complete && isToday {
                    MyDayDoneLine(text: Text("MashaAllah — every practice on your list today."))
                }
            }
        case .week, .month:
            PracticeSummaryView(
                summary: SelfAccountability.summary(in: store.document, days: span.days, endingAt: Date()),
                endingAt: Date()
            )
        }
    }
}

/// What Self-accountability is, said once and kept off the page: how a tap
/// marks and opens, what the app marks by itself, and each practice with the
/// form's own words for it.
@MainActor
struct PracticeInfoSheet: View {
    let store: MyDayStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DISpacing.md) {
                Text("Tap the circle on a practice when you have done it. Tap it again to take the mark off.")
                    .diInterfaceFont(.body)
                    .foregroundStyle(DIColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Tap the practice itself to go where it is done: the Tasbih counter, the Qur'an, the Zikr page or the prayer tracker.")
                    .diInterfaceFont(.body)
                    .foregroundStyle(DIColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                PracticeAutoMarksNote()
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(store.practices) { practice in
                        HStack(alignment: .top, spacing: DISpacing.sm) {
                            TodayOrbIcon(systemImage: PracticeGlyph.systemImage(for: practice), diameter: 30)
                            SelfAccountabilityPracticeLabel(practice: practice)
                            Spacer(minLength: 0)
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .todayGlass(cornerRadius: 22)
                Text("Your marks stay on this phone. They are not part of any account and are never sent anywhere.")
                    .diInterfaceFont(.caption)
                    .foregroundStyle(DIColor.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(DISpacing.md)
        }
        .diScreenBackground()
        .navigationTitle("Self-accountability")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
                    .buttonStyle(DICompactButtonStyle())
                    .accessibilityIdentifier("practice-info-done")
            }
        }
    }
}

// MARK: - The last days

/// The last 7 or 30 days of the list, today the last of them: the whole
/// list's marks together, with a ring, and each practice (the person's own
/// among them) with on how many days it was marked and a strip of the days,
/// a gold cell for each day marked. What was done, counted; a day not marked
/// is simply an empty cell.
struct PracticeSummaryView: View {
    let summary: PracticeSummary
    /// The last day counted: today.
    let endingAt: Date

    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            totalRow
            ForEach(summary.lines) { line in
                row(line)
            }
        }
        .onAppear {
            guard !reduceMotion else {
                shown = true
                return
            }
            withAnimation(.easeOut(duration: 0.5).delay(0.1)) { shown = true }
        }
    }

    private var totalRow: some View {
        HStack(alignment: .center, spacing: 12) {
            MyDayRing(progress: summary.share, lineWidth: 6, track: TodayPalette.track, glows: summary.total > 0 && summary.total >= summary.possible) {
                Image(systemName: "checkmark.seal")
                    .diInterfaceFont(.footnote, weight: .bold)
                    .foregroundStyle(TodayPalette.goldText)
                    .accessibilityHidden(true)
            }
            .frame(width: 50, height: 50)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Group {
                    if summary.span <= 7 {
                        Text("Last 7 days")
                    } else {
                        Text("Last 30 days")
                    }
                }
                .diInterfaceFont(.headline, weight: .bold)
                .foregroundStyle(DIColor.textPrimary)
                .accessibilityAddTraits(.isHeader)
                rangeText
                    .diInterfaceFont(.caption, wholeInkEvenWhenShrinking: true)
                    .foregroundStyle(DIColor.textMuted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Spacer(minLength: DISpacing.xs)
            VStack(alignment: .trailing, spacing: 2) {
                MyDayCount(text: Text("\(summary.total) of \(summary.possible)"), value: summary.total)
                Text("All practices")
                    .diInterfaceFont(.caption2)
                    .foregroundStyle(DIColor.textMuted)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("practice-summary-total")
        }
    }

    /// "2 Dec – 8 Dec": the first day and today.
    private var rangeText: Text {
        let calendar = Calendar.current
        let first = calendar.date(byAdding: .day, value: -(max(summary.span, 1) - 1), to: endingAt) ?? endingAt
        return Text(first, format: .dateTime.day().month(.abbreviated))
            + Text(verbatim: " – ")
            + Text(endingAt, format: .dateTime.day().month(.abbreviated))
    }

    private func row(_ line: PracticeSummary.Line) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: DISpacing.sm) {
                Group {
                    if line.practice.isBuiltIn {
                        Text(LocalizedStringKey(line.practice.title))
                    } else {
                        Text(verbatim: line.practice.title)
                    }
                }
                .diInterfaceFont(.subheadline, weight: .semibold)
                .foregroundStyle(DIColor.textPrimary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: DISpacing.sm)
                Text("\(line.count) of \(summary.span)")
                    .diInterfaceFont(.footnote, weight: .bold)
                    .monospacedDigit()
                    .foregroundStyle(TodayPalette.goldText)
                    .lineLimit(1)
            }
            dayStrip(line.days)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("practice-summary-" + (line.practice.isBuiltIn ? line.practice.id : "own"))
    }

    /// One cell a day, the oldest first (on the leading side), today last.
    private func dayStrip(_ days: [Bool]) -> some View {
        let few = days.count <= 7
        return HStack(spacing: few ? 6 : 2) {
            ForEach(Array(days.enumerated()), id: \.offset) { index, marked in
                RoundedRectangle(cornerRadius: few ? 4 : 2, style: .continuous)
                    .fill(marked ? AnyShapeStyle(TodayGradients.brightGold) : AnyShapeStyle(TodayPalette.track))
                    .frame(maxWidth: .infinity)
                    .frame(height: few ? 12 : 10)
                    .opacity(shown || !marked ? 1 : 0)
                    .animation(
                        reduceMotion ? nil : .easeOut(duration: 0.35).delay(0.012 * Double(index)),
                        value: shown
                    )
            }
        }
        .accessibilityHidden(true)
    }
}
