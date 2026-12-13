import SwiftUI
import FloraCore
import UniformTypeIdentifiers

@MainActor
struct ComposerView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let draft: Draft

    @State private var recipient: String
    @State private var cc: String
    @State private var bcc: String
    @State private var showCopies = false
    @State private var attachments: [DraftAttachment]
    @State private var importingAttachments = false
    @State private var importing = false
    @State private var attachmentImportTask: Task<Void, Never>?
    @State private var remotePreview: RemoteMailProposal?
    @State private var subject: String
    @State private var bodyText: String
    @State private var selectedTool: WritingTool = .proofread
    @State private var rewritePreview: RewritePreview?
    @State private var rewriteError: String?
    @State private var isRewriting = false
    @State private var rewriteCancelled = false
    @State private var rewriteTask: Task<Void, Never>?
    @State private var rewriteRequestID = UUID()
    @State private var acceptedRewrite: AcceptedRewrite?
    @State private var showDiscardConfirmation = false
    @State private var sendPreview: Draft?
    @State private var actionError: String?
    @State private var submissionAcknowledged = false
    @FocusState private var focusedField: Field?

    private enum Field: Hashable { case recipient, subject, body }
    private struct RewritePreview {
        let source: String
        let text: String
        let tool: WritingTool
        let providerLabel: String
        let providerIdentity: String
    }
    private struct AcceptedRewrite {
        let before: String
        let after: String
    }

    init(draft: Draft) {
        self.draft = draft
        _recipient = State(initialValue: draft.to)
        _cc = State(initialValue: draft.cc)
        _bcc = State(initialValue: draft.bcc)
        _showCopies = State(initialValue: !draft.cc.isEmpty || !draft.bcc.isEmpty)
        _attachments = State(initialValue: draft.attachments)
        _subject = State(initialValue: draft.subject)
        _bodyText = State(initialValue: draft.body)
    }

    private var editedDraft: Draft {
        var value = draft
        value.to = recipient.trimmingCharacters(in: .whitespacesAndNewlines)
        value.cc = cc; value.bcc = bcc; value.subject = subject; value.body = bodyText; value.attachments = attachments
        return value
    }

    private var isDirty: Bool {
        model.draftHasUnsavedChanges(editedDraft)
    }

    private var recipientIssue: String? {
        do {
            let all = try OutgoingMIMEComposer.addresses(recipient) + OutgoingMIMEComposer.addresses(cc) + OutgoingMIMEComposer.addresses(bcc)
            if all.isEmpty { return "Add a recipient to send." }
            return all.count > 100 ? "Use up to 100 recipients in total." : nil
        } catch { return "Check the addresses and separate them with commas." }
    }

    private var missingContent: String? {
        if let recipientIssue { return recipientIssue }
        if subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Add a subject to send." }
        if bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Write a message to send." }
        return nil
    }

    private var canSend: Bool {
        !submissionAcknowledged && model.canSend(editedDraft) && !importing && missingContent == nil
    }

    private var draftStatus: String {
        if submissionAcknowledged { return model.canSendDemo(editedDraft) ? "Demo send completed" : "Submitted to mail service" }
        let saved = model.state.drafts.first(where: { $0.id == draft.id }) ?? draft
        if saved.deliveryState == .outcomeUnknown || saved.draftSyncStatus == .outcomeUnknown { return "Outcome unknown · Review Activity" }
        if saved.deliveryState == .sending { return "Submitting…" }
        if saved.deliveryState == .sent { return "Submitted to mail service" }
        if isDirty { return "Unsaved changes" }
        return saved.draftSyncStatus == .synced ? "Draft synced" : "Local draft"
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            GeometryReader { space in
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(spacing: 0) {
                            addressFields
                            Divider()
                            messageEditor
                            attachmentBar
                            if model.state.preferences.researchMode == .hybrid {
                                Divider()
                                writingAssistance
                            }
                            if let acceptedRewrite, bodyText == acceptedRewrite.after {
                                Button("Undo Rewrite") {
                                    bodyText = acceptedRewrite.before
                                    self.acceptedRewrite = nil
                                    model.recordResearch(.undo)
                                }
                                .disabled(submissionAcknowledged)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, FloraUI.sheetPadding).padding(.bottom, 12)
                            }
                        }
                        .floraControls(.regular)
                        .frame(minHeight: space.size.height)
                    }
                    .onChange(of: isRewriting) { _, generating in
                        if !generating { scroll.scrollTo("writingAssistance", anchor: .bottom) }
                    }
                }
            }
            .background(Color.floraSurface)
            Divider()
            footer
        }
        .frame(minWidth: 360, idealWidth: 680, minHeight: 440, idealHeight: 640)
        .background(Color(nsColor: .windowBackgroundColor))
        .interactiveDismissDisabled(isDirty)
        .useApplicationTerminationPolicy()
        .alert("Save changes to this draft?", isPresented: $showDiscardConfirmation) {
            Button("Save Draft") { saveAndClose() }
            Button("Discard Changes", role: .destructive) { closeWithoutSaving() }
            Button("Keep Editing", role: .cancel) {}
        } message: {
            Text("Your edits have not been saved. Any previously saved version will remain in Drafts.")
        }
        .sheet(item: $sendPreview) { preview in
            DemoSendConfirmation(draft: preview) {
                if model.sendDraft(preview) {
                    acknowledgeSubmission()
                    sendPreview = nil
                    closeWithoutSaving()
                    return nil
                }
                return takeActionError()
            }
        }
        .sheet(item: $remotePreview) { proposal in
            RemoteActionPreview(proposal: proposal) {
                if case .sendDraft = proposal.action {
                    acknowledgeSubmission()
                    closeWithoutSaving()
                }
            }.environment(model)
        }
        .fileImporter(isPresented: $importingAttachments, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            guard !submissionAcknowledged else { return }
            importing = true
            attachmentImportTask?.cancel()
            attachmentImportTask = Task { @MainActor in
                defer { importing = false }
                do {
                    for url in try result.get() {
                        let file = try await model.accountController.importAttachment(url, draft: editedDraft)
                        try Task.checkCancellation()
                        attachments.append(file)
                    }
                } catch is CancellationError {} catch { actionError = error.localizedDescription }
            }
        }
        .onChange(of: attachments) { _, _ in model.updateEditorDraft(editedDraft, isDirty: isDirty) }
        .onAppear {
            focusedField = recipient.isEmpty ? .recipient : .body
            actionError = model.editorRecoveryError
            model.updateEditorDraft(editedDraft, isDirty: isDirty)
        }
        .onChange(of: [recipient, cc, bcc, subject, bodyText]) { _, _ in
            // Keep the current text available to the app's close/quit policy.
            // It remains an unsaved edit until the user chooses Save Draft.
            model.updateEditorDraft(editedDraft, isDirty: isDirty)
        }
        .onDisappear {
            rewriteTask?.cancel()
            attachmentImportTask?.cancel()
            model.editorDidDisappear(id: draft.id)
        }
        .onChange(of: model.aiRequestIdentity) { _, _ in
            rewriteTask?.cancel()
            rewriteRequestID = UUID()
            isRewriting = false
            rewritePreview = nil
            rewriteError = nil
            rewriteCancelled = false
        }
        .accessibilityIdentifier("mailComposer")
    }

    private var header: some View {
        HStack(spacing: 12) {
            FloraSheetHeader(draft.replyToMessageID == nil ? "New Message" : "Reply",
                             systemImage: draft.replyToMessageID == nil ? "square.and.pencil" : "arrowshape.turn.up.left")
                .fixedSize()
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 2) {
                if let address = model.state.accounts.first(where: { $0.id == draft.accountID })?.address.email {
                    Text(address).lineLimit(1).truncationMode(.middle).help(address)
                }
                Text(draftStatus).font(.callout).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.trailing)
        }
        .padding(FloraUI.sheetPadding)
    }

    private var addressFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text("To").frame(width: 50, alignment: .leading)
                TextField("Email addresses", text: $recipient)
                    .focused($focusedField, equals: .recipient)
                    .accessibilityLabel("To")
                if cc.isEmpty && bcc.isEmpty {
                    Button(showCopies ? "Hide Cc, Bcc" : "Cc, Bcc") { showCopies.toggle() }
                        .buttonStyle(.link).font(.callout).fixedSize()
                }
            }
            if showCopies {
                HStack(spacing: 10) {
                    Text("Cc").frame(width: 50, alignment: .leading)
                    TextField("Additional recipients", text: $cc).accessibilityLabel("Cc")
                }
                HStack(spacing: 10) {
                    Text("Bcc").frame(width: 50, alignment: .leading)
                    TextField("Hidden recipients", text: $bcc).accessibilityLabel("Bcc")
                }
            }
            Divider()
            HStack(spacing: 10) {
                Text("Subject").frame(width: 50, alignment: .leading)
                TextField("Add a subject", text: $subject)
                    .font(.body.weight(.medium))
                    .focused($focusedField, equals: .subject)
                    .accessibilityLabel("Subject")
            }
        }
        .textFieldStyle(.plain)
        .padding(.horizontal, FloraUI.sheetPadding).padding(.vertical, 12)
        .disabled(submissionAcknowledged)
    }

    private var messageEditor: some View {
        TextEditor(text: $bodyText)
            .font(.system(size: 14))
            .lineSpacing(3)
            .scrollContentBackground(.hidden)
            .overlay(alignment: .topLeading) {
                if bodyText.isEmpty {
                    Text("Write your message…").font(.system(size: 14)).foregroundStyle(.tertiary)
                        .padding(.leading, 5).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .padding(.horizontal, FloraUI.sheetPadding - 5).padding(.vertical, 12)
            .frame(minHeight: 128, maxHeight: .infinity)
            .focused($focusedField, equals: .body)
            .accessibilityLabel("Message body")
            .accessibilityIdentifier("composerBody")
            .disabled(submissionAcknowledged)
    }

    private var attachmentBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button { importingAttachments = true } label: { Label("Attach Files…", systemImage: "paperclip") }
                    .disabled(importing || submissionAcknowledged)
                if importing { ProgressView().controlSize(.small) }
                Text("2 MiB per file · 8 MiB total").font(.callout).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            if !attachments.isEmpty {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(attachments) { file in
                            HStack(spacing: 6) {
                                Text(file.name).font(.callout).lineLimit(1).truncationMode(.middle)
                                    .frame(maxWidth: 200).help(file.name)
                                Button { attachments.removeAll { $0.id == file.id } } label: { Image(systemName: "xmark.circle") }
                                    .buttonStyle(.plain).help("Remove \(file.name)")
                                    .accessibilityLabel("Remove \(file.name)")
                                    .disabled(submissionAcknowledged)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Color.floraTint, in: FloraUI.controlShape)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, FloraUI.sheetPadding).padding(.bottom, 12)
    }

    private var writingAssistance: some View {
        VStack(alignment: .leading, spacing: 10) {
            writingTools.disabled(submissionAcknowledged)
            if isRewriting {
                Text(model.state.preferences.aiMode == .local ? "Generating a preview on this Mac. You can keep editing." : "Preparing a Demo AI preview. You can keep editing.")
                    .font(.callout).foregroundStyle(.secondary)
            } else if let preview = rewritePreview {
                previewSection(preview)
            } else if let rewriteError {
                Label(rewriteError, systemImage: "exclamationmark.circle")
                    .font(.callout).foregroundStyle(.secondary)
                HStack {
                    Button("Retry") { generateRewrite() }.disabled(submissionAcknowledged)
                    if model.state.preferences.aiMode == .local {
                        SettingsLink { Text("Configure Local AI") }
                    }
                }
            } else if rewriteCancelled {
                Text("Preview cancelled. Your draft is unchanged.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, FloraUI.sheetPadding).padding(.vertical, 12)
        .id("writingAssistance")
    }

    private var writingTools: some View {
        HStack(spacing: 8) {
            ViewThatFits(in: .horizontal) {
                Label("Writing Tools", systemImage: "pencil.line").font(.body.weight(.medium))
                Image(systemName: "pencil.line").accessibilityLabel("Writing Tools")
            }
            .foregroundStyle(Color.floraAccent)
            Picker("Writing style", selection: $selectedTool) {
                ForEach(WritingTool.allCases) { tool in Text(tool.rawValue).tag(tool) }
            }
            .labelsHidden().frame(width: 128)
            .disabled(!model.aiEnabled || isRewriting)
            if isRewriting {
                ProgressView().controlSize(.small)
                Button("Cancel") {
                    rewriteTask?.cancel()
                    rewriteRequestID = UUID()
                    isRewriting = false
                    rewriteCancelled = true
                }
            } else {
                Button("Preview") { generateRewrite() }
                    .disabled(!model.aiEnabled || bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("previewRewrite")
            }
            Spacer(minLength: 0)
            if !model.aiEnabled {
                Text("AI is off").font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func previewSection(_ preview: RewritePreview) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("\(preview.tool.rawValue) preview").font(.body.weight(.medium))
                Spacer()
                Text("Generated by \(preview.providerLabel)")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ScrollView {
                Text(preview.text)
                    .font(.system(size: 14)).lineSpacing(3).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            .frame(height: 112)
            .background(Color.floraTint, in: FloraUI.panelShape)
            if bodyText != preview.source {
                Text("Your message changed. Select Preview again to update the suggestion.")
                    .font(.callout).foregroundStyle(.secondary)
            } else if !model.canAcceptAISuggestions {
                Text("Level 1 allows previews only. Change the assistance level to apply a suggestion.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Button("Replace") { acceptRewrite(preview, insert: false) }
                    .disabled(!canAccept(preview))
                    .accessibilityIdentifier("acceptRewrite")
                Button("Insert Below") { acceptRewrite(preview, insert: true) }
                    .disabled(!canAccept(preview))
                Button("Cancel") { rewritePreview = nil; model.recordResearch(.aiRejected) }
                    .accessibilityLabel("Cancel preview")
            }
        }
        .accessibilityIdentifier("rewritePreview")
    }

    private var deliveryNote: String {
        if model.canSendDemo(editedDraft) { return "Demo only. No email leaves this Mac." }
        if model.canSend(editedDraft) { return "Real email. You’ll review it before sending." }
        return "Save locally. Check account access or Activity before sending."
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let recoveryError = model.editorRecoveryError, recoveryError != actionError {
                Label(recoveryError, systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(.secondary)
            }
            if let actionError {
                Label(actionError, systemImage: "exclamationmark.circle")
                    .font(.callout).foregroundStyle(.red)
            }
            if !submissionAcknowledged { deliveryHints }
            #if compiler(>=6.2)
            if #available(macOS 26.0, *) {
                GlassEffectContainer(spacing: 6) {
                    footerActions(primary: .glassProminent)
                        .buttonStyle(.glass)
                        .tint(nil as Color?)
                }
            } else {
                footerActions(primary: .borderedProminent)
            }
            #else
            footerActions(primary: .borderedProminent)
            #endif
        }
        .padding(.horizontal, FloraUI.sheetPadding).padding(.vertical, 12)
    }

    private func footerActions(primary: some PrimitiveButtonStyle) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                closeButton
                draftButtons
                Spacer(minLength: 0)
                sendButton.buttonStyle(primary)
            }
            VStack(spacing: 8) {
                HStack { draftButtons; Spacer() }
                HStack { closeButton; Spacer(); sendButton.buttonStyle(primary) }
            }
        }
        .floraBarControls()
    }

    private var deliveryHints: some View {
        let note = Text(deliveryNote)
        return Group {
            if let missingContent {
                ViewThatFits(in: .horizontal) {
                    HStack { note; Spacer(); Text(missingContent) }
                    VStack(alignment: .leading, spacing: 3) { note; Text(missingContent) }
                }
            } else {
                note
            }
        }
        .font(.callout).foregroundStyle(.secondary)
    }

    private var closeButton: some View {
        Button(submissionAcknowledged ? "Close" : "Cancel") {
            if isDirty && !submissionAcknowledged { showDiscardConfirmation = true } else { closeWithoutSaving() }
        }
        .keyboardShortcut(.cancelAction)
    }

    @ViewBuilder private var draftButtons: some View {
        Button("Save Draft") { saveAndClose() }
            .keyboardShortcut("s", modifiers: .command)
            .disabled(submissionAcknowledged)
        if model.state.accounts.first(where: { $0.id == draft.accountID })?.isRemote == true {
            Button("Sync Draft") { prepareRemote(send: false) }
                .disabled(submissionAcknowledged || !model.canSend(editedDraft) || importing)
        }
    }

    private var sendButton: some View {
        Button(model.canSendDemo(editedDraft) ? "Send Demo" : "Send") {
            actionError = nil
            if model.canSendDemo(editedDraft) { sendPreview = editedDraft }
            else { prepareRemote(send: true) }
        }
        .tint(Color.floraAction)
        .keyboardShortcut(.return, modifiers: .command)
        .disabled(!canSend)
    }

    private func prepareRemote(send: Bool) {
        actionError = nil
        do { remotePreview = try model.prepareRemoteDraft(editedDraft, send: send) }
        catch { actionError = error.localizedDescription; model.errorMessage = nil }
    }

    private func generateRewrite() {
        guard !submissionAcknowledged else { return }
        rewriteTask?.cancel()
        let source = bodyText
        let tool = selectedTool
        let providerLabel = model.aiLabel
        let providerIdentity = model.aiRequestIdentity
        let requestID = UUID()
        rewriteRequestID = requestID
        rewritePreview = nil
        rewriteError = nil
        rewriteCancelled = false
        isRewriting = true
        rewriteTask = Task { @MainActor in
            do {
                let result = try await model.rewrite(source, tool: tool, replyToMessageID: draft.replyToMessageID, accountID: draft.accountID)
                guard !Task.isCancelled, rewriteRequestID == requestID,
                      providerIdentity == model.aiRequestIdentity else { return }
                rewritePreview = RewritePreview(source: source, text: result, tool: tool,
                                                providerLabel: providerLabel, providerIdentity: providerIdentity)
            } catch {
                guard !Task.isCancelled, rewriteRequestID == requestID,
                      providerIdentity == model.aiRequestIdentity else { return }
                rewriteError = "Writing assistance unavailable: \(error.localizedDescription)"
            }
            isRewriting = false
        }
    }

    private func acceptRewrite(_ preview: RewritePreview, insert: Bool) {
        guard canAccept(preview) else { return }
        let replacement = insert ? bodyText + "\n\n" + preview.text : preview.text
        acceptedRewrite = AcceptedRewrite(before: bodyText, after: replacement)
        bodyText = replacement
        model.recordResearch(.aiAccepted)
        rewritePreview = nil
        focusedField = .body
    }

    private func canAccept(_ preview: RewritePreview) -> Bool {
        !submissionAcknowledged && model.canAcceptAISuggestions && bodyText == preview.source && preview.providerIdentity == model.aiRequestIdentity
    }

    private func acknowledgeSubmission() {
        submissionAcknowledged = true
        rewriteTask?.cancel(); rewriteRequestID = UUID(); isRewriting = false
        rewritePreview = nil; acceptedRewrite = nil
        attachmentImportTask?.cancel(); importing = false
    }

    private func saveAndClose() {
        actionError = nil
        if model.finishEditorClose(editedDraft, decision: .save) { dismiss() }
        else { actionError = takeActionError() }
    }

    private func closeWithoutSaving() {
        actionError = nil
        if model.finishEditorClose(editedDraft, decision: submissionAcknowledged ? .sent : .discard) { dismiss() }
        else { actionError = takeActionError() }
    }

    private func takeActionError() -> String {
        let message = model.errorMessage ?? "The operation could not be completed. Your text is still available here."
        // Present write failures in the active sheet, where the user can act on
        // them, instead of asking the obscured main window to present an alert.
        model.errorMessage = nil
        return message
    }
}

@MainActor
private struct DemoSendConfirmation: View {
    @Environment(\.dismiss) private var dismiss
    let draft: Draft
    let onSend: () -> String?
    @State private var isSending = false
    @State private var sendError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            FloraSheetHeader("Send this demo message?", systemImage: "paperplane")
            Text("A copy will appear in Sent on this Mac. No email will be delivered.")
                .foregroundStyle(.secondary)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                        if !draft.to.isEmpty { GridRow { Text("To").foregroundStyle(.secondary); Text(draft.to) } }
                        if !draft.cc.isEmpty { GridRow { Text("Cc").foregroundStyle(.secondary); Text(draft.cc) } }
                        if !draft.bcc.isEmpty { GridRow { Text("Bcc").foregroundStyle(.secondary); Text(draft.bcc) } }
                        GridRow { Text("Subject").foregroundStyle(.secondary); Text(draft.subject).fontWeight(.medium) }
                    }
                    ForEach(draft.attachments) { file in
                        Label(file.name, systemImage: "paperclip").font(.callout)
                    }
                    Divider()
                    Text(draft.body).font(.system(size: 14)).lineSpacing(3)
                }
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 150, idealHeight: 280, maxHeight: 400)
            Divider()
            if let sendError {
                Label(sendError, systemImage: "exclamationmark.circle")
                    .font(.callout).foregroundStyle(.red)
            }
            ViewThatFits(in: .horizontal) {
                HStack { editButton; Spacer(); confirmButton }
                VStack(alignment: .trailing, spacing: 8) { confirmButton; editButton }
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .floraControls()
        }
        .padding(FloraUI.sheetPadding)
        .frame(minWidth: 360, idealWidth: 540)
        .useApplicationTerminationPolicy()
    }

    private var editButton: some View {
        Button("Keep Editing") { dismiss() }.keyboardShortcut(.cancelAction)
            .disabled(isSending)
    }

    private var confirmButton: some View {
        Button("Confirm Demo Send") {
            guard !isSending else { return }
            isSending = true
            sendError = onSend()
            if sendError != nil { isSending = false }
        }
        .floraPrimaryAction()
        .disabled(isSending)
        .accessibilityIdentifier("confirmDemoSend")
    }
}
