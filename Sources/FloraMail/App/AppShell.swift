import SwiftUI
import FloraCore

struct AppShell: View {
    @Environment(AppModel.self) private var model
    @State private var discardRecovery = false
    @State private var showingMailboxes = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let titleWidth: CGFloat = 460
    private static let splitWidth: CGFloat = 630

    // Keep the request tied to the mailbox, not to either window layout.
    private var briefingID: String? {
        guard model.destination == .today, model.state.preferences.researchMode != .chatFirst else { return nil }
        let inbox = model.scopedMessages.filter { $0.folder == .inbox }
        return model.aiRequestIdentity + inbox.map { "\($0.id):\($0.subject):\($0.body)" }.joined()
    }

    var body: some View {
        @Bindable var model = model
        GeometryReader { window in
            if window.size.width < Self.splitWidth {
                detail(showMailboxHeading: window.size.width < Self.titleWidth)
                    .disabled(showingMailboxes)
                    .accessibilityHidden(showingMailboxes)
                    .overlay {
                        if showingMailboxes {
                            ZStack(alignment: .leading) {
                                Color.black.opacity(0.08)
                                    .onTapGesture { showingMailboxes = false }
                                    .accessibilityHidden(true)
                                mailboxDrawer
                                    .onExitCommand { showingMailboxes = false }
                            }
                        }
                    }
                    .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: showingMailboxes)
                    .navigationTitle(model.title)
                    .toolbar(removing: window.size.width < Self.titleWidth ? toolbarTitle : nil)
                    .toolbar { mailToolbar(width: window.size.width) }
                    .onDisappear { showingMailboxes = false }
                    .onChange(of: model.destination) { showingMailboxes = false }
            } else {
                NavigationSplitView {
                    SidebarView().navigationSplitViewColumnWidth(min: 190, ideal: 216, max: 268)
                } detail: {
                    detail(showMailboxHeading: false)
                        .navigationTitle(model.title)
                        .toolbar { mailToolbar(width: window.size.width) }
                }
            }
        }
        .task(id: briefingID) {
            guard !Task.isCancelled else { return }
            guard model.destination == .today, model.state.preferences.researchMode != .chatFirst else {
                model.cancelBriefing()
                return
            }
            if model.state.preferences.showDemoAccounts { await model.refreshBriefing() }
            else { model.cancelBriefing(); model.attentionItems = [] }
        }
        .onDisappear { model.cancelBriefing() }
        .sheet(isPresented: $model.showingAccountConnection) { AddAccountView(existing: nil).environment(model) }
        .sheet(item: $model.composingDraft) { draft in ComposerView(draft: draft).environment(model) }
        .sheet(isPresented: $model.showingHistory) { ActivityView().environment(model) }
        .sheet(isPresented: $model.showingCategories) { CategoriesView().environment(model) }
        .sheet(isPresented: $model.showingAssistant) { AssistantView().environment(model) }
        .sheet(isPresented: $model.showingAutomation) { AutomationView().environment(model) }
        .sheet(item: $model.pendingRemoteAction) { proposal in RemoteActionPreview(proposal: proposal).environment(model) }
        .confirmationDialog("Discard the recovered unsaved draft?", isPresented: $discardRecovery, titleVisibility: .visible) {
            Button("Discard Recovery Copy", role: .destructive) { model.discardRecoveredDraft() }
        } message: { Text("Previously saved drafts are kept.") }
        .alert("Couldn’t complete that action", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK", role: .cancel) { model.errorMessage = nil }
        } message: { Text(model.errorMessage ?? "") }
    }

    private var toolbarTitle: ToolbarDefaultItemKind? {
        if #available(macOS 15.0, *) { return .title }
        return nil
    }

    @ViewBuilder private var mailboxDrawer: some View {
        let sidebar = SidebarView(isDrawer: true) { showingMailboxes = false }
            .frame(width: 260)
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            sidebar
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .padding(10)
        } else {
            sidebar.background(.regularMaterial)
        }
        #else
        sidebar.background(.regularMaterial)
        #endif
    }

    @ToolbarContentBuilder private func mailToolbar(width: CGFloat) -> some ToolbarContent {
        let compact = width < Self.splitWidth
        let minimal = width < Self.titleWidth
        let showMessageActions = width >= 780 && model.selectedMessage != nil
        if compact {
            ToolbarItem(placement: .navigation) {
                Button { showingMailboxes.toggle() } label: {
                    Label("Mailboxes", systemImage: "sidebar.left")
                }
                .help(showingMailboxes ? "Hide mailboxes" : "Show mailboxes")
            }
            #if compiler(>=6.2)
            if #available(macOS 26.0, *), minimal {
                ToolbarSpacer(.flexible, placement: .primaryAction)
            }
            #endif
        }
        if showMessageActions {
            ToolbarItemGroup(placement: .primaryAction) { messageActions }
            #if compiler(>=6.2)
            if #available(macOS 26.0, *) {
                ToolbarSpacer(.fixed, placement: .primaryAction)
            }
            #endif
        }
        ToolbarItemGroup(placement: .primaryAction) {
            if width >= 960 {
                managementActions
            } else {
                Menu {
                    if !showMessageActions, let message = model.selectedMessage {
                        MessageMenuActions(message: message)
                        Divider()
                    }
                    if minimal { assistantButton }
                    managementActions
                    if compact {
                        Divider()
                        SettingsLink { Text("Settings…") }
                    }
                } label: { Label("More", systemImage: "ellipsis.circle") }
                .menuIndicator(.hidden)
                .help("More actions")
            }
            if !minimal { assistantButton }
        }
        #if compiler(>=6.2)
        if #available(macOS 26.0, *), !compact {
            ToolbarSpacer(.fixed, placement: .primaryAction)
        }
        #endif
        ToolbarItem(placement: .primaryAction) {
            Button { model.compose() } label: { Label("Compose", systemImage: "square.and.pencil") }
                .floraPrimaryAction()
                .disabled(!model.canCompose)
                .help("New message (⌘N)")
        }
    }

    @ViewBuilder private var messageActions: some View {
        Button { if let message = model.selectedMessage { model.archive(message) } } label: { Label("Archive", systemImage: "archivebox") }
            .disabled(!model.canMutateSelection || model.selectedMessage?.folder == .archive).help("Archive selected message")
        Button { if let message = model.selectedMessage { model.trash(message) } } label: { Label("Move to Trash", systemImage: "trash") }
            .disabled(!model.canMutateSelection || model.selectedMessage?.folder == .trash).help("Move selected message to Trash")
        Button { if let message = model.selectedMessage { model.toggleFlag(message) } } label: {
            Label(model.selectedMessage?.isFlagged == true ? "Remove Flag" : "Flag",
                  systemImage: model.selectedMessage?.isFlagged == true ? "flag.fill" : "flag")
        }.disabled(!model.canMutateSelection).help(model.selectedMessage?.isFlagged == true ? "Remove flag" : "Flag message")
    }

    @ViewBuilder private var managementActions: some View {
        Button { model.showingAccountConnection = true } label: { Label("Add Account", systemImage: "person.badge.plus") }.help("Connect Google, Microsoft or iCloud Mail")
        Button { model.showingHistory = true } label: { Label("Activity", systemImage: "clock.arrow.circlepath") }.help("Action history and Undo")
        Button { model.showingAutomation = true } label: { Label("Automation", systemImage: "checklist") }.help("Review explicitly authorized rules")
    }

    @ViewBuilder private var assistantButton: some View {
        if model.state.preferences.researchMode != .traditional {
            Button { model.showingAssistant.toggle() } label: { Label("Assistant", systemImage: "sparkle.magnifyingglass") }.help("Open optional mail assistant")
        }
    }

    private func detail(showMailboxHeading: Bool) -> some View {
        VStack(spacing: 0) {
            if let draft = model.recoverableDraft {
                HStack {
                    Label("Recover unsaved draft: \(draft.subject.isEmpty ? "Untitled" : draft.subject)", systemImage: "doc.badge.clock").font(.caption).lineLimit(1)
                    Spacer()
                    Button("Review") { model.recoverUnsavedDraft() }
                    Button("Discard…") { discardRecovery = true }
                }.padding(10).background(.orange.opacity(0.08))
            }
            if let warning = model.storageWarning {
                Label(warning, systemImage: "externaldrive.badge.exclamationmark")
                    .font(.caption).padding(10).frame(maxWidth: .infinity, alignment: .leading).background(.orange.opacity(0.1))
            }
            if let task = model.research.activeTask {
                HStack {
                    Label("Research task: \(task.label)", systemImage: "stopwatch").font(.caption)
                    Spacer()
                    Button("Complete") { model.research.completeTask() }
                    Button("Abandon") { model.research.abandonTask() }
                }.padding(10).background(.quaternary.opacity(0.3))
            }
            if !model.state.preferences.showDemoAccounts {
                MailSyncStatusView()
                Divider()
            }
            if model.destination == .today {
                if model.state.preferences.researchMode == .chatFirst { AssistantView(embedded: true) }
                else { TodayView() }
            } else if model.destination == .localDrafts || (model.destination == .folder(.drafts) && model.state.preferences.showDemoAccounts) {
                DraftsView()
            } else {
                mailbox(showHeading: showMailboxHeading)
            }
            if let status = model.statusMessage {
                Divider()
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.circle").foregroundStyle(Color.floraAccent)
                    Text(status).font(.caption).lineLimit(2)
                    Spacer()
                    if model.statusOffersUndo && model.canUndo {
                        Button("Undo") { model.undo() }.buttonStyle(.bordered).floraBarControls()
                    }
                    Button { model.statusMessage = nil } label: {
                        Label("Dismiss status", systemImage: "xmark").labelStyle(.iconOnly)
                    }
                    .buttonStyle(.bordered)
                    .floraBarControls(.circle)
                    .help("Dismiss status")
                }.padding(.leading, 18).padding(.trailing, 8).padding(.vertical, 8).background(.bar)
            }
        }
        .floraControls(.regular)
    }

    private func mailbox(showHeading: Bool) -> some View {
        GeometryReader { pane in
            if pane.size.width >= 720 {
                HSplitView {
                    MessageListView(showHeading: false).frame(minWidth: 280, idealWidth: 330, maxWidth: 390)
                    Group {
                        if let message = model.selectedMessage { ReaderView(message: message).id(message.id) }
                        else { EmptyMailView() }
                    }
                    .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.floraSurface)
                }
            } else if let message = model.selectedMessage {
                ReaderView(message: message).id(message.id)
                    .background(Color.floraSurface)
                    .toolbar {
                        ToolbarItem(placement: .navigation) {
                            Button { model.selectedMessageID = nil } label: {
                                Label("Back to list", systemImage: "chevron.left")
                            }
                            .keyboardShortcut("[", modifiers: .command)
                            .help("Back to list (⌘[)")
                        }
                    }
            } else {
                MessageListView(showHeading: showHeading)
            }
        }
    }
}

private struct SidebarView: View {
    var isDrawer = false
    var onNavigate: () -> Void = {}
    private static let icon = Bundle.main.url(forResource: "FloraMail", withExtension: "icns")
        .flatMap { NSImage(contentsOf: $0) }
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                if let appIcon = Self.icon {
                    Image(nsImage: appIcon).resizable().frame(width: 36, height: 36).accessibilityHidden(true)
                } else {
                    Image(systemName: "envelope.open.fill").font(.title2).foregroundStyle(Color.floraAccent)
                }
                Text("Flora Mail").font(.system(size: 18, weight: .semibold, design: .serif))
                Spacer()
            }.padding(.horizontal, 14).padding(.vertical, 12)
            List(selection: Binding<MailDestination?>(get: { model.destination }, set: { if let value = $0 { model.navigate(value); onNavigate() } })) {
                row("Today", icon: "sun.max", destination: .today)
                Section("Mail") {
                    row("Inbox", icon: "tray", destination: .folder(.inbox), count: model.scopedMessages.filter { $0.folder == .inbox && !$0.isRead }.count)
                    row("Important", icon: "flag", destination: .important)
                    row("Sent", icon: "paperplane", destination: .folder(.sent))
                    row("Drafts", icon: "doc", destination: .folder(.drafts), count: model.state.preferences.showDemoAccounts ? model.visibleDrafts.count : 0)
                    if !model.state.preferences.showDemoAccounts { row("Local Drafts", icon: "square.and.pencil", destination: .localDrafts, count: model.visibleDrafts.count) }
                    row("Archive", icon: "archivebox", destination: .folder(.archive))
                    row("Trash", icon: "trash", destination: .folder(.trash))
                }
                Section {
                    ForEach(model.state.categories) { category in
                        Label { Text(category.name) } icon: { Image(systemName: "circle.fill").font(.system(size: 9)).foregroundStyle(category.marker) }
                            .tag(MailDestination.category(category.id))
                    }
                    Button { onNavigate(); model.showingCategories = true } label: { Label("Edit Categories…", systemImage: "slider.horizontal.3") }.buttonStyle(.plain).foregroundStyle(.secondary)
                } header: { Text("Categories") }
                Section("Accounts") {
                    ForEach(model.displayedAccounts) { account in
                        Label {
                            Text(account.isRemote ? account.address.email : account.name.replacingOccurrences(of: " (Demo)", with: ""))
                        } icon: {
                            Image(systemName: "at").foregroundStyle(model.destination == .account(account.id) ? Color.primary : .floraAccent)
                        }
                        .lineLimit(1).truncationMode(.middle).help(account.address.email)
                        .tag(MailDestination.account(account.id))
                        if account.isRemote {
                            DisclosureGroup("Folders & Labels") {
                                ForEach(model.state.remoteFolders.filter { $0.accountID == account.id }) { folder in
                                    Label(folder.name, systemImage: folder.isLabel ? "tag" : "folder")
                                        .tag(MailDestination.providerFolder(accountID: account.id, folderID: folder.id))
                                }
                            }
                        }
                    }
                    if model.displayedAccounts.isEmpty {
                        Button { onNavigate(); model.showingAccountConnection = true } label: { Label("Add Account…", systemImage: "plus.circle") }.buttonStyle(.plain)
                    }
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(isDrawer ? .hidden : .automatic)
            .environment(\.defaultMinListRowHeight, FloraUI.iconTarget)
            Divider().padding(.horizontal, 12).padding(.top, 6)
            HStack {
                Label(model.state.preferences.showDemoAccounts ? "Demo Mode" : "Cached mail", systemImage: "internaldrive").font(.callout).foregroundStyle(.secondary)
                Spacer()
                SettingsLink {
                    Label("Settings", systemImage: "gearshape").labelStyle(.iconOnly)
                }
                .buttonStyle(.bordered)
                .floraBarControls(.circle)
                .help("Settings")
            }.padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 8)
        }
    }
    private func row(_ title: String, icon: String, destination: MailDestination, count: Int = 0) -> some View {
        HStack {
            Label { Text(title) } icon: {
                Image(systemName: icon).foregroundStyle(model.destination == destination ? Color.primary : .floraAccent)
            }
            Spacer()
            if count > 0 { Text("\(count)").font(.callout.weight(.medium)).monospacedDigit().foregroundStyle(.secondary) }
        }.tag(destination)
    }
}

private struct MessageListView: View {
    @Environment(AppModel.self) private var model
    @FocusState private var searchFocused: Bool
    let showHeading: Bool
    private var messageCount: String {
        let count = model.visibleMessages.count
        return count == 1 ? "1 message" : "\(count) messages"
    }
    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                if showHeading {
                    HStack {
                        Text(model.title).font(.title2.weight(.semibold)).lineLimit(1).truncationMode(.middle).help(model.title)
                        Spacer()
                        Text(messageCount).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search messages", text: $model.searchText)
                        .textFieldStyle(.plain).focused($searchFocused).accessibilityLabel("Search mail")
                        .onSubmit { model.recordResearch(.search) }
                    if !model.searchText.isEmpty {
                        Button { model.searchText = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                                .frame(width: 22, height: 28)
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, 10)
                .frame(minHeight: 32)
                .background(Color.primary.opacity(0.055), in: FloraUI.controlShape)
                if !model.searchText.isEmpty {
                    HStack {
                        Text(model.searchResultLabel).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        if model.searching { ProgressView().controlSize(.mini) }
                        else if model.semanticResults != nil { Button("Use Text") { model.clearSemanticSearch() } }
                        else if model.state.preferences.researchMode != .traditional { Button("Try Semantic") { model.semanticSearch() }.disabled(!model.aiEnabled) }
                    }
                }
                if let notice = model.searchNotice { Text(notice).font(.callout).foregroundStyle(.secondary) }
            }.padding(16)
            Divider()
            if model.visibleMessages.isEmpty {
                EmptyMailView(title: model.searchText.isEmpty ? "No messages" : "No matches", message: model.searchText.isEmpty ? "This mailbox is empty." : "Try a sender, a different word or another mailbox.", icon: "tray")
            } else {
                List(selection: $model.selectedMessageID) {
                    ForEach(model.visibleMessages) { message in
                        MessageRow(message: message).tag(message.id)
                            .alignmentGuide(.listRowSeparatorLeading) { _ in 15 }
                            .contextMenu {
                                Button("Reply", systemImage: "arrowshape.turn.up.left") { model.compose(replyTo: message) }
                                Button("Forward", systemImage: "arrowshape.turn.up.right") { model.compose(replyTo: message, forward: true) }
                                Divider()
                                MessageMenuActions(message: message)
                            }
                    }
                }.listStyle(.inset).alternatingRowBackgrounds(.disabled)
            }
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .navigationSubtitle(showHeading ? "" : messageCount)
        .onChange(of: model.searchText) { _, _ in model.clearSemanticSearch(); model.reconcileSelection() }
        .background {
            Button("Focus Search") { searchFocused = true }.keyboardShortcut("f").hidden()
        }
    }
}

private struct MessageRow: View {
    @Environment(AppModel.self) private var model
    let message: MailMessage

    private var correspondent: String {
        guard message.folder == .sent else { return message.displaySender }
        let names = message.to.map { $0.name.isEmpty ? $0.email : $0.name }
        return names.isEmpty ? message.displaySender : "To: " + names.joined(separator: ", ")
    }

    var body: some View {
        let category = model.state.categories.first { $0.id == message.categoryID }
        let count = model.state.messages.filter { $0.accountID == message.accountID && $0.threadID == message.threadID }.count
        HStack(alignment: .top, spacing: 8) {
            Circle().fill(message.isRead ? .clear : Color.floraAccent)
                .frame(width: 7, height: 7).padding(.top, 5)
                .accessibilityLabel(message.isRead ? "Read" : "Unread")
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(correspondent).font(.system(size: 14, weight: message.isRead ? .medium : .semibold)).lineLimit(1)
                    Spacer(minLength: 0)
                    if message.isFlagged {
                        Image(systemName: "flag.fill").font(.caption).foregroundStyle(.orange).accessibilityLabel("Flagged")
                    }
                    MessageTime(date: message.date)
                }
                Text(message.displaySubject).font(.body.weight(message.isRead ? .regular : .medium)).lineLimit(2)
                if !message.body.isEmpty {
                    Text(message.body.prefix(512).split(whereSeparator: \.isWhitespace).joined(separator: " ")).font(.callout).foregroundStyle(.secondary).lineLimit(2).lineSpacing(2)
                }
                if category != nil || !message.attachments.isEmpty || count > 1 {
                    HStack(spacing: 8) {
                        if let category {
                            HStack(spacing: 5) {
                                Circle().fill(category.marker).frame(width: 7, height: 7)
                                Text(category.name).lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                        if !message.attachments.isEmpty { Image(systemName: "paperclip").accessibilityLabel("Attachments") }
                        if count > 1 { Label("\(count)", systemImage: "bubble.left.and.bubble.right").accessibilityLabel("\(count) messages in conversation") }
                    }.font(.caption).foregroundStyle(.secondary).padding(.top, 2)
                }
            }
        }.padding(.vertical, 11).accessibilityElement(children: .combine)
    }
}

private struct DraftsView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(model.title).font(.system(size: 22, weight: .semibold))
                Spacer()
                Button("New Message") { model.compose() }.floraPrimaryAction().floraControls().disabled(!model.canCompose)
            }
            Text(model.state.preferences.showDemoAccounts ? "Demo drafts are saved on this Mac." : "Drafts stay on this Mac until you choose Sync Draft.")
                .foregroundStyle(.secondary)
            if model.visibleDrafts.isEmpty {
                EmptyMailView(title: "No drafts", message: "Choose Save Draft while writing to finish a message later.", icon: "square.and.pencil")
            } else {
                List(model.visibleDrafts) { draft in
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            Text(draft.subject.isEmpty ? "No subject" : draft.subject).font(.headline).lineLimit(2)
                            Spacer()
                            MessageTime(date: draft.updatedAt)
                        }
                        Text(draft.to.isEmpty ? "No recipient" : "To: \(draft.to)").lineLimit(1).truncationMode(.middle)
                        if !draft.body.isEmpty { Text(draft.body.prefix(512).split(whereSeparator: \.isWhitespace).joined(separator: " ")).lineLimit(2).foregroundStyle(.secondary) }
                        HStack {
                            Button("Edit Draft") { model.editDraft(draft) }
                            Spacer()
                            Button { model.perform(ProposedAction(type: .deleteDraft(id: draft.id), explanation: "Deleted draft.")) } label: {
                                Label("Delete Draft", systemImage: "trash").labelStyle(.iconOnly)
                            }.help("Delete draft")
                        }.padding(.top, 4)
                    }.padding(.vertical, 12).accessibilityElement(children: .contain)
                }.listStyle(.plain).scrollContentBackground(.hidden)
            }
        }.padding(20).frame(maxWidth: 820, maxHeight: .infinity, alignment: .topLeading)
            .frame(maxWidth: .infinity).background(Color.floraSurface)
    }
}

/// Reads local status only; network work stays in AccountController.
private struct MailSyncStatusView: View {
    @Environment(AppModel.self) private var model
    private var accounts: [MailAccount] {
        model.displayedAccounts.filter { model.accountScopeID == nil || $0.id == model.accountScopeID }
    }
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.down.circle").foregroundStyle(.secondary)
            if let active = accounts.first(where: { model.accountController.isSyncing($0.id) }) {
                ProgressView().controlSize(.mini)
                Text(model.accountController.syncProgress[active.id] ?? "Syncing…").font(.caption)
                Button("Cancel Sync") { model.accountController.cancelSync(active.id) }
            } else if let failed = accounts.first(where: { $0.syncState.errorMessage != nil }) {
                Text(failed.syncState.errorMessage ?? "Sync unavailable. Cached mail remains available.").font(.caption).lineLimit(2)
            } else if let date = accounts.compactMap({ $0.syncState.lastSuccessfulSync }).min() {
                Text("Last sync · \(date.formatted(.relative(presentation: .named)))").font(.caption).foregroundStyle(.secondary)
            } else {
                Text(accounts.isEmpty ? "Add an account to get mail." : "Sync to check for new mail.").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if accounts.contains(where: { $0.credentialReference != nil }) && !accounts.contains(where: { model.accountController.isSyncing($0.id) }) {
                Button(accounts.contains(where: { model.accountController.moreAvailable.contains($0.id) }) ? "Load Next Batch" : "Sync Now") {
                    for account in accounts where account.credentialReference != nil { model.accountController.syncNow(account.id) }
                }
            }
            SettingsLink { Text("Accounts…") }
        }.padding(.horizontal, 18).padding(.vertical, 9)
    }
}
