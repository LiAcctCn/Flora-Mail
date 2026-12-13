import SwiftUI
import FloraCore

struct ActivityView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            FloraSheetHeader("Activity", systemImage: "clock.arrow.circlepath", onDone: { dismiss() })
            if model.state.history.isEmpty && model.state.remoteActionHistory.isEmpty { EmptyMailView(title: "No changes yet", message: "Accepted suggestions and mail actions will appear here.", icon: "clock.arrow.circlepath") }
            else {
                List {
                    if !model.state.remoteActionHistory.isEmpty {
                        Section("Mail service actions") {
                            Text("You can review and undo some read and flag changes. Sent mail can’t be recalled.")
                                .font(.callout).foregroundStyle(.secondary).padding(.vertical, 5)
                            ForEach(model.state.remoteActionHistory.reversed()) { record in RemoteActivityRow(record: record) }
                        }
                    }
                    if !model.state.history.isEmpty {
                        Section("Local actions") {
                            ForEach(model.state.history.reversed()) { entry in
                                HStack(alignment: .top, spacing: 10) {
                                    Image(systemName: entry.undone ? "arrow.uturn.backward.circle" : "checkmark.circle")
                                        .foregroundStyle(entry.undone ? Color.secondary : .floraAccent)
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(entry.proposal.explanation).strikethrough(entry.undone)
                                        Text("\(entry.proposal.origin.rawValue.capitalized) · \(entry.undone ? "Undone · " : "")\(entry.date.formatted(date: .abbreviated, time: .shortened))")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }.padding(.vertical, 8)
                            }
                        }
                    }
                }.listStyle(.inset).floraControls(.regular)
            }
            HStack { Spacer(); Button("Undo Last Local Action") { model.undo() }.disabled(!model.canUndo) }
        }.padding(FloraUI.sheetPadding).floraControls()
            .frame(minWidth: 360, idealWidth: 630, maxWidth: 800, minHeight: 340, idealHeight: 520, maxHeight: .infinity)
    }
}

struct CategoriesView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""
    @State private var editingID: UUID?
    @State private var renameText = ""
    @State private var removal: MailCategory?
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            FloraSheetHeader("Categories", systemImage: "tag", onDone: { dismiss() })
            Text("Categories and assignments stay on this Mac. AI can only suggest existing categories.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            List(model.state.categories) { category in
                HStack(spacing: 10) {
                    Circle().fill(category.marker).frame(width: 9, height: 9)
                    if editingID == category.id {
                        TextField("Category name", text: $renameText).textFieldStyle(.roundedBorder).onSubmit { rename(category) }
                        Button("Cancel") { editingID = nil }
                        Button("Save") { rename(category) }.floraPrimaryAction().disabled(renameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    } else {
                        Text(category.name).lineLimit(2).help(category.name)
                        Spacer()
                        let count = model.state.messages.filter { $0.categoryID == category.id }.count
                        Text("\(count)").foregroundStyle(.secondary).monospacedDigit().fixedSize()
                            .help("Messages across all accounts").accessibilityLabel("\(count) messages across all accounts")
                        Button("Rename") { editingID = category.id; renameText = category.name }.buttonStyle(.link).fixedSize()
                        Button { removal = category } label: {
                            Image(systemName: "minus.circle").frame(width: FloraUI.iconTarget, height: FloraUI.iconTarget)
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).help("Remove \(category.name)").accessibilityLabel("Remove \(category.name)")
                    }
                }.padding(.vertical, 7).accessibilityElement(children: .contain)
            }.listStyle(.inset).floraControls(.regular).overlay {
                if model.state.categories.isEmpty { Text("Add your first category below.").foregroundStyle(.secondary) }
            }
            HStack {
                TextField("New category name", text: $newName).textFieldStyle(.roundedBorder).onSubmit(create)
                Button("Add Category", action: create).floraPrimaryAction().disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if model.canUndo { Button("Undo Last Local Action") { model.undo() }.buttonStyle(.link) }
        }.padding(FloraUI.sheetPadding).floraControls()
            .frame(minWidth: 360, idealWidth: 540, maxWidth: 720, minHeight: 360, idealHeight: 520, maxHeight: .infinity)
            .confirmationDialog("Remove \(removal?.name ?? "category")?", isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }), titleVisibility: .visible) {
                Button("Remove Category", role: .destructive) {
                    if let removal { model.perform(ProposedAction(type: .deleteCategory(id: removal.id), explanation: "Removed category “\(removal.name)” and its local assignments.")) }
                    removal = nil
                }
            } message: { Text("This removes the category from messages and AI suggestions. Your messages are kept. You can undo this during the current session.") }
    }
    private func create() {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        if model.perform(ProposedAction(type: .createCategory(MailCategory(name: name)), explanation: "Created category “\(name)”.")) { newName = "" }
    }
    private func rename(_ category: MailCategory) {
        if model.perform(ProposedAction(type: .renameCategory(id: category.id, name: renameText), explanation: "Renamed category “\(category.name)” to “\(renameText)”.")) { editingID = nil }
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var showingAutomation = false
    var body: some View {
        Form {
            AccountsSettingsView()
            Section("AI assistance") {
                Picker("Provider", selection: Binding(get: { model.state.preferences.aiMode }, set: { model.updateAIMode($0) })) {
                    ForEach(AIMode.allCases, id: \.self) { mode in Text(mode.rawValue).tag(mode) }
                }
                Text("Demo AI uses text rules. Local AI uses a model on this Mac. Choose Off to use mail without AI.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            LocalAISettingsView()
            Section("Adaptive categories") {
                Toggle("Learn from my confirmed category choices", isOn: Binding(get: { model.state.preferences.learnCategoryPreferences }, set: { model.setCategoryLearning($0) }))
                Text("Choose the same category twice for a sender in one account and Flora can suggest it next time. A different choice pauses that suggestion. Suggestions stay on this Mac and require your approval. Turn this off to stop using past choices.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            PersonalContextSettingsView()
            Section("Privacy & accounts") {
                LabeledContent("Mail access", value: model.state.preferences.showDemoAccounts ? "Demo Mode · No sign-in" : "Permission per account")
                LabeledContent("AI connection", value: "This Mac only · No cloud fallback")
                LabeledContent("Sending", value: "Preview and confirm each message")
            }
            Section("Automation") {
                Picker("Assistance level", selection: Binding(get: { model.state.preferences.automationLevel }, set: { model.setAutomationLevel($0) })) {
                    ForEach(AutomationLevel.allCases) { level in Text("Level \(level.rawValue) · \(level.title)").tag(level) }
                }
                Text("Authorize each rule separately. Level 3 requires a saved scope. Level 4 requires a time-limited grant for one reviewed batch. Flora never automates sending or deletion.").font(.callout).foregroundStyle(.secondary)
                Button("Automation Rules…") { showingAutomation = true }
            }
            Section("Undo") {
                LabeledContent("Local mail changes", value: "⌥⌘Z · Current session")
                LabeledContent("Text edits", value: "⌘Z · Composer")
                Text("In Activity, you can preview and confirm reversing some read and flag changes with your provider. You can’t undo sends or moves there.").font(.callout).foregroundStyle(.secondary)
            }
            ResearchSettingsView()
            Section("Local storage") {
                Text(model.storageURL.path).font(.caption.monospaced()).textSelection(.enabled)
                Text("Flora keeps mail, drafts, categories, AI results, settings, rules and activity on this Mac. Synced messages are available offline.").font(.callout).foregroundStyle(.secondary)
                Button("Clear Generated AI Cache") { Task { await model.clearAICache() } }
                Text("Clears generated results only. Your messages, drafts and accepted categories are kept.").font(.caption).foregroundStyle(.secondary)
            }
        }.formStyle(.grouped).floraControls(.regular).padding(8)
            .frame(minWidth: 460, idealWidth: 650, maxWidth: 800, minHeight: 380, idealHeight: 660, maxHeight: .infinity)
            .sheet(isPresented: $showingAutomation) { AutomationView().environment(model) }
    }
}
