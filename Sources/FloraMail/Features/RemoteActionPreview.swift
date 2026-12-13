import SwiftUI
import FloraCore

/// Human confirmation is bound to an immutable proposal and its source version.
struct RemoteActionPreview: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let proposal: RemoteMailProposal
    var onCompleted: (() -> Void)?
    @State private var executing = false
    @State private var failure: String?

    private var draft: Draft? {
        switch proposal.action {
        case .sendDraft(let id), .syncDraft(let id): model.state.drafts.first { $0.id == id }
        default: nil
        }
    }
    private var messageIDs: [UUID] {
        switch proposal.action {
        case .markRead(let ids, _), .flag(let ids, _), .archive(let ids), .move(let ids, _): ids
        default: []
        }
    }
    private var title: String {
        let target = messageIDs.count == 1 ? "this message" : "these messages"
        return switch proposal.action {
        case .sendDraft: "Send this message?"
        case .syncDraft: "Sync this draft to your account?"
        case .archive: "Archive \(target)?"
        case .move: "Move \(target)?"
        case .markRead(_, let read): "Mark \(target) as \(read ? "read" : "unread")?"
        case .flag(_, let flag): flag ? "Flag \(target)?" : "Unflag \(target)?"
        }
    }
    private var actionNote: String {
        switch proposal.action {
        case .sendDraft: "You can’t undo sending. Check Activity for the result."
        case .syncDraft: "This saves a copy on the mail server without sending it. Check Activity for the result."
        case .archive, .move: "Activity records this change. Flora can’t undo it."
        case .markRead, .flag:
            proposal.undoesRecordID == nil
                ? "Activity records this change and offers Undo when available."
                : "This reverses the earlier change and adds a record to Activity."
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            FloraSheetHeader(title, systemImage: proposal.action.isSend ? "paperplane" : "envelope")
            VStack(alignment: .leading, spacing: 4) {
                Text(model.state.accounts.first { $0.id == proposal.accountID }?.address.email ?? "Account unavailable")
                    .font(.headline).foregroundStyle(Color.floraAccent).textSelection(.enabled)
                Text("This affects your real account only after you confirm.").foregroundStyle(.secondary)
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if proposal.origin == .ai {
                        Text("This suggestion came from AI. Review it before confirming.").foregroundStyle(.secondary)
                    }
                    if let draft {
                        if !draft.to.isEmpty { LabeledContent("To", value: draft.to) }
                        if !draft.cc.isEmpty { LabeledContent("Cc", value: draft.cc) }
                        if !draft.bcc.isEmpty { LabeledContent("Bcc", value: draft.bcc) }
                        LabeledContent("Subject", value: draft.subject.isEmpty ? "(No subject)" : draft.subject)
                        ForEach(draft.attachments) { file in
                            Label("\(file.name) · \(ByteCountFormatter.string(fromByteCount: Int64(file.size), countStyle: .file))", systemImage: "paperclip").font(.callout)
                        }
                        Divider()
                        Text(draft.body).font(.system(size: 14)).lineSpacing(3)
                    } else if proposal.action.draftID != nil {
                        Text("This draft is no longer available. Close this preview and check Drafts.")
                    } else {
                        if case .move(_, let folder) = proposal.action { LabeledContent("Destination", value: folder.name) }
                        ForEach(messageIDs, id: \.self) { id in
                            if let message = model.state.messages.first(where: { $0.id == id && $0.accountID == proposal.accountID }) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(message.subject.isEmpty ? "(No subject)" : message.subject).font(.headline)
                                    Text(message.from.email).font(.callout).foregroundStyle(.secondary)
                                }
                            } else {
                                Text("This message is no longer available. Close this preview and check your mailbox.")
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            }
            .frame(minHeight: 80, idealHeight: draft == nil ? 152 : 280, maxHeight: 420)
            Divider()
            Text(actionNote).font(.callout).foregroundStyle(.secondary)
            if let failure { Label(failure, systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(.red) }
            if executing { HStack { ProgressView().controlSize(.small); Text("Waiting for the mail service…").font(.callout) } }
            HStack {
                Button(failure == nil ? "Cancel" : "Close") { dismiss() }.keyboardShortcut(.cancelAction).disabled(executing)
                Spacer()
                Button("Confirm") {
                    executing = true
                    Task { @MainActor in
                        failure = await model.executeRemote(proposal)
                        executing = false
                        if failure == nil { dismiss(); onCompleted?() }
                    }
                }.floraPrimaryAction().disabled(executing || failure != nil)
                // A failed proposal is never automatically retried. New proposals
                // go through current-state checks; uncertain sends need recovery.
            }
            .floraControls()
        }
        .padding(FloraUI.sheetPadding)
        .frame(minWidth: 360, idealWidth: 540)
        .interactiveDismissDisabled(executing)
        .accessibilityIdentifier("remoteActionPreview")
    }
}
