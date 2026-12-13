import SwiftUI
import FloraCore

struct TodayView: View {
    @Environment(AppModel.self) private var model
    @State private var repliesOnly = false
    @State private var showAllAttention = false
    @State private var showAllUpdates = false
    private var inbox: [MailMessage] { model.scopedMessages.filter { $0.folder == .inbox } }

    var body: some View {
        let briefing = model.dailyBriefing
        GeometryReader { geometry in
            let stacked = geometry.size.width < 860
            let compact = geometry.size.width < 590
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    header(compact: compact)
                    briefingStatus(briefing)
                    if briefing.availableInboxCount == 0 {
                        EmptyMailView(title: "Inbox is empty", message: model.displayedAccounts.isEmpty
                                      ? "Add an account to see your mail here." : "New inbox messages will appear here.", icon: "tray")
                    } else {
                        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 28))
                                             : AnyLayout(HStackLayout(alignment: .top, spacing: 32))
                        layout {
                            priorityList(briefing)
                            if !stacked { Divider() }
                            updates(briefing)
                                .frame(width: stacked ? nil : min(330, geometry.size.width * 0.31))
                        }
                    }
                    if !model.state.accounts.contains(where: \.isRemote) && briefing.availableInboxCount == 0 {
                        connectAccount
                    }
                }
                .padding(compact ? 16 : 32)
                .frame(maxWidth: 1200, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
        .floraControls(.regular)
        .background(Color.floraSurface)
    }

    private func header(compact: Bool) -> some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let hour = Calendar.current.component(.hour, from: context.date)
            let count = model.visibleDrafts.count
            VStack(alignment: .leading, spacing: 8) {
                Text(context.date, format: .dateTime.weekday(.wide).month(.wide).day())
                    .font(.callout.weight(.medium))
                Text(hour < 12 ? "Good morning." : hour < 18 ? "Good afternoon." : "Good evening.")
                    .font(.system(size: compact ? 28 : 35, weight: .medium, design: .serif))
                    .accessibilityAddTraits(.isHeader)
                HStack(spacing: 12) {
                    Button { model.navigate(.folder(.inbox)) } label: {
                        Label("\(inbox.count) in inbox · \(inbox.filter { !$0.isRead }.count) unread", systemImage: "tray")
                    }
                    Divider().frame(height: 14)
                    Button { model.navigate(model.state.preferences.showDemoAccounts ? .folder(.drafts) : .localDrafts) } label: {
                        Label(count == 1 ? "1 draft" : "\(count) drafts", systemImage: "doc")
                    }
                }.buttonStyle(.plain).font(.callout.weight(.medium)).padding(.top, 6)
            }
            .foregroundStyle(Color.floraAccent)
            .padding(compact ? 18 : 26)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(alignment: .trailing) {
                if !compact { BotanicalMark().frame(width: 212).padding(.trailing, 14).accessibilityHidden(true) }
            }
            .background(Color.floraTint)
            .clipShape(FloraUI.panelShape)
        }
    }

    private var connectAccount: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            Text(model.state.preferences.showDemoAccounts
                 ? "You’re viewing fictional mail. Connect Gmail, Outlook or iCloud to read your own messages."
                 : "Connect Gmail, Outlook or iCloud to start reading mail.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
            Button { model.showingAccountConnection = true } label: { Label("Add Account", systemImage: "plus") }
        }
    }

    @ViewBuilder
    private func briefingStatus(_ briefing: DailyBriefingSnapshot) -> some View {
        if briefing.isTruncated {
            Text("Reviewed \(briefing.consideredMessageCount) of \(briefing.availableInboxCount) inbox messages. Open Inbox to see them all.")
                .font(.callout).foregroundStyle(.secondary)
        }
        if let progress = model.briefingProgress {
            HStack {
                ProgressView().controlSize(.small)
                Text(progress).font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { model.cancelBriefing(userInitiated: true) }
            }
        } else if let error = model.briefingError {
            VStack(alignment: .leading, spacing: 8) {
                Label(error, systemImage: "exclamationmark.circle").font(.callout)
                HStack {
                    Button("Retry") { Task { await model.refreshBriefing() } }
                    if model.state.preferences.aiMode == .local { SettingsLink { Text("Configure Local AI") } }
                }
            }
        } else if !model.state.preferences.showDemoAccounts && model.aiEnabled && !inbox.isEmpty {
            HStack(spacing: 12) {
                Button("Generate Briefing") { Task { await model.refreshBriefing() } }
                Text("Use \(model.aiLabel) to review up to 20 recent messages.").font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var priorityNote: String {
        if model.state.preferences.researchMode == .traditional || model.state.preferences.automationLevel == .manual {
            return "Based on flags, importance and read status. AI is off."
        }
        if !model.aiEnabled { return "Based on mail status and local text rules. AI is off." }
        if model.attentionItems.isEmpty { return "Based on mail status and local text rules." }
        return "Based on mail status, local text rules and \(model.aiLabel) suggestions."
    }

    @ViewBuilder private func replyFilter(_ count: Int, filtered: Bool) -> some View {
        if count > 0 {
            Button { repliesOnly = !filtered } label: {
                Label(filtered ? "Show all" : "May need reply (\(count))",
                      systemImage: filtered ? "xmark" : "line.3.horizontal.decrease")
                    .font(.callout.weight(.medium))
            }.buttonStyle(.bordered).help(filtered ? "Show all priority messages" : "Show only messages that may need a reply")
        }
    }

    private func priorityList(_ briefing: DailyBriefingSnapshot) -> some View {
        let filtered = repliesOnly && briefing.replyNeededCount > 0
        let items = filtered ? briefing.needsAttention.filter(\.needsReply) : briefing.needsAttention
        return VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    heading("Needs attention", count: items.count)
                    Spacer(minLength: 4)
                    replyFilter(briefing.replyNeededCount, filtered: filtered)
                }
                VStack(alignment: .leading, spacing: 8) {
                    heading("Needs attention", count: items.count)
                    replyFilter(briefing.replyNeededCount, filtered: filtered)
                }
            }.padding(.bottom, 12)
            Divider()
            if items.isEmpty {
                Text("No priority messages in the reviewed mail.").foregroundStyle(.secondary).padding(.vertical, 18)
            }
            ForEach(items.prefix(showAllAttention ? items.count : 5)) { item in
                PriorityRow(item: item)
                Divider()
            }
            if items.count > 5 {
                Button(showAllAttention ? "Show fewer" : "Show all \(items.count)") { showAllAttention.toggle() }.padding(.top, 12)
            }
            Label(priorityNote, systemImage: model.aiEnabled ? "sparkles" : "info.circle")
                .font(.callout).foregroundStyle(.secondary).padding(.top, 16)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func updates(_ briefing: DailyBriefingSnapshot) -> some View {
        let items = briefing.updates
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                heading("Other updates", count: items.count)
                Spacer()
                Button { model.navigate(.folder(.inbox)) } label: {
                    Label("Inbox", systemImage: "arrow.up.right").labelStyle(.titleAndIcon)
                }.buttonStyle(.bordered).help("Open Inbox")
            }.padding(.bottom, 12)
            Divider()
            if items.isEmpty { Text("No other updates.").foregroundStyle(.secondary).padding(.vertical, 16) }
            ForEach(items.prefix(showAllUpdates ? items.count : 4)) { item in
                updateRow(item.message)
                Divider()
            }
            if items.count > 4 {
                Button(showAllUpdates ? "Show fewer" : "Show all \(items.count)") { showAllUpdates.toggle() }.padding(.top, 12)
            }
            if !briefing.lowPriority.isEmpty {
                DisclosureGroup("Low priority (\(briefing.lowPriority.count))") {
                    ForEach(briefing.lowPriority) { item in
                        updateRow(item.message)
                        Text(item.explanation).font(.callout).foregroundStyle(.secondary)
                    }
                }.padding(.vertical, 16)
            }
            if !model.state.accounts.contains(where: \.isRemote) {
                connectAccount
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func heading(_ title: String, count: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(.system(size: 18, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Text("\(count)").font(.body.monospacedDigit()).foregroundStyle(.secondary)
        }.frame(minHeight: 24)
    }

    private func updateRow(_ message: MailMessage) -> some View {
        Button { model.openMessage(message.id) } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    if !message.isRead { Circle().fill(Color.floraAccent).frame(width: 6, height: 6).accessibilityLabel("Unread") }
                    Text(message.displaySender).font(.body.weight(.medium)).lineLimit(1)
                    Spacer()
                    MessageTime(date: message.date)
                }
                Text(message.displaySubject).foregroundStyle(.secondary).lineLimit(2).lineSpacing(2)
            }.padding(.vertical, 14).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

private struct PriorityRow: View {
    @Environment(AppModel.self) private var model
    let item: BriefingItem
    @State private var expanded = false

    private var cue: BriefingSignal? {
        item.signals.first { $0.kind == .deadline || $0.kind == .replyRequested }
            ?? item.signals.first { $0.kind == .actionSuggested }
            ?? item.signals.first
    }

    var body: some View {
        let message = item.message
        VStack(alignment: .leading, spacing: 8) {
            Button { model.openMessage(message.id) } label: {
                HStack(alignment: .top, spacing: 12) {
                    SenderAvatar(name: message.displaySender, size: 36)
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            Text(message.displaySender).font(.callout.weight(.medium)).lineLimit(1)
                            if message.isFlagged {
                                Image(systemName: "flag.fill").font(.caption).foregroundStyle(.orange).accessibilityLabel("Flagged")
                            }
                            Spacer(minLength: 2)
                            MessageTime(date: message.date)
                        }
                        Text(message.displaySubject).font(.system(size: 15, weight: .semibold)).lineLimit(2).lineSpacing(2)
                        if let cue {
                            Text(cue.provenance == .generated ? "\(cue.label) · \(cue.title)" : cue.title)
                                .font(.callout).foregroundStyle(.secondary).lineLimit(2).lineSpacing(2)
                        }
                    }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help("Open original message")
            HStack {
                Button { expanded.toggle() } label: {
                    HStack(spacing: 5) {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right").font(.caption2.weight(.semibold))
                        Text(expanded ? "Hide details" : "Why this message?")
                    }
                }.accessibilityValue(expanded ? "Expanded" : "Collapsed")
                Spacer()
                Button { model.compose(replyTo: message) } label: {
                    Label("Reply", systemImage: "arrowshape.turn.up.left")
                }
            }.font(.callout.weight(.medium)).foregroundStyle(Color.floraAccent)
                .buttonStyle(.plain).padding(.leading, 48)
            if expanded {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(item.signals) { signal in
                        VStack(alignment: .leading, spacing: 5) {
                            let duplicate = signal.provenance == .generated && item.signals.contains { $0.provenance == .textRule && $0.sourceQuote == signal.title }
                            Text(duplicate ? "\(signal.label) · Same request" : "\(signal.label) · \(signal.title)").font(.callout.weight(.semibold))
                            Text(signal.provenance == .generated ? "Check the suggestion against the original message. No action was taken." : signal.explanation)
                                .font(.callout).foregroundStyle(.secondary)
                            if let quote = signal.sourceQuote, !duplicate || quote != signal.title {
                                Button { model.openMessage(signal.sourceMessageID) } label: {
                                    Label(quote == signal.title ? "Open source" : "“\(quote)”", systemImage: "doc.text.magnifyingglass")
                                        .font(.callout).multilineTextAlignment(.leading)
                                }.buttonStyle(.plain).foregroundStyle(Color.floraAccent)
                            }
                        }.fixedSize(horizontal: false, vertical: true)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
                    .background(Color.floraTint, in: FloraUI.panelShape)
            }
        }.padding(.vertical, 15)
    }
}

/// A single sprig in the margin of the briefing.
private struct BotanicalMark: View {
    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 225, y: size.height / 145)
            let ink = Color.floraAccent
            var stem = Path()
            stem.move(to: CGPoint(x: 193, y: 152))
            stem.addQuadCurve(to: CGPoint(x: 73, y: 38), control: CGPoint(x: 151, y: 62))
            context.stroke(stem, with: .color(ink.opacity(0.58)), lineWidth: 1.5)
            func leaf(_ x: Double, _ y: Double, _ angle: Double, _ length: Double, _ opacity: Double) {
                var drawing = context
                drawing.translateBy(x: x, y: y)
                drawing.rotate(by: .degrees(angle))
                var shape = Path()
                shape.move(to: .zero)
                shape.addCurve(to: CGPoint(x: length, y: 0),
                               control1: CGPoint(x: length * 0.28, y: -length * 0.32),
                               control2: CGPoint(x: length * 0.64, y: -length * 0.14))
                shape.addQuadCurve(to: .zero, control: CGPoint(x: length * 0.52, y: length * 0.34))
                drawing.fill(shape, with: .color(ink.opacity(opacity)))
            }
            leaf(76, 39, 203, 62, 0.50)
            leaf(109, 53, 166, 78, 0.35)
            leaf(119, 61, -101, 59, 0.60)
            leaf(147, 85, 165, 82, 0.56)
            leaf(154, 93, -77, 80, 0.33)
            leaf(178, 124, 183, 64, 0.27)
            leaf(177, 124, -54, 79, 0.62)
        }
    }
}
