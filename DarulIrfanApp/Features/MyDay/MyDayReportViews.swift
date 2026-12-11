import SwiftUI
import UIKit

// The My Day report's sheet, its card and its picture (`MyDayReport`). The
// sheet opens from the share button at the top of My Day and of
// Self-accountability: a month, a quarter or a year, the way back and
// forward, the report as it will be shared, and Share, which hands the
// picture and the same words as text to the phone's share sheet. Nothing is
// sent unless the person sends it.

/// The report's own colours, the same by day and by night: the share card's
/// emerald paper, cream words and gold.
enum MyDayReportInk {
    static let top = Color(hex: 0x0B7250)
    static let bottom = Color(hex: 0x064B34)
    static let cream = Color(hex: 0xF3EEE2)
    /// A gold that keeps 4.5:1 on the emerald, for words.
    static let gold = Color(hex: 0xFFE9A8)
    /// The ornaments' gold: the divider, the octagram, the edges.
    static let ornament = Color(hex: 0xC6A253)
}

/// The sheet: the span, the period, the report and Share.
@MainActor
struct MyDayReportSheet: View {
    let store: MyDayStore
    let tracker: any TrackerRepositoryProtocol
    /// The name the person keeps (More > Name), if any: it heads the report.
    let name: String?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var today = Date()
    @State private var period: MyDayReportPeriod
    /// The period whose prayers were read last, and what was read: nil when
    /// the prayer tracker could not be read. The card shows this period
    /// until the next one is read, so it never flickers.
    @State private var loadedPeriod: MyDayReportPeriod?
    @State private var prayerLog: [PrayerLogEntry]?
    @State private var shared: MyDayReportShare?

    init(store: MyDayStore, tracker: any TrackerRepositoryProtocol, name: String?) {
        self.store = store
        self.tracker = tracker
        self.name = name
        _period = State(initialValue: MyDayReportPeriod.holding(Date(), span: .month, calendar: MyDayCalendar.calendar()))
    }

    /// Gregorian, in the phone's time zone, as every calendar of My Day.
    private var calendar: Calendar {
        MyDayCalendar.calendar(locale: locale)
    }

    private var span: Binding<MyDayReportSpan> {
        Binding(
            get: { period.span },
            set: { period = period.respanned(to: $0, today: today, calendar: calendar) }
        )
    }

    private var text: MyDayReportText? {
        guard let loadedPeriod else { return nil }
        let report = MyDayReport.make(
            period: loadedPeriod,
            document: store.document,
            prayerLog: prayerLog,
            today: today,
            calendar: calendar
        )
        return MyDayReportText(report: report, name: name, locale: locale)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DISpacing.md) {
                    DISegmentedControl(
                        items: MyDayReportSpan.allCases,
                        title: { LocalizedStringKey($0.title) },
                        selection: span,
                        identifier: { "my-day-report-span-\($0.rawValue.lowercased())" }
                    )
                    .accessibilityLabel(Text("Show"))
                    periodHeader
                    if let text {
                        MyDayReportCard(text: text)
                            .diAppear()
                            .id(loadedPeriod)
                        Button {
                            share(text)
                        } label: {
                            Label("Share", systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(DIPrimaryButtonStyle())
                        .disabled(loadedPeriod != period)
                        .accessibilityIdentifier("my-day-report-share")
                    } else {
                        ProgressView()
                            .frame(maxWidth: .infinity, minHeight: 160)
                    }
                }
                .padding(DISpacing.md)
                .diResponsiveWidth()
            }
            .diScreenBackground()
            .tint(DIColor.actionForeground)
            .navigationTitle("My Day report")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .buttonStyle(DICompactButtonStyle())
                }
            }
            .sheet(item: $shared) { item in
                ShareSheet(items: item.items).presentationDetents([.medium, .large])
            }
        }
        .onAppear { store.loadIfNeeded() }
        .task(id: period) { await readPrayers(of: period) }
    }

    private var periodHeader: some View {
        HStack(spacing: DISpacing.sm) {
            MyDayPageButton(systemImage: "chevron.backward", label: LocalizedStringKey(period.span.previousLabel)) {
                period = period.shifted(by: -1)
            }
            .accessibilityIdentifier("my-day-report-previous")
            Text(verbatim: period.label(locale: locale))
                .diInterfaceFont(.headline, weight: .heavy)
                .foregroundStyle(DIColor.textPrimary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("my-day-report-period")
            MyDayPageButton(
                systemImage: "chevron.forward",
                label: LocalizedStringKey(period.span.nextLabel),
                enabled: period.hasNext(today: today, calendar: calendar)
            ) {
                period = period.shifted(by: 1)
            }
            .accessibilityIdentifier("my-day-report-next")
        }
    }

    /// The prayer tracker's marks for the days the period counts.
    private func readPrayers(of asked: MyDayReportPeriod) async {
        let keys = asked.countedDayKeys(today: today, calendar: calendar)
        let log: [PrayerLogEntry]?
        if keys.isEmpty {
            log = []
        } else {
            log = try? await tracker.prayerLog(dayKeys: keys)
        }
        guard !Task.isCancelled, asked == period else { return }
        prayerLog = log
        loadedPeriod = asked
    }

    /// The picture and the same words as text, to the phone's share sheet.
    private func share(_ text: MyDayReportText) {
        var items: [Any] = []
        if let image = MyDayReportRenderer.image(for: text) {
            items.append(image)
        }
        items.append(text.plainText)
        shared = MyDayReportShare(items: items)
    }
}

/// What the share sheet is handed.
struct MyDayReportShare: Identifiable {
    let id = UUID()
    let items: [Any]
}

/// The share button at the top of My Day and of Self-accountability.
struct MyDayReportToolbarButton: View {
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "square.and.arrow.up")
                .foregroundStyle(DIColor.actionForeground)
        }
        .accessibilityLabel(Text("Share report"))
        .accessibilityIdentifier(identifier)
    }
}

// MARK: - The card

/// The report as the sheet shows it before it is shared: the picture's
/// emerald, cream and gold, in the reader's own text size.
struct MyDayReportCard: View {
    let text: MyDayReportText

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: DISpacing.md) {
            head
            ForEach(text.sections) { section in
                VStack(alignment: .leading, spacing: DISpacing.sm) {
                    Text(verbatim: section.title)
                        .diInterfaceFont(.headline, weight: .bold)
                        .foregroundStyle(MyDayReportInk.gold)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(section.rows) { row in
                        rowView(row)
                    }
                    if let note = section.note {
                        Text(verbatim: note)
                            .diInterfaceFont(.subheadline)
                            .foregroundStyle(MyDayReportInk.cream)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 6) {
                Image(systemName: "moon.stars.fill")
                    .accessibilityHidden(true)
                Text(verbatim: text.footer)
            }
            .diInterfaceFont(.caption, weight: .semibold)
            .foregroundStyle(MyDayReportInk.cream)
            .frame(maxWidth: .infinity)
        }
        .padding(DISpacing.lg)
        .background(
            LinearGradient(colors: [MyDayReportInk.top, MyDayReportInk.bottom], startPoint: .top, endPoint: .bottom),
            in: RoundedRectangle(cornerRadius: 24, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(MyDayReportInk.ornament.opacity(0.45), lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("my-day-report-card")
    }

    private var head: some View {
        VStack(spacing: 6) {
            Text(verbatim: text.title)
                .diInterfaceFont(.caption, weight: .semibold)
                .foregroundStyle(MyDayReportInk.gold)
            if let name = text.name {
                Text(verbatim: name)
                    .diInterfaceFont(.title3, weight: .semibold)
                    .foregroundStyle(.white)
            }
            Text(verbatim: text.period)
                .diInterfaceFont(.title2, weight: .bold)
                .foregroundStyle(MyDayReportInk.cream)
            Text(verbatim: text.days)
                .diInterfaceFont(.subheadline, weight: .medium)
                .foregroundStyle(MyDayReportInk.gold)
            Rectangle()
                .fill(MyDayReportInk.ornament)
                .frame(width: 56, height: 2)
                .padding(.top, DISpacing.xs)
                .accessibilityHidden(true)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    /// A label and its count, side by side; one under the other at the
    /// largest text sizes.
    private func rowView(_ row: MyDayReportText.Row) -> some View {
        let label = Text(verbatim: row.label)
            .diInterfaceFont(.subheadline)
            .foregroundStyle(MyDayReportInk.cream)
        let value = Text(verbatim: row.value)
            .diInterfaceFont(.subheadline, weight: .semibold)
            .foregroundStyle(.white)
        return Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 2) {
                    label
                    value
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: DISpacing.sm) {
                    label
                    Spacer(minLength: DISpacing.sm)
                    value
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - The picture

/// The report as a picture to share, 1080 points wide and as tall as it
/// needs: the share card's emerald paper, octagram and wordmark, with
/// explicit point sizes (not Dynamic Type), since it is an image.
struct MyDayReportPicture: View {
    let text: MyDayReportText
    var side: CGFloat = 1080

    /// Nastaliq for words in Urdu letters, the system's face for the rest
    /// (a name or a practice in English letters).
    private func font(for words: String, _ size: CGFloat, _ weight: Font.Weight, serif: Bool = false) -> Font {
        if ScriptDirection.isRightToLeft(words, fallbackLanguage: text.rightToLeft ? "ur" : "en"),
           let name = AppFonts.urduNastaliqName {
            return .custom(name, fixedSize: AppFonts.interfaceUrduSize(size, face: name)).weight(weight)
        }
        return .system(size: size, weight: weight, design: serif ? .serif : .default)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: side * 0.035) {
            head
            ForEach(text.sections) { section in
                sectionView(section)
            }
        }
        .padding(.horizontal, side * 0.08)
        .padding(.top, side * 0.09)
        // Room for the wordmark below the text.
        .padding(.bottom, side * 0.15)
        .frame(width: side)
        .frame(minHeight: side, alignment: .top)
        .background {
            ZStack {
                LinearGradient(colors: [MyDayReportInk.top, MyDayReportInk.bottom], startPoint: .top, endPoint: .bottom)
                DIOctagram(innerRatio: 0.5)
                    .stroke(MyDayReportInk.ornament, lineWidth: 3)
                    .frame(width: side * 0.62, height: side * 0.62)
                    .opacity(0.10)
            }
        }
        .overlay(alignment: .bottom) {
            HStack(spacing: side * 0.014) {
                Image(systemName: "moon.stars.fill")
                    .font(.system(size: side * 0.026))
                Text(verbatim: text.footer)
                    .font(font(for: text.footer, side * 0.028, .semibold, serif: true))
            }
            .foregroundStyle(.white.opacity(0.75))
            .padding(.bottom, side * 0.06)
        }
        .environment(\.layoutDirection, text.rightToLeft ? .rightToLeft : .leftToRight)
    }

    private var head: some View {
        VStack(spacing: side * 0.016) {
            Text(verbatim: text.rightToLeft ? text.title : text.title.uppercased())
                .font(font(for: text.title, side * 0.028, .semibold))
                .tracking(text.rightToLeft ? 0 : side * 0.006)
                .foregroundStyle(MyDayReportInk.gold)
            if let name = text.name {
                Text(verbatim: name)
                    .font(font(for: name, side * 0.05, .semibold, serif: true))
                    .foregroundStyle(.white)
            }
            Text(verbatim: text.period)
                .font(font(for: text.period, side * 0.044, .bold, serif: true))
                .foregroundStyle(MyDayReportInk.cream)
            Text(verbatim: text.days)
                .font(font(for: text.days, side * 0.026, .medium))
                .foregroundStyle(MyDayReportInk.gold)
            Rectangle()
                .fill(MyDayReportInk.ornament)
                .frame(width: side * 0.16, height: 2)
                .padding(.top, side * 0.01)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
    }

    private func sectionView(_ section: MyDayReportText.Section) -> some View {
        VStack(alignment: .leading, spacing: side * 0.014) {
            Text(verbatim: section.title)
                .font(font(for: section.title, side * 0.032, .bold))
                .foregroundStyle(MyDayReportInk.gold)
            ForEach(section.rows) { row in
                HStack(alignment: .firstTextBaseline, spacing: side * 0.03) {
                    Text(verbatim: row.label)
                        .font(font(for: row.label, side * 0.028, .regular))
                        .foregroundStyle(MyDayReportInk.cream)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: side * 0.02)
                    Text(verbatim: row.value)
                        .font(font(for: row.value, side * 0.028, .semibold))
                        .foregroundStyle(.white)
                        .fixedSize()
                }
            }
            if let note = section.note {
                Text(verbatim: note)
                    .font(font(for: note, side * 0.028, .regular))
                    .foregroundStyle(MyDayReportInk.cream)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(side * 0.035)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: side * 0.028, style: .continuous)
                .fill(Color.white.opacity(0.07))
        )
        .overlay(
            RoundedRectangle(cornerRadius: side * 0.028, style: .continuous)
                .stroke(MyDayReportInk.ornament.opacity(0.35), lineWidth: 2)
        )
    }
}

enum MyDayReportRenderer {
    /// Renders the picture 1080 points wide and as tall as the report needs,
    /// at @2x as the share card. `@MainActor` because `ImageRenderer` is
    /// main-actor isolated.
    @MainActor
    static func image(for text: MyDayReportText) -> UIImage? {
        let renderer = ImageRenderer(content: MyDayReportPicture(text: text))
        renderer.proposedSize = ProposedViewSize(width: 1080, height: nil)
        renderer.scale = 2
        renderer.isOpaque = true
        return renderer.uiImage
    }
}
