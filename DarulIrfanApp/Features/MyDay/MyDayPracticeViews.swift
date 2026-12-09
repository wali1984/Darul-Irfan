import SwiftUI

// Self-accountability (owner, 8 December 2026: "its too complicated and must
// be integrated with other app features"; and later: "Dont like the My Day
// layout"). On My Day the practices are a grid of tiles: one tap fills a
// tile with emerald and a gold check, another empties it. A practice the app
// saw done is filled like any other, with a small gold word saying the app
// marked it; on today, a practice done elsewhere in the app offers the way
// there. What the list means and what the app marks by itself is one tap
// away, behind the card's info button, not written on the page. The same
// marks, as a list, on Self-accountability's own page.

extension PracticeAutoMarks.Source {
    /// Under a practice the app marked: where the mark came from.
    var hintKey: LocalizedStringKey {
        switch self {
        case .personalZikr: return "From Your Daily Personal Zikr"
        case .onlineZikr: return "From the live Zikr"
        case .tilawat: return "From your reading of the Qur'an"
        case .congregation: return "From the prayer tracker"
        }
    }

    /// Where in the app the practice is done, when there is such a place to
    /// open. The prayers are marked on the tracker beside the list.
    var route: AppRoute? {
        switch self {
        case .personalZikr: return .personalZikr
        case .onlineZikr: return .zikr(session: nil)
        case .tilawat: return .quran(surah: nil, ayah: nil)
        case .congregation: return nil
        }
    }

    var systemImage: String {
        switch self {
        case .personalZikr: return "timer"
        case .onlineZikr: return "dot.radiowaves.left.and.right"
        case .tilawat: return "book"
        case .congregation: return "person.2"
        }
    }

    /// The name of the place `route` opens, read out for its button.
    var placeKey: LocalizedStringKey {
        switch self {
        case .personalZikr: return "Your Daily Personal Zikr"
        case .onlineZikr: return "Zikr"
        case .tilawat: return "Read"
        case .congregation: return "Prayer Tracker"
        }
    }
}

/// The glyph each practice wears on its tile and in the list's notes.
enum PracticeGlyph {
    static func systemImage(for practice: AccountabilityPractice) -> String {
        guard practice.isBuiltIn else { return "star" }
        switch practice.id {
        case "online-zikr": return "dot.radiowaves.left.and.right"
        case "tilawat": return "book"
        case "tahajjud": return "moon.stars"
        case "congregation": return "person.3"
        case "istighfar": return "hands.sparkles"
        case "durood": return "heart"
        case "personal-zikr": return "timer"
        default: return "checkmark.seal"
        }
    }
}

// MARK: - The list (Self-accountability's own page)

/// A day's practices as a list: a tap marks one, another takes the mark off.
/// A day past the 90 days that can be changed is shown and not changed.
@MainActor
struct PracticeChecklist: View {
    let store: MyDayStore
    let day: Date
    /// Whether a practice done elsewhere in the app offers the way there.
    var offersLinks = true
    /// Whether the day's marks can be changed by hand (`MyDayReach`).
    var editable = true
    let onSaveFailed: () -> Void

    var body: some View {
        let practices = store.practices
        VStack(spacing: 0) {
            ForEach(Array(practices.enumerated()), id: \.element.id) { index, practice in
                if index > 0 {
                    Rectangle()
                        .fill(TodayPalette.rowEdge)
                        .frame(height: 1)
                        .accessibilityHidden(true)
                }
                row(practice)
            }
        }
    }

    private func row(_ practice: AccountabilityPractice) -> some View {
        let marked = store.isMarked(practice.id, on: day)
        let source = practice.isBuiltIn ? PracticeAutoMarks.source(of: practice.id) : nil
        let byApp = marked && store.isMarkedByApp(practice.id, on: day)
        return HStack(spacing: DISpacing.xs) {
            Button {
                toggle(practice)
            } label: {
                HStack(spacing: DISpacing.sm) {
                    MyDayMarkCircle(marked: marked)
                        .frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 3) {
                        SelfAccountabilityPracticeLabel(practice: practice)
                        if byApp, let source {
                            PracticeSourceHint(source: source)
                        }
                    }
                    Spacer(minLength: 0)
                }
                // Room above and below a practice of three lines (its name,
                // its measure, where its mark came from).
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(DIPressableStyle())
            .disabled(!editable)
            // A day that cannot be changed is shown a little faded.
            .opacity(editable ? 1 : 0.6)
            .accessibilityElement(children: .combine)
            .accessibilityValue(marked ? Text("Done") : Text("Not marked"))
            .accessibilityAddTraits(marked ? [.isButton, .isSelected] : .isButton)
            .accessibilityIdentifier("practice-" + (practice.isBuiltIn ? practice.id : "own"))

            if offersLinks, editable, !marked, let source, let route = source.route {
                PracticeOpenButton(source: source, route: route)
            }
        }
    }

    private var isComplete: Bool {
        let total = store.practices.count
        return total > 0 && store.markedCount(on: day) >= total
    }

    private func toggle(_ practice: AccountabilityPractice) {
        guard editable else { return }
        let wasComplete = isComplete
        guard store.toggleMark(practice.id, on: day) else {
            onSaveFailed()
            return
        }
        if !wasComplete && isComplete {
            DIHaptics.success()
        } else {
            DIHaptics.light()
        }
    }
}

/// Where a mark the app made came from, in small gold type.
private struct PracticeSourceHint: View {
    let source: PracticeAutoMarks.Source

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "sparkle")
                .font(.caption2.weight(.bold))
                .accessibilityHidden(true)
            Text(source.hintKey)
                .diInterfaceFont(.caption2, weight: .semibold)
                .multilineTextAlignment(.leading)
        }
        .foregroundStyle(TodayPalette.goldText)
        .transition(.opacity)
    }
}

/// The way to where a practice is done: Your Daily Personal Zikr, the Zikr
/// tab, the Qur'an. In the list it wears the place's glyph; on a tile, whose
/// orb already shows that glyph, an arrow out.
private struct PracticeOpenButton: View {
    let source: PracticeAutoMarks.Source
    let route: AppRoute
    var diameter: CGFloat = 36
    var systemImage: String? = nil

    var body: some View {
        Button {
            DIHaptics.soft()
            DeepLinkRouter.shared.open(route)
        } label: {
            Image(systemName: systemImage ?? source.systemImage)
                .diInterfaceFont(.footnote, weight: .bold)
                .foregroundStyle(TodayPalette.emerald)
                .frame(width: diameter, height: diameter)
                .background(TodayPalette.glassFill, in: Circle())
                .overlay(Circle().stroke(TodayPalette.tileEdge, lineWidth: 1))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(DIPressableStyle())
        .accessibilityLabel(Text(source.placeKey))
        .accessibilityHint(Text("Opens where this practice is done."))
        .accessibilityIdentifier("practice-open-" + source.practiceID)
    }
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
                    Text("What you do in the app is marked by itself: 30 minutes of Your Daily Personal Zikr, 10 minutes in the live Zikr with Hazrat ji, 5 minutes of reading the Qur'an, and all five prayers marked in congregation.")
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

// MARK: - The grid (My Day)

/// A day's practices as tiles, two to a row (one at the largest text sizes).
@MainActor
struct PracticeGrid: View {
    let store: MyDayStore
    let day: Date
    /// Today's tiles offer the way to where a practice is done.
    var offersLinks = true
    var editable = true
    /// The tiles rise one after another (the page's first showing only).
    var rises = true
    let onSaveFailed: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// A practice and its place in the list (for the order the tiles rise in).
    private struct Slot: Identifiable {
        let index: Int
        let practice: AccountabilityPractice
        var id: String { practice.id }
    }

    /// One row of tiles.
    private struct Row: Identifiable {
        let slots: [Slot]
        var id: String { slots.first?.id ?? "" }
    }

    /// The rows are laid out at once, not lazily: there are only a few, every
    /// tile is there for VoiceOver, and the tiles of a row share one height.
    /// A last tile alone in its row is one wide tile across it, not half a
    /// row with a gap beside it.
    var body: some View {
        let perRow = dynamicTypeSize.isAccessibilitySize ? 1 : 2
        VStack(spacing: 10) {
            ForEach(rows(perRow: perRow)) { row in
                let wide = row.slots.count < perRow || perRow == 1
                HStack(alignment: .top, spacing: 10) {
                    ForEach(row.slots) { slot in
                        tile(slot.practice, wide: wide)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .myDayArrive(delay: 0.1 + 0.04 * Double(slot.index), rises: rises)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func rows(perRow: Int) -> [Row] {
        let slots = store.practices.enumerated().map { Slot(index: $0.offset, practice: $0.element) }
        return stride(from: 0, to: slots.count, by: perRow).map { start in
            Row(slots: Array(slots[start..<min(start + perRow, slots.count)]))
        }
    }

    private func tile(_ practice: AccountabilityPractice, wide: Bool) -> some View {
        let marked = store.isMarked(practice.id, on: day)
        let source = practice.isBuiltIn ? PracticeAutoMarks.source(of: practice.id) : nil
        let byApp = marked && store.isMarkedByApp(practice.id, on: day)
        let way: (PracticeAutoMarks.Source, AppRoute)? = {
            guard offersLinks, editable, !marked, let source, let route = source.route else { return nil }
            return (source, route)
        }()
        return PracticeTile(practice: practice, marked: marked, byApp: byApp, way: way, editable: editable, wide: wide) {
            toggle(practice)
        }
    }

    private var isComplete: Bool {
        let total = store.practices.count
        return total > 0 && store.markedCount(on: day) >= total
    }

    private func toggle(_ practice: AccountabilityPractice) {
        guard editable else { return }
        let wasComplete = isComplete
        guard store.toggleMark(practice.id, on: day) else {
            onSaveFailed()
            return
        }
        if !wasComplete && isComplete {
            DIHaptics.success()
        } else {
            DIHaptics.light()
        }
    }
}

/// One practice as a tile: its glyph, its name and its mark. Marked, it is
/// emerald with a gold check that springs in; marked by the app, it says so
/// in small gold type. A wide tile (alone in its row, or at the largest text
/// sizes) lays the same out in one line: glyph, name, mark.
private struct PracticeTile: View {
    let practice: AccountabilityPractice
    let marked: Bool
    let byApp: Bool
    /// The way to where the practice is done, offered on an empty tile.
    let way: (PracticeAutoMarks.Source, AppRoute)?
    let editable: Bool
    var wide = false
    let onToggle: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private static let paleGold = Color(hex: 0xFFE9A8)
    /// Where the way out sits on a wide tile: just before the mark.
    private static let wayInset: CGFloat = 12 + 26 + 6

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        let bounce: [CGFloat] = reduceMotion ? [1] : [1, 1.045, 1]
        ZStack(alignment: wide ? .trailing : .bottomTrailing) {
            Button(action: onToggle) {
                Group {
                    if wide {
                        wideFace
                    } else {
                        squareFace
                    }
                }
                .padding(12)
                .frame(
                    maxWidth: .infinity,
                    minHeight: wide ? 72 : 118,
                    maxHeight: .infinity,
                    alignment: wide ? .leading : .topLeading
                )
                .background(marked ? AnyShapeStyle(TodayGradients.emerald) : AnyShapeStyle(TodayPalette.chipFill), in: shape)
                .overlay(shape.stroke(marked ? Color(hex: 0x34B98A).opacity(0.55) : TodayPalette.tileEdge, lineWidth: 1))
                .shadow(color: marked ? Color(hex: 0x0B7250).opacity(0.32) : Color.clear, radius: 9, y: 5)
                .phaseAnimator(bounce, trigger: marked) { content, scale in
                    content.scaleEffect(scale)
                } animation: { _ in
                    .spring(response: 0.28, dampingFraction: 0.55)
                }
                .contentShape(shape)
            }
            .buttonStyle(DIPressableStyle())
            .disabled(!editable)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(title)
            .accessibilityValue(byApp ? Text("Marked by the app") : (marked ? Text("Done") : Text("Not marked")))
            .accessibilityAddTraits(marked ? [.isButton, .isSelected] : .isButton)
            .accessibilityIdentifier("practice-" + (practice.isBuiltIn ? practice.id : "own"))

            if let way {
                PracticeOpenButton(source: way.0, route: way.1, diameter: 32, systemImage: "arrow.up.forward")
                    .padding(EdgeInsets(top: 2, leading: 2, bottom: 2, trailing: wide ? Self.wayInset : 2))
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.78), value: marked)
    }

    /// Glyph and mark across the top, the name under them, and at the foot
    /// whether the app marked it.
    private var squareFace: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 6) {
                TodayOrbIcon(systemImage: PracticeGlyph.systemImage(for: practice), gold: marked, diameter: 34)
                Spacer(minLength: 4)
                MyDayGoldCheck(marked: marked)
            }
            name(lines: 3)
            Spacer(minLength: 0)
            if byApp {
                byAppLine
            }
        }
    }

    /// Glyph, name (with whether the app marked it under it) and mark in one
    /// line; room is kept for the way out when there is one.
    private var wideFace: some View {
        HStack(alignment: .center, spacing: 12) {
            TodayOrbIcon(systemImage: PracticeGlyph.systemImage(for: practice), gold: marked, diameter: 34)
            VStack(alignment: .leading, spacing: 4) {
                name(lines: dynamicTypeSize.isAccessibilitySize ? nil : 2)
                if byApp {
                    byAppLine
                }
            }
            Spacer(minLength: way == nil ? 6 : Self.wayInset)
            MyDayGoldCheck(marked: marked)
        }
    }

    private func name(lines: Int?) -> some View {
        title
            .diInterfaceFont(.subheadline, weight: .bold)
            .foregroundStyle(marked ? Color.white : DIColor.textPrimary)
            .multilineTextAlignment(.leading)
            .lineLimit(lines)
            .minimumScaleFactor(0.85)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var byAppLine: some View {
        HStack(spacing: 4) {
            Image(systemName: "sparkle")
                .font(.caption2.weight(.bold))
                .accessibilityHidden(true)
            Text("Marked by the app")
                .diInterfaceFont(.caption2, weight: .semibold)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .foregroundStyle(Self.paleGold)
        .transition(.opacity)
    }

    private var title: Text {
        practice.isBuiltIn ? Text(LocalizedStringKey(practice.title)) : Text(verbatim: practice.title)
    }
}

/// A tile's mark: an empty ring, or a gold disc whose check springs in with
/// one ring of light spreading from it. Under Reduce Motion it simply shows.
struct MyDayGoldCheck: View {
    let marked: Bool
    var size: CGFloat = 26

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
                .strokeBorder(marked ? Color(hex: 0xFFF4CF).opacity(0.9) : TodayPalette.dotOff, lineWidth: 1.5)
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

// MARK: - On My Day

/// Self-accountability on My Day: the chosen day's practices as tiles, how
/// many are marked, and the card's three buttons: what it means, the month,
/// the person's own list.
@MainActor
struct MyDayPracticeCard: View {
    let store: MyDayStore
    let day: Date
    let isToday: Bool
    let editable: Bool
    var rises = true
    let zoom: Namespace.ID
    let onSaveFailed: () -> Void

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
                    SelfAccountabilityView(startDay: day)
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
                PracticeGrid(
                    store: store,
                    day: day,
                    offersLinks: isToday,
                    editable: editable,
                    rises: rises,
                    onSaveFailed: onSaveFailed
                )
                if complete && isToday {
                    MyDayDoneLine(text: Text("MashaAllah — every practice on your list today."))
                }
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
}

/// What Self-accountability is, said once and kept off the page: how a tap
/// marks, what the app marks by itself, and each practice with the form's
/// own words for it.
@MainActor
struct PracticeInfoSheet: View {
    let store: MyDayStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DISpacing.md) {
                Text("Tap a practice when you have done it. Tap again to take the mark off.")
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
