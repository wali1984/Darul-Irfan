import SwiftUI

// Safety reports: what members reported (posts, stage chat messages, dua
// requests), for the Markaz's officers. Open, Resolved or Dismissed; each
// report shows its Halqah, reason, reporter, details and the reported text,
// and an open one is closed with Resolve or Dismiss and a note of the
// action taken (as the desktop app's Safety reports).

/// The reports a list shows.
enum MarkazModerationStatus: String, CaseIterable, Hashable {
    case open, resolved, dismissed

    var title: LocalizedStringKey {
        switch self {
        case .open: "Open (report status)"
        case .resolved: "Resolved"
        case .dismissed: "Dismissed"
        }
    }
}

/// Resolve or Dismiss, chosen on an open report.
struct MarkazModerationReview: Identifiable {
    let report: MarkazModerationReport
    /// "resolved" or "dismissed".
    let outcome: String

    var id: String { report.id + ":" + outcome }
    var resolves: Bool { outcome == "resolved" }
}

@MainActor
struct MarkazModerationView: View {
    let service: MemberGroupService

    @State private var status: MarkazModerationStatus = .open
    @State private var reports: [MarkazModerationReport]?
    @State private var loading = false
    @State private var failure: String?
    @State private var loadID = UUID()
    @State private var reviewing: MarkazModerationReview?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DISpacing.lg) {
                DISegmentedControl(items: MarkazModerationStatus.allCases, title: { $0.title }, selection: $status)
                Text("Reports members made about posts, messages and people.")
                    .diInterfaceFont(.footnote)
                    .foregroundStyle(DIColor.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
                content
            }
            .padding(DISpacing.md)
            .diResponsiveWidth()
        }
        .diScreenBackground()
        .navigationTitle("Safety reports")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: status) {
            reports = nil
            failure = nil
            await load()
        }
        .refreshable { await Task { await load() }.value }
        .sheet(item: $reviewing) { (review: MarkazModerationReview) in
            MarkazModerationReviewSheet(review: review, service: service) {
                Task { await load() }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if let reports {
            if loading { ProgressView().frame(maxWidth: .infinity) }
            if let failure {
                MarkazStateCard(failure: failure, loading: loading) { Task { await load() } }
            }
            if reports.isEmpty {
                DICard {
                    Text(status == .open ? LocalizedStringKey("No open reports.") : LocalizedStringKey("Nothing yet."))
                        .diInterfaceFont(.subheadline)
                        .foregroundStyle(DIColor.textMuted)
                }
            }
            ForEach(reports) { (report: MarkazModerationReport) in
                MarkazModerationCard(report: report, isOpen: status == .open) { (outcome: String) in
                    reviewing = MarkazModerationReview(report: report, outcome: outcome)
                }
            }
        } else {
            MarkazStateCard(failure: failure, loading: loading || failure == nil) { Task { await load() } }
        }
    }

    private func load() async {
        let requestID = UUID()
        loadID = requestID
        loading = true
        defer { if loadID == requestID { loading = false } }
        let wanted: MarkazModerationStatus = status
        do {
            let loaded = try await MarkazService(groups: service).moderationReports(status: wanted.rawValue)
            guard !Task.isCancelled, loadID == requestID, wanted == status else { return }
            reports = loaded
            failure = nil
        } catch is CancellationError {
            return
        } catch {
            if !Task.isCancelled, loadID == requestID { failure = MarkazText.loadFailure(error) }
        }
    }
}

/// One report: what was reported, why, by whom, and for an open one
/// Resolve and Dismiss.
private struct MarkazModerationCard: View {
    let report: MarkazModerationReport
    let isOpen: Bool
    let review: (String) -> Void

    @Environment(\.locale) private var locale

    private var heading: String {
        var parts: [String] = [CommunityReportReason.text(report.reason), CommunityReportKind.text(report.targetKind)]
        if !report.groupName.isEmpty { parts.append(report.groupName) }
        return parts.joined(separator: " \u{00b7} ")
    }

    private var reporterLine: String {
        let name: String = report.reporterName?.isEmpty == false ? (report.reporterName ?? "") : String(localized: "Someone")
        var line: String = String(localized: "Reported by \(name)")
        if let created = report.createdAt {
            line += " \u{00b7} " + GroupInvitationDate.text(created, locale: locale, includesTime: true)
        }
        return line
    }

    var body: some View {
        DICard {
            VStack(alignment: .leading, spacing: DISpacing.sm) {
                Text(verbatim: heading)
                    .diInterfaceFont(.subheadline, weight: .semibold)
                    .foregroundStyle(DIColor.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                preview
                if let details = report.details, !details.isEmpty {
                    Text(verbatim: details)
                        .diInterfaceFont(.subheadline)
                        .foregroundStyle(DIColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(verbatim: reporterLine)
                    .diInterfaceFont(.caption)
                    .foregroundStyle(DIColor.textMuted)
                if let note = report.reviewNote, !note.isEmpty {
                    Text("Action taken: \(note)")
                        .diInterfaceFont(.caption)
                        .foregroundStyle(DIColor.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if isOpen { actions }
            }
        }
    }

    @ViewBuilder
    private var preview: some View {
        if let text = report.targetPreview, !text.isEmpty {
            Text(verbatim: text)
                .diInterfaceFont(.subheadline)
                .foregroundStyle(DIColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, DISpacing.sm)
                .overlay(alignment: .leading) {
                    Rectangle().fill(DIColor.accent).frame(width: 3)
                }
        } else if report.targetUnavailable {
            Text("This item is no longer available")
                .diInterfaceFont(.footnote)
                .foregroundStyle(DIColor.textMuted)
        }
    }

    private var actions: some View {
        HStack(spacing: DISpacing.sm) {
            Button("Resolve") { review("resolved") }
                .buttonStyle(DICompactButtonStyle())
            Button("Dismiss") { review("dismissed") }
                .buttonStyle(DICompactButtonStyle(destructive: true))
        }
    }
}

/// Resolve or Dismiss: the action taken, required, then the outcome. A
/// failure stays on the sheet with its error, and the list behind it is
/// read again (a report another officer already closed leaves it).
@MainActor
private struct MarkazModerationReviewSheet: View {
    let review: MarkazModerationReview
    let service: MemberGroupService
    let onReviewed: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var note = ""
    @State private var working = false
    @State private var error: String?

    private var trimmedNote: String { note.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    Section {
                        TextField("What was done", text: $note, axis: .vertical)
                            .lineLimit(3...8)
                            .disabled(working)
                            .onChange(of: note) { _, value in
                                if value.count > CommunityReport.detailsLimit {
                                    note = String(value.prefix(CommunityReport.detailsLimit))
                                }
                            }
                    } footer: {
                        Text("Describe the action taken. It is kept with the report.")
                    }
                    if let error {
                        Section { Text(verbatim: error).foregroundStyle(DIColor.danger) }
                    }
                    Section {
                        Button(review.resolves ? LocalizedStringKey("Resolve") : LocalizedStringKey("Dismiss")) {
                            Task { await save() }
                        }
                        .buttonStyle(DIPrimaryButtonStyle())
                        .disabled(working || trimmedNote.isEmpty)
                    }
                }
                .listRowBackground(DIColor.surface)
            }
            .overlay { if working { ProgressView().padding().background(DIColor.surface, in: Capsule()) } }
            .scrollContentBackground(.hidden)
            .diScreenBackground()
            .tint(DIColor.actionForeground)
            .navigationTitle(review.resolves ? LocalizedStringKey("Resolve the report") : LocalizedStringKey("Dismiss the report"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.buttonStyle(DIToolbarButtonStyle())
                }
            }
        }
    }

    private func save() async {
        let text = trimmedNote
        guard !working, !text.isEmpty else { return }
        working = true
        error = nil
        defer { working = false }
        do {
            try await MarkazService(groups: service).reviewReport(review.report.id, status: review.outcome, note: text)
            onReviewed()
            dismiss()
        } catch is CancellationError {
            return
        } catch {
            self.error = MemberGroupError.actionDescription(for: error)
            onReviewed()
        }
    }
}
