import SwiftUI

/// Self-accountability: the Silsila's form as a list the person taps. One tap
/// marks a practice done on the day shown, another takes the mark off; there
/// is nothing to fill in, save or send. Under the list, the month as the form
/// draws it: a day is full when every practice is marked, part full when
/// some are. Tapping a day shows that day's list, so yesterday can be put
/// right. Everything stays on this phone (`MyDayStore`).
@MainActor
struct SelfAccountabilityView: View {
    @Environment(\.locale) private var locale
    @State private var store = MyDayStore.shared
    @State private var saveFailed = false
    /// The day whose marks are shown: today until another is chosen.
    @State private var day = Calendar.current.startOfDay(for: Date())
    @State private var month = Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: Date())) ?? Date()
    @State private var isEditingList = false

    private var calendar: Calendar {
        var value = Calendar.current
        value.locale = locale
        return value
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DISpacing.lg) {
                dayCard
                monthGrid
                monthTotals
                Text("Your marks stay on this phone. They are not part of any account and are never sent anywhere.")
                    .diInterfaceFont(.caption)
                    .foregroundStyle(DIColor.textMuted)
                    .padding(.horizontal, DISpacing.xs)
            }
            .padding(DISpacing.md)
            .diResponsiveWidth()
        }
        .myDayReadState(store)
        .diScreenBackground()
        .alert("Could not save. Please try again.", isPresented: $saveFailed) {
            Button("OK", role: .cancel) { }
        }
        .tint(DIColor.actionForeground)
        // Named in both languages, as My Day is: the day's card says only
        // "Today", and the page is reached from several places.
        .navigationTitle("Self-accountability")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    isEditingList = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .foregroundStyle(DIColor.actionForeground)
                }
                .accessibilityLabel("Edit list")
                .accessibilityIdentifier("self-accountability-edit")
            }
        }
        .sheet(isPresented: $isEditingList) {
            NavigationStack {
                SelfAccountabilityListEditor(store: store)
            }
        }
        .onAppear { store.loadIfNeeded() }
    }

    // MARK: The day

    private var isToday: Bool { calendar.isDateInToday(day) }

    private var dayCard: some View {
        let practices = store.practices
        return DICard {
            VStack(alignment: .leading, spacing: DISpacing.sm) {
                HStack(alignment: .firstTextBaseline, spacing: DISpacing.sm) {
                    Image(systemName: "checkmark.seal")
                        .foregroundStyle(DIColor.accent)
                        .accessibilityHidden(true)
                    Group {
                        if isToday {
                            Text("Today")
                        } else {
                            Text(day, format: .dateTime.weekday(.wide).day().month(.wide))
                        }
                    }
                    .diInterfaceFont(.headline, design: .serif)
                    .foregroundStyle(DIColor.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: DISpacing.sm)
                    if !practices.isEmpty {
                        Text("\(store.markedCount(on: day)) of \(practices.count)")
                            .diInterfaceFont(.subheadline, weight: .semibold)
                            .monospacedDigit()
                            .foregroundStyle(DIColor.textMuted)
                            .accessibilityIdentifier("self-accountability-count")
                    }
                }
                .padding(.horizontal, DISpacing.xs)

                if practices.isEmpty {
                    Text("Your list is empty. Add a practice with the button at the top.")
                        .diInterfaceFont(.subheadline)
                        .foregroundStyle(DIColor.textMuted)
                        .padding(.horizontal, DISpacing.xs)
                }
                ForEach(Array(practices.enumerated()), id: \.element.id) { index, practice in
                    if index > 0 {
                        Rectangle()
                            .fill(DIColor.border)
                            .frame(height: 1)
                            .accessibilityHidden(true)
                    }
                    practiceRow(practice)
                }
                if !practices.isEmpty {
                    Text("Tap a practice when you have done it. Tap again to take the mark off.")
                        .diInterfaceFont(.caption)
                        .foregroundStyle(DIColor.textMuted)
                        .padding(.horizontal, DISpacing.xs)
                }
                if !isToday {
                    Button {
                        showToday()
                    } label: {
                        Label("Back to today", systemImage: "arrow.uturn.backward")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(DISecondaryButtonStyle())
                }
            }
        }
    }

    private func practiceRow(_ practice: AccountabilityPractice) -> some View {
        let marked = store.isMarked(practice.id, on: day)
        return Button {
            guard store.toggleMark(practice.id, on: day) else { saveFailed = true; return }
            DIHaptics.light()
        } label: {
            HStack(spacing: DISpacing.sm) {
                Image(systemName: marked ? "checkmark.circle.fill" : "circle")
                    .diInterfaceFont(.title3)
                    .frame(width: 44, height: 44)
                    .foregroundStyle(marked ? DIColor.actionForeground : DIColor.textMuted)
                    .accessibilityHidden(true)
                SelfAccountabilityPracticeLabel(practice: practice)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(DIPressableStyle())
        .accessibilityElement(children: .combine)
        .accessibilityValue(marked ? Text("Done") : Text("Not marked"))
        .accessibilityAddTraits(marked ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("practice-" + (practice.isBuiltIn ? practice.id : "own"))
    }

    private func showToday() {
        let today = calendar.startOfDay(for: Date())
        day = today
        month = calendar.date(from: calendar.dateComponents([.year, .month], from: today)) ?? today
    }

    // MARK: The month

    private var monthGrid: some View {
        DICard {
            VStack(spacing: DISpacing.sm) {
                HStack {
                    Button { shiftMonth(-1) } label: { Image(systemName: "chevron.backward").frame(width: 48, height: 48) }
                        .buttonStyle(MyDayCalendarButtonStyle(background: DIColor.surface, foreground: DIColor.actionForeground, outlined: true))
                        .accessibilityLabel("Previous month")
                    Spacer()
                    Text(month, format: .dateTime.month(.wide).year())
                        .diInterfaceFont(.headline)
                    Spacer()
                    Button { shiftMonth(1) } label: { Image(systemName: "chevron.forward").frame(width: 48, height: 48) }
                        .buttonStyle(MyDayCalendarButtonStyle(background: DIColor.surface, foreground: DIColor.actionForeground, outlined: true))
                        .accessibilityLabel("Next month")
                        .disabled(isThisMonth)
                        .opacity(isThisMonth ? 0.4 : 1)
                }
                let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)
                LazyVGrid(columns: columns, spacing: 6) {
                    ForEach(calendar.shortWeekdaySymbols.indices, id: \.self) { index in
                        Text(verbatim: calendar.shortWeekdaySymbols[(index + calendar.firstWeekday - 1) % 7])
                            .diInterfaceFont(.caption2, weight: .semibold)
                            .lineLimit(1)
                            .minimumScaleFactor(0.65)
                            .foregroundStyle(DIColor.textMuted)
                    }
                    ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
                        if let cell {
                            dayCell(cell)
                        } else {
                            Color.clear.frame(height: 48)
                        }
                    }
                }
                Text("Tap a day to see or change its marks.")
                    .diInterfaceFont(.caption)
                    .foregroundStyle(DIColor.textMuted)
            }
        }
    }

    private var isThisMonth: Bool {
        calendar.isDate(month, equalTo: Date(), toGranularity: .month)
    }

    private func dayCell(_ cell: Date) -> some View {
        let state = SelfAccountability.state(in: store.document, dayKey: DayKey.make(from: cell))
        let isShown = calendar.isDate(cell, inSameDayAs: day)
        let isAhead = cell > Date()
        return Button {
            day = calendar.startOfDay(for: cell)
            DIHaptics.light()
        } label: {
            Text(verbatim: "\(calendar.component(.day, from: cell))")
                .font(.subheadline.weight(calendar.isDateInToday(cell) ? .bold : .regular))
                .frame(maxWidth: .infinity, minHeight: 48)
        }
        .buttonStyle(MyDayCalendarButtonStyle(
            background: dayFill(state),
            foreground: state == .full ? DIColor.onPrimary : DIColor.textPrimary,
            outlined: isShown
        ))
        .disabled(isAhead)
        .opacity(isAhead ? 0.4 : 1)
        .accessibilityLabel(Text(cell, format: .dateTime.day().month(.wide)))
        .accessibilityValue(stateSpoken(state))
    }

    private func stateSpoken(_ state: SelfAccountability.DayState) -> Text {
        switch state {
        case .unmarked: return Text("Not marked")
        case .partly: return Text("Some practices marked")
        case .full: return Text("Every practice marked")
        }
    }

    /// A full day is filled, a part-full day tinted, as the form's sheet reads.
    private func dayFill(_ state: SelfAccountability.DayState) -> Color {
        switch state {
        case .unmarked: return DIColor.surface
        case .partly: return DIColor.primary.opacity(0.14)
        case .full: return DIColor.primary
        }
    }

    private var cells: [Date?] {
        guard let range = calendar.range(of: .day, in: .month, for: month) else { return [] }
        let firstWeekday = calendar.component(.weekday, from: month)
        let leading = (firstWeekday - calendar.firstWeekday + 7) % 7
        let days = range.compactMap { calendar.date(byAdding: .day, value: $0 - 1, to: month) }
        return Array(repeating: nil, count: leading) + days.map { Optional($0) }
    }

    private func shiftMonth(_ delta: Int) {
        guard let next = calendar.date(byAdding: .month, value: delta, to: month), next <= Date() else { return }
        month = next
    }

    // MARK: The month's count

    /// The form's own sum: on how many days of the month each practice was
    /// marked. A count, not a score: nothing is compared or sent.
    @ViewBuilder
    private var monthTotals: some View {
        let practices = store.practices
        let keys = SelfAccountability.dayKeys(inMonthOf: month, calendar: calendar)
        if !practices.isEmpty {
            DICard {
                VStack(alignment: .leading, spacing: DISpacing.sm) {
                    HStack(spacing: DISpacing.sm) {
                        Image(systemName: "chart.bar")
                            .foregroundStyle(DIColor.accent)
                            .accessibilityHidden(true)
                        Group {
                            if isThisMonth {
                                Text("This month")
                            } else {
                                Text(month, format: .dateTime.month(.wide).year())
                            }
                        }
                        .diInterfaceFont(.headline, design: .serif)
                        .foregroundStyle(DIColor.textPrimary)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, DISpacing.xs)
                    .accessibilityAddTraits(.isHeader)
                    ForEach(practices) { practice in
                        HStack(alignment: .firstTextBaseline) {
                            Group {
                                if practice.isBuiltIn {
                                    Text(LocalizedStringKey(practice.title))
                                } else {
                                    Text(verbatim: practice.title)
                                }
                            }
                            .multilineTextAlignment(.leading)
                            Spacer(minLength: DISpacing.sm)
                            daysText(SelfAccountability.count(of: practice.id, in: store.document, dayKeys: keys))
                                .monospacedDigit()
                                .foregroundStyle(DIColor.textMuted)
                        }
                        .diInterfaceFont(.subheadline)
                        .padding(.horizontal, DISpacing.xs)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    /// The days of the month a practice is marked on: "1 day", "3 days".
    private func daysText(_ count: Int) -> Text {
        if count == 1 {
            return Text("\(count) day")
        }
        return Text("\(count) days")
    }
}

/// A practice's name, and under it the form's own words for it.
struct SelfAccountabilityPracticeLabel: View {
    let practice: AccountabilityPractice

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Group {
                if practice.isBuiltIn {
                    Text(LocalizedStringKey(practice.title))
                } else {
                    Text(verbatim: practice.title)
                }
            }
            .diInterfaceFont(.body)
            .foregroundStyle(DIColor.textPrimary)
            if let detail = practice.detail {
                Text(LocalizedStringKey(detail))
                    .diInterfaceFont(.caption)
                    .foregroundStyle(DIColor.textMuted)
            }
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - The list

/// The person's own list: which of the form's practices they keep, and the
/// practices they add themselves.
@MainActor
struct SelfAccountabilityListEditor: View {
    let store: MyDayStore
    @Environment(\.dismiss) private var dismiss
    @State private var newTitle = ""
    @State private var saveFailed = false
    @State private var removing: OwnPractice?
    @FocusState private var isAdding: Bool

    private var canAdd: Bool {
        SelfAccountability.cleanTitle(newTitle) != nil && store.document.ownPractices.count < SelfAccountability.ownLimit
    }

    var body: some View {
        List {
            Section {
                ForEach(SelfAccountability.builtIn) { practice in
                    Toggle(isOn: Binding(
                        get: { !store.document.hiddenPractices.contains(practice.id) },
                        set: { shown in
                            if !store.setPractice(practice.id, hidden: !shown) { saveFailed = true }
                        }
                    )) {
                        SelfAccountabilityPracticeLabel(practice: practice)
                    }
                    .tint(DIColor.primary)
                    .listRowBackground(DIColor.surface)
                }
            } header: {
                Text("From the Silsila's form")
            }

            Section {
                ForEach(store.document.ownPractices) { own in
                    HStack(spacing: DISpacing.sm) {
                        Text(verbatim: own.title)
                            .diInterfaceFont(.body)
                            .foregroundStyle(DIColor.textPrimary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button(role: .destructive) {
                            removing = own
                        } label: {
                            Image(systemName: "trash")
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(Text("Remove \(own.title)"))
                    }
                    .listRowBackground(DIColor.surface)
                }
                HStack(spacing: DISpacing.sm) {
                    TextField("New practice", text: $newTitle, prompt: Text("New practice").foregroundStyle(DIColor.textMuted))
                        .diInterfaceFont(.body)
                        .focused($isAdding)
                        .submitLabel(.done)
                        .onSubmit(add)
                        .accessibilityIdentifier("self-accountability-new")
                    Button("Add", action: add)
                        .buttonStyle(DICompactButtonStyle())
                        .disabled(!canAdd)
                        .accessibilityIdentifier("self-accountability-add")
                }
                .listRowBackground(DIColor.surface)
            } header: {
                Text("Your own")
            } footer: {
                Text("A practice you switch off keeps its marks. Removing one of your own removes its marks too.")
                    .foregroundStyle(DIColor.textMuted)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .diScreenBackground()
        .tint(DIColor.actionForeground)
        .navigationTitle("Edit list")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
                    .buttonStyle(DICompactButtonStyle())
            }
        }
        .alert("Could not save. Please try again.", isPresented: $saveFailed) {
            Button("OK", role: .cancel) { }
        }
        .confirmationDialog(
            "Remove this practice?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible,
            presenting: removing
        ) { own in
            Button("Remove", role: .destructive) {
                if !store.deletePractice(id: own.id) { saveFailed = true }
            }
        } message: { _ in
            Text("Its marks are removed with it.")
        }
    }

    private func add() {
        guard canAdd else { return }
        guard store.addPractice(titled: newTitle) else { saveFailed = true; return }
        newTitle = ""
        DIHaptics.light()
    }
}
