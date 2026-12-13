import SwiftUI
import FloraCore

@MainActor
struct ReaderView: View {
    @Environment(AppModel.self) private var model
    let message: MailMessage

    @State private var summary: MessageSummary?
    @State private var classification: ClassificationSuggestion?
    @State private var actionItems: [ActionItem] = []
    @State private var suggestedReplies: [SuggestedReply] = []
    @State private var summaryError: String?
    @State private var summaryUnavailable = false
    @State private var assistanceErrors: [String] = []
    @State private var isLoading = false
    @State private var loadingStage = "Preparing summary…"
    @State private var assistanceTask: Task<Void, Never>?
    @State private var activeRequestID = UUID()
    @State private var activeSourceIdentity = ""
    @State private var wasCancelled = false
    @State private var showOriginal = false
    @State private var showHTML = false
    @State private var originalVisibilityWasChosen = false
    @State private var showSources = false
    @State private var ignoredClassification = false
    @State private var retryID = UUID()

    private var currentMessage: MailMessage {
        model.state.messages.first(where: { $0.id == message.id }) ?? message
    }

    private var requestID: String {
        let categories = model.state.categories.map { "\($0.id):\($0.name)" }.joined(separator: ",")
        let assignedCategory = currentMessage.categoryID?.uuidString ?? "uncategorized"
        // Keep the task tied to the source content as well as its ID. A cached
        // message can be refreshed in place without changing the selection.
        return "\(message.id)-\(currentMessage.from.name)-\(currentMessage.from.email)-\(currentMessage.subject)-\(currentMessage.body)-\(assignedCategory)-\(model.aiRequestIdentity)-\(categories)-\(retryID)"
    }

    private var account: MailAccount? {
        model.state.accounts.first { $0.id == currentMessage.accountID }
    }

    private var isReadOnly: Bool { model.isReadOnly(currentMessage) }
    private var isRemote: Bool { account?.isRemote == true }

    private var canDownloadAttachments: Bool {
        account?.credentialReference != nil && account?.status != .disconnected && account?.status != .reauthenticationRequired
    }

    private var threadMessages: [MailMessage] {
        model.state.messages.filter {
            $0.accountID == currentMessage.accountID && $0.threadID == currentMessage.threadID
        }.sorted { $0.date < $1.date }
    }

    var body: some View {
        GeometryReader { geometry in
            let margin: CGFloat = geometry.size.width < 500 ? 16 : 32
            let reader = ScrollView {
                messageContent
                    .floraControls(.regular)
                    .frame(maxWidth: 680, alignment: .leading)
                    .padding(.horizontal, margin)
                    .padding(.vertical, 24)
                    .frame(maxWidth: .infinity)
            }
            let insetReader = reader.safeAreaInset(edge: .bottom, spacing: 0) {
                replyBar(primary: .borderedProminent, secondary: .bordered)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity)
                    .background(.bar)
            }
            #if compiler(>=6.2)
            if #available(macOS 26.0, *) {
                reader.safeAreaBar(edge: .bottom, spacing: 0) {
                    GlassEffectContainer(spacing: 6) {
                        replyBar(primary: .glassProminent, secondary: .glass)
                    }
                    .tint(nil as Color?)
                    .padding(.horizontal, margin)
                    .padding(.vertical, 10)
                }
                .scrollEdgeEffectStyle(.soft, for: .bottom)
            } else {
                insetReader
            }
            #else
            insetReader
            #endif
        }
        .background(Color.floraSurface)
        .task(id: requestID) {
            let task = Task { await loadAssistance() }
            assistanceTask = task
            await withTaskCancellationHandler {
                await task.value
            } onCancel: {
                task.cancel()
            }
        }
        .onChange(of: message.id) { _, _ in
            showOriginal = !model.embeddedAIEnabled
            showHTML = false
            originalVisibilityWasChosen = false
            showSources = false
        }
        .onDisappear { assistanceTask?.cancel() }
        .accessibilityIdentifier("messageReader")
    }

    private var messageContent: some View {
        VStack(alignment: .leading, spacing: 20) {
            messageHeader
            if model.embeddedAIEnabled { summarySection }
            else { Divider() }
            originalSection
            if model.embeddedAIEnabled {
                Divider()
                classificationSection
                actionSection
                replySection
                if !assistanceErrors.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(assistanceErrors, id: \.self) { error in
                            Label(error, systemImage: "exclamationmark.circle")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        Button("Retry AI Assistance") { retryID = UUID() }
                            .disabled(isLoading)
                    }
                }
                PersonalContextView(message: currentMessage)
            }
            if threadMessages.count > 1 || isRemote { threadSection }
        }
    }

    private func replyBar(primary: some PrimitiveButtonStyle, secondary: some PrimitiveButtonStyle) -> some View {
        let actions = HStack(spacing: 8) {
            Button { model.compose(replyTo: currentMessage) } label: {
                Label("Reply", systemImage: "arrowshape.turn.up.left")
            }
            .buttonStyle(primary)
            .tint(.floraAction)
            Button { model.compose(replyTo: currentMessage, replyAll: true) } label: {
                Label("Reply All", systemImage: "arrowshape.turn.up.left.2")
            }
            Button { model.compose(replyTo: currentMessage, forward: true) } label: {
                Label("Forward", systemImage: "arrowshape.turn.up.right")
            }
        }
        .buttonStyle(secondary)
        return ViewThatFits(in: .horizontal) {
            actions
            actions.labelStyle(.titleOnly)
        }
        .floraBarControls()
    }

    private var accountStatus: String {
        guard let account else { return "Unavailable" }
        guard account.isRemote else { return "Demo · On this Mac" }
        if account.status != .connected { return account.status.title }
        return isReadOnly ? "Read-only" : "Changes require confirmation"
    }

    private var messageHeader: some View {
        VStack(alignment: .leading, spacing: 14) {
            let mailbox = Label(account?.address.email ?? "Account unavailable", systemImage: "tray").textSelection(.enabled)
            ViewThatFits(in: .horizontal) {
                HStack { mailbox; Spacer(); if account != nil { Text(accountStatus) } }
                VStack(alignment: .leading, spacing: 4) { mailbox; if account != nil { Text(accountStatus) } }
            }
            .font(.callout).foregroundStyle(.secondary)
            .accessibilityIdentifier("readerAccountIdentity")
            Text(currentMessage.displaySubject)
                .font(.system(size: 22, weight: .semibold))
                .lineSpacing(2)
                .textSelection(.enabled)
                .accessibilityAddTraits(.isHeader)
            HStack(alignment: .top, spacing: 12) {
                SenderAvatar(name: currentMessage.displaySender, size: 40)
                VStack(alignment: .leading, spacing: 4) {
                    let sender = Text(currentMessage.displaySender).font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.primary)
                    let date = Text(currentMessage.date, format: .dateTime.year().month(.abbreviated).day().hour().minute())
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline) { sender; Spacer(); date }
                        VStack(alignment: .leading, spacing: 4) { sender; date }
                    }
                    if !currentMessage.from.email.isEmpty && currentMessage.from.email != currentMessage.displaySender {
                        Text(currentMessage.from.email)
                    }
                    if !currentMessage.to.isEmpty {
                        let recipients = currentMessage.to.map(\.email)
                        Text(recipients.count == 1 && recipients.first == account?.address.email ? "To me" : "To: " + recipients.joined(separator: ", "))
                    }
                    if !currentMessage.cc.isEmpty {
                        Text("Cc: " + currentMessage.cc.map(\.email).joined(separator: ", "))
                    }
                    if !currentMessage.replyTo.isEmpty && currentMessage.replyTo.map(\.email) != [currentMessage.from.email] {
                        Text("Reply-To: " + currentMessage.replyTo.map(\.email).joined(separator: ", "))
                    }
                }
                .font(.callout).foregroundStyle(.secondary)
                .textSelection(.enabled)
            }
            HStack(spacing: 8) {
                categoryMenu
                Spacer()
                if currentMessage.isFlagged {
                    Label("Flagged", systemImage: "flag.fill").labelStyle(.iconOnly)
                        .foregroundStyle(.orange).help("Flagged")
                }
                Menu {
                    MessageMenuActions(message: currentMessage)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.body.weight(.semibold))
                        .frame(width: 16, height: 16)
                }
                .menuStyle(.button)
                .buttonStyle(.bordered)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("Message Actions")
                .disabled(isReadOnly)
                .help(isReadOnly ? "Mailbox actions are unavailable. You can still change local categories." : "Message actions")
            }
            .floraControls()
        }
    }

    private var categoryMenu: some View {
        let selected = model.state.categories.first { $0.id == currentMessage.categoryID }
        return Menu {
            Picker("Category", selection: Binding<UUID?>(
                get: { currentMessage.categoryID },
                set: { id in
                    let name = model.state.categories.first { $0.id == id }?.name
                    let note = name.map { "Set local category to \($0) for “\(currentMessage.subject)”." }
                        ?? "Removed local category from “\(currentMessage.subject)”."
                    model.perform(ProposedAction(type: .classify(messageID: message.id, categoryID: id), explanation: note))
                }
            )) {
                Text("Uncategorized").tag(nil as UUID?)
                ForEach(model.state.categories) { category in
                    Text(category.name).tag(Optional(category.id))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            Label(selected?.name ?? "Uncategorized", systemImage: "tag")
                .lineLimit(1)
                .frame(minHeight: 16)
        }
        .menuStyle(.button)
        .buttonStyle(.bordered)
        .frame(maxWidth: 200, alignment: .leading)
        .help("Change this message’s category on this Mac")
    }

    private var summarySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            let heading = Label("At a glance", systemImage: "sparkles")
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.floraAccent)
            let provider = Text(summary.map { "Generated by \($0.provider)" } ?? model.aiLabel)
                .font(.callout).foregroundStyle(.secondary)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) { heading; Spacer(); provider }
                VStack(alignment: .leading, spacing: 4) { heading; provider }
            }
            if isLoading {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(loadingStage).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Cancel AI") { cancelAssistance() }
                }
                .accessibilityIdentifier("aiProcessing")
            }
            if let summary {
                if !summary.headline.isEmpty && summary.headline != currentMessage.subject {
                    Text(summary.headline).font(.body.weight(.medium)).textSelection(.enabled)
                } else if summary.facts.isEmpty {
                    Text("No key points found. Open the original email to read the message.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                ForEach(summary.facts) { fact in
                    HStack(alignment: .top, spacing: 10) {
                        Circle().fill(Color.floraAccent).frame(width: 5, height: 5).padding(.top, 6)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(fact.text).font(.system(size: 14)).lineSpacing(3).textSelection(.enabled)
                            if showSources {
                                Text("“\(fact.sourceQuote)”")
                                    .font(.callout).foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                                Button("View Source Email") {
                                    if fact.sourceMessageID != message.id { model.openMessage(fact.sourceMessageID) }
                                    showOriginal = true
                                }
                                .buttonStyle(.link).font(.callout)
                            }
                        }
                    }
                }
                if !summary.facts.isEmpty {
                    Button(showSources ? "Hide Supporting Quotes" : "Show Supporting Quotes") {
                        showSources.toggle()
                    }
                    .buttonStyle(.plain).font(.callout.weight(.medium)).foregroundStyle(Color.floraAccent)
                }
            } else if let summaryError {
                Label(summaryUnavailable ? "Local AI Unavailable" : "Summary unavailable", systemImage: "exclamationmark.circle")
                    .foregroundStyle(.secondary)
                Text(summaryError).font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("Retry Summary") { retryID = UUID() }
                        .disabled(isLoading)
                    if model.state.preferences.aiMode == .local {
                        SettingsLink { Text("Configure Local AI") }
                    }
                }
            }
            if wasCancelled {
                HStack {
                    Text("AI request cancelled.").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("Retry AI") { retryID = UUID() }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.floraTint, in: FloraUI.panelShape)
        .accessibilityIdentifier("aiSummary")
    }

    @ViewBuilder
    private var classificationSection: some View {
        if let suggestion = classification,
           let category = model.state.categories.first(where: { $0.id == suggestion.categoryID }),
           (model.state.classifications.contains(suggestion) || currentMessage.categoryID == suggestion.categoryID),
           !ignoredClassification {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Suggested category · \(category.name)", systemImage: "tag").font(.headline)
                    Spacer()
                    if currentMessage.categoryID == category.id {
                        Label("Accepted", systemImage: "checkmark.circle.fill")
                            .font(.caption).foregroundStyle(Color.floraAccent)
                    }
                }
                Text(suggestion.explanation).font(.callout).foregroundStyle(.secondary)
                if let learned = model.learnedCategory(for: currentMessage), learned.classification.id == suggestion.id {
                    DisclosureGroup("Supporting choices") {
                        ForEach(learned.supportingMessageIDs, id: \.self) { id in
                            if let source = model.state.messages.first(where: { $0.id == id }) {
                                Button(source.displaySubject) { model.openMessage(id) }.buttonStyle(.link).font(.callout)
                            }
                        }
                    }.font(.caption)
                } else {
                    Text("\(model.state.preferences.aiMode == .local ? "Model" : "Demo") confidence \(suggestion.confidence, format: .percent.precision(.fractionLength(0)))")
                        .font(.callout).foregroundStyle(.secondary)
                        .help("An estimate for your review. It may be inaccurate.")
                }
                if currentMessage.categoryID != category.id {
                    HStack(spacing: 12) {
                        Button("Accept \(category.name)") { _ = model.acceptClassification(suggestion) }
                            .lineLimit(1)
                            .help("Assign this category on this Mac only.")
                            .accessibilityIdentifier("acceptClassification")
                            .disabled(!model.canAcceptAISuggestions)
                        Button("Ignore") { ignoredClassification = true; model.recordResearch(.aiRejected) }
                            .buttonStyle(.plain).foregroundStyle(.secondary).fixedSize()
                    }
                    if !model.canAcceptAISuggestions {
                        Text("Level 1 allows previews only. Change the assistance level to accept suggestions.")
                            .font(.callout).foregroundStyle(.secondary)
                    } else if model.state.preferences.aiMode == .local && model.learnedCategory(for: currentMessage)?.classification.id != suggestion.id {
                        Text("Categories apply only on this Mac.").font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var originalSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            if model.embeddedAIEnabled {
                Button {
                    originalVisibilityWasChosen = true
                    showOriginal.toggle()
                    if showOriginal { model.recordResearch(.originalShown) }
                } label: {
                    HStack(spacing: 8) {
                        Label(showOriginal ? "Hide Original Email" : "Show Original Email",
                              systemImage: showOriginal ? "chevron.down" : "chevron.right")
                            .font(.headline)
                        Spacer()
                        if !showOriginal && !currentMessage.attachments.isEmpty {
                            Label("\(currentMessage.attachments.count)", systemImage: "paperclip")
                                .font(.callout).foregroundStyle(.secondary)
                                .accessibilityLabel("Attachments")
                                .accessibilityValue("\(currentMessage.attachments.count)")
                        }
                    }
                    .frame(minHeight: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("showOriginalEmail")
            }
            if showOriginal || !model.embeddedAIEnabled {
                ForEach(currentMessage.contentWarnings, id: \.self) { warning in
                    Label(warning, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.secondary)
                }
                if let html = currentMessage.htmlBody {
                    Toggle("Formatted HTML", isOn: $showHTML).toggleStyle(.switch).controlSize(.small)
                    if showHTML {
                        let inline = Dictionary(currentMessage.attachments.compactMap { attachment -> (String, Data)? in
                            guard let cid = attachment.contentID, let image = model.accountController.imagePreviews[attachment.id] else { return nil }
                            return (cid, image)
                        }, uniquingKeysWith: { first, _ in first })
                        SafeHTMLView(html: html, inlineImages: inline).frame(minHeight: 300, idealHeight: 450, maxHeight: 600)
                        Text("Scripts, links and remote content are blocked. To show an inline image, download it and choose Preview Image.")
                            .font(.callout).foregroundStyle(.secondary)
                        Text("Plain text").font(.headline)
                    }
                }
                Text(currentMessage.body.isEmpty ? "No plain text available." : currentMessage.body)
                    .font(.system(size: 15))
                    .lineSpacing(5)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("originalMessageBody")
                if let html = currentMessage.htmlBody {
                    DisclosureGroup("Show HTML Source") {
                        // Text renders markup literally; this disclosure never
                        // creates a browser or interprets email HTML.
                        Text(html)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 6)
                    }
                    .font(.caption)
                    .accessibilityIdentifier("originalHTMLSource")
                }
                if !currentMessage.attachments.isEmpty { attachmentSection }
            }
        }
    }

    private var attachmentSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Attachments").font(.headline)
            ForEach(currentMessage.attachments) { attachment in
                attachmentRow(attachment)
            }
            if !isRemote {
                Text("Files aren’t included in the demo.").font(.callout).foregroundStyle(.secondary)
            } else {
                Text("Attachments stay on this Mac after you download them.")
                    .font(.callout).foregroundStyle(.secondary)
                if !canDownloadAttachments {
                    HStack {
                        Text("Reconnect this account to download attachments.")
                            .font(.caption).foregroundStyle(.secondary)
                        SettingsLink { Text("Accounts Settings") }
                    }
                }
            }
        }
        .padding(.top, 4)
        .accessibilityIdentifier("messageAttachments")
    }

    private func attachmentRow(_ attachment: MailAttachment) -> some View {
        let downloading = model.accountController.downloading.contains(attachment.id)
        let downloaded = attachment.downloadState == .downloaded && attachment.localRelativePath != nil
        let error = model.accountController.attachmentErrors[attachment.id]
        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "paperclip").foregroundStyle(.secondary).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(attachment.name.isEmpty ? "Unnamed attachment" : attachment.name)
                        .font(.body.weight(.medium)).textSelection(.enabled)
                    Text(attachment.mimeType + " · " + ByteCountFormatter.string(fromByteCount: Int64(attachment.size), countStyle: .file) + (attachment.isInline ? " · Inline" : ""))
                        .font(.caption).foregroundStyle(.secondary)
                    if isRemote {
                        Text(downloading ? "Downloading…" : downloaded ? "Downloaded on this Mac" : "Not downloaded")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if isRemote {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 126), alignment: .leading)], alignment: .leading, spacing: 6) {
                    if downloading {
                        HStack {
                            ProgressView().controlSize(.small)
                            Button("Cancel") { model.accountController.cancelDownload(attachment.id) }
                                .accessibilityLabel("Cancel download of \(attachment.name)")
                        }
                    } else {
                        if downloaded {
                            if attachment.mimeType.lowercased().hasPrefix("image/") {
                                Button("Preview Image") { Task { await model.accountController.previewImage(attachment) } }
                            }
                            Button("Show in Finder") {
                                Task { await model.accountController.reveal(attachment) }
                            }
                            .accessibilityLabel("Show \(attachment.name) in Finder")
                        }
                        if !downloaded || error != nil {
                            Button(error == nil ? "Download" : "Retry Download") {
                                model.accountController.download(attachment, message: currentMessage)
                            }
                            .disabled(!canDownloadAttachments || model.accountController.connecting)
                            .accessibilityLabel("Download \(attachment.name)")
                        }
                    }
                }
            }
            if let png = model.accountController.imagePreviews[attachment.id], let image = NSImage(data: png) {
                Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: 450, maxHeight: 280).accessibilityLabel(attachment.name)
            }
            if let error {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.caption).foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var actionSection: some View {
        if !actionItems.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Suggested next steps").font(.headline)
                    Spacer()
                    generatedLabel
                }
                ForEach(actionItems) { item in
                    VStack(alignment: .leading, spacing: 5) {
                        if !item.sourceQuote.isEmpty && item.title == item.sourceQuote {
                            Label("“\(item.sourceQuote)”", systemImage: "quote.opening").textSelection(.enabled)
                        } else {
                            Label(item.title, systemImage: "checklist").textSelection(.enabled)
                            if !item.sourceQuote.isEmpty {
                                Text("“\(item.sourceQuote)”")
                                    .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var replySection: some View {
        if !suggestedReplies.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Quick reply ideas").font(.headline)
                    Spacer()
                    generatedLabel
                }
                Text(model.canAcceptAISuggestions ? "Choose a reply to edit before sending." : "Level 1 allows previews only.")
                    .font(.callout).foregroundStyle(.secondary)
                ForEach(suggestedReplies.prefix(3)) { reply in
                    Button {
                        model.compose(replyTo: currentMessage, suggestedText: reply.text)
                    } label: {
                        HStack(alignment: .top) {
                            Text(reply.text).multilineTextAlignment(.leading).lineSpacing(2)
                            Spacer(minLength: 12)
                            Image(systemName: "square.and.pencil").accessibilityHidden(true)
                        }.frame(minHeight: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.floraAccent)
                    .help("Open this suggestion in the composer")
                    .disabled(!model.canAcceptAISuggestions)
                }
            }
        }
    }

    private var threadSection: some View {
        let messages = threadMessages
        let count = messages.count == 1 ? "1 message" : "\(messages.count) messages"
        return DisclosureGroup("\(isRemote ? "Cached conversation" : "Conversation") · \(count)") {
            VStack(alignment: .leading, spacing: 8) {
                if isRemote {
                    VStack(alignment: .leading, spacing: 6) {
                        if model.accountController.loadingThreads.contains(currentMessage.id) {
                            HStack {
                                ProgressView().controlSize(.small)
                                Button("Cancel") { model.accountController.cancelConversation(currentMessage.id) }
                            }
                        } else {
                            Button("Load Full Conversation") { model.accountController.loadConversation(currentMessage) }.disabled(!canDownloadAttachments)
                        }
                        Text("Load up to 500 messages for offline reading.").font(.callout).foregroundStyle(.secondary)
                    }
                    if let error = model.accountController.threadErrors[currentMessage.id] { Text(error).font(.caption).foregroundStyle(.secondary) }
                }
                ForEach(messages) { related in
                    Button { model.openMessage(related.id) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(related.displaySender)
                                    .fontWeight(related.id == message.id ? .semibold : .regular).lineLimit(1)
                                Text(related.displaySubject)
                                    .foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            MessageTime(date: related.date)
                        }
                        .font(.callout).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(related.id == message.id)
                    .padding(.vertical, 3)
                }
            }
            .padding(.top, 8)
        }
    }

    private var generatedLabel: some View {
        Text("Generated by \(model.aiLabel)")
            .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
    }

    private func loadAssistance() async {
        guard !Task.isCancelled else { return }
        let token = UUID()
        activeRequestID = token
        activeSourceIdentity = requestID
        summary = nil
        classification = nil
        actionItems = []
        suggestedReplies = []
        summaryError = nil
        summaryUnavailable = false
        assistanceErrors = []
        ignoredClassification = false
        wasCancelled = false
        guard model.embeddedAIEnabled else { isLoading = false; showOriginal = true; return }
        isLoading = true
        loadingStage = "Preparing summary…"
        if model.state.preferences.aiMode == .local && !originalVisibilityWasChosen {
            showOriginal = true
        }
        let source = currentMessage
        do {
            let result = try await model.summary(for: source)
            guard requestIsCurrent(token) else { return }
            summary = result
        } catch {
            guard requestIsCurrent(token) else { return }
            summaryError = error.localizedDescription
            showOriginal = true
            if isUnavailable(error) {
                summaryUnavailable = true
                isLoading = false
                return
            }
        }
        if source.categoryID == nil {
            loadingStage = "Checking available categories…"
            do {
                let result = try await model.classification(for: source)
                guard requestIsCurrent(token) else { return }
                // A prediction is actionable only while the executor retains this
                // exact proposal. Manual assignments take precedence immediately.
                classification = result.flatMap { model.state.classifications.contains($0) ? $0 : nil }
            } catch {
                guard requestIsCurrent(token) else { return }
                assistanceErrors.append("Classification unavailable: \(error.localizedDescription)")
            }
        }
        loadingStage = "Finding possible action items…"
        do {
            let result = try await model.actions(for: source)
            guard requestIsCurrent(token) else { return }
            actionItems = result
        } catch {
            guard requestIsCurrent(token) else { return }
            assistanceErrors.append("Action suggestions unavailable: \(error.localizedDescription)")
        }
        loadingStage = "Preparing reply ideas…"
        do {
            let result = try await model.replies(for: source)
            guard requestIsCurrent(token) else { return }
            suggestedReplies = result
        } catch {
            guard requestIsCurrent(token) else { return }
            assistanceErrors.append("Reply ideas unavailable: \(error.localizedDescription)")
        }
        isLoading = false
    }

    private func requestIsCurrent(_ token: UUID) -> Bool {
        !Task.isCancelled && activeRequestID == token && activeSourceIdentity == requestID
    }

    private func isUnavailable(_ error: Error) -> Bool {
        guard let aiError = error as? AIError else { return false }
        switch aiError {
        case .runtimeUnavailable, .modelUnavailable, .unsupportedRuntime, .invalidConfiguration: return true
        default: return false
        }
    }

    private func cancelAssistance() {
        assistanceTask?.cancel()
        activeRequestID = UUID()
        isLoading = false
        wasCancelled = true
        showOriginal = true
    }
}
