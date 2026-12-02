import SwiftUI

// Report: a member tells the Silsila's officers about a Halqah post, a live
// stage chat message from someone else, or a dua request (App Review 1.2).
// The server keeps the report for the Markaz's Safety reports
// (Docs: pw/REPORT_BLOCK_CONTRACT.md). Offered from each item's own context
// menu, never as a new button on the page.

/// Why something is reported, as the server takes it.
enum CommunityReportReason: String, CaseIterable, Identifiable, Hashable, Sendable {
    case harassment, inappropriate, privacy, spam, other

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .harassment: "Harassment"
        case .inappropriate: "Inappropriate content"
        case .privacy: "Privacy"
        case .spam: "Spam"
        case .other: "Something else"
        }
    }

    /// The same words for a reason the server sent back (Safety reports).
    static func text(_ reason: String) -> String {
        switch reason {
        case "harassment": return String(localized: "Harassment")
        case "inappropriate": return String(localized: "Inappropriate content")
        case "privacy": return String(localized: "Privacy")
        case "spam": return String(localized: "Spam")
        case "other": return String(localized: "Something else")
        default: return reason
        }
    }
}

/// What is reported, as the server takes it.
enum CommunityReportKind: String, Sendable {
    case post
    case stageChat = "stage-chat"
    case dua

    /// What a report's item was, for the server's every kind (Safety reports).
    static func text(_ kind: String) -> String {
        switch kind {
        case "post": return String(localized: "Post")
        case "stage-chat": return String(localized: "Stage chat message")
        case "dua": return String(localized: "Dua request")
        case "chat": return String(localized: "Chat message")
        case "participant": return String(localized: "Participant")
        case "group": return String(localized: "Halqah")
        default: return kind
        }
    }
}

/// One item a member asked to report.
struct CommunityReportTarget: Identifiable, Equatable, Sendable {
    let groupID: String
    let kind: CommunityReportKind
    /// The item's `id` as the server sent it.
    let targetID: String
    /// A stage chat message's author, so the sheet can offer to hide them.
    var authorID: String? = nil
    var authorName: String? = nil

    var id: String { kind.rawValue + ":" + targetID }
}

enum CommunityReport {
    /// The longest details the server keeps.
    static let detailsLimit = 2000

    /// The request body of `POST /v1/groups/{groupID}/reports`. `requestID`
    /// is made once when the sheet opens and kept for every retry of the same
    /// report, so a lost answer files it once. Empty details are left out.
    static func payload(requestID: UUID, kind: CommunityReportKind, targetID: String,
                        reason: CommunityReportReason, details: String?) -> [String: Any] {
        var payload: [String: Any] = [
            "requestID": requestID.uuidString.lowercased(),
            "targetKind": kind.rawValue,
            "targetID": targetID,
            "reason": reason.rawValue
        ]
        let trimmed: String = details?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmed.isEmpty {
            payload["details"] = String(trimmed.prefix(detailsLimit))
        }
        return payload
    }
}

/// The Report sheet: the five reasons as one choice, optional details, and
/// Send. A failed send keeps the sheet, its error and its request id, so Send
/// tries the same report again.
@MainActor
struct CommunityReportSheet: View {
    let target: CommunityReportTarget
    let service: MemberGroupService
    /// After a stage chat message is reported: hides its author on this phone.
    var onHide: (@MainActor (CommunityReportTarget) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var requestID = UUID()
    @State private var reason: CommunityReportReason?
    @State private var details = ""
    @State private var working = false
    @State private var sent = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Group {
                    if sent {
                        sentSections
                    } else {
                        formSections
                    }
                }
                .listRowBackground(DIColor.surface)
            }
            .overlay { if working { ProgressView().padding().background(DIColor.surface, in: Capsule()) } }
            .scrollContentBackground(.hidden)
            .diScreenBackground()
            .tint(DIColor.actionForeground)
            .navigationTitle("Report")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(sent ? "Done" : "Cancel") { dismiss() }.buttonStyle(DIToolbarButtonStyle())
                }
            }
        }
    }

    // MARK: Before sending

    @ViewBuilder
    private var formSections: some View {
        Section {
            ForEach(CommunityReportReason.allCases) { item in
                CommunityReportReasonRow(reason: item, selected: reason == item) { reason = item }
                    .disabled(working)
            }
        }
        Section {
            TextField("Details (optional)", text: $details, axis: .vertical)
                .lineLimit(3...8)
                .disabled(working)
                .onChange(of: details) { _, value in
                    if value.count > CommunityReport.detailsLimit {
                        details = String(value.prefix(CommunityReport.detailsLimit))
                    }
                }
        }
        if let error {
            Section { Text(verbatim: error).foregroundStyle(DIColor.danger) }
        }
        Section {
            Button("Send") { Task { await send() } }
                .buttonStyle(DIPrimaryButtonStyle())
                .disabled(working || reason == nil)
        }
    }

    // MARK: After sending

    private var canHide: Bool {
        onHide != nil && target.kind == .stageChat && target.authorID != nil
    }

    @ViewBuilder
    private var sentSections: some View {
        Section {
            Label("Thank you. The Silsila's officers will review this report.", systemImage: "checkmark.circle.fill")
                .foregroundStyle(DIColor.primary)
        }
        if canHide {
            Section {
                Button("Hide this person") { hide() }
                    .buttonStyle(DISecondaryButtonStyle())
            } footer: {
                Text("You will no longer see messages from this person.")
            }
        }
    }

    // MARK: Behaviour

    private func hide() {
        onHide?(target)
        dismiss()
    }

    private func send() async {
        guard !working, !sent, let reason else { return }
        working = true
        error = nil
        defer { working = false }
        do {
            try await service.report(target.kind, targetID: target.targetID, reason: reason,
                                     details: details, requestID: requestID, in: target.groupID)
            sent = true
            DIHaptics.light()
        } catch is CancellationError {
            return
        } catch {
            self.error = MemberGroupError.actionDescription(for: error)
        }
    }
}

/// One reason: its words and a tick when chosen.
private struct CommunityReportReasonRow: View {
    let reason: CommunityReportReason
    let selected: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack(spacing: DISpacing.sm) {
                Text(reason.title)
                    .foregroundStyle(DIColor.textPrimary)
                Spacer(minLength: DISpacing.sm)
                if selected {
                    Image(systemName: "checkmark")
                        .foregroundStyle(DIColor.primary)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
