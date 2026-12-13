import SwiftUI
import FloraCore

/// Optional, scoped access to the same cached mail. It has no execution controls.
struct AssistantView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var embedded = false
    @State private var query = ""
    @State private var result: MailAssistantResult?
    @State private var busy = false
    @State private var error: String?
    @State private var request: Task<Void, Never>?
    @State private var revision = UUID()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            FloraSheetHeader("Mail assistant", systemImage: "sparkle.magnifyingglass",
                             onDone: embedded ? nil : { dismiss() })
            Text("Search saved mail in \(model.intelligenceScopeLabel), excluding Trash.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                TextField(model.aiEnabled ? "Ask about your mail" : "Sender, subject or topic", text: $query)
                    .textFieldStyle(.roundedBorder).accessibilityLabel("Search saved mail")
                    .onSubmit(search).disabled(busy)
                if busy {
                    Button("Cancel", action: cancel)
                } else {
                    Button(model.aiEnabled ? "Ask" : "Find", action: search)
                        .floraPrimaryAction()
                        .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }.floraControls()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if busy {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text("Searching saved mail…").foregroundStyle(.secondary)
                        }
                    } else {
                        if let error {
                            Label(error, systemImage: "exclamationmark.circle")
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if let result { results(result) }
                        suggestions
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
            }
            Label(model.aiEnabled
                  ? "Read-only. \(model.aiLabel) uses mail excerpts and excludes Calendar and Contacts."
                  : "Read-only. AI is off, so searches use text matching.",
                  systemImage: "lock")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: 720, maxHeight: .infinity, alignment: .topLeading)
        .padding(FloraUI.sheetPadding)
        .frame(minWidth: embedded ? nil : 360, idealWidth: 680, maxWidth: .infinity,
               minHeight: embedded ? nil : 380, idealHeight: 620, maxHeight: .infinity)
        .background(embedded ? Color.floraSurface : Color(nsColor: .windowBackgroundColor))
        .onDisappear { cancel() }
        .onChange(of: model.aiRequestIdentity) { _, _ in cancel(); result = nil; error = nil }
    }

    private var suggestions: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionEyebrow(title: "Try a search").padding(.bottom, 4)
            ForEach(["Reply", "Assignment deadline", "Project meeting"], id: \.self) { prompt in
                Button { query = prompt; search() } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").foregroundStyle(Color.floraAccent)
                        Text(prompt)
                        Spacer()
                        Image(systemName: "arrow.up.right").foregroundStyle(.secondary).font(.caption)
                    }.padding(.vertical, 10).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private func results(_ result: MailAssistantResult) -> some View {
        if result.sources.isEmpty {
            EmptyMailView(title: "No matching messages", message: "Try fewer words or a sender’s name.", icon: "magnifyingglass")
        } else {
            if let answer = result.answer {
                VStack(alignment: .leading, spacing: 8) {
                    Label(answer.provider, systemImage: "sparkles").font(.headline).foregroundStyle(Color.floraAccent)
                    Text("Answers use up to \(MailIntelligenceService.maximumSources) excerpts. Open the original messages to verify details.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                ForEach(Array(answer.claims.enumerated()), id: \.offset) { _, claim in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(claim.text).lineSpacing(3).textSelection(.enabled)
                        ForEach(claim.citations, id: \.self) { citation in
                            // Extractive answers already show the full quote above.
                            let subject = result.sources.first { $0.id == citation.messageID }?.subject ?? ""
                            let title = subject.isEmpty ? "Open original" : subject
                            Button { open(citation.messageID) } label: {
                                Label(citation.quote == claim.text ? title : "“\(citation.quote)”",
                                      systemImage: "doc.text.magnifyingglass")
                                    .font(.callout).multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                            }.buttonStyle(.plain).foregroundStyle(Color.floraAccent).help("Open original message")
                        }
                    }
                }
            } else if model.aiEnabled, let notice = result.notice {
                Text(notice).foregroundStyle(.secondary)
            }
            let citedIDs = Set(result.answer?.claims.flatMap(\.citations).map(\.messageID) ?? [])
            VStack(alignment: .leading, spacing: 10) {
                SectionEyebrow(title: result.answer == nil ? "Matching messages" : "Original messages")
                ForEach(result.sources) { source in
                    Divider()
                    Button { open(source.id) } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(source.sender.name.isEmpty ? source.sender.email : source.sender.name).lineLimit(1)
                                Spacer()
                                Text(source.date, style: .date).fixedSize()
                            }.foregroundStyle(.secondary).font(.callout)
                            Text(source.subject.isEmpty ? "No subject" : source.subject).font(.headline).lineLimit(2)
                            if !citedIDs.contains(source.id) {
                                Text(source.excerpt).lineLimit(3).foregroundStyle(.secondary)
                            }
                        }.padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    private func open(_ messageID: UUID) {
        model.openMessage(messageID)
        if !embedded { dismiss() }
    }

    private func cancel() {
        revision = UUID(); request?.cancel(); busy = false
    }
    private func search() {
        cancel()
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let token = UUID(); revision = token
        busy = true; result = nil; error = nil
        request = Task { @MainActor in
            defer { if revision == token { busy = false } }
            do {
                let value = try await model.assistantAnswer(text)
                try Task.checkCancellation()
                guard revision == token else { return }
                result = value
            } catch is CancellationError { return } catch {
                guard revision == token else { return }
                self.error = error.localizedDescription
            }
        }
    }
}
