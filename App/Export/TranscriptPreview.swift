import SwiftUI
import ConversationCore

// A bounded, local preview: no full-file reader or persistent library.
struct TranscriptPreview: View {
    let conversations: [Conversation]
    var body: some View {
        List {
                ForEach(conversations) { chat in
                    Section(chat.title) {
                        LabeledContent(L10n.text("Visible messages"), value: String(chat.messages.count))
                        if let first = chat.messages.first { snippet(first, label: "First message") }
                        if let last = chat.messages.last, last.id != chat.messages.first?.id { snippet(last, label: "Last message") }
                    }
                }
            }
        .navigationTitle(L10n.text("First and last messages"))
        .navigationBarTitleDisplayMode(.inline)
    }
    private func snippet(_ message: Message, label: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.text(label)).font(.caption).foregroundStyle(.secondary)
            let content = message.content
            let excerpt = content.count <= 400 ? content :
                (label == "First message" ? String(content.prefix(400)) + "…" : "…" + String(content.suffix(400)))
            Text(excerpt).font(.body).textSelection(.enabled)
            if content.isEmpty, let asset = message.attachments.first {
                Label(asset.filename, systemImage: "paperclip")
            }
        }
    }
}
