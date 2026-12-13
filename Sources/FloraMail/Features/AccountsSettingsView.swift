import SwiftUI
import UniformTypeIdentifiers
import FloraCore

struct AccountsSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var showingConnection = false
    @State private var reconnecting: MailAccount?
    @State private var disconnecting: MailAccount?
    @State private var enablingWrites: MailAccount?
    @State private var requestWriteAccess = false
    @State private var syncSettings = MailSyncSettings()

    var body: some View {
        Section("Accounts") {
            Toggle("Demo Mode", isOn: Binding(get: { model.state.preferences.showDemoAccounts }, set: { model.setDemoMode($0) }))
            Text(model.state.preferences.showDemoAccounts ? "You’re viewing fictional mail. Connected accounts stay separate." : "You’re viewing synced mail. Enable mailbox actions separately for each account.")
                .font(.callout).foregroundStyle(.secondary)
            ForEach(model.state.accounts.filter(\.isRemote)) { account in
                VStack(alignment: .leading, spacing: 9) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(account.providerType.title).font(.headline)
                            Text(account.address.email).textSelection(.enabled)
                        }
                        Spacer()
                        Text(model.accountController.isDisconnecting(account.id) ? "Disconnecting…" : account.status.title).font(.caption).foregroundStyle(account.status == .connected ? Color.floraAccent : .secondary)
                    }
                    LabeledContent("Mailbox actions", value: account.isReadOnly ? "Read-only" : "Enabled · Confirmation required").font(.caption)
                    if model.accountController.writingAccounts.contains(account.id) {
                        HStack { ProgressView().controlSize(.small); Text("Mail action in progress…").font(.caption) }
                    }
                    if let progress = model.accountController.syncProgress[account.id] {
                        HStack { ProgressView().controlSize(.small); Text(progress).font(.caption) }
                    } else if let date = account.syncState.lastSuccessfulSync {
                        HStack(spacing: 4) { Text("Last successful sync:"); Text(date, style: .relative); Text("ago") }.font(.caption).foregroundStyle(.secondary)
                    } else { Text("No successful sync yet").font(.caption).foregroundStyle(.secondary) }
                    if let error = account.syncState.errorMessage {
                        Text(error).font(.caption).foregroundStyle(.secondary)
                        Button("Restart Recent Sync") { model.accountController.restartRecentSync(account.id) }
                            .disabled(account.credentialReference == nil || model.accountController.isSyncing(account.id) || model.accountController.isDisconnecting(account.id))
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack { accountActions(account) }
                        VStack(alignment: .leading, spacing: 6) { accountActions(account) }
                    }.disabled(model.accountController.writingAccounts.contains(account.id))
                    HStack {
                        if account.isReadOnly {
                            Button("Enable Mailbox Actions…") {
                                if account.providerType == .iCloud || account.oauthAccessLevel == .readWrite { enablingWrites = account }
                                else { reconnecting = account; requestWriteAccess = true; showingConnection = true }
                            }
                        } else {
                            Button("Disable Mailbox Actions") { model.accountController.disableMailboxActions(account.id) }
                        }
                    }.disabled(model.accountController.writingAccounts.contains(account.id) || account.credentialReference == nil || model.accountController.connecting || model.accountController.isDisconnecting(account.id))
                }.padding(.vertical, 7)
            }
            if !model.state.accounts.contains(where: \.isRemote) {
                Text("Add Gmail, Outlook or iCloud Mail to sync recent messages.").foregroundStyle(.secondary)
            }
            if let error = model.accountController.connectionError, !showingConnection { Text(error).font(.callout).foregroundStyle(.secondary) }
            Button("Add Account") {
                reconnecting = nil; requestWriteAccess = false; model.accountController.clearConnectionError(); showingConnection = true
            }.disabled(model.accountController.connecting).accessibilityIdentifier("addMailAccount")
            Text("Flora stores credentials in Keychain. Disconnecting removes them but keeps synced mail. Revoke access separately with your provider.")
                .font(.callout).foregroundStyle(.secondary)
            DisclosureGroup("Sync Limits") {
                Stepper("Recent window: \(syncSettings.recentDays) days", value: $syncSettings.recentDays, in: 1...365)
                Stepper("Messages per batch: \(syncSettings.maximumMessages)", value: $syncSettings.maximumMessages, in: 25...2_000, step: 25)
                Text("The first sync starts with recent mail. Each manual sync retrieves one batch and saves your place. There’s no scheduled background sync.")
                    .font(.callout).foregroundStyle(.secondary)
                Button("Save Sync Limits") { model.saveSyncSettings(syncSettings) }
                    .disabled(syncSettings == model.state.preferences.mailSyncSettings)
            }
        }
        .onAppear { syncSettings = model.state.preferences.mailSyncSettings }
        .sheet(isPresented: $showingConnection) { AddAccountView(existing: reconnecting, requestWriteAccess: requestWriteAccess).environment(model) }
        .confirmationDialog("Enable mailbox changes and sending?", isPresented: Binding(get: { enablingWrites != nil }, set: { if !$0 { enablingWrites = nil } }), titleVisibility: .visible) {
            Button("Enable Mailbox Actions") {
                if let account = enablingWrites { model.accountController.authorizeExistingMailboxAccess(account.id) }
                enablingWrites = nil
            }
        } message: { Text("Flora will use this account’s existing credentials. Every mail action still requires a review and confirmation. You can disable this permission here at any time.") }
        .confirmationDialog("Disconnect this account?", isPresented: Binding(get: { disconnecting != nil }, set: { if !$0 { disconnecting = nil } }), titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) {
                if let account = disconnecting { Task { await model.accountController.disconnect(account.id) } }
                disconnecting = nil
            }
        } message: { Text("Cached messages remain on this Mac. Reconnecting requires sign-in again.") }
    }

    @ViewBuilder
    private func accountActions(_ account: MailAccount) -> some View {
        HStack {
            Button(account.credentialReference == nil ? "Connect" : "Reauthenticate") {
                reconnecting = account; requestWriteAccess = false; model.accountController.clearConnectionError(); showingConnection = true
            }.disabled(model.accountController.isSyncing(account.id) || model.accountController.connecting || model.accountController.isDisconnecting(account.id))
            if model.accountController.isSyncing(account.id) {
                Button("Cancel Sync") { model.accountController.cancelSync(account.id) }
            } else {
                Button(model.accountController.moreAvailable.contains(account.id) || account.syncState.checkpoint?.initialComplete == false ? "Load Next Batch" : "Sync Now") {
                    model.accountController.syncNow(account.id)
                }.disabled(account.credentialReference == nil || model.accountController.isDisconnecting(account.id))
            }
        }
        HStack {
            Button("Disconnect") { disconnecting = account }.disabled(account.credentialReference == nil || model.accountController.connecting || model.accountController.isDisconnecting(account.id))
            Button("View Mail") { model.setDemoMode(false); model.navigate(.account(account.id)) }
        }
    }
}

struct AddAccountView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let existing: MailAccount?
    var requestWriteAccess = false
    @State private var allowWrites = false
    @State private var provider: MailProviderType = .gmail
    @State private var importingRegistration = false
    @State private var importError: String?
    @State private var clientID = ""
    @State private var email = ""
    @State private var password = ""
    @State private var task: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            FloraSheetHeader(existing == nil ? "Add an account" : "Reconnect account", systemImage: "person.badge.plus")
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ViewThatFits(in: .horizontal) {
                        providerPicker.pickerStyle(.segmented).labelsHidden()
                        providerPicker.pickerStyle(.menu)
                    }.disabled(existing != nil || model.accountController.connecting)
                    if provider == .iCloud {
                        iCloudFields
                    } else {
                        oauthFields
                    }
                    Divider()
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("Allow mailbox changes and sending", isOn: $allowWrites)
                            .disabled(model.accountController.connecting)
                        Text(allowWrites
                             ? "You review and confirm mailbox changes and sends. AI can’t act on its own."
                             : "Read-only access. Flora saves synced mail, drafts and categories on this Mac without changing your mailbox.")
                            .foregroundStyle(.secondary)
                        if existing?.oauthAccessLevel == .readWrite && !allowWrites {
                            Text("Your provider’s existing permissions stay in effect, but Flora disables mailbox changes and sending.")
                                .foregroundStyle(.secondary)
                        }
                        Text("Flora blocks email scripts and remote images. Attachments download only on request.")
                            .foregroundStyle(.secondary)
                    }.font(.callout)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentMargins(.horizontal, 8, for: .scrollContent)
            .padding(.horizontal, -8)
            .floraControls(.regular)
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                if let error = model.accountController.connectionError {
                    Label(error, systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let message = model.accountController.connectionMessage, model.accountController.connecting || task != nil {
                    HStack {
                        if model.accountController.connecting { ProgressView().controlSize(.small) }
                        Text(message).font(.callout)
                    }
                }
                HStack {
                    Button(model.accountController.connecting ? "Cancel Sign-in" : "Cancel") {
                        task?.cancel(); model.accountController.cancelConnection(); password = ""
                        if !model.accountController.connecting { dismiss() }
                    }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Connect") { connect() }.floraPrimaryAction()
                        .disabled(model.accountController.connecting || (provider == .iCloud ? email.isEmpty || password.isEmpty : clientID.isEmpty))
                        .accessibilityIdentifier("connectMailAccount")
                }
            }
        }.padding(FloraUI.sheetPadding).floraControls()
        .frame(minWidth: 360, idealWidth: 570, maxWidth: 700, minHeight: 360, idealHeight: 570, maxHeight: .infinity)
        .fileImporter(isPresented: $importingRegistration, allowedContentTypes: [.json]) { result in
            do {
                clientID = try OAuthRegistrationImport.clientID(from: result.get(), provider: provider)
                importError = nil
            } catch { importError = "This file does not contain a valid public app identifier for the selected provider." }
        }
        .interactiveDismissDisabled(model.accountController.connecting)
        .onAppear { provider = existing?.providerType ?? .gmail; clientID = existing?.oauthClientID ?? ""; email = existing?.address.email ?? ""; allowWrites = requestWriteAccess || existing?.writePermission == .userAuthorized }
        .onChange(of: provider) { _, _ in password = ""; importError = nil; clientID = existing?.oauthClientID ?? ""; model.accountController.clearConnectionError() }
        .onDisappear { task?.cancel(); model.accountController.cancelConnection(); password = "" }
    }

    private var providerPicker: some View {
        Picker("Provider", selection: $provider) {
            Text("Google").tag(MailProviderType.gmail)
            Text("Microsoft Outlook").tag(MailProviderType.microsoft)
            Text("iCloud Mail").tag(MailProviderType.iCloud)
        }
    }

    private var iCloudFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("iCloud email address", text: $email).textFieldStyle(.roundedBorder)
                .disabled(existing != nil || model.accountController.connecting).accessibilityIdentifier("iCloudEmail")
            SecureField("App-specific password", text: $password).textFieldStyle(.roundedBorder)
                .disabled(model.accountController.connecting).accessibilityIdentifier("iCloudAppPassword")
            Text("Use an app-specific password from your Apple Account. Never enter your primary password. Flora stores the app-specific password only in Keychain.")
                .font(.callout).foregroundStyle(.secondary)
            if let url = URL(string: "https://support.apple.com/102654") {
                Link("Create an app-specific password", destination: url)
            }
            Text("Flora retrieves mail over encrypted IMAP. Sending uses encrypted SMTP and requires mailbox actions to be enabled.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private var oauthFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Public OAuth client ID", text: $clientID).textFieldStyle(.roundedBorder)
                .disabled(model.accountController.connecting).accessibilityIdentifier("oauthClientID")
            Button("Import Public App Registration…") { importingRegistration = true }.disabled(model.accountController.connecting)
            if let importError { Text(importError).font(.callout).foregroundStyle(.red) }
            Text("Sign in through your browser. Never enter a password, token or client secret here.")
                .font(.callout).foregroundStyle(.secondary)
            Text(provider == .gmail
                 ? "Use a Google OAuth desktop client ID with the Gmail API enabled. For apps in testing, add your account as a test user."
                 : "Use a public Microsoft client ID that supports personal and work or school accounts. Enable the desktop loopback redirect.")
                .font(.callout).foregroundStyle(.secondary)
            Text("For registration steps, see Docs/ProviderSetup.md in this project.")
                .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            Text(provider == .gmail
                 ? "Read-only access uses gmail.readonly. Mailbox actions use gmail.modify, which includes sending."
                 : "Read-only access uses Mail.Read. Mailbox actions use Mail.ReadWrite and Mail.Send. User.Read identifies your account, and offline_access refreshes access.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private func connect() {
        let provider = provider, identifier = clientID, username = email
        let appPassword = password; password = ""
        task = Task { @MainActor in
            let connected: Bool
            if provider == .iCloud { connected = await model.accountController.connectICloud(email: username, appSpecificPassword: appPassword, existingAccount: existing, allowWrites: allowWrites) }
            else { connected = await model.accountController.connectOAuth(provider: provider, clientID: identifier, existingAccount: existing, allowWrites: allowWrites) }
            if connected { dismiss() }
        }
    }
}
