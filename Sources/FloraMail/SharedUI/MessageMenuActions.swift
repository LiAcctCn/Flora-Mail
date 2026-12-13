import SwiftUI
import FloraCore

/// Keep the list, reader and compact toolbar menus in the same order.
struct MessageMenuActions: View {
    @Environment(AppModel.self) private var model
    let message: MailMessage

    var body: some View {
        let readOnly = model.isReadOnly(message)
        Group {
            Button(message.isRead ? "Mark as Unread" : "Mark as Read",
                   systemImage: message.isRead ? "envelope.badge" : "envelope.open") {
                model.toggleRead(message)
            }
            Button(message.isFlagged ? "Remove Flag" : "Flag",
                   systemImage: message.isFlagged ? "flag.slash" : "flag") {
                model.toggleFlag(message)
            }
            Divider()
            Button("Archive", systemImage: "archivebox") { model.archive(message) }
                .disabled(message.folder == .archive)
            Button("Move to Inbox", systemImage: "tray") {
                let action = ProposedAction(type: .move(messageIDs: [message.id], folder: .inbox),
                                            explanation: "Moved “\(message.subject)” to Inbox.")
                if model.perform(action), model.selectedMessageID == message.id {
                    model.selectedMessageID = nil
                }
            }
            .disabled(message.folder == .inbox)
            if let account = model.state.accounts.first(where: { $0.id == message.accountID }), account.isRemote {
                Menu("Move to Folder", systemImage: "folder") {
                    ForEach(model.state.remoteFolders.filter { folder in
                        folder.accountID == message.accountID &&
                        !(account.providerType == .gmail && (folder.role == .sent || folder.role == .drafts))
                    }) { folder in
                        Button(folder.name, systemImage: folder.isLabel ? "tag" : "folder") {
                            model.previewMove(message, to: folder)
                        }
                    }
                }
            }
            Button("Move to Trash", systemImage: "trash") { model.trash(message) }
                .disabled(message.folder == .trash)
        }
        .disabled(readOnly)
    }
}
