import SwiftUI

// Self-accountability as one list a tap marks (owner, 8 December 2026: "its
// too complicated and must be integrated with other app features"): the same
// list on My Day and on its own page. A practice the app saw done is marked
// like any other, with a quiet word under it saying where the mark came from;
// a practice done elsewhere in the app offers the way there.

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

// MARK: - The list

/// A day's practices: a tap marks one, another takes the mark off.
@MainActor
struct PracticeChecklist: View {
    let store: MyDayStore
    let day: Date
    /// Whether a practice done elsewhere in the app offers the way there.
    var offersLinks = true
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
            .accessibilityElement(children: .combine)
            .accessibilityValue(marked ? Text("Done") : Text("Not marked"))
            .accessibilityAddTraits(marked ? [.isButton, .isSelected] : .isButton)
            .accessibilityIdentifier("practice-" + (practice.isBuiltIn ? practice.id : "own"))

            if offersLinks, !marked, let source, let route = source.route {
                PracticeOpenButton(source: source, route: route)
            }
        }
    }

    private var isComplete: Bool {
        let total = store.practices.count
        return total > 0 && store.markedCount(on: day) >= total
    }

    private func toggle(_ practice: AccountabilityPractice) {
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
/// tab, the Qur'an.
private struct PracticeOpenButton: View {
    let source: PracticeAutoMarks.Source
    let route: AppRoute

    var body: some View {
        Button {
            DIHaptics.soft()
            DeepLinkRouter.shared.open(route)
        } label: {
            Image(systemName: source.systemImage)
                .diInterfaceFont(.footnote, weight: .bold)
                .foregroundStyle(TodayPalette.emerald)
                .frame(width: 36, height: 36)
                .background(TodayPalette.chipFill, in: Circle())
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

/// What the list marks by itself, said once under it: in a line on My Day,
/// and with each practice's measure on Self-accountability's own page. The
/// small gold star is the one under a practice the app marked.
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

// MARK: - On My Day

/// Self-accountability on My Day: today's practices with their marks, how
/// many are done, the way to the month and to the person's own list.
@MainActor
struct MyDayPracticeCard: View {
    let store: MyDayStore
    let day: Date
    let zoom: Namespace.ID
    let onSaveFailed: () -> Void

    @State private var isEditingList = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let practices = store.practices
        let done = store.markedCount(on: day)
        let complete = !practices.isEmpty && done >= practices.count
        VStack(alignment: .leading, spacing: 12) {
            MyDayCardTitle(titleKey: "Self-accountability", systemImage: "checkmark.seal") {
                if !practices.isEmpty {
                    MyDayCount(text: Text("\(done) of \(practices.count)"), value: done)
                        .accessibilityIdentifier("my-day-practice-count")
                }
            }
            if practices.isEmpty {
                Text("Your list is empty. Tap Edit list to add a practice.")
                    .diInterfaceFont(.subheadline)
                    .foregroundStyle(DIColor.textMuted)
            } else {
                MyDayProgressBar(progress: Double(done) / Double(practices.count))
                PracticeChecklist(store: store, day: day, onSaveFailed: onSaveFailed)
                if complete {
                    MyDayDoneLine(text: Text("MashaAllah — every practice on your list today."))
                }
                PracticeAutoMarksNote(detailed: false)
            }
            VStack(spacing: 0) {
                Button {
                    isEditingList = true
                } label: {
                    MyDayLinkLabel(titleKey: "Edit list", systemImage: "slider.horizontal.3")
                }
                .buttonStyle(DIPressableStyle())
                .accessibilityIdentifier("my-day-edit-list")
                NavigationLink {
                    SelfAccountabilityView()
                        .myDayZoomDestination("self-accountability", in: zoom)
                } label: {
                    MyDayLinkLabel(titleKey: "The whole month")
                }
                .buttonStyle(DIPressableStyle())
                .accessibilityIdentifier("my-day-self-accountability")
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
    }
}
